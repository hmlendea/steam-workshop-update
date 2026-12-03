# Authentication Flow

## Branch Decision

In [entrypoint.sh](../../entrypoint.sh), the credentials are used twice. First `authenticate_steamcmd` runs `generate_totp_code` and `build_login_args`, then logs in and quits. When SteamCMD writes `loginusers.vdf`, `get_logged_in_steamid` reads the logging-in SteamID for the ownership pre-check; a headless client may omit that file, in which case creator validation is skipped. Separately, `run_steamcmd` repeats `generate_totp_code` and `build_login_args` for the upload invocation. Username and password have already passed nonempty checks, but are not otherwise validated.

| Condition | Execution | Status Observed |
|---|---|---|
| Seed empty/unset | SteamCMD login with username and password | SteamCMD status |
| Seed supplied; helper succeeds | Enable invariant globalization; capture helper stdout; validate the 5-6 character alphanumeric shape; login with username, password, and generated code | SteamCMD status |
| Seed supplied; helper fails or emits a malformed code | Return one without running client | One |

No fallback from failed helper generation to password-only login exists. No email challenge handler, interactive input protocol, saved-session import, or alternative authenticator is implemented by this script. Any client interaction beyond its command arguments belongs to SteamCMD and may block or fail.

The pre-check is not an authentication step. `ISteamRemoteStorage/GetPublishedFileDetails` is unauthenticated and returns public metadata; the check it enforces is that the item's `creator` matches the account that just logged in.

## Data Boundaries

The helper gets the seed as an argument; SteamCMD gets the generated code, not the seed argument. Both inherit the shell environment, so the seed remains available in the client process environment. The script does not scrub credentials, clear the generated code, mask helper output, or register it as a GitHub secret.

Helper stdout becomes a single quoted login argument after Bash removes trailing newlines. Exit zero and a matching 5-6 character alphanumeric shape are both required; the check accepts a wrong-but-well-formed code, because it cannot confirm correctness. Stderr passes through directly to the job log.

## Time And Retries

Every seeded retry calls the helper again. Because Steam derives the code from a 30-second window aligned to the Unix epoch, a retry that ran inside the same window would regenerate the code and present the unchanged value, which Steam rejects as a mismatch. A seeded retry therefore calls `wait_for_next_totp_window` instead of the fixed two-second delay: it sleeps for the unspent part of the current window plus `TOTP_WINDOW_MARGIN_SECONDS` (two seconds of clock-skew margin), so the regenerated code belongs to a different window. An unseeded retry keeps the fixed two-second delay, because no code is regenerated.

The margin is a skew allowance, not a guarantee: a client whose clock runs far enough ahead of Steam's can still reuse a window's code at a boundary, and there is no clock-skew detection. The same margin extends each wait, so a retry near a boundary may sleep for up to one window plus the margin. Persistent generation failure exhausts the retry budget ([retry policy](./retries-and-exit-status.md)) before any client call.

## Evidence

[tests/test_entrypoint.sh](../../tests/test_entrypoint.sh) covers the code-shape matcher and the window wait, and documentation-time mocks verified that failed generation prevents the client call. No actual code was generated, credentials supplied, or Steam login attempted. Helper internals, live Steam Guard compatibility, and live `GetPublishedFileDetails` responses remain [unverified](../ambiguities-and-open-questions.md).
