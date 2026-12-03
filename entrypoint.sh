#!/bin/bash

# Updates an existing Steam Workshop item with the content of a local folder.
#
# The script runs directly on the runner. See scripts/install-steamcmd.sh for
# why SteamCMD is no longer executed inside a container.

set -euo pipefail

GITHUB_WORKSPACE="${GITHUB_WORKSPACE:-$(pwd)}"
STEAMCMD_ROOT="${STEAMCMD_ROOT:-${RUNNER_TEMP:-/tmp}/steamcmd}"
STEAMCMD_HOME="${STEAMCMD_HOME:-${STEAMCMD_ROOT}/home}"
STEAMCMD_SH="${STEAMCMD_ROOT}/install/steamcmd.sh"
STEAM_TOTP_BIN="${STEAMCMD_ROOT}/steam-totp"
LOG_DIR="${STEAMCMD_HOME}/Steam/logs"
WORKSHOP_VDF="${STEAMCMD_ROOT}/workshop.vdf"

ATTEMPTS_MAX=3
POST_UPLOAD_COOLDOWN_SECONDS=30
PREVIEW_MAX_DIMENSION=512
PREVIEW_DOWNSCALED_FILE="${STEAMCMD_ROOT}/preview"

# Steam derives the two-factor code from a 30-second window aligned to the Unix
# epoch. Regenerating a code within the same window after a failed attempt
# yields an identical code that Steam rejects as a mismatch, so a seeded retry
# must cross into the next window before the helper runs again.
TOTP_WINDOW_SECONDS=30
TOTP_WINDOW_MARGIN_SECONDS=2

# ImageMagick entry points, resolved once. Version 7 exposes a single `magick`
# command, while version 6 exposes separate `convert` and `identify` binaries.
IMAGE_CONVERT_CMD=()
IMAGE_IDENTIFY_CMD=()

# Sanitize sensitive values from output
sanitize_output() {
    local output="$1"

    if [[ -n "${STEAM_PASSWORD:-}" ]]; then
        output="${output//${STEAM_PASSWORD}/***REDACTED***}"
    fi

    if [[ -n "${STEAM_2FACODE:-}" ]]; then
        output="${output//${STEAM_2FACODE}/***REDACTED***}"
    fi

    if [[ -n "${STEAM_2FASEED:-}" ]]; then
        output="${output//${STEAM_2FASEED}/***REDACTED***}"
    fi

    echo "$output"
}

# Log sanitized command for debugging
log_sanitized_cmd() {
    local cmd="$1"
    echo "DEBUG: $(sanitize_output "$cmd")"
}

