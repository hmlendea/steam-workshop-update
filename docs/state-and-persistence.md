# State And Persistence

## State Inventory

| State | Reader/Writer | Lifetime And Caveats |
|---|---|---|
| Workflow content directory | Caller writes; SteamCMD reads | Workspace path; action does not delete or snapshot it |
| `${STEAMCMD_ROOT}/workshop.vdf` | Entrypoint writes/prints; SteamCMD reads | Overwritten once per invocation; no explicit deletion |
| Detected preview image | Entrypoint reads; SteamCMD reads via descriptor | Workspace file; action does not modify or snapshot it |
| Downscaled preview copy | Entrypoint writes; SteamCMD reads via descriptor | `${STEAMCMD_ROOT}/preview.<extension>`; overwritten per invocation, no explicit deletion |
| Credential environment | Runner supplies; script/helper/client inherit | Process lifetime; host/process inspection remains a trust boundary |
| Generated `STEAM_2FACODE` | Function writes; SteamCMD receives | Shell variable, overwritten on later seeded calls; not explicitly cleared |
| `loginusers.vdf` | SteamCMD writes on login when it records the session; `get_logged_in_steamid` reads it | Under `${STEAMCMD_HOME}/Steam/config`; holds recorded account identifiers and session metadata, and may be absent on a headless client |
| Retry counters and success flag | Script only | In-memory invocation state; no resume record |
| Steam client state and logs | External SteamCMD | Under `${STEAMCMD_HOME}`; exact files/retention depend on upstream client |
| Published Workshop content | Steam service | Remote side effect survives local process/container termination |
| Workflow logs | Runner captures output | Host/platform retention; not removed by script exit |

## Persistence Semantics

No database, cache abstraction, migration, event store, or repository-managed durable session storage exists. This does not mean that SteamCMD never writes authentication/session files. Its internals were not inspected, and its writable client directories can contain state.

The [script](../entrypoint.sh) has no `rm`, cleanup trap, or credential-file erasure. The client is installed under the runner's temporary directory, but its removal is an infrastructure lifecycle, not a script guarantee. Self-hosted runner storage, workspace files, and retained job logs need operator-specific review. See [root privacy policy](../PRIVACY.md) and [implementation security analysis](./security.md).

## Consistency And Recovery

Descriptor generation is a direct overwrite, not an atomic replace. A write failure is not gated; an old file could remain when reusing a filesystem. Retrying preserves the descriptor but does not freeze its content directory. The pre-upload item query is read-only and writes no local state. The script neither rolls back a partial remote operation nor queries whether a failed invocation actually published.

Recovery is a new invocation with caller-provided content/configuration. It does not resume local counters or a known remote transaction. Protect against overlap using caller-level [concurrency controls](./concurrency-and-scheduling.md).
