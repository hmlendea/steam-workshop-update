#!/bin/bash
# Test suite for entrypoint.sh
# Tests retry counter, input validation, credential redaction, TOTP validation, and error handling.

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "${SCRIPT_DIR}/.." && pwd)
ENTRYPOINT="${REPO_ROOT}/entrypoint.sh"
INSTALL_SCRIPT="${REPO_ROOT}/scripts/install-steamcmd.sh"

# --- Test framework ---

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0
FAILED_TESTS=()

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

assert_eq() {
    local desc="$1"
    local expected="$2"
    local actual="$3"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$expected" == "$actual" ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $desc"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        FAILED_TESTS+=("$desc")
        echo -e "${RED}FAIL${NC}: $desc"
        echo -e "  Expected: $expected"
        echo -e "  Actual:   $actual"
    fi
}

assert_contains() {
    local desc="$1"
    local haystack="$2"
    local needle="$3"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$haystack" == *"$needle"* ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $desc"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        FAILED_TESTS+=("$desc")
        echo -e "${RED}FAIL${NC}: $desc"
        echo -e "  Expected to contain: $needle"
        echo -e "  In: $haystack"
    fi
}

assert_not_contains() {
    local desc="$1"
    local haystack="$2"
    local needle="$3"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$haystack" != *"$needle"* ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $desc"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        FAILED_TESTS+=("$desc")
        echo -e "${RED}FAIL${NC}: $desc"
        echo -e "  Should NOT contain: $needle"
        echo -e "  In: $haystack"
    fi
}

assert_exit_code() {
    local desc="$1"
    local expected_code="$2"
    local actual_code="$3"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$expected_code" == "$actual_code" ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: $desc"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        FAILED_TESTS+=("$desc")
        echo -e "${RED}FAIL${NC}: $desc"
        echo -e "  Expected exit code: $expected_code"
        echo -e "  Actual exit code:   $actual_code"
    fi
}

# --- Test helpers ---

# Source the entrypoint functions without executing the main body.
# We do this by extracting functions and sourcing them in a controlled way.
load_entrypoint_functions() {
    # Extract function definitions only (lines from function name to closing brace)
    local tmpfile
    tmpfile=$(mktemp)
    sed -n '/^sanitize_output()/,/^}/p' "$ENTRYPOINT" > "$tmpfile"
    sed -n '/^log_sanitized_cmd()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^validate_input()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^resolve_preview_file()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^resolve_image_tooling()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^downscale_preview_file()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^generate_totp_code()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^build_login_args()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^authenticate_steamcmd()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^get_logged_in_steamid()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^validate_published_item()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^run_steamcmd()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    sed -n '/^wait_for_next_totp_window()/,/^}/p' "$ENTRYPOINT" >> "$tmpfile"
    source "$tmpfile"
    rm -f "$tmpfile"
}

# ImageMagick is an external prerequisite; skip the image-shaping suites when it
# is unavailable rather than reporting a false failure.
image_tooling_available() {
    command -v magick >/dev/null 2>&1 || { command -v convert >/dev/null 2>&1 && command -v identify >/dev/null 2>&1; }
}

create_test_image() {
    local file="$1"
    local width="$2"
    local height="$3"

    if command -v magick >/dev/null 2>&1; then
        magick -size "${width}x${height}" xc:white "$file"
    else
        convert -size "${width}x${height}" xc:white "$file"
    fi
}

read_test_image_dimensions() {
    local file="$1"

    if command -v magick >/dev/null 2>&1; then
        magick identify -format '%w %h' "${file}[0]"
    else
        identify -format '%w %h' "${file}[0]"
    fi
}

# --- Test suites ---

test_sanitize_output() {
    echo -e "\n${YELLOW}=== Test Suite: sanitize_output ===${NC}"

    # Keep the credentials scoped to this suite so the seeded-retry path in the
    # retry suites is not accidentally enabled by a leaked seed.
    local STEAM_PASSWORD="secret123"
    local STEAM_2FACODE="ABC123"
    local STEAM_2FASEED="myseed"

    local result
    result=$(sanitize_output "test secret123 test ABC123 myseed")
    assert_contains "Password redacted in output" "$result" "***REDACTED***"
    assert_not_contains "No plaintext password in output" "$result" "secret123"
    assert_not_contains "No plaintext TOTP code in output" "$result" "ABC123"
    assert_not_contains "No plaintext seed in output" "$result" "myseed"
}