# Input validation function
validate_input() {
    local name="$1"
    local value="$2"
    local type="$3"

    if [[ -z "$value" ]]; then
        echo "FATAL: Input $name is required but not provided."
        exit 1
    fi

    case "$type" in
        "numeric")
            if ! [[ "$value" =~ ^[0-9]+$ ]]; then
                echo "FATAL: Input $name must be a positive integer, got: $value"
                exit 1
            fi
            ;;
        "image")
            if [[ ! -f "$value" ]]; then
                echo "FATAL: Input $name must be an existing file: $value"
                exit 1
            fi
            # Prevent path traversal
            local abs_image
            local image_workspace_root
            abs_image="$(realpath "$value")"
            image_workspace_root="$(realpath "$GITHUB_WORKSPACE")"
            if [[ "$abs_image" != "$image_workspace_root"* ]]; then
                echo "FATAL: Input $name path must be within the workspace: $value"
                exit 1
            fi
            ;;
        "path")
            if [[ ! -d "$value" ]]; then
                echo "FATAL: Input $name path does not exist: $value"
                exit 1
            fi
            # Prevent path traversal
            local abs_path
            local workspace_root
            abs_path="$(realpath "$value")"
            workspace_root="$(realpath "$GITHUB_WORKSPACE")"
            if [[ "$abs_path" != "$workspace_root"* ]]; then
                echo "FATAL: Input $name path must be within the workspace: $value"
                exit 1
            fi
            ;;
        "string")
            # Basic string validation - prevent empty and potentially dangerous characters
            if [[ "$value" =~ [^[:print:]] ]]; then
                echo "FATAL: Input $name contains non-printable characters"
                exit 1
            fi
            ;;
        "changenote")
            if [[ "$value" =~ [^[:print:]] ]]; then
                echo "FATAL: Input changenote contains non-printable characters"
                exit 1
            fi
            if [[ ${#value} -gt 1000 ]]; then
                echo "FATAL: Input changenote too long (max 1000 characters): ${#value}"
                exit 1
            fi
            ;;
        *)
            echo "FATAL: Unknown validation type for input $name."
            exit 1
            ;;
    esac
}

# Resolve the preview image, preferring an explicitly requested icon and
# otherwise probing the content directory for a recognised filename.
# Sets PREVIEW_FILE to an absolute path, or to an empty string when none applies.
resolve_preview_file() {
    local -ar recognised_names=(
        cover.jpg
        cover.png
        icon.jpg
        icon.png
        image.jpg
        image.png
        picture.jpg
        picture.png
        preview.jpg
        preview.png
        thumb.jpg
        thumb.png
        thumbnail.jpg
        thumbnail.png
    )

    PREVIEW_FILE=""

    if [[ -n "${INPUT_ICON:-}" ]]; then
        PREVIEW_FILE="$(realpath "${GITHUB_WORKSPACE}/${INPUT_ICON}")"
        return 0
    fi

    local name
    local candidate
    for name in "${recognised_names[@]}"; do
        candidate="${GITHUB_WORKSPACE}/${INPUT_PATH}/${name}"
        if [[ -f "${candidate}" ]]; then
            PREVIEW_FILE="$(realpath "${candidate}")"
            return 0
        fi
    done

    return 0
}

# Select the ImageMagick entry points available on the runner.
resolve_image_tooling() {
    if command -v magick >/dev/null 2>&1; then
        IMAGE_CONVERT_CMD=(magick)
        IMAGE_IDENTIFY_CMD=(magick identify)
    elif command -v convert >/dev/null 2>&1 && command -v identify >/dev/null 2>&1; then
        IMAGE_CONVERT_CMD=(convert)
        IMAGE_IDENTIFY_CMD=(identify)
    else
        IMAGE_CONVERT_CMD=()
        IMAGE_IDENTIFY_CMD=()
    fi
}

# Keep the resolved preview image inside the Workshop dimension limit. The
# original file is never modified; an oversized image is downscaled into a
# fresh copy under STEAMCMD_ROOT, which then becomes the descriptor's
# previewfile. Aspect ratio is preserved, and `>` ensures smaller images are
# never enlarged.
downscale_preview_file() {
    if [[ -z "${PREVIEW_FILE}" ]]; then
        return 0
    fi

    if [[ ${#IMAGE_IDENTIFY_CMD[@]} -eq 0 ]]; then
        echo "FATAL: ImageMagick is required to check the preview image dimensions but was not found." >&2
        return 1
    fi

    local dimensions
    if ! dimensions="$("${IMAGE_IDENTIFY_CMD[@]}" -format '%w %h' "${PREVIEW_FILE}[0]" 2>/dev/null)"; then
        echo "FATAL: Unable to read the dimensions of the preview image ${PREVIEW_FILE}." >&2
        return 1
    fi

    local width height
    read -r width height <<< "${dimensions}" || true

    if [[ ! "${width}" =~ ^[0-9]+$ || ! "${height}" =~ ^[0-9]+$ ]]; then
        echo "FATAL: Unable to parse the dimensions of the preview image ${PREVIEW_FILE}: ${dimensions}" >&2
        return 1
    fi

    if (( width <= PREVIEW_MAX_DIMENSION && height <= PREVIEW_MAX_DIMENSION )); then
        echo "Preview image is ${width}x${height}, within the ${PREVIEW_MAX_DIMENSION} pixel limit."
        return 0
    fi

    if [[ ${#IMAGE_CONVERT_CMD[@]} -eq 0 ]]; then
        echo "FATAL: ImageMagick is required to downscale the preview image but was not found." >&2
        return 1
    fi

    local extension
    extension="${PREVIEW_FILE##*.}"
    if [[ "${extension}" == "${PREVIEW_FILE}" || -z "${extension}" ]]; then
        extension="png"
    fi

    local downscaled_file="${PREVIEW_DOWNSCALED_FILE}.${extension}"

    echo "Downscaling preview image from ${width}x${height} to fit within ${PREVIEW_MAX_DIMENSION}x${PREVIEW_MAX_DIMENSION}."

    if ! "${IMAGE_CONVERT_CMD[@]}" "${PREVIEW_FILE}" -resize "${PREVIEW_MAX_DIMENSION}x${PREVIEW_MAX_DIMENSION}>" "${downscaled_file}"; then
        echo "FATAL: Unable to downscale the preview image ${PREVIEW_FILE}." >&2
        return 1
    fi

    PREVIEW_FILE="$(realpath "${downscaled_file}")"
    echo "Downscaled preview image written to ${PREVIEW_FILE}."

    return 0
}

if [[ -z "${STEAM_USERNAME:-}" ]]; then
    echo "FATAL: Environment variable STEAM_USERNAME is required but not provided."
    exit 1
fi

if [[ -z "${STEAM_PASSWORD:-}" ]]; then
    echo "FATAL: Environment variable STEAM_PASSWORD is required but not provided."
    exit 1
fi

if [[ ! -x "${STEAMCMD_SH}" ]]; then
    echo "FATAL: SteamCMD was not found at ${STEAMCMD_SH}. Run scripts/install-steamcmd.sh first."
    exit 1
fi

# Validate required inputs
validate_input "appid" "${INPUT_APPID:-}" "numeric"
validate_input "itemid" "${INPUT_ITEMID:-}" "numeric"
validate_input "path" "${GITHUB_WORKSPACE}/${INPUT_PATH:-}" "path"
validate_input "changenote" "${INPUT_CHANGENOTE:-}" "changenote"

if [[ -n "${INPUT_ICON:-}" ]]; then
    validate_input "icon" "${GITHUB_WORKSPACE}/${INPUT_ICON}" "image"
fi

resolve_preview_file
resolve_image_tooling

mkdir -p "${STEAMCMD_ROOT}"

downscale_preview_file

if [[ -z "${PREVIEW_FILE}" ]]; then
    echo "No preview image provided or detected; omitting previewFile from the descriptor."

    cat << EOF > "${WORKSHOP_VDF}"
"workshopitem"
{
  "appid" "${INPUT_APPID}"
  "contentfolder" "${GITHUB_WORKSPACE}/${INPUT_PATH}"
  "changenote" "${INPUT_CHANGENOTE}"
  "publishedfileid" "${INPUT_ITEMID}"
}
EOF
else
    echo "Using preview image: ${PREVIEW_FILE}"

    cat << EOF > "${WORKSHOP_VDF}"
"workshopitem"
{
  "appid" "${INPUT_APPID}"
  "contentfolder" "${GITHUB_WORKSPACE}/${INPUT_PATH}"
  "previewfile" "${PREVIEW_FILE}"
  "changenote" "${INPUT_CHANGENOTE}"
  "publishedfileid" "${INPUT_ITEMID}"
}
EOF
fi

cat "${WORKSHOP_VDF}"

# Generate the Steam Guard two-factor code when a seed is configured, exposing
# it as STEAM_2FACODE. Returns one when the helper fails or emits a value that
# cannot be a real code.
generate_totp_code() {
    STEAM_2FACODE=""

    if [[ -z "${STEAM_2FASEED:-}" ]]; then
        return 0
    fi

    export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1

    if ! STEAM_2FACODE=$("${STEAM_TOTP_BIN}" "${STEAM_2FASEED}"); then
        echo "FATAL: Failed to generate the TOTP code" >&2
        return 1
    fi

    # Validate TOTP code format (alphanumeric, 5-6 characters for Steam)
    if ! [[ "${STEAM_2FACODE}" =~ ^[A-Za-z0-9]{5,6}$ ]]; then
        echo "FATAL: Generated TOTP code has an invalid format." >&2
        return 1
    fi

    echo "DEBUG: TOTP code validation passed"
}

# Populate STEAMCMD_LOGIN_ARGS with the client path, its options, and the login
# arguments, including the two-factor code when one was generated.
build_login_args() {
    STEAMCMD_LOGIN_ARGS=(
        "${STEAMCMD_SH}"
        +@ShutdownOnFailedCommand 1
        +login "${STEAM_USERNAME}"
        "${STEAM_PASSWORD}"
    )

    if [[ -n "${STEAM_2FACODE:-}" ]]; then
        STEAMCMD_LOGIN_ARGS+=("${STEAM_2FACODE}")
    fi
}

# Log in and quit, so the client writes the logging-in account's session state
# where it can, before the pre-check reads it.
authenticate_steamcmd() {
    generate_totp_code || return 1
    build_login_args

    local -a steamcmd_args=("${STEAMCMD_LOGIN_ARGS[@]}" +quit)
    log_sanitized_cmd "${steamcmd_args[*]}"
    HOME="${STEAMCMD_HOME}" "${steamcmd_args[@]}"
}

# The client records the accounts it has logged in as under loginusers.vdf,
# keyed by numeric SteamID. The ownership pre-check needs the ID of the account
# that just authenticated, but headless SteamCMD does not reliably persist that
# file, so its absence is not treated as a failure: this function resolves to an
# empty SteamID and the caller skips the creator comparison in that case.
get_logged_in_steamid() {
    local loginusers_file="${STEAMCMD_HOME}/Steam/config/loginusers.vdf"
    local steamid

    if [[ ! -f "${loginusers_file}" ]]; then
        return 0
    fi

    # Prefer the block flagged MostRecent, which is the account that just
    # authenticated, and fall back to the first record in the file.
    steamid="$(awk '
        /^[[:space:]]*"[0-9]+"[[:space:]]*$/ {
            line = $0
            gsub(/[^0-9]/, "", line)
            if (length(line) == 17) {
                current = line
                if (first == "") first = current
            }
            next
        }
        /"MostRecent"[[:space:]]*"1"/ && current != "" { recent = current }
        END {
            if (recent != "") print recent
            else if (first != "") print first
        }
    ' "${loginusers_file}")"

    if [[ "${steamid}" =~ ^[0-9]{17}$ ]]; then
        printf '%s\n' "${steamid}"
    fi

    return 0
}

# Query ISteamRemoteStorage/GetPublishedFileDetails once, before any content is
# sent, so that a wrong app or a wrong owner account fails as a clear
# pre-upload error rather than an opaque client failure. The endpoint is
# unauthenticated and returns the item's public metadata as JSON, so an
# unlisted, private, or pre-release item yields no app or creator metadata; that
# case is inconclusive rather than fatal, because SteamCMD can still update an
# item the API does not expose. The creator comparison is also skipped when the
# SteamID could not be resolved, because a headless client does not reliably
# record it.
validate_published_item() {
    local steamid="$1"
    local response

    if command -v curl >/dev/null 2>&1; then
        response="$(curl -fsS --max-time 15 -X POST \
            --data-urlencode "itemcount=1" \
            --data-urlencode "publishedfileids[0]=${INPUT_ITEMID}" \
            "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")" || {
            echo "FATAL: Unable to query Steam Workshop item details before upload." >&2
            return 1
        }
    elif command -v wget >/dev/null 2>&1; then
        response="$(wget -qO- --post-data="itemcount=1&publishedfileids%5B0%5D=${INPUT_ITEMID}" \
            "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")" || {
            echo "FATAL: Unable to query Steam Workshop item details before upload." >&2
            return 1
        }
    else
        echo "FATAL: curl or wget is required to check the Workshop item before upload." >&2
        return 1
    fi

    if ! grep -qE '"result"[[:space:]]*:[[:space:]]*1[[:space:]]*[,}]' <<< "${response}"; then
        echo "FATAL: Steam did not return a successful result for Workshop item ${INPUT_ITEMID}." >&2
        return 1
    fi

    if ! grep -qE '"publishedfileid"[[:space:]]*:[[:space:]]*"'"${INPUT_ITEMID}"'"' <<< "${response}"; then
        echo "FATAL: Workshop item ${INPUT_ITEMID} does not exist or is not visible to the API." >&2
        return 1
    fi

    # The per-item result is 9 when Steam exposes no metadata, which happens for
    # every item that is not publicly listed. The absence of app metadata is
    # therefore not proof of a wrong app.
    if ! grep -qE '"consumer_app_id"[[:space:]]*:' <<< "${response}"; then
        echo "WARNING: Steam returned no public metadata for Workshop item ${INPUT_ITEMID}; skipping the app and creator validation."
        return 0
    fi

    if ! grep -qE '"consumer_app_id"[[:space:]]*:[[:space:]]*'"${INPUT_APPID}"'[[:space:]]*[,}]' <<< "${response}"; then
        echo "FATAL: Workshop item ${INPUT_ITEMID} does not belong to app ${INPUT_APPID}." >&2
        return 1
    fi

    if [[ -n "${steamid}" ]] && ! grep -qE '"creator"[[:space:]]*:[[:space:]]*"'"${steamid}"'"' <<< "${response}"; then
        echo "FATAL: Workshop item ${INPUT_ITEMID} is not owned by the logging-in Steam account." >&2
        return 1
    fi

    if [[ -n "${steamid}" ]]; then
        echo "Workshop item ownership and app validation passed."
    else
        echo "Workshop item app validation passed; creator validation was unavailable."
    fi
}

# Log in, then upload the descriptor and quit, so the client performs the upload
# within a single invocation.
run_steamcmd() {
    generate_totp_code || return 1
    build_login_args

    local -a steamcmd_args=("${STEAMCMD_LOGIN_ARGS[@]}" +workshop_build_item "${WORKSHOP_VDF}" +quit)
    log_sanitized_cmd "${steamcmd_args[*]}"
    HOME="${STEAMCMD_HOME}" "${steamcmd_args[@]}"
}

# A two-factor code is derived from a fixed 30-second window, so regenerating it
# within the same window after a failure repeats the rejected code. Sleeping
# until the next window, plus a margin for clock skew, guarantees the retry
# presents a fresh code.
wait_for_next_totp_window() {
    local now
    now="$(date +%s)"

    local seconds_into_window=$((now % TOTP_WINDOW_SECONDS))
    local seconds_to_wait=$((TOTP_WINDOW_SECONDS - seconds_into_window + TOTP_WINDOW_MARGIN_SECONDS))

    echo "Waiting ${seconds_to_wait} seconds for the next two-factor authentication window..."
    sleep "${seconds_to_wait}"
}

# Authenticate once and validate the target item's owner and app before any
# content is sent, so a wrong app or a wrong owner account fails as a clear
# pre-upload error rather than an opaque client failure. The login shares the
# upload's retry budget so a transient network failure does not abort the run.
AUTH_ATTEMPTS_CURRENT=0
IS_AUTHENTICATED=0

while [[ ${AUTH_ATTEMPTS_CURRENT} -lt ${ATTEMPTS_MAX} ]]; do
    AUTH_ATTEMPTS_CURRENT=$((AUTH_ATTEMPTS_CURRENT+1))
    echo "Authenticating, attempt ${AUTH_ATTEMPTS_CURRENT} of ${ATTEMPTS_MAX}..."

    if authenticate_steamcmd; then
        IS_AUTHENTICATED=1
        break
    fi

    echo "Authentication attempt ${AUTH_ATTEMPTS_CURRENT} failed."

    if [[ ${AUTH_ATTEMPTS_CURRENT} -lt ${ATTEMPTS_MAX} ]]; then
        if [[ -n "${STEAM_2FASEED:-}" ]]; then
            wait_for_next_totp_window
        else
            sleep 2
        fi
    fi
done

if [[ ${IS_AUTHENTICATED} -ne 1 ]]; then
    echo "FATAL: Failed to authenticate with Steam." >&2
    exit 1
fi

LOGGED_IN_STEAMID="$(get_logged_in_steamid)"

if [[ -z "${LOGGED_IN_STEAMID}" ]]; then
    echo "WARNING: Could not resolve the logging-in SteamID; skipping the creator check." >&2
fi

if ! validate_published_item "${LOGGED_IN_STEAMID}"; then
    exit 1
fi

# Attempt loop. The command is tested directly so that a failed attempt is
# retried rather than aborting the script through errexit.
ATTEMPTS_CURRENT=0
IS_SUCCESSFUL=0

while [[ ${ATTEMPTS_CURRENT} -lt ${ATTEMPTS_MAX} ]]; do
    ATTEMPTS_CURRENT=$((ATTEMPTS_CURRENT+1))
    echo "Attempt ${ATTEMPTS_CURRENT} of ${ATTEMPTS_MAX}..."

    if run_steamcmd; then
        IS_SUCCESSFUL=1
        break
    fi

    echo "Attempt ${ATTEMPTS_CURRENT} failed."

    if [[ ${ATTEMPTS_CURRENT} -lt ${ATTEMPTS_MAX} ]]; then
        echo "Retrying..."

        if [[ -n "${STEAM_2FASEED:-}" ]]; then
            wait_for_next_totp_window
        else
            sleep 2
        fi
    fi
done

if [[ ${IS_SUCCESSFUL} -eq 1 ]]; then
    echo "Upload successful. Waiting ${POST_UPLOAD_COOLDOWN_SECONDS} seconds before continuing..."
    sleep "${POST_UPLOAD_COOLDOWN_SECONDS}"
    exit 0
fi

echo "All ${ATTEMPTS_MAX} attempts failed."

for log_name in stderr.txt workshop_log.txt; do
    log_path="${LOG_DIR}/${log_name}"
    echo "Showing ${log_name}:"

    if [[ -f "${log_path}" ]]; then
        sanitize_output "$(cat "${log_path}")"
    else
        echo "(not found at ${log_path})"
    fi

    echo
done

exit 2
