// A connection to one of Steam's "CM" servers over a WebSocket, speaking the client protocol: protobuf messages with
// a header, requests matched to answers by job id. (What JavaSteam does on Android.)
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum EMsg {
    static let multi: UInt32 = 1
    static let serviceMethodResponse: UInt32 = 147
    static let serviceMethodCallFromClient: UInt32 = 151
    static let heartBeat: UInt32 = 703
    static let changeStatus: UInt32 = 716
    static let logOnResponse: UInt32 = 751
    static let loggedOff: UInt32 = 757
    static let personaState: UInt32 = 766
    static let accountInfo: UInt32 = 768
    static let p2pConnectionInfo: UInt32 = 5434
    static let appOwnershipTicket: UInt32 = 857
    static let appOwnershipTicketResponse: UInt32 = 858
    static let depotKey: UInt32 = 5438
    static let depotKeyResponse: UInt32 = 5439
    static let logOn: UInt32 = 5514
    static let productInfo: UInt32 = 8903
    static let productInfoResponse: UInt32 = 8904
    static let accessTokens: UInt32 = 8905
    static let accessTokensResponse: UInt32 = 8906
    static let serviceMethodNonAuthed: UInt32 = 9804
    static let hello: UInt32 = 9805
}

struct SteamError: Error, CustomStringConvertible {
    let description: String
    let result: Int           // Steam's EResult, 0 when it is not Steam's answer
    init(_ description: String, _ result: Int = 0) { self.description = description; self.result = result }
}

struct SteamMessage {
    let type: UInt32
    let header: Proto
    let body: Proto
    let raw: Data             // the body's bytes
}

private let protocolVersion: UInt64 = 65580

