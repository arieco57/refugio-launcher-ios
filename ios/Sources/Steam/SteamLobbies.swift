// Steam lobbies (ISteamMatchmaking) and friends, for Stick Fight's player-hosted games: the Android
// SteamLobbies.java speaking Steam's messages directly. Results reach the game as Steamworks callbacks: events are
// {callback id, API call handle (0 = not an answer to a call), struct bytes} laid out like Steamworks.NET's Windows
// structs. The game takes the answers of create / join / list as call results, so those carry their handle.
// The Forest (its Android SteamLobbies.java) uses the same, with events without the handle and a few more calls.
import Foundation
import UIKit

private enum Callback {
    static let lobbyEnter: Int32 = 504, lobbyDataUpdate: Int32 = 505, lobbyChatUpdate: Int32 = 506, lobbyMatchList: Int32 = 510,
        lobbyCreated: Int32 = 513, joinRequested: Int32 = 333
}

private enum Rich {
    static let invite: UInt32 = 7005, upload: UInt32 = 7501, request: UInt32 = 7502, info: UInt32 = 7503
}

private enum MMS {
    static let create: UInt32 = 6601, join: UInt32 = 6603, leave: UInt32 = 6605, list: UInt32 = 6607, setData: UInt32 = 6609,
        getData: UInt32 = 6611, lobbyData: UInt32 = 6612, setGameServer: UInt32 = 6617, userJoined: UInt32 = 6619,
        userLeft: UInt32 = 6620
    static let friendsList: UInt32 = 767, requestFriendData: UInt32 = 815
}

// a little-endian struct of a callback
private struct Struct {
    var bytes: [UInt8]
    init(_ size: Int) { bytes = [UInt8](repeating: 0, count: size) }
    mutating func put<T: FixedWidthInteger>(_ at: Int, _ v: T) {
        withUnsafeBytes(of: v.littleEndian) { bytes.replaceSubrange(at..<at + $0.count, with: $0) }
    }
}

final class SteamLobbies: @unchecked Sendable {
    static let shared = SteamLobbies()

    struct Lobby {
        var owner: UInt64 = 0
        var type = 0
        var maxMembers = 0
        var numMembers = 0
        var members: [UInt64] = []
        var data: [String: String] = [:]
        var memberData: [UInt64: [String: String]] = [:]
    }

    private struct Friend {
        var name = ""
        var online = false
        var app = 0
        var state: Int32 = 0       // EPersonaState
        var lobby: UInt64 = 0
        var avatar = ""            // hash of their picture, as hex
    }

    private var pictures: [(hash: String, width: Int, height: Int, rgba: Data)] = []
    private var fetching: Set<String> = []

    private let lock = NSLock()
    private var cm: SteamCM?
    private var me: UInt64 = 0
    private var myName = ""
    private var app: UInt32 = 0
    private var lobbies: [UInt64: Lobby] = [:]
    private var mine: [UInt64: (type: Int, max: Int, data: [String: String])] = [:]     // lobbies we made
    private var list: [UInt64] = []
    private var events: [Data] = []
    private var friendIds: Set<UInt64> = []
    private var people: [UInt64: Friend] = [:]
    private var nextCall: Int64 = 1
    private var distance: Int32 = -1
    private var presence: [UInt64: [String: String]] = [:]    // friends' rich presence (Raft)
    private var myPresence: [(String, String)] = []
    private var presenceAsked = Date.distantPast
    private var gameServers: [UInt64: (ip: UInt32, port: UInt32, id: UInt64)] = [:]

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    func attach(_ cm: SteamCM, app: UInt32, steamId: UInt64) {
        locked { self.cm = cm; self.app = app; me = steamId }
    }

    func setName(_ name: String) { locked { myName = name } }

    func forget() {
        locked { cm = nil; me = 0; lobbies = [:]; mine = [:]; list = []; events = []; friendIds = []; people = [:]; gameServers = [:]; presence = [:]; myPresence = [] }
    }

    // MARK: events for the game

