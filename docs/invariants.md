# Invariants And Contracts

## Implemented Contracts

| Contract | Evidence | Dependants |
|---|---|---|
| Empty username/password prevents client invocation | Ordered checks in [entrypoint](../entrypoint.sh) | Callers diagnosing configuration failures |
| Invalid inputs are rejected before any upload | `validate_input` calls before descriptor generation | Callers diagnosing configuration failures |
| VDF precedes client invocation and uses a stable pathname | Heredoc before loop; `+workshop_build_item` argument | Client path resolution |
| Credentials are absent from intentionally generated VDF fields | Five-field heredoc | Descriptor disclosure assumptions; caller values can still contain sensitive text |
| `previewfile` appears only when a preview image resolves | Conditional heredoc in [entrypoint](../entrypoint.sh) | Client descriptor compatibility; no field is emitted otherwise |
| A resolved preview never exceeds 512 pixels per dimension | `downscale_preview_file` in [entrypoint](../entrypoint.sh) | Workshop preview compatibility; oversized images are downscaled rather than rejected |
| The logging-in account's SteamID is read from the client's `loginusers.vdf` when the client wrote it | `get_logged_in_steamid` prefers the `MostRecent` record in [entrypoint](../entrypoint.sh) and yields an empty value otherwise | A headless client that omits the file does not fail the run |
| Public item app matches before any content is sent | `validate_published_item` queries `ISteamRemoteStorage/GetPublishedFileDetails` once in [entrypoint](../entrypoint.sh) | A wrong app fails as a clear pre-upload error; absent public metadata is inconclusive |
| Public item creator matches the logging-in account when both identities resolve | `validate_published_item` compares `creator` only for available metadata and a nonempty SteamID | A wrong owner account still fails clearly; unavailable metadata or SteamID skips that assertion |
| Nonempty seed requires a valid helper result before client call | `generate_totp_code` early return | Authentication flow and secret handling |
| Pre-upload authentication shares the upload retry budget | `AUTH_ATTEMPTS_CURRENT` loop bounded by `ATTEMPTS_MAX` | A transient login failure is retried rather than aborting the run |
| Every seeded invocation regenerates its code | Helper call inside the login builders | Retry behaviour and time assumptions |
| A seeded retry waits until the next 30-second code window plus a skew margin | `wait_for_next_totp_window` in [entrypoint](../entrypoint.sh) | A retry never re-presents a code Steam already rejected |
| Client zero status ends the loop successfully | `if run_steamcmd` check and success flag | GitHub step success |
| Failures stop after three attempts | Loop counter tested by [tests/test_entrypoint.sh](../tests/test_entrypoint.sh) | Job duration and output volume |
| No structured output is produced | No output declaration or output-file write | Downstream steps must use status, not invented result fields |

## Assumptions, Not Enforced Invariants

| Desired Property | Current Limitation |
|---|---|
| Valid descriptor content | No VDF escaping for quotes or newlines |
| Item metadata matches the requested app and logging-in account when public metadata is available | Pre-check compares `result`, `publishedfileid`, `consumer_app_id`, and, when both metadata and the SteamID resolve, `creator`; it does not confirm upload rights or uploaded bytes, and metadata-unavailable items remain inconclusive |
| Exactly one publication | Full command repeated; no reconciliation or idempotency token |
| No overlapping updates | No lock; caller must serialize |
| No secret disclosure | `sanitize_output` redacts known credential values in wrapper output; command arguments and external output remain a boundary |
| Complete cleanup | No cleanup trap; installed client and session files persist for the runner lifetime |
| Published content equals a snapshot | No content copy, digest, or freeze |

## Safe Modification Rule

Preserve the implemented contracts unless explicitly changing the public interface. Do not silently elevate an assumption into a documented guarantee. Pair a corrected invariant with a focused test and update the [flow](./flows/workshop-update.md), [failure guide](./error-handling.md), and [configuration](./configuration.md).
