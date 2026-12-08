# Local keyboard, mouse and touchpad controls

Build 176 adds the user's landscape arrangement as Default 1; the previous
`builtin.turing` arrangement remains Default 2 with its stable ID. Existing
documents and in-progress controls are never replaced by preset updates.
Virtual keys observe their own UIKit touch stream without waiting for ancestor
gesture arbitration, so a mouse/key edge can arrive while a trackpad finger
remains down. The editor-only pinch rejects play-mode touches.

The cooperative frame/event pump also services UIKit during inactive states
and when queued input makes the shim poll return immediately. The presenter
keeps its independent background-GPU guard. Actual same-process background /
foreground regression is required; compilation is not proof of resume.

Build 177 parks the game stack inside that pump until UIKit becomes active
again; UIKit timers and asynchronous Cloud work continue to be serviced. It
also drains existing GL and presentation work on will-resign-active, without
submitting another drawable. This addresses observed background GPU submission
and Zink device loss, not a missing activation notification. A native CFRunLoop
fixture verifies repeated inactive/foreground transitions and timer progress;
actual Metal preservation remains a separate device check.

Virtual mouse keys also take over any trackpad-generated hold before delivering
their own edge. The current trackpad stroke keeps moving but cannot create a
late tap or another hold after the virtual button releases. This includes a
virtual key held before the trackpad finger lands. Ordinary independent taps
and long-press dragging remain available on the following stroke.

Steam Cloud now uses verified checkpoint history for automatic direction and
bounded background/periodic upload attempts. See steam/README.md for conflict,
retry and iOS force-quit limits. No arbitrary remote deletion is introduced.

Build 175 adds the opt-in `render_status` observation for investigating device
display changes. It reads the already loaded signed AppKitShim/MesaCore SDKs:
logical host/root/shim rectangles, host and shim scales, Mesa/Metal drawable
dimensions, current GL viewport and draw framebuffer. It never refreshes,
resizes, makes a context current, flushes, reads the GL error flag or changes
GL state. Normal play performs none of these diagnostic reads/writes. A raw
viewport may be a deliberate subrectangle/offscreen pass; it is not a camera
diagnosis. This observation is preparation for device investigation, not a
claim that the Duo cold-start/map-aspect issue is fixed.

The independent native host fixture uses a real shared-library boundary with
2x/3x geometry, stale rotated buffers, subviewports/FBOs, nonfinite scales,
no context and low-DPI opt-out. It verifies that reads preserve all provider
geometry/GL state; mutating context/viewport/flush calls abort in the fixture.
The test-only provider lookup and export are compiled out of shipped SDKs.

Build 174 keeps the editor toolbar on one line: a fitting text-and-icon bar
falls back to compact Add/Grid/Revert icons, retaining Layouts and Done labels,
accessible names, and 44-point minimum buttons. The independent baseline for
the cached core is the full native-ARM64-verified Build 173; this UI lane does
not assert another native ARM64 core run.

Opt-in `edit_pinch` and `edit_copy` test actions exercise the real installed
model, registered pinch delegate, shared production gesture phase handler and
duplicate action. The pinch test has begin/change/end/cancel phases; this is
not an OS touch injection or proof of actual physical fingers. `pad_route`
includes selected IDs, pinching/recognizer status and binding descriptions for
independent verification. Normal play writes no such diagnostic files.

Build 172 adds a bounded viewport-position adapter for the fixed tested depot
profile only. It forwards ordinary `igBegin` (including a null open pointer),
`igBeginPopupModal` and `igSetNextWindowPos` to the installed game's original
signed provider. Using pinned Dear ImGui 1.92.6 public C++ API types avoids the
old/new cimgui vector-return ABI difference. On a viewport change, a floating
window outside the new work area receives a fitting position **before Begin**;
valid caller auto-layout wins. Size, return value, open state and same-viewport
user positions are preserved. Fixed/child/tooltip windows are not moved. The
32-entry thread-local cache performs no per-frame file writes. The opt-in
`modal_status` test action writes a bounded own-app observation; normal play
does not. Unknown manifests keep original imports; unsupported API versions
forward without querying layout. Source-only Setup never loads game code.

Physical Build 172 exposed a further case: the client scales the dialogue size
after the viewport changes, so fitting its previous size once leaves its lower
part outside the screen. Build 173 observes the resulting actual rectangle and
allows up to eight settling frames, stopping as soon as it fits. The independent
fixture reproduces that size change, checks full visibility from the following
frame, and clicks the real button after settling. User movement after settling
remains under caller control. Device correction requires separate verification.

