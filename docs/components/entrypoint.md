# Entrypoint Orchestrator

## Purpose And Boundary

[entrypoint.sh](../../entrypoint.sh) coordinates one requested Workshop update. It owns local setup and command sequencing; it does not build the mod, implement Steam authentication protocols, parse client logs for success, or verify remote content. Its pre-upload check queries item metadata only; it does not verify the uploaded bytes.

[Action metadata](../../action.yml) invokes it as `bash "${GITHUB_ACTION_PATH}/entrypoint.sh"` after [scripts/install-steamcmd.sh](../../scripts/install-steamcmd.sh) has installed the client. It assumes Bash, a writable `${STEAMCMD_ROOT}` (default `${RUNNER_TEMP}/steamcmd`), the client at `${STEAMCMD_ROOT}/install/steamcmd.sh`, the helper at `${STEAMCMD_ROOT}/steam-totp`, accessible workspace content, outbound Steam connectivity, and `curl` or `wget` for the pre-upload metadata query.

## Top-Level Execution

1. Resolve `${GITHUB_WORKSPACE}`, `${STEAMCMD_ROOT}`, `${STEAMCMD_HOME}`, the client path, the helper path, the log directory, and the descriptor path.
2. Check `STEAM_USERNAME` for empty/unset; emit a fatal message and exit one if missing.
3. Check `STEAM_PASSWORD` the same way, then require an executable client.
4. Validate `appid` and `itemid` as numeric, the workspace-relative content path for existence and containment, and `changenote` for printable characters and length. Validate an explicitly supplied `icon` as an existing file inside the workspace.
5. Resolve the preview image, preferring the explicit `icon` and otherwise probing the content directory for a recognised filename.
6. Downscale a resolved preview image to fit within 512 pixels per dimension, writing a copy under `${STEAMCMD_ROOT}` when required.
7. Overwrite `${STEAMCMD_ROOT}/workshop.vdf` from the input variables and workspace path, adding `previewfile` only when a preview image resolves, then print it.
8. Authenticate before the pre-check: `authenticate_steamcmd` generates a code when a seed is supplied, logs in, and quits, retried up to `ATTEMPTS_MAX` times with the same window-aware or fixed delay so the client writes the logging-in account's session state before the pre-check reads it.
9. Resolve the logging-in account's SteamID from SteamCMD's `loginusers.vdf` when the client wrote it, preferring the `MostRecent` record; a missing or unusable file yields an empty value and a warning rather than a fatal error.
10. Invoke `validate_published_item`, which queries `ISteamRemoteStorage/GetPublishedFileDetails` once, before any content is sent. It fails with a clear pre-upload error when the item is absent or belongs to another app; if Steam returns only the item ID with no public metadata, validation is inconclusive and proceeds. The creator comparison applies only when step 9 resolved a SteamID and public metadata is available.
11. Initialise loop state and invoke `run_steamcmd` inside an `if` condition.
12. On status zero, set `IS_SUCCESSFUL=1`, break, and exit zero.
13. On failure, increment the counter, print a retry message, and delay before the next attempt unless the budget is exhausted. Without a seed the delay is two seconds; with `STEAM_2FASEED` set, `wait_for_next_totp_window` sleeps until the next 30-second code window plus a skew margin so the regenerated code differs.
14. If the loop terminates without success, print two client log files and exit two.

`set -euo pipefail` is enabled, so an untested command failure stops the script. Descriptor generation is not gated explicitly, but a write failure now terminates execution before the client runs.

## Function Contract

`generate_totp_code` sets `STEAM_2FACODE` from the seeded helper, returning one when the helper fails or emits a malformed code and leaving the variable empty when no seed is configured. `build_login_args` composes the client path, its options, and the login arguments, appending the generated code when present.

`authenticate_steamcmd` generates a code, builds the login arguments, and provides the login attempt the pre-check reuses. `get_logged_in_steamid` reads `${STEAMCMD_HOME}/Steam/config/loginusers.vdf` and prints the SteamID of the `MostRecent` account, falling back to the first record. It prints nothing and returns zero when the file is absent or holds no valid 17-digit identifier, because headless SteamCMD does not reliably write that file.

`validate_published_item` takes the SteamID, which may be empty from the caller's perspective, and queries `ISteamRemoteStorage/GetPublishedFileDetails` through `curl`, falling back to `wget`. It fails when the query itself fails, when the top-level result is not one, or when the returned `publishedfileid` is absent. If public metadata is available, `consumer_app_id` must match the requested app and, for a nonempty SteamID, `creator` must match the logging-in account. If the item has only its ID and a per-item result of 9, the endpoint has not exposed metadata and validation proceeds without app or creator assertions. The endpoint is unauthenticated and returns public metadata as JSON; the idempotent query leaves no local state, and validation runs once, before the retry loop.

`run_steamcmd` reads credentials and optional seed from shell environment. It generates a code, builds the login arguments, then invokes the client with `+workshop_build_item`. With a seed, it validates the 5-6 character alphanumeric code shape and returns one without invoking SteamCMD when the helper fails. Otherwise, the function's last command is SteamCMD, run with `HOME` set to `${STEAMCMD_HOME}`, so its return status is the client status. The outer loop treats every nonzero status identically; authentication errors and upload errors are not distinguished.

## State And Side Effects

The descriptor is generated once, not per attempt. A single authentication writes the account's session state under `${STEAMCMD_HOME}` and the pre-check queries the public API read-only. Each upload attempt repeats login and the upload command. A seeded attempt generates a new code. Output streams are inherited; child output reaches the workflow log. There is no lock, rollback, signal trap, cleanup routine, or explicit timeout.

## Modification Impact

Changing credential names affects [configuration](../configuration.md) and callers. Changing VDF generation affects [data contracts](../data-model.md), output disclosure, and client compatibility. Changing preview selection or sizing affects descriptor fields, detection order, the `${STEAMCMD_ROOT}` copy, and the ImageMagick dependency. Changing the pre-check affects the item, app, and creator assumptions enforced before upload, the `curl`/`wget` dependency, the unauthenticated Steam API call, and the corresponding [contracts](../invariants.md). Changing retry logic affects job duration, diagnostic reachability, and repeated remote side effects. Use [focused test scenarios](../testing.md), not a live item, to verify orchestration first.
