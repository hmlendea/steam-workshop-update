# Workshop Update Behaviour

## User-Visible Contract

The action uploads content for the app and existing Workshop item selected by the caller. It does not choose an item, build assets, edit content, or return a new item identifier. The caller supplies a relative content directory and credentials, and observes workflow logs and step status.

An omitted changenote receives the attribution default from [metadata](../../action.yml) when invoked through GitHub Actions. An explicit changenote is inserted unchanged into the VDF. No local escaping, length limit, or markup conversion is performed.

An omitted `icon` leaves preview selection to detection: the content directory is probed for a recognised filename, and the first match becomes the descriptor's `previewfile`. When nothing matches, the field is omitted. An explicit `icon` takes precedence over detection and must be an existing file inside the workspace.

A resolved preview image is downscaled with ImageMagick when either dimension exceeds 512 pixels. The downscaled copy is written under `${STEAMCMD_ROOT}`, preserving the aspect ratio, while the workspace original remains untouched.

## Preconditions

The workflow must prepare the complete directory before calling the action. The action queries `ISteamRemoteStorage/GetPublishedFileDetails` once before sending content. It verifies that a publicly returned item belongs to the requested app; when the API returns only the item ID with per-item result 9, metadata is unavailable and validation proceeds. When the client recorded the logging-in account in `loginusers.vdf` and public metadata is available, the item's creator must also match that account; a headless client may omit the file, in which case the creator check is skipped. Steam account upload permission, item compatibility beyond app and creator, network access, and acceptable authentication remain required by the external service but are not otherwise checked independently. Supplying a seed switches authentication modes; omitting it is not a guarantee that Steam will permit password-only login.

## Observable Outcomes

- Missing credentials: fatal message naming the missing variable; status one.
- Item absent: fatal pre-upload message before any content is sent; status one.
- App mismatch, when public metadata is available: fatal pre-upload message before any content is sent; status one.
- Creator mismatch, when public metadata and the logging-in SteamID are available: fatal pre-upload message before any content is sent; status one.
- Item metadata unavailable: warning; validation proceeds to the upload.
- Upload path: printed descriptor, attempt messages, and inherited external-tool output.
- Client status zero: step waits a 30-second post-upload cooldown, then succeeds; the item is confirmed to exist and to match the app, and to match the creator when the SteamID resolved, but the uploaded bytes are not verified.
- Repeated failures: up to three attempts, then log dumping and status two.
- Terminal failure, when reached: client log dumping and status two.

There is no dry-run option, content diff, rollback, scheduled trigger, cancellation handler, or item-level concurrency guard. Re-running a step can publish again; this is not an idempotency guarantee. See [examples](../api-usage-examples.md), [troubleshooting](../troubleshooting.md), and the full [execution flow](../flows/workshop-update.md).