`prepare_imgui.py` pins public MIT headers and source by commit and SHA-256;
the full license, exact archive and provenance accompany TCControls.framework.
Only header types enter TCEvents. Independent shared-library host fixtures use
the real upstream implementation with sanitizers, regular NULL-open windows,
popups, real mouse clicks after relocation, explicit auto-layout, fixed windows,
changing titles, intentional positions, context resets and bounded-cache tests.
These host results do not establish device gameplay or the Duo orientation fix.

The editable Mouse picker includes Left click, Right click and Middle click
(M3). Middle supports press/release, dragging and tap-to-hold; shared bindings
use reference counts and background/reset releases all three buttons. Existing
layouts keep their keys and positions; M3 can be added/rebound like other keys.

The play toolbar starts hidden. A three-finger single tap on the game reveals
or hides it; ordinary one/two-finger input has no added recognition delay.
Editor controls stay visible while editing. The editor's Grid switch enables
a 20pt grid; nearby button edges/centres also snap with BCD's alignment guides.
Marquee selection moves a group with one shared delta and resizes it while
retaining scale ratios; locked items stay unchanged. Existing layouts are not
repositioned when these features are enabled.

Selected controls can be resized with two fingers, using a gesture-start
snapshot and a common clamp so group size ratios are retained. Cancellation
restores that snapshot. Duplicate creates fresh IDs, keeps the originals and
selects the offset copies; the 64-control limit rejects the whole operation.
Save as new asks for a unique name. Finishing edits to a saved layout offers
explicit update, named new copy, or current controls without replacing the
saved profile. Current controls are persisted separately from named profiles.
If saving fails, the editor stays open with the pending controls and an error;
the previous saved configuration is preserved so the player can retry or revert.

The app-local window adapter keeps the pinned AppKit shim's stored window/view
rectangles consistent with UIKit's actual host bounds. Missing backing-rectangle
conversions use the actual display scale. Layout, polling and presentation check
for changes; notifications are coalesced rather than emitted every frame.
No orientation or viewport is forced. Independent native fixtures cover stale
logical size, portrait/landscape/fold-size changes, 2x/3x backing conversion and
notification coalescing. A host pass is separate from device/Duo verification.

Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games)

Pinned upstream: `8c784fe01359ece82158567676948628f5f41099`.
The BCDTouch files are GPL-3.0-only with the additional terms in LICENSE-BCD.md.
Original copyright notices are retained, including sky9662's multiselect/alignment
and creeper4004's colour contributions. See THIRD-PARTY-NOTICES.md.
Modified files carry a 2026-12-03 notice. This is an independent adaptation, not
an official BCD release. No BCD logo or application/Wine dependencies are used.
New TCControls adapter files are GPL-3.0-only. Other repository components retain
their respective licences; this does not grant rights to commercial game content.

The upstream editor supports adding, removing, rebinding, resizing, dragging,
multi-selecting, locking and layering keys, changing labels/shapes and tap-to-hold.
Controller-only tabs/focus and engine-specific look preferences are excluded.
Keyboard and mouse events go to the existing AppKit compatibility classes.
Printable key characters use the normal `interpretKeyEvents:` to
`insertText:replacementRange:` path; native tests include Unicode, function-key
exclusion and Ctrl/Command shortcut exclusion. The keyboard stick defaults to
WASD for the game's map controls; existing user layouts retain their bindings.
The existing mouse owner and cursor are reused. All other screen regions pass
touches through to the game. It uses ordinary signed UIKit/SwiftUI code.

The relative trackpad moves with one finger, left clicks on a tap, right clicks
on a two-finger tap and scrolls with two fingers. Hold then move to drag, or hold
a virtual mouse button while moving. Cancellation/backgrounding releases inputs.
Overlapping controls use reference counts so releasing one does not release
another control bound to the same key/button.

An optional Full-screen trackpad switch in Control settings uses the same relative
motion/tap/scroll/hold-drag rules over the game area, beneath virtual keys and the
toolbar. It also works with virtual keys hidden. Editing and native panels suspend
the surface and release held inputs. Turning it off restores direct game touches
and the existing small pad preference. The option persists; old v1 layouts default
to off without changing their keys or positions.

