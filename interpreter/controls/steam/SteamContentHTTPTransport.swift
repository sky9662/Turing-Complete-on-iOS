// SPDX-License-Identifier: GPL-3.0-only
import Foundation

protocol SteamContentHTTPTransport: Sendable {
    func get(_ url: URL,maximumBytes:Int) async throws -> Data
}