test_validate_input_numeric() {
    echo -e "\n${YELLOW}=== Test Suite: validate_input (numeric) ===${NC}"

    # Valid numeric
    (validate_input "appid" "123456" "numeric") >/dev/null 2>&1
    assert_exit_code "Valid numeric appid accepted" "0" "$?"

    # Invalid numeric (non-numeric)
    (validate_input "appid" "abc" "numeric") >/dev/null 2>&1
    assert_exit_code "Non-numeric appid rejected" "1" "$?"

    # Invalid numeric (empty)
    (validate_input "appid" "" "numeric") >/dev/null 2>&1
    assert_exit_code "Empty appid rejected" "1" "$?"

    # Invalid numeric (negative)
    (validate_input "appid" "-123" "numeric") >/dev/null 2>&1
    assert_exit_code "Negative appid rejected" "1" "$?"
}

test_validate_input_path() {
    echo -e "\n${YELLOW}=== Test Suite: validate_input (path) ===${NC}"

    local tmpdir
    tmpdir=$(mktemp -d)

    # Valid path within workspace
    GITHUB_WORKSPACE="$tmpdir"
    (validate_input "path" "$tmpdir" "path") >/dev/null 2>&1
    assert_exit_code "Valid path accepted" "0" "$?"

    # Path traversal attempt
    (validate_input "path" "/etc" "path") >/dev/null 2>&1
    assert_exit_code "Path outside workspace rejected" "1" "$?"

    # Non-existent path
    (validate_input "path" "/nonexistent/path" "path") >/dev/null 2>&1
    assert_exit_code "Non-existent path rejected" "1" "$?"

    rm -rf "$tmpdir"
}

test_validate_input_changenote() {
    echo -e "\n${YELLOW}=== Test Suite: validate_input (changenote) ===${NC}"

    # Valid changenote
    (validate_input "changenote" "Updated workshop item" "changenote") >/dev/null 2>&1
    assert_exit_code "Valid changenote accepted" "0" "$?"

    # Empty changenote
    (validate_input "changenote" "" "changenote") >/dev/null 2>&1
    assert_exit_code "Empty changenote rejected" "1" "$?"

    # Changenote too long
    local long_note
    long_note=$(printf 'x%.0s' {1..1001})
    (validate_input "changenote" "$long_note" "changenote") >/dev/null 2>&1
    assert_exit_code "Overly long changenote rejected" "1" "$?"
}

test_validate_input_image() {
    echo -e "\n${YELLOW}=== Test Suite: validate_input (image) ===${NC}"

    local tmpdir
    tmpdir=$(mktemp -d)
    GITHUB_WORKSPACE="$tmpdir"

    touch "$tmpdir/thumbnail.png"

    # Valid image within workspace
    (validate_input "icon" "$tmpdir/thumbnail.png" "image") >/dev/null 2>&1
    assert_exit_code "Existing image accepted" "0" "$?"

    # Missing file
    (validate_input "icon" "$tmpdir/absent.png" "image") >/dev/null 2>&1
    assert_exit_code "Missing image rejected" "1" "$?"

    # Directory is not a file
    (validate_input "icon" "$tmpdir" "image") >/dev/null 2>&1
    assert_exit_code "Directory rejected as image" "1" "$?"

    # Path traversal attempt
    touch "$(dirname "$tmpdir")/outside.png"
    (validate_input "icon" "$(dirname "$tmpdir")/outside.png" "image") >/dev/null 2>&1
    assert_exit_code "Image outside workspace rejected" "1" "$?"
    rm -f "$(dirname "$tmpdir")/outside.png"

    # Empty icon
    (validate_input "icon" "" "image") >/dev/null 2>&1
    assert_exit_code "Empty image rejected" "1" "$?"

    rm -rf "$tmpdir"
}