actor SteamCM {
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var waiting: [UInt64: CheckedContinuation<SteamMessage, Error>] = [:]
    private var expecting: [UInt32: CheckedContinuation<SteamMessage, Error>] = [:]
    private var nextJob: UInt64 = 1
    private var steamId: UInt64 = 0
    private var sessionId: Int = 0
    // from the logon answer, for matchmaking: where Steam thinks we are
    nonisolated(unsafe) private(set) var cell: UInt32 = 0
    nonisolated(unsafe) private(set) var publicIP: UInt32 = 0
    private var heartbeat: Task<Void, Never>?
    private(set) var connected = false
    private var listener: (@Sendable (SteamMessage) -> Void)?
    private var onClose: (@Sendable () -> Void)?

    // what arrives on its own (account name, friends, lobbies)
    func listen(_ l: @escaping @Sendable (SteamMessage) -> Void, closed: @escaping @Sendable () -> Void) {
        listener = l
        onClose = closed
    }

    static func servers() async throws -> [String] {
        let url = URL(string: "https://api.steampowered.com/ISteamDirectory/GetCMListForConnect/v1/?cellid=0&cmtype=websockets")!
        let data = try await SteamHTTP.get(url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let list = (json?["response"] as? [String: Any])?["serverlist"] as? [[String: Any]] ?? []
        let found = list.compactMap { $0["endpoint"] as? String }
        guard !found.isEmpty else { throw SteamError("Steam no dio ningún servidor") }
        return found
    }

    func connect() async throws {
        var last: Error = SteamError("No se pudo conectar con Steam")
        for server in try await Self.servers().prefix(6) {
            do {
                try await open(server)
                return
            } catch {
                last = error
                close()
            }
        }
        throw last
    }

    private func open(_ server: String) async throws {
        let session = URLSession(configuration: .default)
        let socket = session.webSocketTask(with: URL(string: "wss://\(server)/cmsocket/")!)
        socket.maximumMessageSize = 16 << 20
        self.session = session
        self.socket = socket
        socket.resume()
        try await socket.send(.data(frame(EMsg.hello, header: Data(), body: proto { $0.uint(1, protocolVersion) })))
        connected = true
        receive(socket)
    }

    private func receive(_ socket: URLSessionWebSocketTask) {
        Task {
            while self.socket === socket {
                do {
                    if case .data(let d) = try await socket.receive() { self.handle(d) }
                } catch {
                    if self.socket === socket { self.close(error) }
                }
            }
        }
    }

    // why: what broke the connection, for the error on screen
    func close(_ why: Error? = nil) {
        let was = connected
        connected = false
        heartbeat?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
        steamId = 0
        sessionId = 0
        let error = SteamError("Se cortó la conexión con Steam" + (why.map { " (\($0.localizedDescription))" } ?? ""))
        waiting.values.forEach { $0.resume(throwing: error) }
        expecting.values.forEach { $0.resume(throwing: error) }
        waiting = [:]
        expecting = [:]
        if was { onClose?() }
    }

    private func frame(_ type: UInt32, header: Data, body: Data) -> Data {
        var d = Data()
        withUnsafeBytes(of: (type | 0x8000_0000).littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { d.append(contentsOf: $0) }
        d.append(header)
        d.append(body)
        return d
    }

    private func header(job: UInt64, name: String?, app: UInt32?, steamId id: UInt64? = nil) -> Data {
        proto { h in
            h.fixed64(1, id ?? steamId)
            h.uint(2, UInt64(truncatingIfNeeded: sessionId))
            if let app { h.uint(3, UInt64(app)) }
            h.fixed64(10, job)
            if let name { h.string(12, name) }
        }
    }

    func send(_ type: UInt32, _ body: Data, app: UInt32? = nil) async throws {
        guard let socket else { throw SteamError("Sin conexión a Steam") }
        try await socket.send(.data(frame(type, header: header(job: UInt64.max, name: nil, app: app), body: body)))
    }

    // a message whose answer carries the same job id
    func request(_ type: UInt32, _ body: Data, name: String? = nil, app: UInt32? = nil, timeout: Double = 30) async throws -> SteamMessage {
        guard let socket else { throw SteamError("Sin conexión a Steam") }
        let job = nextJob
        nextJob += 1
        let data = frame(type, header: header(job: job, name: name, app: app), body: body)
        let limit = Task {
            try await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
            self.expire(job)
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { c in
            waiting[job] = c
            Task {
                do { try await socket.send(.data(data)) } catch { self.fail(job, error) }
            }
        }
    }

    private func expire(_ job: UInt64) { fail(job, SteamError("Steam no contestó a tiempo")) }
    private func fail(_ job: UInt64, _ error: Error) { waiting.removeValue(forKey: job)?.resume(throwing: error) }

    // a "unified" service call, e.g. "Authentication.PollAuthSessionStatus#1"
    func call(_ method: String, _ body: Data, timeout: Double = 30) async throws -> Proto {
        let answer = try await request(steamId == 0 ? EMsg.serviceMethodNonAuthed : EMsg.serviceMethodCallFromClient, body, name: method,
                                       timeout: timeout)
        let result = answer.header.has(13) ? answer.header.int(13) : 1
        guard result == 1 else {
            throw SteamError(answer.header.string(14).isEmpty ? "Steam respondió \(result)" : answer.header.string(14), result)
        }
        return answer.body
    }

    // name + refresh token of a signed-in account, or neither for an anonymous session
    func logOn(account: String?, token: String?) async throws -> UInt64 {
        guard let socket else { throw SteamError("Sin conexión a Steam") }
        // individual (or anonymous) account, public universe, before Steam assigns the number
        let blank: UInt64 = account == nil ? 0x01A0_0000_0000_0000 : 0x0110_0001_0000_0000
        let body = proto { b in
            b.uint(1, protocolVersion)
            b.string(6, "spanish")
            b.uint(7, UInt64(bitPattern: -203))      // OS type: iOS
            if let account, let token {
                b.bool(8, true)
                b.string(50, account)
                b.string(108, token)
            }
            b.string(96, "Refugio (iPhone)")
            b.bool(102, true)
        }
        let data = frame(EMsg.logOn, header: header(job: UInt64.max, name: nil, app: nil, steamId: blank), body: body)
        let limit = Task {
            try await Task.sleep(nanoseconds: 30_000_000_000)
            self.expecting.removeValue(forKey: EMsg.logOnResponse)?.resume(throwing: SteamError("Steam no contestó a tiempo"))
        }
        defer { limit.cancel() }
        let answer: SteamMessage = try await withCheckedThrowingContinuation { c in
            expecting[EMsg.logOnResponse] = c
            Task {
                do { try await socket.send(.data(data)) } catch {
                    self.expecting.removeValue(forKey: EMsg.logOnResponse)?.resume(throwing: error)
                }
            }
        }
        let result = answer.body.int(1)
        guard result == 1 else { throw SteamError("Steam rechazó el inicio de sesión (\(result))", result) }
        steamId = answer.header.uint(1)
        sessionId = answer.header.int(2)
        cell = UInt32(truncatingIfNeeded: answer.body.uint(7))
        publicIP = UInt32(truncatingIfNeeded: answer.body.message(15).uint(1))
        let seconds = max(answer.body.int(3), 9)
        heartbeat = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                try? await self.send(EMsg.heartBeat, Data())
            }
        }
        return steamId
    }

    private func handle(_ d: Data) {
        let bytes = [UInt8](d)
        guard bytes.count >= 8 else { return }
        func word(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(bytes[at + $1]) << (8 * UInt32($1)) } }
        let first = word(0), length = Int(word(4))
        guard first & 0x8000_0000 != 0, length >= 0, 8 + length <= bytes.count else { return }
        let type = first & 0x7fff_ffff
        let header = Proto(Data(bytes[8..<8 + length]))
        let raw = Data(bytes[(8 + length)...])
        let body = Proto(raw)
        if type == EMsg.multi {
            // several messages in one, usually gzipped: each preceded by its length
            var all = body.data(2)
            if body.uint(1) > 0 {
                guard let plain = SteamBytes.gunzip(all, size: body.int(1)) else { return }
                all = plain
            }
            let list = [UInt8](all)
            var i = 0
            while i + 4 <= list.count {
                let n = (0..<4).reduce(0) { $0 | Int(list[i + $1]) << (8 * $1) }
                i += 4
                guard n > 0, i + n <= list.count else { break }
                handle(Data(list[i..<i + n]))
                i += n
            }
            return
        }
        let message = SteamMessage(type: type, header: header, body: body, raw: raw)
        let job = header.has(11) ? header.uint(11) : UInt64.max
        if job != UInt64.max, let c = waiting.removeValue(forKey: job) { c.resume(returning: message) }
        else if let c = expecting.removeValue(forKey: type) { c.resume(returning: message) }
        else {
            if type == EMsg.loggedOff { close() }
            listener?(message)
        }
    }
}

enum SteamHTTP {
    // for the game's files: more connections per server than usual, and nothing kept in a cache
    static let content: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 8
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    static func get(_ url: URL, timeout: Double = 30, session: URLSession = .shared) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Valve/Steam HTTP Client 1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw SteamError("HTTP \(status)") }
        return data
    }
}
