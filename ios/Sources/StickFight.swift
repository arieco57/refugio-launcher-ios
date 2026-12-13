// Stick Fight's side of the launcher: answers the calls the game makes (StickFight Recomp/ios/Bridge.cs, same value
// encoding) - what on Android are Java classes. VirtualPad = TouchPad.swift.
import Foundation

enum SFValue {
    case none, bool(Bool), int(Int32), long(Int64), float(Float), string(String), bytes(Data)
    case ints([Int32]), longs([Int64]), floats([Float]), strings([String])

    var asBool: Bool { if case .bool(let v) = self { return v }; return false }
    var asInt: Int32 { if case .int(let v) = self { return v }; return 0 }
    var asLong: Int64 { if case .long(let v) = self { return v }; return 0 }
    var asFloat: Float { if case .float(let v) = self { return v }; return 0 }
    var asString: String { if case .string(let v) = self { return v }; return "" }
    var asData: Data { if case .bytes(let v) = self { return v }; return Data() }

    var encoded: Data {
        var d = Data()
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
        func data(_ v: Data) { put(Int32(v.count)); d.append(v) }
        switch self {
        case .none: break
        case .bool(let v): put(UInt8(1)); put(UInt8(v ? 1 : 0))
        case .int(let v): put(UInt8(2)); put(v)
        case .long(let v): put(UInt8(3)); put(v)
        case .float(let v): put(UInt8(4)); put(v)
        case .string(let v): put(UInt8(5)); data(Data(v.utf8))
        case .bytes(let v): put(UInt8(6)); data(v)
        case .ints(let v): put(UInt8(7)); put(Int32(v.count)); v.forEach { put($0) }
        case .longs(let v): put(UInt8(8)); put(Int32(v.count)); v.forEach { put($0) }
        case .floats(let v): put(UInt8(9)); put(Int32(v.count)); v.forEach { put($0) }
        case .strings(let v): put(UInt8(10)); put(Int32(v.count)); v.forEach { data(Data($0.utf8)) }
        }
        return d
    }

    // the arguments of a call: a count, then the values
    static func arguments(_ d: Data) -> [SFValue] {
        var at = d.startIndex
        func take(_ n: Int) -> Data? {
            guard n >= 0, d.endIndex - at >= n else { return nil }
            defer { at += n }
            return d.subdata(in: at..<at + n)
        }
        func number<T>(_ zero: T) -> T {
            guard let b = take(MemoryLayout<T>.size) else { return zero }
            var v = zero
            _ = withUnsafeMutableBytes(of: &v) { b.copyBytes(to: $0) }
            return v
        }
        var all: [SFValue] = []
        for _ in 0..<Int(number(UInt8(0))) {
            switch number(UInt8(0)) {
            case 1: all.append(.bool(number(UInt8(0)) != 0))
            case 2: all.append(.int(number(Int32(0))))
            case 3: all.append(.long(number(Int64(0))))
            case 4: all.append(.float(number(Float(0))))
            case 5: all.append(.string(String(decoding: take(Int(number(Int32(0)))) ?? Data(), as: UTF8.self)))
            case 6: all.append(.bytes(take(Int(number(Int32(0)))) ?? Data()))
            default: all.append(.none)
            }
        }
        return all
    }
}

