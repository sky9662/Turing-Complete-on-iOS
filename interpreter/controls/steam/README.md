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
- app/Madeira/SwiftSteam/Content/{ContentDecryptor,DepotManifest}.swift:
  the AES portion is split into SteamContentCipher; manifest parsing is extended
  with bounded framing/identity, file SHA-1, Mac case and symlink handling.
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

The startup barrier intercepts the pinned MIT ShimSceneDelegate's
finishMacLaunch after UIWindow exists, before the Mac launch callbacks and
game-fiber continuation. UIKit stays responsive during sign-in and transfer.
Mac activation/background callbacks wait too; the pinned original replays
activation and resumes the game through its normal run-loop timer after release.
No network or Keychain access is performed in +load: it only recovers an
interrupted directory swap. Old pending downloads cannot be applied without a
fresh authenticated comparison. The native barrier fixture tests delayed/no
completion, suppressed lifecycle callbacks and once-only release.

A physical negative test found that waiting at the first frame poll can be
too late: an application may already have cached its progress. The adapter now
starts the pinned shim's normal UIKit fiber from application setup
(setActivationPolicy or finishLaunching), using a non-consuming event peek.
Those two callbacks were not observed in this game's physical build. The
sharedApplication adapter also checks for the executable's actual main function
on the native stack before starting the fiber. Its bounds come from the signed
image's LC_MAIN, __text and LC_FUNCTION_STARTS metadata. Image-loader and ObjC
initialization frames are excluded; no UI is started in +load/constructors.
The native fixture calls the adapter from an image constructor and again from
main to verify the distinction, as well as the once-only event peek.
This needs a physical test with progress absent before cold launch, followed by
verified sync and actual in-game unlocks; native callback tests alone do not
establish correct cache ordering. The original snapshot must be backed up and
restored if the negative test fails. No automatic remote upload is used.

The UI compares first and transfers in the user's selected direction. The
default asks on differences; users may remember cloud-to-device or
device-to-cloud for future launches. New accounts reset that preference to Ask.
The game waits for a successful, freshly verified comparison or transfer and
save application, with complete local backups. Failure leaves the startup page
open. Only an explicit, confirmed Play offline choice bypasses sync. A pull
requested while playing is staged for the next startup comparison. Direction
options appear above the collapsed file details. Physical-device startup,
interrupted-network and account-change tests remain separate from compilation.

It handles only levels.txt and schematics/**/circuit.data. settings.txt, local.txt,
control layouts, games, assets and credentials are excluded. Known Steam root
names map only to this app's own Turing Complete save folder. Multiple cloud
roots require a choice; unknown active save roots are held rather than guessed.
An entirely empty cloud and empty local progress require no transfer. Initial
upload of existing local progress without a verified remote save root is held.
Deletion propagation is not supported. Build 176 adds automatic synchronization
using a receipt of the last verified local/remote checkpoint. Only local changes
upload; only cloud changes download before game startup. Changes on both sides,
deletions, unknown receipts or save roots still require review. An explicitly
kept one-sided file no longer causes the same question at every launch.

With Automatic save sync enabled, local changes are checked every 30 seconds
during active play and when entering the background. A normal UIKit background
task requests time to finish; an expiration cancels transfer and preserves a
retry marker. Return or next launch compares again before retrying. Force quit,
network loss and iOS suspension cannot guarantee a final upload. Live cloud
downloads never replace the running game's cached saves. Offline history tests
are separate from real account/upload and lifecycle verification.

For recognized levels.txt records, row order and CRLF alone do not represent
a progress conflict. A differing cloud file is downloaded through the same
SHA-1-verified transport, compared as unique keyed records and followed by a
fresh remote/local consistency check. Completion/profile changes, missing
records, duplicate keys and unknown formats retain the ordinary byte/hash
comparison. Download/application/upload integrity checks are unchanged. This
avoids repeatedly asking to replace progress merely because the game serialized
its table in another order; no remote write is needed for that comparison.

## Content primitives

