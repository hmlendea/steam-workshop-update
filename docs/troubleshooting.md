# Troubleshooting

| Symptom | Causal Explanation | Safe Next Check |
|---|---|---|
| Fatal missing username/password | Empty or unbound environment | Confirm secret binding names without printing values |
| `Steamcmd needs to be online to update` | Client cannot reach Steam, historically Docker 29.4.2's seccomp deny of `socketcall(2)` for the i386 client | Confirm the action revision is one that runs natively; see [runner environment](./components/runner-environment.md) |
| `FATAL: SteamCMD was not found` | Installer step skipped or failed | Confirm the install step succeeded and `${STEAMCMD_ROOT}` is writable |
| Installer fails adding 32-bit runtime | No loader and no permitted package install | Preinstall `lib32gcc-s1`/`glibc.i686` on self-hosted runners |
| Job prints `Attempt 3 of 3...` then fails | Three attempts exhausted | Inspect the dumped Steam logs and the [retry policy](./flows/retries-and-exit-status.md) |
| Helper failure before any login | Seed branch returns one on helper nonzero or malformed code | Verify installed helper compatibility and redacted stderr |
| Login fails despite helper zero | Account/challenge/time conditions external | Check clock and authorized helper/account setup; never share seed/code |
| Invalid descriptor/client parse error | Unescaped quotes/newlines in changenote | Review sanitized generated VDF against [schema](./data-model.md) |
| `FATAL: ImageMagick is required` | Preview image resolved but neither `magick` nor `convert`/`identify` is installed | Install ImageMagick on self-hosted runners, or remove the preview image |
| `FATAL: Unable to read the dimensions` | The resolved preview file is not a decodable image | Verify the preview file opens as an image, or remove it |
| `FATAL: Input path ...` | Content path missing or outside the workspace | Confirm the workspace checkout and relative directory |
| Upload permission failure | App/item/account assumptions delegated to Steam | Verify target ownership and authorization outside action |
| `FATAL: Workshop item ... does not exist` | The pre-check's `GetPublishedFileDetails` query returned no matching `publishedfileid` | Confirm the item ID is correct and the item is public |
| `FATAL: Workshop item ... does not belong to app` | The item's public `consumer_app_id` differs from the `appid` input | Confirm the item belongs to the configured app |
| `WARNING: Steam returned no public metadata for Workshop item ...` | The item is unlisted or private, so the API exposes only its id and no app or creator | Expected for hidden items; confirm ownership and app outside the action, or make the item public |
| `FATAL: Workshop item ... is not owned by the logging-in Steam account` | The item's `creator` differs from the logging-in account's SteamID | Sign in as the item's creator, or confirm the correct credentials and seed |
| `FATAL: Unable to query Steam Workshop item details` | `curl`/`wget` missing or the metadata request failed | Confirm `curl` or `wget` is available and the runner can reach `api.steampowered.com` |
| `FATAL: Could not determine the SteamID of the logging-in account` (older revisions) | Superseded: a missing `loginusers.vdf` no longer aborts the run | Update to a revision that warns and skips only the creator check |
| Install fails fetching client/helper | Install-time network or provenance dependency | Inspect the download URL, CDN access, and GitHub Releases access |
| Local Docker run immediately exits one | No credentials supplied | Treat as validation smoke check, not failed upload integration |
| Step succeeds but remote state is unexpected | Success is client zero status only | Independently inspect intended Workshop item/content |

## Diagnostic Hygiene

Do not enable shell tracing or print environment variables with live credentials. The generated descriptor and external logs may contain sensitive user-supplied content or session information. Redact before sharing, and follow the [security reporting policy](../SECURITY.md) for suspected vulnerabilities.

Verify remote state before rerunning an ambiguous failed upload. A local failure may follow a remote side effect, and no rollback or idempotency mechanism exists. Use [error semantics](./error-handling.md), [logging behaviour](./logging.md), and [authentication flow](./flows/authentication.md) to narrow the cause rather than changing all configuration at once.
