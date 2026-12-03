# Native Steam Cloud adapter

This source is under development. Compiling it and testing the local file
transactions do not establish a real Steam login or a successful cloud sync.

The credential adapter preserves the pinned upstream RSA and Steam Guard flow.
It adds bounded polling intervals/replies, cancellation checks, explicit rejection
of unsupported verification methods and an injectable offline transport. Tests
use an ephemeral RSA key to decrypt the request, check Valve's protobuf field
numbers, retry a rejected Guard code and exercise approval-only, cancellation
and reset. These fixtures use no real account, network or Keychain writes;
they do not establish successful real account/password authentication.

The fixed game is Turing Complete, AppID 1444480. Account/password with Steam
Guard is the default sign-in; QR remains optional. Both use Valve's normal
IAuthenticationService HTTPS flow and Steam mobile approval. Cloud operations
use the authenticated CM WebSocket/unified-service protocol. The game binary's
Steam initialization and its security/licence checks are unchanged. Passwords
are RSA-encrypted with Steam's public key and are never saved or logged. No
existing Steam installation, other app's credentials, DRM, Wine, game downloads,
private-key signing, or platform security workarounds are involved.

Protocol/transport sources are pinned to thebcd69/bcd-games
`8c784fe01359ece82158567676948628f5f41099` (v0.1.721), paths:

- app/Madeira/SwiftSteam/Core/{CMServerList,LicenseListBox,SteamCMSession,
  SteamConnection,SteamError,SteamMessageCodec,SteamProtocol,SteamSession}.swift
- app/Madeira/SwiftSteam/Proto/SteamProtoMessages.swift
- app/Madeira/SwiftSteam/Auth/{SteamAuthAPI,SteamQRAuth,SteamCredentialAuth}.swift
- app/Madeira/SteamCloud.swift: only listing/download/upload transport, excluding
  Wine folders, remote-cache rewriting, audit state and direct save placement.

These retain their GPL-3.0-or-later notices and Madeira Converter Exception
(LICENSE-EXCEPTION.md). The complete BCD THIRD-PARTY-NOTICES.md is bundled.
Request field construction in TCCloudModel follows SteamOwnedLibrary.swift's
cloud methods from that same revision: copyright Jfishin, 125hz, ft7t8drgwf-wq,
wamei, alantangok, Connor Gow, intraducine and David Brookes; its original
GPL-3.0-or-later terms and Converter Exception remain applicable to those parts.
Independently authored TCCloud* integration/file-policy code is GPL-3.0-only.

Modifications dated 2026-12-03 remove LAN relay and discovery from the session,
disable transport logging, report iOS (EOSType.IOSUnknown = -600, as defined in
SteamRE/SteamKit's generated SteamLanguage.cs), use a fixed friendly device label and zero private
LAN address, and provide an independent Keychain service in this app's default
access group. Tokens never enter the layout file, Documents test protocol,
stdout, public source or corresponding-source archive. Transfer URLs must use
HTTPS; the normal TLS/ATS checks remain enabled. File downloads are bounded
while streaming and verified against Steam's SHA-1. Local manifests use SHA-256.

The UI first compares, then requires a direction choice before transferring.
It handles only levels.txt and schematics/**/circuit.data. settings.txt, local.txt,
control layouts, games, assets and credentials are excluded. Known Steam root
names map only to this app's own Turing Complete save folder. Multiple cloud
roots require a choice; unknown/empty roots are held rather than guessed.
There is no deletion propagation or automatic background upload in this version.

The map accepts Valve's documented SteamCloudDocuments, WinAppDataRoaming and
WinAppDataLocal names, with or without the separator after the root placeholder. Legacy aliases
remain accepted. Only the same progress-file allowlist is mapped.
Development launches with TCI_LOCAL_CONTROL=1 can export a bounded app-local
TCCloud-status.json (file metadata and panel state, never tokens or transfer URLs).
The paired-USB cloud_download action additionally requires TCI_CLOUD_PULL=1 and
one unambiguous audited root. It uses the same verified download/staging path as
the UI. There is no USB upload or confirmation action.

Uploads retain a complete local checkpoint and copies of every cloud file to be
replaced, recheck Steam's change number/list immediately before the batch, and
confirm the listed SHA-1 after Steam commits. This is not a cross-device lock:
another Steam client may still write concurrently. Do not play on both devices
while replacing saves. Partial uploads are reported without claiming success.

Downloads go to a verified local staging folder. A signed +load entry point in
TCEvents invokes file-only transaction handling before the game enters main:
it rechecks the entire local progress manifest, prepares a merged copy preserving
settings and local-only data, retains the complete old folder, journals and swaps
the directory. Interrupted swaps recover the original and require review. A late
local edit, corrupt/newer record, unsafe path, link, case collision, excess size
or integrity mismatch preserves the copies for review. No network/UI/Keychain
work runs during startup. Steam sign-out/account changes archive pending records.

Native host transaction tests cover staging without live writes, successful
merged replacement, preserving settings/local-only circuits, full backups,
late local changes, corrupt staged data/records, symbolic links and recovery
between the two directory moves. Actual login, cloud path mappings, transfers
and early-startup timing require separate device verification.

Primary API/lifecycle references:
https://partner.steamgames.com/doc/features/cloud
https://partner.steamgames.com/doc/api/ISteamRemoteStorage

The app-local USB test hook can display the panel, begin/cancel a normal QR
challenge and request a read-only comparison. A separately opted-in development
launch can download from one unambiguous audited root as described above. It
cannot confirm UI dialogs, upload files, or operate other apps.
