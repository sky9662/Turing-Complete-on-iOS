// SPDX-License-Identifier: GPL-3.0-only
// Bounded failover for availability errors only. Ownership/integrity/TLS
// refusals and rate limits are final; never change version or weaken checking.
import Foundation

enum SteamContentRecovery {
    static func availability(_ error:Error)->Bool {
        switch error {
        case SteamError.contentHTTP(let status):return status==404 || status==408 || (500...599).contains(status)
        case SteamError.transportFailed(_,let code):return [-1001,-1004,-1005,-1006].contains(code)
        default:return false
        }
    }
    static func code(_ error:Error)->String {
        switch error {
        case SteamError.contentHTTP(let value):return "http_\(value)"
        case SteamError.contentRefused(let value):return "refused_\(value)"
        case SteamError.transportFailed(_,let value):return "network_\(value)"
        case SteamError.connectionTimeout:return "cm_timeout"
        case SteamError.disconnected:return "cm_disconnected"
        case SteamError.invalidMessage:return "format"
        case SteamError.authenticationFailed:return "authentication"
        case SteamError.depotKeyNotFound:return "ownership"
        case SteamError.manifestFetchFailed:return "manifest"
        case SteamError.checksumMismatch:return "integrity"
        case SteamError.decompressionFailed:return "decode"
        default:return "compatibility"
        }
    }
    @MainActor static func run<T>(hosts:[SteamContentHost],retry:@MainActor (Int)->Void,
                                 attempt:@MainActor (SteamContentHost) async throws->T) async throws->T {
        guard !hosts.isEmpty,hosts.count<=21,Set(hosts.map(\.name)).count==hosts.count else{throw SteamError.invalidMessage}
        for (index,host) in hosts.enumerated() {
            try Task.checkCancellation()
            do{let value=try await attempt(host);try Task.checkCancellation();return value}
            catch {
                try Task.checkCancellation()
                guard availability(error),index+1<hosts.count else{throw error}
                retry(index+1)
                try await Task.sleep(nanoseconds:250_000_000)
            }
        }
        throw SteamError.noServersAvailable
    }
}
