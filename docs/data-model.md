# Data Model

## Workshop Descriptor

The [entrypoint](../entrypoint.sh) produces a single VDF document before attempting authentication:

```text
"workshopitem"
{
  "appid" "${INPUT_APPID}"
  "contentfolder" "${GITHUB_WORKSPACE}/${INPUT_PATH}"
  "previewfile" "${PREVIEW_FILE}"
  "changenote" "${INPUT_CHANGENOTE}"
  "publishedfileid" "${INPUT_ITEMID}"
}
```

This is a schematic showing variable positions, not literal generated content. Bash expands the unquoted heredoc. Values are inserted directly; input text is not recursively executed as shell code, but embedded quotes, backslashes, or newlines may change VDF interpretation. No VDF parser or schema validator runs locally.

| Field | Meaning | Consumer Assumption |
|---|---|---|
| `appid` | Target Steam application | SteamCMD accepts it and account can publish for it |
| `publishedfileid` | Existing Workshop item to update | Item exists and account has suitable rights |
| `contentfolder` | Absolute-looking workspace-prefixed folder | Mounted folder exists and contains complete upload content |
| `previewfile` | Absolute-looking path to the resolved, dimension-limited preview image | File exists; the field appears only when an explicit icon or a recognised filename applies |
| `changenote` | Update text, including optional Workshop markup | Literal VDF insertion remains valid |

These assumptions are delegated, not checked. The pre-upload check confirms, when the API exposes the item, that it exists, belongs to the requested app, and, when the logging-in SteamID also resolved, is credited to the logging-in account, but does not confirm that the account holds upload rights or that the app accepts new content. An item the API exposes only by id is not evaluated. No entity database or relationship resolver ensures that the app, account, and item otherwise match.

## Pre-Upload Item Details

Before any content is sent, `validate_published_item` posts `itemcount=1` and `publishedfileids[0]=${INPUT_ITEMID}` to `ISteamRemoteStorage/GetPublishedFileDetails` and inspects the JSON response. The response is not persisted or parsed into a domain object; the field values are read only to enforce the pre-check and are then discarded.

| Field | Consumed As | Pre-Check Assertion |
|---|---|---|
| `result` | Success flag of the request | Must be one, or the request was not answered |
| `publishedfileid` | Echoed item identifier | Must equal the requested item, confirming the item resolved |
| `consumer_app_id` | Owning application | When present, must equal the requested app |
| `creator` | Authoring account SteamID | When present and a SteamID resolved, must equal the logging-in account |

## Other Data

Credentials remain script environment values and child-process arguments; the descriptor intentionally has no credential field. `STEAM_2FACODE` captures helper stdout without trailing newlines and is reused only for its associated client invocation. The script does not validate its length or format.

`ATTEMPTS_CURRENT`, `ATTEMPTS_MAX`, and `IS_SUCCESSFUL` are shell state, not persisted records. SteamCMD stdout, stderr, sessions, and files belong to the external client's contract; they are not parsed into domain objects.

## Result Model

There is no response body, uploaded-item output, digest, or published revision record. Success means SteamCMD returned zero. The script does not independently query Workshop to confirm publication or inspect the uploaded content. See [state](./state-and-persistence.md) and [failure semantics](./error-handling.md).