    private func post(_ id: Int32, _ data: Struct, call: Int64 = 0) {
        locked {
            var e = Data()
            withUnsafeBytes(of: id.littleEndian) { e.append(contentsOf: $0) }
            if app != SteamStore.forestApp { withUnsafeBytes(of: call.littleEndian) { e.append(contentsOf: $0) } }
            e.append(contentsOf: data.bytes)
            if events.count < 512 { events.append(e) }
        }
    }

    private func postEnter(_ lobby: UInt64, _ response: Int32, call: Int64 = 0) {
        var s = Struct(24)
        s.put(0, lobby); s.put(16, response)
        post(Callback.lobbyEnter, s, call: call)
    }

    private func postDataUpdate(_ lobby: UInt64, _ ok: Bool) {
        var s = Struct(24)
        s.put(0, lobby); s.put(8, lobby); s.put(16, UInt8(ok ? 1 : 0))
        post(Callback.lobbyDataUpdate, s)
    }

    private func postChat(_ lobby: UInt64, _ user: UInt64, _ change: Int32) {
        var s = Struct(32)
        s.put(0, lobby); s.put(8, user); s.put(16, user); s.put(24, change)
        post(Callback.lobbyChatUpdate, s)
    }

    func nextEvent() -> Data? { locked { events.isEmpty ? nil : events.removeFirst() } }

    // MARK: what arrives from Steam

    // data of a lobby or member: a list of pairs, or the older binary format
    private static func metadata(_ pairs: [Proto], _ old: Data) -> [String: String] {
        var all: [String: String] = [:]
        if pairs.isEmpty {
            for (key, node) in BinaryKeyValues.read(old).values.first?.children ?? [:] { all[key] = node.text }
        } else {
            for p in pairs where p.has(1) { all[p.string(1)] = p.string(2) }
        }
        return all
    }

    private func lobbyData(_ body: Proto) -> UInt64 {
        let id = body.uint(2)
        locked {
            var l = lobbies[id] ?? Lobby()
            l.numMembers = body.int(3)
            l.maxMembers = body.int(4)
            l.type = body.int(5)
            l.owner = body.uint(7)
            let members = body.messages(9)
            if !members.isEmpty {
                l.members = members.map { $0.uint(1) }
                for m in members where !m.string(2).isEmpty { people[m.uint(1), default: Friend()].name = m.string(2) }
                for m in members where m.has(3) { l.memberData[m.uint(1)] = Self.metadata([], m.data(3)) }
            }
            l.data = Self.metadata(body.messages(12), body.data(8))
            lobbies[id] = l
        }
        return id
    }