enum StickFight {
    typealias Handler = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<UInt8>?, Int32,
                                        UnsafeMutablePointer<Int32>?) -> UnsafeMutablePointer<UInt8>?

    // The Forest talks to the launcher the same way (Forest Recomp/ios/Bridge.cs)
    nonisolated(unsafe) static var forest = false
    nonisolated(unsafe) static var raft = false

    static let handler: Handler = { cls, method, args, length, resultLength in
        guard let cls, let method else { return nil }
        let data = args.map { Data(bytes: $0, count: Int(length)) } ?? Data()
        let reply = StickFight.call(String(cString: cls), String(cString: method), SFValue.arguments(data)).encoded
        guard !reply.isEmpty, let memory = malloc(reply.count)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        reply.copyBytes(to: memory, count: reply.count)
        resultLength?.pointee = Int32(reply.count)
        return memory
    }

    static func call(_ cls: String, _ method: String, _ a: [SFValue]) -> SFValue {
        switch (cls, method) {
        case ("VirtualPad", "configure"):       // The Forest and Raft: its own buttons?, is a menu open?, fade?
            guard a.count >= 3 else { return .none }
            TouchPad.use(raft ? (a[1].asBool ? .raftMenu : a[0].asBool ? .raft : .xbox) : a[0].asBool && !a[1].asBool ? .forest : .xbox)
            TouchPad.autoHide(a[2].asBool)
            return .none
        case ("VirtualPad", "state"):
            Diag.alive()        // asked every frame: the game is running
            return .floats(TouchPad.state())
        case ("VirtualPad", "autoHide"): TouchPad.autoHide(a.first?.asBool ?? true); return .none
        case ("ExternalDisplay", _): return screen(method)
        case ("GameMenu", "take"): return .bool(GameGear.take())
        case ("GameMenu", "shown"):          // the game asks from the main thread
            let open = a.first?.asBool ?? false
            MainActor.assumeIsolated { ExternalScreen.shared.menu(open) }
            return .none
        case ("GameMenu", "phoneMenu"):      // the menu as lines of text, to show on the iPhone while on a TV
            let text = a.first?.asString ?? ""
            MainActor.assumeIsolated { PhoneMenu.show(text) }
            return .none
        case ("GameMenu", "phoneEvent"): return .string(MainActor.assumeIsolated { PhoneMenu.take() })
        case ("VirtualPad", "trackpad"):
            let on = a.first?.asBool ?? false
            MainActor.assumeIsolated { Trackpad.want(on) }
            return .none
        case ("VirtualPad", "pointer"): return .floats(MainActor.assumeIsolated { Trackpad.state() })
        case ("GameMenu", "exit"): exit(0)     // one game per run of the app: leaving it closes the app
        case ("VirtualPad", "show"): TouchPad.show(a.first?.asBool ?? true); return .none
        case ("VirtualPad", "idle"): return .bool(TouchPad.idle)
        case ("VirtualPad", "captureMouse"): GameMouse.start(); return .none
        case ("VirtualPad", "mouse"): return .floats(GameMouse.take())
        case ("SteamLogin", _): return steam(method)
        case ("SteamStats", _):
            let stats = SteamStats.shared, name = a.first?.asString ?? "", value = a.count > 1 ? a[1] : .none
            switch method {
            case "get:ready": return .bool(stats.ready)
            case "has": return .bool(stats.has(name))
            case "getInt": return .int(stats.int(name))
            case "getFloat": return .float(stats.float(name))
            case "setInt": return .bool(stats.set(name, int: value.asInt))
            case "setFloat": return .bool(stats.set(name, float: value.asFloat))
            case "hasAchievement": return .bool(stats.hasAchievement(name))
            case "getAchievement": return .bool(stats.achievement(name))
            case "setAchievement": return .bool(stats.set(name, achieved: a.count > 1 ? value.asBool : true))
            case "store": return .bool(stats.store())
            default: return .none
            }
        case ("RaftFriends", _): return friends(method, a)
        case ("SteamP2P", _): return peers(method, a)
        case ("SteamLobbies", _): return lobbies(method, a)
        case ("SteamServers", _): return servers(method, a)
        case ("SteamVoice", _): return voice(method, a)
        default: return .none
        }
    }

    // The Forest's dedicated servers
    private static func servers(_ method: String, _ a: [SFValue]) -> SFValue {
        let s = SteamServers.shared, text = a.first?.asString ?? ""
        switch method {
        case "query": s.query(text); return .none
        case "get:state": return .int(s.state)
        case "get:servers": return .strings(s.servers)
        case "ticket": return s.ticket(text).map { SFValue.bytes($0) } ?? .none
        case "cancelTicket": s.cancelTicket(text); return .none
        default: return .none
        }
    }

    // The Forest's ISteamUser voice
    private static func voice(_ method: String, _ a: [SFValue]) -> SFValue {
        let v = SteamVoice.shared
        let first = a.first ?? .none, second = a.count > 1 ? a[1] : .none
        switch method {
        case "start": v.start(); return .none
        case "stop": v.stop(); return .none
        case "take": return .bytes(v.take(user: UInt64(bitPattern: first.asLong), room: Int(second.asInt)) ?? Data())
        case "decode": return v.decode(first.asData, wanted: Int(second.asInt)).map { SFValue.bytes($0) } ?? .none
        default: return .none
        }
    }

    // Raft's ISteamFriends and auth ticket
    private static func friends(_ method: String, _ a: [SFValue]) -> SFValue {
        let l = SteamLobbies.shared
        let first = a.first ?? .none, second = a.count > 1 ? a[1] : .none
        let id = UInt64(bitPattern: first.asLong)
        switch method {
        case "list": return .longs(l.friendList())
        case "name": return .string(l.name(id))
        case "avatar": return .int(l.avatar(id))
        case "imageSize": return .ints(l.pictureSize(Int(first.asInt)))
        case "image": return .bytes(l.picturePixels(Int(first.asInt)))
        case "state": return .int(l.state(id))
        case "relationship": return .int(l.relationship(id))
        case "richPresence": return .string(l.richPresence(id, second.asString))
        case "setRichPresence": return .bool(l.setRichPresence(first.asString, second.asString))
        case "clearRichPresence": _ = l.setRichPresence("", ""); return .none
        case "invite": return .bool(l.invite(id, second.asString))
        case "joinable": return .strings(l.joinable())
        case "ticket": return .bytes(SteamServers.shared.sessionTicket() ?? Data())
        default: return .none
        }
    }

    private static func peers(_ method: String, _ a: [SFValue]) -> SFValue {
        let p2p = SteamP2P.shared
        let first = a.first ?? .none
        let peer = UInt64(bitPattern: first.asLong)
        switch method {
        case "send":        // peer, data, length, send type, channel
            guard a.count >= 5 else { return .bool(false) }
            return .bool(p2p.send(peer, Data(a[1].asData.prefix(Int(max(0, a[2].asInt)))), type: a[3].asInt, channel: a[4].asInt))
        case "available": return .int(p2p.available(first.asInt))
        case "read":        // 8 bytes of who sent it, then the data
            guard let (who, data) = p2p.read(first.asInt) else { return .none }
            var packet = Data()
            withUnsafeBytes(of: who.littleEndian) { packet.append(contentsOf: $0) }
            packet.append(data)
            return .bytes(packet)
        case "accept": return .bool(p2p.accept(peer))
        case "close": return .bool(p2p.close(peer: peer))
        case "state": return p2p.state(peer).map { SFValue.ints($0) } ?? .none
        case "nextSessionRequest": return .long(Int64(bitPattern: p2p.nextRequest()))
        case "nextConnectFail":     // who, why (4: timed out)
            return p2p.nextFailure().map { SFValue.longs([Int64(bitPattern: $0), 4]) } ?? .none
        default: return .none
        }
    }

    private static func lobbies(_ method: String, _ a: [SFValue]) -> SFValue {
        let l = SteamLobbies.shared
        let first = a.first ?? .none, second = a.count > 1 ? a[1] : .none
        let id = UInt64(bitPattern: first.asLong)
        func long(_ v: UInt64) -> SFValue { .long(Int64(bitPattern: v)) }
        switch method {
        case "nextEvent": return l.nextEvent().map { SFValue.bytes($0) } ?? .none
        case "create": return .long(l.create(type: first.asInt, max: second.asInt))
        case "join": return .long(l.join(id))
        case "leave": l.leave(id); return .none
        case "distanceFilter": l.distanceFilter(first.asInt); return .none
        case "requestList": return .long(l.requestList(max: first.asInt))
        case "byIndex": return long(l.byIndex(first.asInt))
        case "data": return .string(l.data(id, second.asString))
        case "setData": return .bool(l.setData(id, second.asString, a.count > 2 ? a[2].asString : ""))
        case "setJoinable": return .bool(l.setJoinable(id))
        case "requestData": return .bool(l.requestData(id))
        case "setMemberLimit": return .bool(l.setMemberLimit(id, second.asInt))
        case "memberData":
            return .string(l.memberData(id, UInt64(bitPattern: second.asLong), a.count > 2 ? a[2].asString : ""))
        case "setGameServer":       // lobby, ip, port, server's id
            guard a.count >= 4 else { return .none }
            l.setGameServer(id, ip: UInt32(bitPattern: a[1].asInt), port: UInt32(bitPattern: a[2].asInt), id: UInt64(bitPattern: a[3].asLong))
            return .none
        case "gameServer": return l.gameServer(id).map { SFValue.longs($0) } ?? .none
        case "setType": return .bool(l.setType(id, second.asInt))
        case "memberLimit": return .int(l.memberLimit(id))
        case "owner": return long(l.owner(id))
        case "numMembers": return .int(l.numMembers(id))
        case "member": return long(l.member(id, second.asInt))
        case "name": return .string(l.name(id))
        case "avatar": return .int(l.avatar(id))
        case "imageSize": return .ints(l.pictureSize(Int(first.asInt)))
        case "image": return .bytes(l.picturePixels(Int(first.asInt)))
        case "online": return .strings(l.online())
        case "friends": return .strings(l.playing().map { "\($0.name.replacingOccurrences(of: "|", with: "/"))|\($0.id)|\($0.lobby)" })
        case "joinFriend": l.joinFriend(id, UInt64(bitPattern: second.asLong)); return .none
        default: return .none
        }
    }

    // the game on a TV; the game asks from the main thread
    private static func screen(_ method: String) -> SFValue {
        guard Thread.isMainThread else { return .none }
        return MainActor.assumeIsolated {
            switch method {
            case "start": ExternalScreen.shared.start(); return .none
            case "size": return .ints(ExternalScreen.shared.size)
            default: return .none
            }
        }
    }

    // the launcher's Steam session; the game asks from the main thread
    private static func steam(_ method: String) -> SFValue {
        guard Thread.isMainThread else { return .none }
        return MainActor.assumeIsolated {
            let store = SteamStore.shared
            switch method {
            case "get:loggedIn": return .bool(store.loggedIn)
            case "get:inLauncher": return .bool(true)       // the account is the launcher's: no sign-in in the game
            // Raft's saves are in a folder named after the account, so it must be known before Steam answers
            case "knownSteamId": return .long(Int64(bitPattern: store.knownSteamId))
            case "get:OFFLINE_ID": return .long(76561197960287930)
            case "logout": return .none
            case "get:status": return .string(store.status)
            case "get:steamId": return .long(Int64(bitPattern: store.steamId))
            case "get:personaName": return .string(store.name)
            case "get:ownsGame": return .bool(forest && store.loggedIn && store.ownsForest)
            default: return .none
            }
        }
    }
}
