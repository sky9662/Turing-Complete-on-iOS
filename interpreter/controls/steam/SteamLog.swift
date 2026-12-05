// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// Transport diagnostics are intentionally disabled: no response bodies, token
// fragments, account identifiers or save names go to the game's stdout logs.
enum SteamLog {
    static func trace(_ text: @autoclosure () -> String) {}
    static func event(_ text: @autoclosure () -> String) {}
}
