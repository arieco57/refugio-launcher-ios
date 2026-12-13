// The Forest's dedicated servers (the Android SteamServers.java):
//  - the list: Steam's game server directory (IGameServersService/GetServerList, the Web API behind Steam's server
//    browser), with an access token of the signed-in account; each server is then asked directly (A2S_INFO) for its
//    ping, players and whether it has a password
//  - joining: the servers use Steam's older authentication, so the game sends them
//    [u32 length][game connect token] + [u32 length][app ownership ticket], and that token is registered with Steam
//    (ClientAuthList) for the server's check to pass
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
private let datagram = SOCK_DGRAM
#else
import Glibc
private let datagram = Int32(SOCK_DGRAM.rawValue)
#endif

private enum Message {
    static let authList: UInt32 = 5432, authListAck: UInt32 = 5575
}

final class SteamServers: @unchecked Sendable {
    static let shared = SteamServers()
    static let gameConnectTokens: UInt32 = 779

    private let lock = NSLock()
    private var cm: SteamCM?
    private var app: UInt32 = 0
    private var steamId: UInt64 = 0
    private var refreshToken = ""
    private var accessToken: (value: String, at: Date)?
    private var tokens: [Data] = []                                       // Steam sends a few after the logon
    private var registered: [String: (token: Data, crc: UInt32)] = [:]    // by server
    // last query, as the game reads it: 0 idle, 1 running, 2 done, 3 failed
    private var queryState: Int32 = 0
    private var rows: [String] = []

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    var state: Int32 { locked { queryState } }
    var servers: [String] { locked { rows } }

    func attach(_ cm: SteamCM, app: UInt32, steamId: UInt64, refreshToken: String) {
        locked { self.cm = cm; self.app = app; self.steamId = steamId; self.refreshToken = refreshToken }
    }

    func forget() {
        locked { cm = nil; steamId = 0; refreshToken = ""; accessToken = nil; tokens = []; registered = [:]; queryState = 0; rows = [] }
    }

    // ClientGameConnectTokens: how many to keep (1), the tokens (2)
    func receive(_ body: Proto) {
        let keep = body.int(1)
        locked {
            tokens += body.blobList(2)
            if keep > 0 && tokens.count > keep { tokens.removeFirst(tokens.count - keep) }
        }
    }

    // MARK: the list

    private func access() async throws -> String {
        let (cm, id, refresh, cached) = locked { (self.cm, steamId, refreshToken, accessToken) }
        if let cached, Date().timeIntervalSince(cached.at) < 20 * 60 { return cached.value }
        guard let cm, !refresh.isEmpty else { throw SteamError("sin sesión") }
        let answer = try await cm.call("Authentication.GenerateAccessTokenForApp#1", proto { b in
            b.string(1, refresh)
            b.fixed64(2, id)
        })
        let value = answer.string(1)
        guard !value.isEmpty else { throw SteamError("Steam no dio el permiso para ver los servidores") }
        locked { accessToken = (value, Date()) }
        return value
    }

    // to the app's log: online problems can only be seen from there
    private static func note(_ text: String) { fputs("[servidores] \(text)\n", stderr) }