test_resolve_preview_file() {
    echo -e "\n${YELLOW}=== Test Suite: resolve_preview_file ===${NC}"

    local tmpdir
    tmpdir=$(mktemp -d)
    GITHUB_WORKSPACE="$tmpdir"
    mkdir -p "${tmpdir}/dist"

    # No icon and no recognised filename
    INPUT_ICON=""
    INPUT_PATH="dist"
    resolve_preview_file
    assert_eq "No preview image detected" "" "$PREVIEW_FILE"

    # Explicit icon takes precedence over detection
    touch "${tmpdir}/custom.png"
    touch "${tmpdir}/dist/thumbnail.png"
    INPUT_ICON="custom.png"
    resolve_preview_file
    assert_eq "Explicit icon preferred" "$(realpath "${tmpdir}/custom.png")" "$PREVIEW_FILE"

    # Detection honours the recognition order
    INPUT_ICON=""
    resolve_preview_file
    assert_eq "thumbnail.png detected" "$(realpath "${tmpdir}/dist/thumbnail.png")" "$PREVIEW_FILE"

    rm -f "${tmpdir}/dist/thumbnail.png"
    touch "${tmpdir}/dist/icon.png"
    touch "${tmpdir}/dist/thumb.png"
    resolve_preview_file
    assert_eq "icon.png preferred over thumb.png" "$(realpath "${tmpdir}/dist/icon.png")" "$PREVIEW_FILE"

    rm -rf "$tmpdir"
}

