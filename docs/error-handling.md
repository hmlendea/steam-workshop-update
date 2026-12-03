# Error Handling

## Failure Taxonomy

| Failure Boundary | Local Handling | Consequence |
|---|---|---|
| Empty username | Fatal stdout message, exit one | No VDF/helper/client work |
| Empty password | Fatal stdout message, exit one | No VDF/helper/client work |
| VDF write failure | No status check or strict mode | Continues; client may see absent, partial, or old descriptor |
| VDF print failure | No status check | Continues without descriptor log |
| Helper failure before any login | `authenticate_steamcmd` returns one | Exits one before the pre-check and retry loop |
| Missing or unusable `loginusers.vdf` | `get_logged_in_steamid` returns zero with an empty result | Warns and skips creator validation; app validation still runs |
| Item query transport failure | `validate_published_item` returns one | Exits one; no content sent |
| Item missing, wrong app, or wrong creator when metadata is available | `validate_published_item` returns one | Exits one as a clear pre-upload error; no content sent |
| Public item metadata unavailable | Per-item API result has no app metadata | Warns and proceeds; SteamCMD remains the authority for upload permission and item compatibility |
| Client nonzero | Generic retry path | No distinction between authentication, validation, upload, or transport failure |
| Client/helper hangs | No timeout | Attempt blocks until external interruption |
| Missing terminal log files | `cat` reports errors | Explicit final exit remains two |
| Persistent failures | Loop bounded by `ATTEMPTS_MAX` | Exits two after three attempts |

## Status Propagation

The function returns SteamCMD's status when it invokes the client. The loop immediately tests `$?`; all nonzero statuses are collapsed into the same action. A helper failure or a pre-check failure aborts the run before the loop rather than entering the retry path. The final application status is zero on observed client success, one on a pre-upload failure, or two if the loop ends without success.

`set -euo pipefail` is enabled. There is no exception framework, trap, error object, rollback, cleanup hook, or remote reconciliation.

## Recovery

Check local credentials and path/metadata first. Diagnose helper and client output without exposing secrets. Stop indefinitely retrying jobs rather than assuming a three-attempt limit. Verify Workshop's actual state before rerunning after an ambiguous network failure, because a nonzero process status does not prove there was no publication.

The [retry flow](./flows/retries-and-exit-status.md) explains terminal diagnostic reachability. [Troubleshooting](./troubleshooting.md) maps symptoms to safe checks; [tests](./testing.md) separate verified local behaviour from untested integration assumptions.