    // filter: Steam's master server filter, e.g. "\appid\242760"
    // a row: ip|gamePort|queryPort|name|map|players|maxPlayers|bots|secure|steamId|version|gamedir|tags|product|ping|password
    func query(_ filter: String) {
        let start: Bool = locked {
            guard queryState != 1 else { return false }
            queryState = cm == nil ? 3 : 1
            rows = []
            return cm != nil
        }
        Self.note("lista pedida, filtro \(filter)\(start ? "" : ": no se pidió (sin sesión de Steam, o ya hay una en curso)")")
        guard start else { return }
        Task.detached {
            do {
                var url = URLComponents(string: "https://api.steampowered.com/IGameServersService/GetServerList/v1/")!
                var allowed = CharacterSet.alphanumerics
                allowed.insert(charactersIn: "-._~")
                let escape = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
                url.percentEncodedQuery = "access_token=\(escape(try await self.access()))&limit=2000&filter=\(escape(filter))"
                let data = try await SteamHTTP.get(url.url!)
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let list = (json?["response"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []
                let found: [[String]] = list.map { s in
                    let address = s["addr"] as? String ?? ""                // ip:query port
                    let parts = address.split(separator: ":").map(String.init)
                    func text(_ key: String) -> String { ((s[key] as? String) ?? "").replacingOccurrences(of: "|", with: "/") }
                    func number(_ key: String) -> String { String((s[key] as? NSNumber)?.intValue ?? 0) }
                    return [parts.first ?? "", number("gameport"), parts.count > 1 ? parts[1] : "0", text("name"), text("map"),
                            number("players"), number("max_players"), number("bots"), (s["secure"] as? Bool ?? false) ? "1" : "0",
                            (s["steamid"] as? String) ?? "0", text("version"), text("gamedir"), text("gametype"), text("product")]
                }
                Self.note("Steam devolvió \(found.count) servidores (\(data.count) bytes)")
                let probed = Self.probe(found)
                Self.note("respondieron \(probed.filter { !$0.hasSuffix("|-1|0") }.count) de \(probed.count)")
                self.locked { self.rows = probed; self.queryState = 2 }
            } catch {
                Self.note("la lista falló: \(error)")
                self.locked { self.queryState = 3 }
            }
        }
    }

    // like Steam's server browser: ask every server, 32 at a time, for at most 6 s in all
    private static func probe(_ servers: [[String]]) -> [String] {
        final class Results: @unchecked Sendable {
            let lock = NSLock()
            var rows: [String]
            init(_ rows: [String]) { self.rows = rows }
        }
        let results = Results(servers.map { $0.joined(separator: "|") + "|-1|0" })
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 32
        let group = DispatchGroup()
        let deadline = Date().addingTimeInterval(6)
        for (i, server) in servers.enumerated() {
            group.enter()
            queue.addOperation {
                defer { group.leave() }
                guard Date() < deadline else { return }
                var fields = server
                let (ping, password) = ask(&fields)
                let row = fields.joined(separator: "|") + "|\(ping)|\(password)"
                results.lock.lock()
                results.rows[i] = row
                results.lock.unlock()
            }
        }
        _ = group.wait(timeout: .now() + 8)
        queue.cancelAllOperations()
        results.lock.lock()
        defer { results.lock.unlock() }
        return results.rows
    }

    // A2S_INFO on the query port; fills in players and maximum, returns ping (-1: no answer) and password (0/1)
    private static func ask(_ fields: inout [String]) -> (Int, Int) {
        guard fields.count > 6, let address = UDPAddress(fields[0], UInt16(fields[2]) ?? 0) else { return (-1, 0) }
        let fd = socket(AF_INET, datagram, 0)
        guard fd >= 0 else { return (-1, 0) }
        defer { _ = close(fd) }
        var wait = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var to = address.raw
        func send(_ bytes: [UInt8]) {
            _ = withUnsafePointer(to: &to) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        var buffer = [UInt8](repeating: 0, count: 1400)
        func receive() -> Int { recv(fd, &buffer, 1400, 0) }
        let question = [0xFF, 0xFF, 0xFF, 0xFF] as [UInt8] + Array("TSource Engine Query".utf8) + [0]
        let start = Date()
        send(question)
        var n = receive()
        guard n > 0 else { return (-1, 0) }
        let ping = Int(Date().timeIntervalSince(start) * 1000)
        if n >= 9 && buffer[4] == 0x41 {            // a challenge: ask again with it
            send(question + Array(buffer[5..<9]))
            n = receive()
        }
        var password = 0
        if n > 6 && buffer[4] == 0x49 {
            var p = 6
            for _ in 0..<4 {                        // name, map, folder, game
                while p < n && buffer[p] != 0 { p += 1 }
                p += 1
            }
            p += 2                                  // app id
            if p + 6 < n {
                fields[5] = String(buffer[p])
                fields[6] = String(buffer[p + 1])
                password = buffer[p + 5] != 0 ? 1 : 0
            }
        }
        return (ping, password)
    }

    // MARK: joining

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    // every token in use, as ClientAuthList: tokens left (1), the tickets (4: app 4, crc 6, bytes 7), their apps (5)
    private func authList() -> Data {
        locked {
            proto { b in
                b.uint(1, UInt64(tokens.count))
                for t in registered.values {
                    b.message(4) { m in
                        m.fixed64(4, UInt64(app))
                        m.uint(6, UInt64(t.crc))
                        m.bytes(7, t.token)
                    }
                }
                if !registered.isEmpty { b.uint(5, UInt64(app)) }
            }
        }
    }

    private static func word(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }

    // ISteamUser::GetAuthSessionTicket (Raft signs in to PlayFab, its multiplayer service, with it). The game waits
    // for it, like for a server's ticket.
    func sessionTicket() -> Data? { ticket("session", session: true) }

    private static var sequence: UInt32 = 0

    private func makeTicket(_ server: String, session: Bool) async throws -> Data {
        let (cm, app, token) = locked { (self.cm, self.app, tokens.isEmpty ? nil : tokens.removeFirst()) }
        guard let cm, let token else { throw SteamError("sin permisos de conexión") }
        var part = Self.word(token.count) + token
        if session {        // a session header: size 24, 1, type 2, random, time, count
            let count: UInt32 = locked { Self.sequence += 1; return Self.sequence }
            part += Self.word(24) + Self.word(1) + Self.word(2)
            part += Data((0..<8).map { _ in UInt8.random(in: 0...255) })
            part += Self.word(Int(UInt32(truncatingIfNeeded: DispatchTime.now().uptimeNanoseconds))) + Self.word(Int(count))
        }
        let crc = Self.crc32(part)
        locked { registered[server] = (part, crc) }
        let accepted = try await cm.request(Message.authList, authList(), timeout: 10)
        guard accepted.type == Message.authListAck, accepted.body.numberList(1).contains(UInt64(crc)) else {
            throw SteamError("Steam no aceptó el permiso de conexión")
        }
        let owned = try await cm.request(EMsg.appOwnershipTicket, proto { $0.uint(1, UInt64(app)) }, timeout: 10)
        let ticket = owned.body.data(3)
        guard !ticket.isEmpty else { throw SteamError("sin comprobante de compra") }
        return part + Self.word(ticket.count) + ticket
    }

    // what the game sends to the server it is joining. Blocks (a few hundred ms): the game waits for it.
    func ticket(_ server: String, session: Bool = false) -> Data? {
        final class Box: @unchecked Sendable { var value: Data? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                box.value = try await self.makeTicket(server, session: session)
                Self.note("permiso para entrar listo (\(box.value?.count ?? 0) bytes)")
            } catch {
                Self.note("no se pudo pedir el permiso para entrar: \(error)")
            }
            done.signal()
        }
        return done.wait(timeout: .now() + 15) == .success ? box.value : nil
    }

    func cancelTicket(_ server: String) {
        let cm: SteamCM? = locked { registered.removeValue(forKey: server) == nil ? nil : self.cm }
        guard let cm else { return }
        let list = authList()
        Task { try? await cm.send(Message.authList, list) }
    }
}
