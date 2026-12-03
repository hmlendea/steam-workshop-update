# External Tool Contracts

## SteamCMD

The [entrypoint's](../../entrypoint.sh) `run_steamcmd` function invokes `${STEAMCMD_ROOT}/install/steamcmd.sh` with this argument sequence:

```text
+@ShutdownOnFailedCommand 1
+login USERNAME PASSWORD [GENERATED_CODE]
+workshop_build_item ${STEAMCMD_ROOT}/workshop.vdf
+quit
```

`STEAMCMD_ROOT` defaults to `${RUNNER_TEMP}/steamcmd`, so the descriptor and client are written to a per-run directory rather than a fixed container path. Each credential is passed as one quoted shell argument. The client receives the VDF pathname rather than metadata fields as separate upload arguments. The descriptor directs the client to the content directory. Authentication, transport, upload, permission checks, session persistence, and service diagnostics are delegated to SteamCMD.

`+@ShutdownOnFailedCommand 1` requests fail-fast client command handling. The repository does not verify how every client version implements it. The script observes only process status; it does not parse output, detect interactive prompts, or check remote completion independently.

## Two-Factor Helper

When `STEAM_2FASEED` is nonempty, the script exports `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1` and executes `${STEAMCMD_ROOT}/steam-totp` with the seed as a single argument. Command substitution captures stdout, removes trailing newlines, and assigns `STEAM_2FACODE`. Stderr is not captured. Nonzero helper status returns one immediately; a code outside the expected 5-6 character alphanumeric shape also returns one before login.

The [installer](../../scripts/install-steamcmd.sh) downloads release `v1.0.1`, Linux x64, alongside the client. The [README](../../README.md) describes a standard TOTP seed, not a Steam Guard base64 secret. This investigation did not inspect the helper implementation or verify seed compatibility; do not derive further cryptographic guarantees from its name.

## Steam Web API

After a successful login and before any upload attempt, `validate_published_item` posts `itemcount=1` and `publishedfileids[0]=${INPUT_ITEMID}` to `https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/` using `curl` (falling back to `wget`). The endpoint is unauthenticated and returns the item's public metadata as JSON. The call is idempotent and read-only, leaves no local state, and runs once rather than per attempt. A transport failure or a missing item aborts the run before the retry loop; a mismatched `consumer_app_id` aborts it when metadata is present, and so does a mismatched `creator` when both metadata and `loginusers.vdf` supplied a SteamID. When the API returns only the item's id with per-item result nine, metadata is unavailable for an unlisted or private item and the check proceeds.

## Shared Operational Limits

Both commands run synchronously, with inherited output and no wrapper timeout. Clock correctness matters to time-based code usefulness, but the action does not synchronize or validate time. Network policy, account authorization, Steam Guard challenges, and client state can affect success outside the script's control.

For failure propagation, see [authentication flow](../flows/authentication.md) and [error handling](../error-handling.md). External binaries are not repository-owned substitutes for tests of command construction.