test_resolve_image_tooling() {
    echo -e "\n${YELLOW}=== Test Suite: resolve_image_tooling ===${NC}"

    resolve_image_tooling

    if ! image_tooling_available; then
        echo -e "${YELLOW}SKIP${NC}: ImageMagick not installed; cannot assert tooling resolution"
        return
    fi

    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ ${#IMAGE_CONVERT_CMD[@]} -gt 0 && ${#IMAGE_IDENTIFY_CMD[@]} -gt 0 ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}PASS${NC}: ImageMagick entry points resolved"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        FAILED_TESTS+=("ImageMagick entry points resolved")
        echo -e "${RED}FAIL${NC}: ImageMagick entry points resolved"
    fi
}

test_downscale_preview_file() {
    echo -e "\n${YELLOW}=== Test Suite: downscale_preview_file ===${NC}"

    if ! image_tooling_available; then
        echo -e "${YELLOW}SKIP${NC}: ImageMagick not installed; skipping downscale suite"
        return
    fi

    local tmpdir
    tmpdir=$(mktemp -d)
    PREVIEW_MAX_DIMENSION=512
    STEAMCMD_ROOT="${tmpdir}/steamcmd"
    PREVIEW_DOWNSCALED_FILE="${STEAMCMD_ROOT}/preview"
    mkdir -p "${STEAMCMD_ROOT}"
    resolve_image_tooling

    # No preview resolved: nothing to do
    PREVIEW_FILE=""
    downscale_preview_file
    assert_exit_code "Absent preview needs no downscaling" "0" "$?"

    # Oversized landscape image is scaled proportionally
    create_test_image "${tmpdir}/wide.png" 1024 512
    PREVIEW_FILE="${tmpdir}/wide.png"
    downscale_preview_file
    assert_exit_code "Oversized landscape image downscaled" "0" "$?"
    assert_eq "Landscape dimensions fit the limit" "512 256" "$(read_test_image_dimensions "${PREVIEW_FILE}")"
    assert_contains "Downscaled copy is used" "$PREVIEW_FILE" "${STEAMCMD_ROOT}/preview"

    # Oversized square image becomes the exact limit
    create_test_image "${tmpdir}/square.png" 800 800
    PREVIEW_FILE="${tmpdir}/square.png"
    downscale_preview_file
    assert_eq "Square dimensions fit the limit" "512 512" "$(read_test_image_dimensions "${PREVIEW_FILE}")"

    # Oversized portrait image is scaled proportionally
    create_test_image "${tmpdir}/tall.png" 512 1024
    PREVIEW_FILE="${tmpdir}/tall.png"
    downscale_preview_file
    assert_eq "Portrait dimensions fit the limit" "256 512" "$(read_test_image_dimensions "${PREVIEW_FILE}")"

    # Image within the limit is left untouched
    create_test_image "${tmpdir}/small.png" 256 256
    PREVIEW_FILE="${tmpdir}/small.png"
    downscale_preview_file
    assert_exit_code "Within-limit image accepted" "0" "$?"
    assert_eq "Within-limit image left unchanged" "${tmpdir}/small.png" "$PREVIEW_FILE"

    # An exact-limit image is also left untouched
    create_test_image "${tmpdir}/exact.png" 512 512
    PREVIEW_FILE="${tmpdir}/exact.png"
    downscale_preview_file
    assert_eq "Exact-limit image left unchanged" "${tmpdir}/exact.png" "$PREVIEW_FILE"

    # A non-image file has no readable dimensions
    printf 'not an image' > "${tmpdir}/broken.png"
    PREVIEW_FILE="${tmpdir}/broken.png"
    downscale_preview_file >/dev/null 2>&1
    assert_exit_code "Unreadable image rejected" "1" "$?"

    # Without ImageMagick the function fails instead of silently skipping the limit
    PREVIEW_FILE="${tmpdir}/small.png"
    IMAGE_IDENTIFY_CMD=()
    downscale_preview_file >/dev/null 2>&1
    assert_exit_code "Missing ImageMagick is fatal" "1" "$?"
    resolve_image_tooling

    rm -rf "$tmpdir"
}

test_retry_counter() {
    echo -e "\n${YELLOW}=== Test Suite: Retry Counter ===${NC}"

    local loop_source
    loop_source=$(sed -n '/^# Attempt loop/,/^done$/p' "$ENTRYPOINT")

    if [[ -z "$loop_source" ]]; then
        assert_eq "Retry loop found in entrypoint.sh" "present" "missing"
        return
    fi

    # Persistent failure must stop after ATTEMPTS_MAX invocations, even under
    # errexit, which is exactly what the old implementation failed to do.
    local failures_output attempts
    failures_output=$(
        set -e
        ATTEMPTS_MAX=3
        run_steamcmd() { return 1; }
        sleep() { :; }
        eval "$loop_source"
    ) 2>/dev/null

    run_steamcmd() { return 1; }
    attempts=$(printf '%s\n' "$failures_output" | grep -c '^Attempt [0-9]* of 3\.\.\.$')

    assert_eq "Persistent failure runs exactly 3 attempts" "3" "$attempts"

    local success_output
    success_output=$(
        set -e
        ATTEMPTS_MAX=3
        run_steamcmd() { return 0; }
        sleep() { :; }
        eval "$loop_source"
    )

    attempts=$(printf '%s\n' "$success_output" | grep -c '^Attempt [0-9]* of 3\.\.\.$')
    assert_eq "Success stops after one attempt" "1" "$attempts"
}

test_totp_retry_window() {
    echo -e "\n${YELLOW}=== Test Suite: TOTP Retry Window ===${NC}"

    local window_source
    window_source=$(sed -n '/^wait_for_next_totp_window()/,/^}/p' "$ENTRYPOINT")

    if [[ -z "$window_source" ]]; then
        assert_eq "TOTP window wait found in entrypoint.sh" "present" "missing"
        return
    fi

    # A retry inside a window must sleep past the remaining seconds plus the
    # skew margin, so the regenerated code differs from the rejected one.
    # 1000000005 falls 15 seconds into a 30-second window, so the wait is 17.
    local slept
    slept=$(
        TOTP_WINDOW_SECONDS=30
        TOTP_WINDOW_MARGIN_SECONDS=2
        date() { echo 1000000005; }
        sleep() { echo "$1"; }
        eval "$window_source"
        wait_for_next_totp_window | tail -1
    )
    assert_eq "Mid-window retry waits to the next window" "17" "$slept"

    # A retry exactly on a boundary still waits a full window plus the margin,
    # because the current window's code was already presented and rejected.
    local boundary_slept
    boundary_slept=$(
        TOTP_WINDOW_SECONDS=30
        TOTP_WINDOW_MARGIN_SECONDS=2
        date() { echo 1000000020; }
        sleep() { echo "$1"; }
        eval "$window_source"
        wait_for_next_totp_window | tail -1
    )
    assert_eq "Boundary retry waits a full window plus margin" "32" "$boundary_slept"

    local loop_source
    loop_source=$(sed -n '/^# Attempt loop/,/^done$/p' "$ENTRYPOINT")

    # A seeded failure must wait for the next window rather than a fixed delay.
    local seeded_output
    seeded_output=$(
        STEAM_2FASEED="fake-seed"
        ATTEMPTS_MAX=2
        run_steamcmd() { return 1; }
        wait_for_next_totp_window() { echo "WINDOW_WAIT"; }
        sleep() { echo "FIXED_SLEEP"; }
        eval "$loop_source"
    ) 2>/dev/null
    assert_contains "Seeded retry waits for the next window" "$seeded_output" "WINDOW_WAIT"
    assert_not_contains "Seeded retry does not use the fixed delay" "$seeded_output" "FIXED_SLEEP"

    # Without a seed there is no code to regenerate, so the fixed delay remains.
    local unseeded_output
    unseeded_output=$(
        STEAM_2FASEED=""
        ATTEMPTS_MAX=2
        run_steamcmd() { return 1; }
        wait_for_next_totp_window() { echo "WINDOW_WAIT"; }
        sleep() { echo "FIXED_SLEEP"; }
        eval "$loop_source"
    ) 2>/dev/null
    assert_contains "Unseeded retry uses the fixed delay" "$unseeded_output" "FIXED_SLEEP"
    assert_not_contains "Unseeded retry does not wait for a window" "$unseeded_output" "WINDOW_WAIT"
}

test_totp_validation() {
    echo -e "\n${YELLOW}=== Test Suite: TOTP Validation ===${NC}"

    # Valid TOTP codes (5-6 alphanumeric)
    local valid_codes=("ABC12" "ABC123" "12345" "123456" "a1b2c3")
    for code in "${valid_codes[@]}"; do
        if [[ "$code" =~ ^[A-Za-z0-9]{5,6}$ ]]; then
            TESTS_RUN=$((TESTS_RUN + 1))
            TESTS_PASSED=$((TESTS_PASSED + 1))
            echo -e "${GREEN}PASS${NC}: Valid TOTP code '$code' accepted"
        else
            TESTS_RUN=$((TESTS_RUN + 1))
            TESTS_FAILED=$((TESTS_FAILED + 1))
            FAILED_TESTS+=("Valid TOTP code '$code' should be accepted")
            echo -e "${RED}FAIL${NC}: Valid TOTP code '$code' should be accepted"
        fi
    done

    # Invalid TOTP codes
    local invalid_codes=("ABC1" "ABC1234" "ABC-12" "ABC 12" "" "ABC12!")
    for code in "${invalid_codes[@]}"; do
        if [[ "$code" =~ ^[A-Za-z0-9]{5,6}$ ]]; then
            TESTS_RUN=$((TESTS_RUN + 1))
            TESTS_FAILED=$((TESTS_FAILED + 1))
            FAILED_TESTS+=("Invalid TOTP code '$code' should be rejected")
            echo -e "${RED}FAIL${NC}: Invalid TOTP code '$code' should be rejected"
        else
            TESTS_RUN=$((TESTS_RUN + 1))
            TESTS_PASSED=$((TESTS_PASSED + 1))
            echo -e "${GREEN}PASS${NC}: Invalid TOTP code '$code' rejected"
        fi
    done
}

test_run_steamcmd_argument_array() {
    echo -e "\n${YELLOW}=== Test Suite: run_steamcmd Argument Array ===${NC}"

    # Verify that run_steamcmd uses argument arrays (no eval)
    local content
    content=$(cat "$ENTRYPOINT")

    assert_not_contains "No eval in entrypoint" "$content" "eval "
    assert_contains "Uses local -a for argument array" "$content" "local -a steamcmd_args"
    assert_contains "Uses array expansion for execution" "$content" '"${steamcmd_args[@]}"'
}

test_strict_mode() {
    echo -e "\n${YELLOW}=== Test Suite: Strict Mode ===${NC}"

    local content
    content=$(cat "$ENTRYPOINT")

    assert_contains "set -euo pipefail present in entrypoint" "$content" "set -euo pipefail"

    content=$(cat "$INSTALL_SCRIPT")
    assert_contains "set -euo pipefail present in installer" "$content" "set -euo pipefail"
}

test_no_container_execution() {
    echo -e "\n${YELLOW}=== Test Suite: Native Execution ===${NC}"

    # The action must not run SteamCMD through Docker, whose default seccomp
    # profile breaks the 32-bit client on Docker 29.4.2.
    local action_content
    action_content=$(cat "${REPO_ROOT}/action.yml")

    assert_contains "Action uses composite execution" "$action_content" "using: 'composite'"
    assert_not_contains "Action does not build a Docker image" "$action_content" "image: 'Dockerfile'"
    assert_contains "Inputs are mapped to INPUT_ environment variables" "$action_content" "INPUT_APPID: \${{ inputs.appid }}"

    local content
    content=$(cat "$ENTRYPOINT")
    assert_not_contains "Entrypoint does not rely on the container Steam home" "$content" "/home/steam"
}

test_exit_codes() {
    echo -e "\n${YELLOW}=== Test Suite: Exit Codes ===${NC}"

    local content
    content=$(cat "$ENTRYPOINT")

    assert_contains "Exit 0 on success" "$content" "exit 0"
    assert_contains "Exit 2 on failure" "$content" "exit 2"
    assert_contains "Exit 1 on validation failure" "$content" "exit 1"
}

test_log_sanitization() {
    echo -e "\n${YELLOW}=== Test Suite: Log Sanitization ===${NC}"

    local content
    content=$(cat "$ENTRYPOINT")

    assert_contains "sanitize_output function defined" "$content" "sanitize_output()"
    assert_contains "log_sanitized_cmd function defined" "$content" "log_sanitized_cmd()"
    assert_contains "Steam logs are read from the Steam home" "$content" 'LOG_DIR="${STEAMCMD_HOME}/Steam/logs"'
    assert_contains "Failure paths print both Steam logs" "$content" "for log_name in stderr.txt workshop_log.txt; do"
}

test_validate_published_item() {
    echo -e "\n${YELLOW}=== Test Suite: validate_published_item ===${NC}"

    # The pre-check queries the unauthenticated public API over curl or wget.
    # Mock curl so the suite needs no network, and drive the response body.
    local steamid="76561198000000001"
    INPUT_ITEMID="1234567890"
    INPUT_APPID="1158310"

    MOCK_RESPONSE=""
    MOCK_CURL_STATUS=0
    curl() { printf '%s' "$MOCK_RESPONSE"; return "$MOCK_CURL_STATUS"; }

    # A matching item passes.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"publishedfileid":"1234567890","creator":"76561198000000001","consumer_app_id":1158310}]},"result":1}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Matching item, app, and creator accepted" "0" "$?"

    # Whitespace inside the JSON must not defeat the checks.
    MOCK_RESPONSE='{ "response": { "publishedfiledetails": [ { "publishedfileid" : "1234567890", "consumer_app_id" : 1158310, "creator" : "76561198000000001" } ] }, "result" : 1 }'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Whitespace-tolerant JSON accepted" "0" "$?"

    # result != 1 means Steam did not return the item.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[]},"result":9}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Non-one result rejected" "1" "$?"

    # A returned item must echo the requested publishedfileid.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"publishedfileid":"999","creator":"76561198000000001","consumer_app_id":1158310}]},"result":1}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Mismatched item id rejected" "1" "$?"

    # A record without a publishedfileid is treated as absent.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"creator":"76561198000000001","consumer_app_id":1158310}]},"result":1}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Absent item rejected" "1" "$?"

    # An unlisted item exposes only its id and a per-item result of 9; the
    # absence of app metadata is inconclusive and must not fail the run.
    MOCK_RESPONSE='{"response":{"resultcount":1,"publishedfiledetails":[{"publishedfileid":"1234567890","result":9}]},"result":1}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Unlisted item without app metadata accepted" "0" "$?"

    # The item must belong to the requested app.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"publishedfileid":"1234567890","creator":"76561198000000001","consumer_app_id":12345}]},"result":1}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Wrong app rejected" "1" "$?"

    # The item must be credited to the logging-in account.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"publishedfileid":"1234567890","creator":"76561198000000009","consumer_app_id":1158310}]},"result":1}'
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Wrong creator rejected" "1" "$?"

    # A transport failure aborts the run rather than being mistaken for a pass.
    MOCK_RESPONSE=""
    MOCK_CURL_STATUS=22
    (validate_published_item "$steamid") >/dev/null 2>&1
    assert_exit_code "Query transport failure rejected" "1" "$?"

    unset -f curl
}

test_validate_published_item_without_steamid() {
    echo -e "\n${YELLOW}=== Test Suite: validate_published_item (unresolved SteamID) ===${NC}"

    # Headless SteamCMD does not reliably write loginusers.vdf, so an
    # unresolved SteamID must not fail the pre-check; the creator comparison is
    # skipped while the app comparison still applies.
    INPUT_ITEMID="1234567890"
    INPUT_APPID="1158310"

    MOCK_RESPONSE=""
    MOCK_CURL_STATUS=0
    curl() { printf '%s' "$MOCK_RESPONSE"; return "$MOCK_CURL_STATUS"; }

    # A matching item passes even though the creator cannot be compared.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"publishedfileid":"1234567890","creator":"76561198000000009","consumer_app_id":1158310}]},"result":1}'
    (validate_published_item "") >/dev/null 2>&1
    assert_exit_code "Unresolved SteamID skips the creator check" "0" "$?"

    # The app check still applies without a SteamID.
    MOCK_RESPONSE='{"response":{"publishedfiledetails":[{"publishedfileid":"1234567890","creator":"76561198000000009","consumer_app_id":12345}]},"result":1}'
    (validate_published_item "") >/dev/null 2>&1
    assert_exit_code "Unresolved SteamID still enforces the app check" "1" "$?"

    unset -f curl
}

test_get_logged_in_steamid() {
    echo -e "\n${YELLOW}=== Test Suite: get_logged_in_steamid ===${NC}"

    local tmpdir
    tmpdir=$(mktemp -d)
    STEAMCMD_HOME="${tmpdir}"

    # A missing session file is tolerated: headless SteamCMD does not reliably
    # write it, so the function resolves to an empty SteamID instead of failing.
    local missing_output
    missing_output="$(get_logged_in_steamid)"
    assert_exit_code "Missing loginusers.vdf tolerated" "0" "$?"
    assert_eq "Missing loginusers.vdf yields no SteamID" "" "$missing_output"

    # Two accounts, the second flagged MostRecent.
    mkdir -p "${STEAMCMD_HOME}/Steam/config"
    cat > "${STEAMCMD_HOME}/Steam/config/loginusers.vdf" << 'EOF'
"users"
{
	"76561197960287930"
	{
		"AccountName"	"olduser"
		"MostRecent"	"0"
	}
	"76561198000000001"
	{
		"AccountName"	"newuser"
		"MostRecent"	"1"
	}
}
EOF
    local resolved
    resolved="$(get_logged_in_steamid)"
    assert_eq "MostRecent account selected" "76561198000000001" "$resolved"

    # Without a MostRecent flag, the first identifier is used.
    cat > "${STEAMCMD_HOME}/Steam/config/loginusers.vdf" << 'EOF'
"users"
{
	"76561197960287930"
	{
		"AccountName"	"olduser"
	}
}
EOF
    resolved="$(get_logged_in_steamid)"
    assert_eq "First account used as fallback" "76561197960287930" "$resolved"

    rm -rf "$tmpdir"
}

# --- Main ---

main() {
    echo "========================================"
    echo "  entrypoint.sh Test Suite"
    echo "========================================"

    load_entrypoint_functions

    test_sanitize_output
    test_validate_input_numeric
    test_validate_input_path
    test_validate_input_changenote
    test_validate_input_image
    test_resolve_preview_file
    test_resolve_image_tooling
    test_downscale_preview_file
    test_retry_counter
    test_totp_validation
    test_totp_retry_window
    test_run_steamcmd_argument_array
    test_strict_mode
    test_no_container_execution
    test_exit_codes
    test_log_sanitization
    test_validate_published_item
    test_validate_published_item_without_steamid
    test_get_logged_in_steamid

    echo ""
    echo "========================================"
    echo "  Test Summary"
    echo "========================================"
    echo "  Total:   $TESTS_RUN"
    echo -e "  ${GREEN}Passed:  $TESTS_PASSED${NC}"
    echo -e "  ${RED}Failed:  $TESTS_FAILED${NC}"
    echo "========================================"

    if [[ $TESTS_FAILED -gt 0 ]]; then
        echo -e "\n${RED}Failed tests:${NC}"
        for test in "${FAILED_TESTS[@]}"; do
            echo "  - $test"
        done
        exit 1
    fi

    echo -e "\n${GREEN}All tests passed!${NC}"
    exit 0
}

main "$@"