Development-only TCI_AUDIO_PROBE=1 enables a synthetic silent OpenAL lifecycle
probe through the app-local audio_probe command. It uses generated zero PCM and
its own sources/buffers in the existing current context; it never replaces or
closes the game's context/device or overrides a game API. It records native
error codes after stop/unqueue/refill/detach and deletes only fixture objects.
Revision 3 also covers queues that were never played, freshly generated
buffers queued before their first fill, and one second of unsigned 8-bit
silence represented at 1 Hz versus 48 kHz. These are diagnostic cases, not a
change to the game's audio behavior or evidence that its audio is repaired.
Revision 4 waits past nominal playback duration at 1 Hz and ordinary rates,
records whether the source actually stopped, and runs the 1 Hz case first.
The opt-in audio_probe action normally runs all 13 cases; y >= 0.5 instead
selects the single fixed case round(x * 12). It accepts no audio/code input.

## Low-rate PCM compatibility

Build 134 adds a real PCM conversion adapter in TCEvents. A constant one-frame
unsigned MONO8 sample at 1 Hz is expanded to 48,000 equal frames at 48 kHz,
preserving amplitude and one-second duration. Other calls are forwarded intact
to the system OpenAL implementation. Native error state is never replaced or
cleared. TCI_AUDIO_COMPAT=0 opts out for a controlled comparison.

The independent retarget_audio.py tool accepts an unencrypted ARM64 iOS image
that already loads native OpenAL and TCEvents. It redirects only alBufferData's
chained-import and undefined-symbol library ordinals to the signed TCEvents
adapter. It changes no instruction, dependency, entitlement or security check;
the resulting local copy needs normal signing. Synthetic fixtures exercise the
three supported import layouts and reject unexpected metadata. No game image,
offset or proprietary code is in the tool or tests. Device/game verification is
separate from compilation and host PCM tests.
Operations run synchronously on the game/UI thread so game audio calls cannot
interleave. Run only with game audio muted. TCI-audio-probe.json records progress
before potentially blocking native cleanup; compilation is not a device result.

Layouts are independent of game saves, at Application Support/TCControls/layouts-v1.json.
The default mouse pointer uses a white PC arrow with a black outline and its
hotspot at the upper-left tip. The existing shim still handles hide/unhide,
positioning and the game's custom cursors; controls keep the same input mapping.
The versioned, bounded JSON store writes atomically and retains a valid previous
configuration as .backup. An unreadable/newer file is preserved in read-only mode.
Named layouts, labels, shapes, opacity, scale and pointer speed survive restart.
The separate steam/ adapter adds native Steam sign-in and a startup sync page.
It has its own Keychain service, staging, backups and direction choices;
see steam/README.md for its development status and verification limits.

Build on an Apple SDK host: `bash interpreter/controls/build.sh OUTPUT_DIRECTORY`.
`interpreter/runtime/build_apple.sh` builds and links the complete runtime kit.
The kit contains TCControls.framework, notices and TCControls-source.tgz with
the matching source/build recipe. The Apple build performs the independent
touchpad/layout/press tests. Device playability and finger interaction require
separate real-device verification; compiling does not establish either.

The isolated controls lane uses the standard `macos-15-intel` runner when all
interpreter/dependency sources and core build/test commands match the immutable
`911926a833145034275aee363693b7f34835c35c` baseline. It verifies that release's
whole-archive SHA-256, rebuilds controls/events and runs native host tests, then
compares every reused kit member byte for byte. An unknown source path, changed
interpreter/dependency or core recipe selects the original full ARM64 lane.
The original workflow concurrency remains shared and serial. This avoids the
ARM hosted-capacity failure without asserting a new native ARM64 core test.

Saved layouts support up to 32 profiles, with Rename in Control settings >
Saved layouts & iCloud. Choose a saved profile in Edit controls > Layouts.
Optional sync uses the normal Files folder picker: choose the same iCloud Drive
folder on each device. Other document providers can also be selected; choosing
a local folder does not make it cloud storage. No private iCloud entitlement,
account password, Steam data, game content or signing material is involved.

The shared document is TuringComplete-layouts-v1.json, containing saved control
profiles only. Local sensitivity, visibility, active controls and in-progress
edits are not switched by synchronization. Security-scoped bookmarks retain
only the user's chosen access. File coordination and a file presenter handle
provider updates, with synchronization on local save and app activation.
iCloud propagation is performed by the system and may wait for connectivity;
writing the selected file is not proof of another device receiving it.

