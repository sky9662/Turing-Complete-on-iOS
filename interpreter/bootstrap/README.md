# Source-only phone setup

This UIKit entry links the nine existing signed compatibility SDK frameworks. It
contains no commercial game executable, game libraries, assets, account, save or
signing material. CI obtains only the checksum-pinned public Mesa SDK and the
current source-only interpreter/control kit, retaining notices and source recipes.

After ordinary signing/install, the app opens account/password and Steam Guard
sign-in, tested/latest Mac version selection, official authorized Steam download,
verified private staging and on-device IPA export. The user installs the exported
IPA with their normal phone-side signing tool. The setup and exported game share
the signed app identity, so an ordinary update can preserve the app container.
No unsigned downloaded executable is loaded, and no JIT is requested.

The signed setup bundle has `TCBootstrapOnly=true`, so its ordinary UIKit main
does not enter the game's AppKit fiber/Cloud launch barrier. Exported game Info
is constructed with a whitelist, removes this marker and the setup delegate,
and always uses `ShimSceneDelegate`; the real game's pre-main sync gate remains.
Host fixtures cover that metadata transition and the strict setup marker.

With `TCI_LOCAL_CONTROL=1` only, the setup reads its own Documents
`TCSetup-command.json` (at most 1 KiB, UUID nonce) for fixed `status`, `catalog`,
`download` (tested/latest only) and `cancel` actions. It writes bounded status to
`TCSetup-status.json`. These call the same production model; they do not inject
OS input, expose credentials, accept arbitrary paths/servers or install apps.

Build and ZIP checks are not evidence of phone execution. Acceptance requires
normal device install, actual authorized download, independent read-back of the
generated IPA, normal install of that IPA, startup sync and real game completion.
