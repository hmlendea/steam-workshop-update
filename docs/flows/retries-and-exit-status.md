# Retries And Exit Status

## Retry Policy

The [entrypoint](../../entrypoint.sh) authenticates and validates the target item before the retry loop. The pre-upload login runs its own loop bounded by `ATTEMPTS_MAX`, using the same window-aware or fixed delay as the upload, so a transient authentication failure is retried rather than aborting the run. `authenticate_steamcmd` logs in and quits, `get_logged_in_steamid` resolves the account from `loginusers.vdf` when available, and `validate_published_item` queries `ISteamRemoteStorage/GetPublishedFileDetails`. It fails for a missing item, or for an app or creator mismatch when the corresponding public metadata and identity are available; an item exposed only by id is inconclusive and proceeds. A persistent authentication failure or a pre-check mismatch exits one without consuming an upload attempt.

The loop then initialises `ATTEMPTS_CURRENT=0` and `IS_SUCCESSFUL=0`, and increments the counter at the start of each iteration while it is below `ATTEMPTS_MAX` (three). If `loginusers.vdf` is missing, the pre-check warns and validates only the item app; this does not consume an upload attempt. The client command is tested directly:

```bash
if run_steamcmd; then
    IS_SUCCESSFUL=1
    break
fi
```

Because the command is used as an `if` condition, a failed attempt is retried instead of terminating the script through `errexit`. `set -euo pipefail` is enabled, so an unrelated untested failure still stops execution.

Observed behaviour:
1. The first iteration prints `Attempt 1 of 3...`.
2. A failure prints `Attempt 1 failed.` followed by `Retrying...` and a delay.
3. The delay is two seconds without a two-factor seed. With `STEAM_2FASEED` set, `wait_for_next_totp_window` instead sleeps until the next 30-second code window plus `TOTP_WINDOW_MARGIN_SECONDS` (two), so the regenerated code is guaranteed to differ from the rejected one ([authentication](./authentication.md)).
4. At most three invocations occur; the delay is skipped after the final attempt.
5. Success at any iteration breaks the loop, then the script waits a fixed `POST_UPLOAD_COOLDOWN_SECONDS` (30) delay before exiting zero, allowing the remote item to settle.

There is no local deadline and no exponential backoff beyond the fixed retry delays and the fixed post-upload cooldown.

## Exit Contract

| Outcome | Script Status | Important Qualification |
|---|---|---|
| Missing username/password | `1` | Before descriptor generation |
| Missing SteamCMD installation | `1` | Before descriptor generation |
| Invalid `appid`, `itemid`, `path`, `changenote`, or `icon` | `1` | Before descriptor generation |
| Login failure during the pre-upload authentication | `1` | Before the ownership check and retry loop |
| Logging-in SteamID unresolvable | `0` from the resolver | Warns; skips only creator validation before the item check |
| Item query failed or item absent | `1` | Clear pre-upload error; no content sent; not retried |
| Wrong app when public metadata is available | `1` | Clear pre-upload error; no content sent; not retried |
| Wrong creator when public metadata and SteamID are available | `1` | Clear pre-upload error; no content sent; not retried |
| Public item metadata unavailable | `0` from pre-check | Warning; proceeds to the upload command |
| Helper/client returns zero as appropriate | `0` | Waits a 30-second post-upload cooldown; no independent uploaded-content check |
| All three attempts fail | `2` | Prints both Steam log files first |
| Cancellation, signal termination, arithmetic failure | Environment-dependent | Not normalized to the explicit application statuses |

The terminal failure block prints `stderr.txt` and `workshop_log.txt` from `${STEAMCMD_HOME}/Steam/logs/`, then exits two. A missing log file is reported as not found and does not replace that explicit final status.

## Reproduction Evidence

[tests/test_entrypoint.sh](../../tests/test_entrypoint.sh) extracts the real loop text from the entrypoint, mocks `run_steamcmd` and `sleep`, and asserts that persistent failure produces exactly three `Attempt N of 3...` lines and that immediate success produces exactly one. The suite requires no credentials, network access, or SteamCMD.

Residual gaps: the suite does not observe real client statuses, retry timing against a live service, or remote publication side effects; see [testing](../testing.md).