    func receive(_ message: SteamMessage) {
        let body = message.body
        switch message.type {
        case MMS.lobbyData:
            guard body.int(1) == Int(locked { app }) else { return }
            postDataUpdate(lobbyData(body), true)
        case MMS.userJoined, MMS.userLeft:
            let id = body.uint(2), user = body.uint(3), joined = message.type == MMS.userJoined
            let known: Bool = locked {
                if !body.string(4).isEmpty { people[user, default: Friend()].name = body.string(4) }
                guard var l = lobbies[id], !l.members.isEmpty, l.members.contains(user) != joined else { return false }
                if joined { l.members.append(user) } else { l.members.removeAll { $0 == user } }
                l.numMembers = l.members.count
                lobbies[id] = l
                return true
            }
            if known { postChat(id, user, joined ? 1 : 2) }
        case MMS.friendsList:
            let ids: [UInt64] = locked {
                var added: [UInt64] = []
                for f in body.messages(2) {
                    let id = f.uint(1)
                    // relationship 3 = friend (people only: groups have another kind of id)
                    if f.int(2) == 3 && id >> 52 & 0xF == 1 { friendIds.insert(id); added.append(id) } else { friendIds.remove(id) }
                }
                return added
            }
            if !ids.isEmpty, let cm = locked({ cm }) {
                // ask what they are doing: status, name, presence, game
                Task {
                    try? await cm.send(MMS.requestFriendData, proto { b in
                        b.uint(1, 1 | 2 | 16 | 64 | 256 | 512)
                        for id in ids.prefix(500) { b.fixed64(2, id) }
                    })
                }
            }
        case Rich.info:
            locked {
                for r in body.messages(1) {
                    var values: [String: String] = [:]
                    for (key, node) in BinaryKeyValues.read(r.data(2)).values.first?.children ?? [:] { values[key] = node.text }
                    presence[r.uint(1)] = values
                }
            }
        case EMsg.personaState:
            let hasStatus = body.int(1) & 1 != 0
            var raft: [UInt64] = []
            locked {
                for f in body.messages(2) {
                    var p = people[f.uint(1)] ?? Friend()
                    if !f.string(15).isEmpty { p.name = f.string(15) }
                    let hash = f.data(31)
                    if hash.contains(where: { $0 != 0 }) {
                        p.avatar = hash.map { String(format: "%02x", $0) }.joined()
                    }
                    // partial updates carry no game: only the ones with the status say what someone is doing
                    if hasStatus {
                        p.online = f.int(2) != 0
                        p.state = Int32(truncatingIfNeeded: f.int(2))
                        p.app = f.int(3) != 0 ? f.int(3) : Int(f.uint(56) & 0xFFFFFF)
                        p.lobby = f.uint(73)
                    }
                    people[f.uint(1)] = p
                    if hasStatus && app == SteamStore.raftApp && p.app == Int(app) && f.uint(1) != me { raft.append(f.uint(1)) }
                    else if hasStatus { presence[f.uint(1)] = nil }
                }
            }
            askPresence(raft)
        default:
            break
        }
    }

    // MARK: ISteamMatchmaking

    private func newCall() -> (Int64, SteamCM?, UInt32, String) {
        locked {
            let call = nextCall
            nextCall += 1
            return (call, cm, app, myName)
        }
    }

    func create(type: Int32, max: Int32) -> Int64 {
        let (call, cm, app, name) = newCall()
        Task {
            var result: Int32 = 2, lobby: UInt64 = 0
            if let cm, let r = try? await cm.request(MMS.create, proto({ b in
                b.uint(1, UInt64(app))
                b.uint(2, UInt64(Swift.max(0, max)))
                b.uint(3, UInt64(Swift.max(0, type)))
                b.uint(4, 0)
                b.uint(5, UInt64(cm.cell))
                if cm.publicIP != 0 { b.message(9) { $0.fixed32(1, cm.publicIP) } }
                b.string(8, name)
            }), app: app) {
                result = Int32(truncatingIfNeeded: r.body.uint(3))
                lobby = r.body.uint(2)
            }
            if result == 1 {
                locked {
                    mine[lobby] = (Int(type), Int(max), [:])
                    lobbies[lobby] = Lobby(owner: me, type: Int(type), maxMembers: Int(max), numMembers: 1, members: [me])
                }
            }
            var s = Struct(16)
            s.put(0, result); s.put(8, lobby)
            post(Callback.lobbyCreated, s, call: call)
            if result == 1 { postEnter(lobby, 1); postDataUpdate(lobby, true) }
        }
        return call
    }

    func join(_ lobby: UInt64) -> Int64 {
        let (call, cm, app, name) = newCall()
        Task {
            var response: Int32 = 5          // error
            var joined = false
            if let cm, let r = try? await cm.request(MMS.join, proto({ b in
                b.uint(1, UInt64(app))
                b.fixed64(2, lobby)
                b.string(3, name)
            }), app: app) {
                let body = r.body
                response = Int32(truncatingIfNeeded: body.uint(3))
                if body.has(2) {
                    joined = true
                    locked {
                        let members = body.messages(9)
                        lobbies[lobby] = Lobby(owner: body.uint(7), type: body.int(5), maxMembers: body.int(4), numMembers: members.count,
                                               members: members.map { $0.uint(1) }, data: Self.metadata(body.messages(10), body.data(8)))
                        for m in members where !m.string(2).isEmpty { people[m.uint(1), default: Friend()].name = m.string(2) }
                        for m in members where m.has(3) { lobbies[lobby]?.memberData[m.uint(1)] = Self.metadata([], m.data(3)) }
                    }
                }
            }
            postEnter(lobby, response, call: call)
            postDataUpdate(lobby, joined)
        }
        return call
    }

