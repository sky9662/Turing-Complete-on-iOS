// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 sky9662. Madeira Converter Exception: LICENSE-EXCEPTION.md.
// Directory endpoint/fields follow pinned BCD DepotDownloader.swift. HTTPS only;
// no proxy, arbitrary-host or plain-HTTP fallback and no account token attached.
import Foundation

private final class SteamDirectoryNoRedirect:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
final class SteamDirectoryHTTP:SteamContentHTTPTransport,@unchecked Sendable {
    private let session:URLSession
    init(configuration:URLSessionConfiguration = .ephemeral){
        let settings=configuration.copy() as! URLSessionConfiguration
        settings.urlCache=nil;settings.httpCookieStorage=nil;settings.urlCredentialStorage=nil;settings.httpShouldSetCookies=false
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData;settings.timeoutIntervalForRequest=20;settings.timeoutIntervalForResource=30
        session=URLSession(configuration:settings)
    }
    deinit{session.invalidateAndCancel()}
    func get(_ url:URL,maximumBytes:Int) async throws -> Data {
        try Task.checkCancellation()
        // Compare the URI component, retaining the endpoint's final slash.
        guard maximumBytes>0,maximumBytes<=256*1024,url.scheme=="https",url.host=="api.steampowered.com",
              url.port==nil,url.user==nil,url.password==nil,url.fragment==nil,
              URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedPath=="/IContentServerDirectoryService/GetServersForSteamPipe/v1/" else { throw SteamError.invalidMessage }
        let items=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        guard items.count==2,items.map(\.name)==["cell_id","max_servers"],items[1].value=="20",
              let cell=items[0].value,!cell.isEmpty,cell.utf8.allSatisfy({48...57 ~= $0}),UInt32(cell) != nil else { throw SteamError.invalidMessage }
        var request=URLRequest(url:url);request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        do {
            let (bytes,response)=try await session.bytes(for:request,delegate:SteamDirectoryNoRedirect())
            defer{bytes.task.cancel()}
            guard let http=response as? HTTPURLResponse,http.statusCode==200,
                  response.expectedContentLength<=Int64(maximumBytes) else { throw SteamError.invalidMessage }
            var result=Data();result.reserveCapacity(min(maximumBytes,16384))
            for try await byte in bytes { guard result.count<maximumBytes else { throw SteamError.invalidMessage };result.append(byte);if result.count & 0x3fff == 0 { try Task.checkCancellation() } }
            try Task.checkCancellation()
            let encoding=http.value(forHTTPHeaderField:"Content-Encoding")?.lowercased()
            if response.expectedContentLength>=0,encoding==nil || encoding=="identity" { guard Int64(result.count)==response.expectedContentLength else { throw SteamError.invalidMessage } }
            return result
        } catch is CancellationError { throw CancellationError() }
        catch let error as SteamError { throw error }
        catch { if Task.isCancelled{throw CancellationError()};throw SteamError.transportFailed(domain:"network",code:(error as NSError).code) }
    }
}

struct SteamContentDirectory {
    let http:any SteamContentHTTPTransport
    init(http:any SteamContentHTTPTransport=SteamDirectoryHTTP()){self.http=http}
    static func select(_ data:Data) throws -> [SteamContentHost] {
        guard data.count<=256*1024,let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let response=root["response"] as? [String:Any],let servers=response["servers"] as? [[String:Any]],servers.count<=128 else { throw SteamError.invalidMessage }
        var selected:[SteamContentHost]=[]
        for server in servers {
            guard let support=server["https_support"] as? String,["mandatory","optional"].contains(support.lowercased()),
                  let raw=(server["vhost"] as? String) ?? (server["host"] as? String),let host=try? SteamContentHost(raw) else { continue }
            if let proxy=server["use_as_proxy"] {
                guard let value=proxy as? NSNumber,["0","1"].contains(value.stringValue) else { continue }
                if value.boolValue { continue }
            }
            if let restriction=server["allowed_app_ids"] {
                guard let apps=restriction as? [Any],apps.count<=2048 else { continue }
                if !apps.isEmpty && !apps.contains(where:{ item in
                    if let text=item as? String{return text=="1444480"}
                    if let number=item as? NSNumber{return number.stringValue=="1444480"};return false
                }){continue}
            }
            if !selected.contains(host){selected.append(host)}
            if selected.count==20{break}
        }
        let fallback=try SteamContentHost("steampipe.akamaized.net")
        if !selected.contains(fallback){selected.append(fallback)}
        return selected
    }
    func servers(cell:UInt32) async throws -> [SteamContentHost] {
        let url=URL(string:"https://api.steampowered.com/IContentServerDirectoryService/GetServersForSteamPipe/v1/?cell_id=\(cell)&max_servers=20")!
        return try Self.select(try await http.get(url,maximumBytes:256*1024))
    }
}
