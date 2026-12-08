# Turing Complete on iOS

**Turing Complete** is a game on Steam. This experimental, unofficial project lets you sign in with your own Steam account, download your purchased copy directly from Steam, and play it on iPhone or iPad. **The app requires sideloading on iOS/iPadOS, supports Steam Cloud saves, and does not require JIT.**

## How it works

The ARM64 macOS game runs through a macOS compatibility layer, with Mesa/Metal for graphics. A **VIXL interpreter** executes the ARM64 code generated for circuit simulation without host JIT. The app also includes editable touch controls, mouse buttons, trackpad modes and Steam Cloud integration.

## Get the game

**Public releases contain no game files.** You must own Turing Complete on your own Steam account.

1. Install `TuringComplete-Setup.ipa` from [Releases](https://github.com/sky9662/macos-on-ios-build/releases).
2. Sign in inside the app with your Steam account, password and Steam Guard verification, then download the game from Steam.
3. The app converts the game on your device and exports an IPA. Install that IPA with your usual phone-side signing tool.

Choose the tested **2.1.334** version or the latest version; compatibility with newer versions is not guaranteed. Game-containing IPAs are generated locally for personal use and are never distributed by this project.

## Steam account privacy

**Sign-in data travels directly between your device and official Steam services, without a project-run server or third-party login relay.** Passwords are never saved or logged. Sign-in tokens are stored locally in the iOS Keychain. Game files come from Steam-authorized content servers, and conversion happens on your device.

## Status

On-device conversion, game startup, both Odd levels, level transitions, background resume and a controlled automatic Cloud upload/restore have passed iPhone testing. Fresh-account sign-in, the complete phone-only installation handoff, cross-device Cloud conflicts, device-specific orientation and broader game compatibility still need verification. This is an experimental project, not a guarantee of complete compatibility.

## Source and credits

[Setup](interpreter/bootstrap/README.md) · [Runtime](interpreter/runtime/README.md) · [Controls](interpreter/controls/README.md) · [Steam integration](interpreter/controls/steam/README.md)

Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games).
Touch controls and Steam integration include open-source work from BCD/Madeira. The project also uses [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public), Mesa and VIXL. Each component retains its own license and notices: see [licenses](licenses/), [BCD terms](interpreter/controls/LICENSE-BCD.md) and [Steam notices](interpreter/controls/steam/README.md).