    func leave(_ lobby: UInt64) {
        let (cm, app) = locked { () -> (SteamCM?, UInt32) in
            mine[lobby] = nil
            lobbies[lobby]?.members = []
            return (self.cm, self.app)
        }
        Task { try? await cm?.send(MMS.leave, proto { $0.uint(1, UInt64(app)); $0.fixed64(2, lobby) }, app: app) }
    }

    func distanceFilter(_ value: Int32) { locked { distance = value } }

    func requestList(max: Int32) -> Int64 {
        let (call, cm, app, _) = newCall()
        let wanted: Int32 = locked { defer { distance = -1 }; return distance }
        Task {
            var found: [UInt64] = []
            for attempt in 0..<3 {
                if let cm, let r = try? await cm.request(MMS.list, proto({ b in
                    b.uint(1, UInt64(app))
                    b.uint(3, UInt64(Swift.max(1, max)))
                    b.uint(4, UInt64(cm.cell))
                    if wanted >= 0 {
                        b.message(6) { f in f.string(1, ""); f.string(2, String(wanted)); f.uint(3, 0); f.uint(4, 4) }
                    }
                    if cm.publicIP != 0 { b.message(7) { $0.fixed32(1, cm.publicIP) } }
                }), app: app, timeout: 15) {
                    locked {
                        for l in r.body.messages(4) {
                            let id = l.uint(1)
                            var known = lobbies[id] ?? Lobby()
                            known.maxMembers = l.int(2)
                            known.type = l.int(3)
                            known.numMembers = l.int(6)
                            known.data = Self.metadata(l.messages(11), l.data(5))
                            lobbies[id] = known
                            found.append(id)
                        }
                    }
                    break
                }
                if attempt < 2 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            }
            locked { list = found }
            var s = Struct(4)
            s.put(0, Int32(found.count))
            post(Callback.lobbyMatchList, s, call: call)
        }
        return call
    }

    func byIndex(_ i: Int32) -> UInt64 { locked { i >= 0 && Int(i) < list.count ? list[Int(i)] : 0 } }

    func data(_ lobby: UInt64, _ key: String) -> String { locked { mine[lobby]?.data[key] ?? lobbies[lobby]?.data[key] ?? "" } }

    private func change(_ lobby: UInt64, _ edit: (inout (type: Int, max: Int, data: [String: String])) -> Void) -> Bool {
        let pending: (SteamCM?, UInt32, Data)? = locked {
            guard var m = mine[lobby] else { return nil }
            edit(&m)
            mine[lobby] = m
            let body = proto { b in
                b.uint(1, UInt64(app))
                b.fixed64(2, lobby)
                b.fixed64(3, 0)
                b.uint(4, UInt64(Swift.max(0, m.max)))
                b.uint(5, UInt64(Swift.max(0, m.type)))
                b.uint(6, 0)
                for (key, value) in m.data { b.message(9) { p in p.string(1, key); p.string(2, value) } }
            }
            return (cm, app, body)
        }
        guard let (cm, app, body) = pending else { return false }
        Task { try? await cm?.send(MMS.setData, body, app: app) }
        return true
    }

    func setData(_ lobby: UInt64, _ key: String, _ value: String) -> Bool { change(lobby) { $0.data[key] = value } }
    // (Steam closes a lobby to new players by its flags; like on Android the data is just sent again)
    func setJoinable(_ lobby: UInt64) -> Bool { change(lobby) { _ in } }
    func setType(_ lobby: UInt64, _ type: Int32) -> Bool { change(lobby) { $0.type = Int(type) } }