The bounded, versioned library uses three-way merging and preserves simultaneous
edits as conflict copies. Unknown/corrupt versions, unresolved provider conflicts
and capacity overflow stop rather than overwrite; local layouts remain usable.
Before replacing a valid shared document, its previous bytes are backed up in
the app's own controls folder. A missing previously-linked document does not
erase the local library. Disable sync to retain both copies without further sync.
Host fixtures cover three named profiles, independent and conflicting edits,
deletions, stable repeats, capacity/version rejection, coordinated file writes,
the previous-copy backup and preservation of unrelated/corrupt files. Real
iCloud propagation still needs two devices with the folder explicitly selected.


Pointer acceleration is an optional per-device setting below Pointer speed. Zero
keeps the existing linear motion. It applies the same bounded, speed-based gain
to both axes of one-finger relative motion in the small and full-screen trackpads.
Scrolling and raw finger travel for click/hold recognition are unchanged. Finger
rebasing, cancellation and invalid or paused timestamps cannot carry an old gain
into a new stroke. Existing v1 documents omit the optional setting and retain
linear motion; invalid/non-finite settings are rejected before replacing a file.
Saved control profiles and their iCloud library do not include local pointer gain.


The original circuit-gate app icon is drawn from vector paths by
`icons/main.swift` directly at each of twelve pixel sizes; no game artwork or
platform font is used. The host build verifies opaque RGB PNG output. The phone
packager reads only the fixed icon filenames from its signed bundled framework,
checks PNG dimensions/format, copies them to the app resource root, and emits
separate iPhone/iPad `CFBundleIcons` entries. Generated artifacts retain the
complete renderer source. See Apple's [CFBundleIconFiles documentation](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleicons/cfbundleprimaryicon/cfbundleiconfiles).


Phone packages explicitly declare portrait and both landscape orientations;
iPad also declares upside-down portrait. The converter emits these capabilities
without forcing a launch orientation. The opt-in app-local `window_geometry`
probe remains read-only by default; `y=1` requests the normal per-scene UIKit
portrait (`x=0`), landscape-left (`x=0.5`) or landscape-right (`x=1`) geometry.
A fresh request ID, actual orientation/bounds and any UIKit error code are
recorded in the own-app Documents directory. No device KVC/private API or system
rotation-lock change is used. Touchpad resizing cancels any in-progress drag,
rebasing finger coordinates so folding/rotation cannot carry an old centroid.

## On-device Steam download entry
Build 166 adds **Download game from Steam** to control settings. It reuses the
account/password/Steam Guard sign-in, offers tested Mac version 2.1.334 by default
or the current public Mac manifest from PICS, and uses Steam depot authorization,
HTTPS directory discovery, verified resumable staging and the existing local IPA
converter. The share sheet exports the resulting app for normal on-device signing
and installation. Downloading never uploads Cloud saves or replaces the running
game. The latest version may be incompatible and fails closed.

This entry currently lives inside the existing game app. A clean, source-only
setup IPA (without game files) remains separate work; do not claim first-install
computer-free setup is complete. Catalog fixtures cover bounded text VDF, exact
app/depot/account identity, Valve's boolean response_pending framing, cancellation
and HTTPS directory bounds/redirect rejection without accounts or network.
Official field reference:
https://github.com/SteamTracking/Protobufs/blob/master/steam/steammessages_clientserver_appinfo.proto

Build 167 adds the source-only UIKit setup recipe in `interpreter/bootstrap`. It
uses the pinned public Mesa SDK and current source runtime, retains nine SDKs and
notices, and omits all commercial files. Exported game Info always selects the
game scene delegate and removes the signed setup-only marker. See the bootstrap
README for its ordinary signing flow and required physical acceptance checks.

Build 170 retries a distinct discovered official HTTPS content server after a
transient transfer failure or cache miss, re-authorizing the same selected
manifest and rechecking/resuming the staged bytes. At most 21 unique hosts are
attempted once each. Rate limits, ownership/authentication refusals, TLS trust
failures and integrity errors stop immediately. Opt-in setup status reports
only bounded error categories/numbers and attempt index, never URLs or tokens.
Runtime reuse now pins the full native-ARM64-verified build169 kit; no native
interpreter/converter change or new native execution result is asserted in this
UI-only lane.

A successful CDN-token refresh is retained only in the downloader's memory for
the same account/depot/host, up to five minutes or its earlier Steam expiry.
Subsequent chunks reuse it; a repeated refusal remains terminal. Offline actual
HTTP fixtures cover reuse, expiry, host isolation and account replacement.