`SteamContentInstall` downloads into a separate app-private staging tree. Two
workers verify existing complete files and individual chunk ranges before
reusing bytes; mismatches download again through the same mandatory checksum
pipeline. Every file receives a complete streaming SHA-1 check and a second
final audit. Directory/file descriptors use component-by-component openat with
no-follow flags; nonregular, differently owned and multiply linked file inodes
are rejected before truncation. Filesystem aliases and changed path identities
are rejected. Validated Mac symlinks are created last. The prior ready record
is archived at resume, and a new receipt is published only after completion.
The working game and its saves are outside this staging root.

This fixed-version installer currently limits output to 2 GiB and chunks to
4 MiB, reserves free-space headroom and credits existing allocated cache bytes.
Network/storage failure or cancellation preserves partial staging for rehashing;
it does not establish a ready install. The receipt contains file metadata, not
depot keys or sign-in tokens. Binary conversion, signing/installation handoff
and production version-selection UI are still separate unfinished work.

Shared ephemeral HTTPS connections now support the staged transfer. Each
completed/failed AsyncBytes task is cancelled individually; other requests and
the connection pool remain usable. [Apple AsyncBytes.task](https://developer.apple.com/documentation/foundation/urlsession/asyncbytes/task)
is used for this ordinary stream lifecycle. Cookies/credentials/disk cache remain
disabled, redirects remain forbidden and all prior transport bounds apply.
TCI_CONTENT_INSTALL=1 additionally enables the development-only content_fetch
command, using the same nonce-bound selection/status files as content_probe;
it writes only this staging tree, without conversion or Cloud upload.

`SteamContentDownload` connects authorization, bounded HTTPS, manifest decoding
and verified chunks in memory. HTTPS sessions have no cookies/credential store
or disk cache, refuse every redirect, enforce header/stream byte limits, check
unencoded response lengths and sanitize URL-bearing transport errors. A 401/403
can obtain one normal per-host CM authorization refresh; a second refusal is
terminal and 429 is not automatically retried. There is no plain-HTTP fallback.
Manifest ZIPs must provide a bounded size in the first local header (descriptor
and zip64 layouts are currently unsupported); CRC and decoded identity are
checked before use. Chunks must be listed by that manifest and pass the full
AES/decompression/SHA-1/Adler pipeline. Session identity is checked around I/O.
Host tests intercept every request with URLProtocol, including redirects,
oversize bodies, HTTP refusals and URL-bearing errors, without a live account.

Development-only TCI_CONTENT_PROBE=1, together with TCI_LOCAL_CONTROL=1, enables
one explicit paired-USB content_probe command. A bounded app-local selection
file chooses the Mac depot/version and an approved HTTPS host. It downloads a
manifest and one 256-byte to 2-MiB chunk into memory, writing only scalar status
and hashes to the app's Documents folder. content_cancel cancels this work.
This never uploads saves, writes a game install tree, modifies DRM, or exposes
credentials/keys/authorization URLs. Production installation, version/ownership
UI, full-file validation, safe tree staging, resumable bulk transfer and on-device
conversion remain separate unfinished work. Connection reuse is shared with the
staged installer described above.

`SteamContentAuthorization` implements the normal authenticated CM depot-key,
manifest-request-code and per-host CDN-authorization requests. It checks reply
wire types/identity, explicit EResult, bounded keys/tokens, cancellation and the
same account before/after every await. A refusal never turns into a zero-code or
empty-token success; these are accepted only with an explicit successful reply.
No keys, authorization codes, token-bearing URLs or response payloads are logged
or persisted. The selected app is fixed to Turing Complete; the depot/version
still must come from the future owned-library/version selection flow.

The primary content-service protobuf declares manifest_request_code as uint64
(varint). This adapter uses that wire type, rather than the pinned downloader's
fixed64 comment. HTTPS URL helpers accept bounded bare Steam content/static
hostnames and the exact steampipe.akamaized.net fallback, encode bare tokens as
one auth value and preserve validated signed query fragments. No HTTP fallback,
LAN cache, arbitrary host, redirect handler, live CDN download or install UI is
introduced by this authorization layer. Empty and expired token responses,
changed accounts, malformed messages and cancellation have offline fixtures.

Service fields: [primary Steam content-service protobuf](https://github.com/SteamTracking/Protobufs/blob/master/steam/steammessages_contentsystem.steamclient.proto).

The content types are preparation for an owned Mac depot downloader. They do
not fetch game files, write an install tree, convert binaries or install an IPA.
Depot AES uses the authorized session's 32-byte depot key and Steam's encrypted
IV followed by CBC/PKCS7 payload. Filename encryption follows the metadata flag;
plain names are not guessed to be encrypted. A known-answer fixture was generated
independently with Python cryptography/OpenSSL, including base64 containing `/`.

The parser requires modern payload/metadata/signature/end frames and the selected
depot and manifest IDs. File/chunk hashes and links are retained, Mac case is
preserved, and integer lengths, duplicate paths, chunk bounds, file ancestors
and link expansion are bounded. `..` is evaluated after following known links.
Signature bytes are retained, including SteamKit cache files' empty signature
section; parsing does not verify Valve's cryptographic
signature. A real downloader must obtain the manifest through authenticated
Steam/HTTPS requests, verify chunks and full files, validate the combined depot
tree and use writes that cannot follow symlinks. No such install path is exposed
by these primitives. Client-customized executable flags remain explicit and are
not rewritten or stripped.

`SteamChunkDecoder` decrypts, decodes and verifies individual chunks in memory.
It supports raw data, single-entry PKZip (stored/deflate including descriptors),
VZa/LZMA1 and VSZa/Zstandard. Recognized corrupt containers never fall back to raw
data. Exact output length, mandatory manifest SHA-1 and zero-seeded Adler-32 are
checked, even when the listed Adler value is zero; compressed containers also
check their CRC32. Bare LZMA streams and delta formats are not supported.
Input/output are limited to 64 MiB plus container overhead; LZMA decoder memory
is limited to 64 MiB and Zstandard context allocations to 32 MiB, with a 64 MiB
maximum frame window. No filesystem, live CDN requests or install UI is added.

Zstandard 1.6.0 is built from the official unmodified release, commit
`916e8e70b33317d469a41ee837e47317807815c8`, archive SHA-256
`2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8`.
The decompression-only source list/flags are in `build_decoder.sh`; dependency
symbols stay private, and the framework carries its BSD licence and exact source
archive. System zlib and liblzma are linked normally from the SDK. The minimal
liblzma ABI/alone wrapper is adapted from the pinned BCD `lzma_shim.c`, retaining
its copyright/Converter Exception notices. The upstream educational Zstandard
decoder, its longjmp error path and optional checksum bypass are not used.
Independent vectors are generated with system encoders by
`tests/content/generate_chunks.py`; host tests cover all formats and the complete
AES-to-verified-chunk path. The Linux `tests/test_chunk_decoder.py` also exercises
mutations and structured malformed inputs under ASan/UBSan with leak detection.

Format references: [Steam content protobuf](https://github.com/SteamTracking/Protobufs/blob/master/steam/content_manifest.proto)
and [SteamKit manifest framing](https://github.com/SteamRE/SteamKit/blob/master/SteamKit2/SteamKit2/Types/DepotManifest.cs).
The offline content tests use synthetic frames, paths and keys, never private
manifests or game bytes. Existing CM/auth/Cloud fixtures also run after shared
protobuf bounds checks change.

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


The real-device build160 missing-progress negative test still failed: even its
first main-stack sharedApplication call occurred after the game had cached the
missing progress. The full original app-local snapshot was restored and verified;
no Cloud upload was performed. Build161 therefore adds an explicit static
pre-main lifecycle adapter. Native ordering/ABI tests and an actual missing-file
cold-start test are required; the application-setup callback alone is not proof
that game progress was synchronized before it was read.