    func memberLimit(_ lobby: UInt64) -> Int32 { locked { Int32(mine[lobby]?.max ?? lobbies[lobby]?.maxMembers ?? 0) } }
    func owner(_ lobby: UInt64) -> UInt64 { locked { mine[lobby] != nil ? me : lobbies[lobby]?.owner ?? 0 } }
    func numMembers(_ lobby: UInt64) -> Int32 {
        locked {
            guard let l = lobbies[lobby] else { return mine[lobby] != nil ? 1 : 0 }
            return Int32(Swift.max(l.numMembers, l.members.count))
        }
    }
    func member(_ lobby: UInt64, _ i: Int32) -> UInt64 {
        locked {
            if let m = lobbies[lobby]?.members, i >= 0, Int(i) < m.count { return m[Int(i)] }
            return i == 0 && mine[lobby] != nil ? me : 0
        }
    }

    // MARK: The Forest's extra calls

    func requestData(_ lobby: UInt64) -> Bool {
        let (cm, app) = locked { (self.cm, self.app) }
        Task {
            if let cm, let r = try? await cm.request(MMS.getData, proto({ $0.uint(1, UInt64(app)); $0.fixed64(2, lobby) }), app: app, timeout: 10),
               r.type == MMS.lobbyData {
                _ = lobbyData(r.body)
            }
            postDataUpdate(lobby, locked { lobbies[lobby] != nil })
        }
        return true
    }

    func setMemberLimit(_ lobby: UInt64, _ max: Int32) -> Bool { change(lobby) { $0.max = Int(max) } }

    func memberData(_ lobby: UInt64, _ user: UInt64, _ key: String) -> String { locked { lobbies[lobby]?.memberData[user]?[key] ?? "" } }

    func setGameServer(_ lobby: UInt64, ip: UInt32, port: UInt32, id: UInt64) {
        let (cm, app) = locked { () -> (SteamCM?, UInt32) in
            gameServers[lobby] = (ip, port, id)
            return (self.cm, self.app)
        }
        Task {
            try? await cm?.send(MMS.setGameServer, proto { b in
                b.uint(1, UInt64(app))
                b.fixed64(2, lobby)
                b.uint(3, UInt64(ip))
                b.uint(4, UInt64(port))
                b.fixed64(5, id)
            }, app: app)
        }
    }

    // {ip, port, steam id}; for others' lobbies the host (owner) is the server (The Forest sets itself as game server)
    func gameServer(_ lobby: UInt64) -> [Int64]? {
        let set: [Int64]? = locked {
            if let g = gameServers[lobby] { return [Int64(g.ip), Int64(g.port), Int64(bitPattern: g.id)] }
            if let text = lobbies[lobby]?.data["__gameserverSteamID"], let id = Int64(text) { return [0, 0, id] }
            return nil
        }
        if let set { return set }
        let host = owner(lobby)
        return host == 0 ? nil : [0, 0, Int64(bitPattern: host)]
    }

    // MARK: friends

    func name(_ id: UInt64) -> String { locked { people[id]?.name ?? "" } }

    // ISteamFriends' picture handle: 0 none, -1 on its way, otherwise what pictureSize and picturePixels take
    func avatar(_ id: UInt64) -> Int32 {
        let (hash, handle): (String, Int32) = locked {
            let hash = people[id]?.avatar ?? ""
            if hash.isEmpty { return ("", 0) }
            if let n = pictures.firstIndex(where: { $0.hash == hash }) { return (hash, Int32(n + 1)) }
            return (hash, -1)
        }
        if handle == -1 { fetchAvatar(hash) }
        return handle
    }

    func pictureSize(_ handle: Int) -> [Int32] {
        locked { handle > 0 && handle <= pictures.count ? [Int32(pictures[handle - 1].width), Int32(pictures[handle - 1].height)] : [0, 0] }
    }

    func picturePixels(_ handle: Int) -> Data {
        locked { handle > 0 && handle <= pictures.count ? pictures[handle - 1].rgba : Data() }
    }

