# Workshop Update Flow

## Successful Path

1. A caller prepares upload content in its workspace and invokes the [composite action](../../action.yml). The action itself neither checks out source nor creates distribution content.
2. GitHub Actions runs the install step, which downloads and bootstraps SteamCMD and the `steam-totp` helper under `${STEAMCMD_ROOT}`.
3. The [script](../../entrypoint.sh) checks username, then password, then validates the inputs, an explicit preview image and the content path.
4. It resolves the preview image, downscales it if either dimension exceeds 512 pixels, then expands the input strings and the workspace prefix into `${STEAMCMD_ROOT}/workshop.vdf`, adding `previewfile` only when a preview image resolves, and prints that file.
5. `authenticate_steamcmd` logs in and quits so the client writes the account's session state where it can ([password-only or seeded authentication](./authentication.md)).
6. `get_logged_in_steamid` reads the logging-in account's SteamID from the client's `loginusers.vdf` when SteamCMD wrote it; a missing or unusable file yields an empty value and a warning instead of a fatal error.
7. `validate_published_item` queries `ISteamRemoteStorage/GetPublishedFileDetails` once. It fails as a clear pre-upload error when the item is absent or, for a publicly returned item, when `consumer_app_id` does not match the requested app. When public metadata is available and a SteamID resolved, the item's `creator` must also match the logging-in account; an item the API exposes only as an ID is inconclusive and proceeds.
8. `run_steamcmd` chooses [password-only or seeded authentication](./authentication.md) and sends login, `workshop_build_item`, and quit commands in one invocation. The client reads the descriptor and content, interacts with Steam, and returns a status.
9. Status zero sets the local success flag and breaks the loop.
10. After a successful upload the script waits a fixed 30-second cooldown, then exits zero. The runner observes process success; the action publishes no output value.

```mermaid
sequenceDiagram
    participant W as Calling workflow
    participant E as Entrypoint
    participant T as Optional TOTP helper
    participant S as SteamCMD
    participant A as Steam Web API
    participant V as Valve
    W->>E: Inputs, environment, workspace content
    E->>E: Check credentials and inputs; write and print VDF
    opt Nonempty seed
        E->>T: Seed argument
        T-->>E: Code on stdout and status
    end
    E->>S: login +quit
    S->>V: Authentication
    V-->>S: Session state
    S-->>E: loginusers.vdf written (not guaranteed headless)
    E->>A: GetPublishedFileDetails(itemid)
    A-->>E: result, consumer_app_id, creator
    E->>E: Fail unless result==1 and item exists; check app and creator when metadata resolves
    E->>S: login and workshop_build_item(VDF)
    S->>V: Content upload
    V-->>S: External service result
    S-->>E: Process status
    E-->>W: Exit status and inherited logs
```

## Alternate Paths And Preserved State

A helper failure skips SteamCMD and enters the same retry path as a client failure. Each retry uses the same descriptor and content path, but SteamCMD reads the content again; the action makes no immutable content snapshot.

A wrong app, a nonexistent item, or an item owned by another account fails the pre-check before the retry loop when the public metadata and identity are available, so no content is sent and no attempt is made. An item that Steam exposes only by id, without public metadata, does not fail the pre-check: the query is inconclusive. The pre-check queries the public API once; it cannot confirm that the account holds upload rights, and it cannot evaluate app or creator metadata that Steam does not expose.

A nonzero client status does not establish that no remote side effect occurred. A connection could fail after remote acceptance; retrying is therefore not an exactly-once transaction. The action does not reconcile the remote result.

Persistent failure reaches the terminal diagnostics block after three attempts. No test or workflow in the repository enforces a publication invariant; [testing evidence](../testing.md) covers only local control flow.

## Dependants And Changes

Consumers rely on the workspace path construction, metadata names, and process status. Changes to the descriptor, authentication command, or success criterion require reviewing [configuration](../configuration.md), [invariants](../invariants.md), and caller examples together.