    // Steam's 64 by 64 picture, decoded to RGBA rows from the top
    private func fetchAvatar(_ hash: String) {
        guard locked({ fetching.insert(hash).inserted }),
              let url = URL(string: "https://avatars.steamstatic.com/\(hash)_medium.jpg") else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data, let image = UIImage(data: data)?.cgImage else {
                _ = self.locked { self.fetching.remove(hash) }
                return
            }
            let width = image.width, height = image.height
            var rgba = Data(count: width * height * 4)
            rgba.withUnsafeMutableBytes { bytes in
                CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            self.locked { self.pictures.append((hash, width, height, rgba)) }
        }.resume()
    }

    // names of the friends who are connected
    func online() -> [String] {
        locked {
            friendIds.compactMap { id in people[id].flatMap { $0.online && id != me ? ($0.name.isEmpty ? String(id) : $0.name) : nil } }
                .sorted { $0.lowercased() < $1.lowercased() }
        }
    }

    // friends playing this game: "name|friend id|lobby id"
    func playing() -> [(name: String, id: UInt64, lobby: UInt64)] {
        locked {
            friendIds.compactMap { id in
                guard let p = people[id], p.online, p.app == Int(app), id != me else { return nil }
                return (p.name.isEmpty ? String(id) : p.name, id, p.lobby)
            }.sorted { $0.name < $1.name }
        }
    }

    // MARK: Raft: it asks ISteamFriends itself, and joins friends by their rich presence (Android RaftFriends.java)

    func friendList() -> [Int64] { locked { friendIds.map { Int64(bitPattern: $0) } } }
    func state(_ id: UInt64) -> Int32 { locked { people[id]?.state ?? 0 } }
    func relationship(_ id: UInt64) -> Int32 { locked { friendIds.contains(id) ? 3 : 0 } }
    func richPresence(_ id: UInt64, _ key: String) -> String { locked { presence[id]?[key] ?? "" } }

    private func askPresence(_ ids: [UInt64]) {
        let (cm, app) = locked { (self.cm, self.app) }
        guard let cm, !ids.isEmpty else { return }
        Task { try? await cm.send(Rich.request, proto { b in for id in ids { b.fixed64(1, id) } }, app: app) }
    }

    // friends in Raft, as "steamid\tname\tconnect" (connect is empty unless they host a world friends can join);
    // their presence is asked again every few seconds
    func joinable() -> [String] {
        let inGame = playing().map { $0.id }
        let again: Bool = locked {
            guard Date().timeIntervalSince(presenceAsked) > 5 else { return false }
            presenceAsked = Date()
            return true
        }
        if again { askPresence(inGame) }
        return inGame.map { "\($0)\t\(name($0).replacingOccurrences(of: "\t", with: " "))\t\(richPresence($0, "connect"))" }
    }

    // an empty value removes the key; an empty key clears everything
    func setRichPresence(_ key: String, _ value: String) -> Bool {
        let (cm, app, data) = locked { () -> (SteamCM?, UInt32, Data) in
            myPresence.removeAll { key.isEmpty || $0.0 == key }
            if !key.isEmpty && !value.isEmpty { myPresence.append((key, value)) }
            // Steam's binary key/value format: "RP" { string key = value ... }
            var kv = Data([0]) + Data("RP".utf8) + Data([0])
            for (k, v) in myPresence { kv += Data([1]) + Data(k.utf8) + Data([0]) + Data(v.utf8) + Data([0]) }
            kv += Data([8, 8])
            return (self.cm, self.app, kv)
        }
        guard let cm else { return false }
        Task { try? await cm.send(Rich.upload, proto { $0.bytes(1, data) }, app: app) }
        return true
    }

    func invite(_ friend: UInt64, _ connect: String) -> Bool {
        let (cm, app, me) = locked { (self.cm, self.app, self.me) }
        guard let cm else { return false }
        Task {
            try? await cm.send(Rich.invite, proto { b in
                b.fixed64(1, friend)
                b.fixed64(2, me)
                b.string(3, connect)
            }, app: app)
        }
        return true
    }

    func joinFriend(_ friend: UInt64, _ lobby: UInt64) {
        var s = Struct(16)
        s.put(0, lobby); s.put(8, friend)
        post(Callback.joinRequested, s)
    }
}
