// Steam's legacy peer-to-peer networking (SendP2PPacket / ReadP2PPacket, what Stick Fight uses for games hosted by
// players), the Android SteamP2P.java in Swift, spoken with Steam's own infrastructure only:
//  - signalling: ClientP2PConnectionInfo messages through the Steam connection (libjingle "valvep2p" candidates)
//  - address discovery: STUN on Valve's hosts
//  - transport: libjingle ICE checks + PseudoTcp, like the Steam client (reverse-engineered against a real one)
// Direct connections only (same network, or through NAT); Valve's relays are another protocol.
import Foundation
#if canImport(Darwin)
import Darwin
private let datagram = SOCK_DGRAM
#else
import Glibc
private let datagram = Int32(SOCK_DGRAM.rawValue)
#endif

// (SteamP2P has a "close" of its own)
private func closeSocket(_ fd: Int32) { _ = close(fd) }

struct UDPAddress: Hashable {
    let ip: UInt32
    let port: UInt16

    init(ip: UInt32, port: UInt16) { self.ip = ip; self.port = port }
    init?(_ text: String, _ port: UInt16) {
        var a = in_addr()
        guard inet_pton(AF_INET, text, &a) == 1 else { return nil }
        self.init(ip: UInt32(bigEndian: a.s_addr), port: port)
    }
    var host: String { "\(ip >> 24).\(ip >> 16 & 255).\(ip >> 8 & 255).\(ip & 255)" }
    var raw: sockaddr_in {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = ip.bigEndian
        return a
    }
}

final class SteamP2P: @unchecked Sendable {
    static let shared = SteamP2P()
    private static let valveStun = UDPAddress("155.133.255.164", 3478)!

    private final class Session {
        struct Candidate { let address: UDPAddress; let ufrag: String }
        let peer: UInt64
        let socket: Int32
        let port: UInt16
        let ufrag = SteamP2P.random(16), password = SteamP2P.random(16)
        let tcp = PTcp()
        var generation: Int64 = -1
        var sentCandidates = false, initiator = false, accepted = false, asked = false, closed = false
        var remote: [Candidate] = []
        var active: UDPAddress?
        var mapped: UDPAddress?                 // our public address, as STUN sees it
        let created = Date()
        var lastReceived = Date()
        var stream = Data()
        var pending: [Data] = []                // to send in the stream once the connection is up
        var held: [(Int32, Data)] = []          // arrived before the game accepted the peer

        init(peer: UInt64, socket: Int32, port: UInt16) { self.peer = peer; self.socket = socket; self.port = port }
    }

    private let lock = NSRecursiveLock()
    private var sessions: [UInt64: Session] = [:]
    private var inbox: [Int32: [(UInt64, Data)]] = [:]
    private var requests: [UInt64] = []
    private var failures: [UInt64] = []
    private var ticking = false
    private var online = false
    // sends one of our candidates to a peer through Steam
    private var signal: (UInt64, Data) -> Void = { _, _ in }
    // sessions we start keep counting up, also across runs: a peer ignores a generation it has already seen
    private var nextGeneration = Int64(Date().timeIntervalSince1970) % 100_000_000

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    func attach(_ signal: @escaping (UInt64, Data) -> Void) {
        locked {
            self.signal = signal
            online = true
            if ticking { return }
            ticking = true
            let thread = Thread { [weak self] in
                var count = 0
                while let self {
                    Thread.sleep(forTimeInterval: 0.25)
                    count += 1
                    self.tick(count)
                }
            }
            thread.start()
        }
    }

    func detach() { locked { online = false } }

    private static func random(_ n: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        return String((0..<n).map { _ in letters.randomElement()! })
    }

    // MARK: sessions

    private func session(_ peer: UInt64, initiate: Bool) -> Session? {
        if let s = sessions[peer] { return s }
        let fd = socket(AF_INET, datagram, 0)
        guard fd >= 0 else { return nil }
        var any = UDPAddress(ip: 0, port: 0).raw
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &any) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { a in
                bind(fd, a, length) == 0 && getsockname(fd, a, &length) == 0
            }
        }
        guard bound else { closeSocket(fd); return nil }
        var wait = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let s = Session(peer: peer, socket: fd, port: UInt16(bigEndian: any.sin_port))
        s.initiator = initiate
        s.accepted = initiate                   // sending to someone is accepting them
        s.tcp.send = { [unowned self, unowned s] packet in self.sendRaw(s, 1, packet) }
        s.tcp.received = { [unowned self, unowned s] data in self.stream(s, data) }
        s.tcp.established = { [unowned s] in
            let waiting = s.pending
            s.pending = []
            waiting.forEach { s.tcp.write($0) }
        }
        sessions[peer] = s
        let thread = Thread { self.receive(s) }
        thread.start()
        transmit(s, stun(1, transaction(), user: nil, mapped: nil), to: Self.valveStun)
        return s
    }

    private func closeSession(_ s: Session, tell: Bool) {
        if s.closed { return }
        if tell, let active = s.active {
            for _ in 0..<3 { transmit(s, Data([0xbe, 0xef, 0xfa, 0xce]), to: active) }
        }
        s.closed = true                          // its thread closes the socket
        if sessions[s.peer] === s { sessions[s.peer] = nil }
    }

    private func transmit(_ s: Session, _ data: Data, to: UDPAddress) {
        if s.closed { return }
        var a = to.raw
        data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(s.socket, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func sendRaw(_ s: Session, _ kind: UInt8, _ payload: Data) {
        guard let active = s.active else { return }
        var d = Data([kind])
        d.append(payload)
        transmit(s, d, to: active)
    }

    private func receive(_ s: Session) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while !locked({ s.closed }) {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(s.socket, &buffer, buffer.count, 0, $0, &length)
                }
            }
            if n <= 0 { continue }
            let data = Array(buffer[0..<Int(n)])
            let address = UDPAddress(ip: UInt32(bigEndian: from.sin_addr.s_addr), port: UInt16(bigEndian: from.sin_port))
            locked { handle(s, data, address) }
        }
        closeSocket(s.socket)
    }

    private func handle(_ s: Session, _ b: [UInt8], _ from: UDPAddress) {
        if s.closed { return }
        s.lastReceived = Date()
        let n = b.count
        if n >= 20 {
            let type = Int(b[0]) << 8 | Int(b[1])
            if (Int(b[2]) << 8 | Int(b[3])) + 20 == n && (type == 1 || type == 0x101 || type == 0x111) {
                stunReceived(s, b, from)
                return
            }
        }
        if n == 4 && b[0] == 0xbe && b[1] == 0xef { closeSession(s, tell: false); return }       // the peer closed
        if s.active == nil { s.active = from }
        if n >= 25 && b[0] == 1 { s.tcp.receive(Data(b[1...])) }
        else if n >= 2 && b[0] == 0 { message(s, Data(b[1...])) }
    }

    // MARK: signalling

    func candidate(from peer: UInt64, _ data: Data) {
        let b = [UInt8](data)
        var at = 0
        func text() -> String {
            let from = at
            while at < b.count, b[at] != 0 { at += 1 }
            let s = String(decoding: b[from..<min(at, b.count)], as: UTF8.self)
            at += 1
            return s
        }
        _ = text()
        let kind = text(), ip = text()
        guard at + 6 <= b.count else { return }
        let port = UInt16(b[at]) << 8 | UInt16(b[at + 1])
        at += 6                                  // port, preference
        let ufrag = text()
        _ = text()
        let type = text()
        _ = text()
        let generation = at + 4 <= b.count ? (0..<4).reduce(Int64(0)) { $0 << 8 | Int64(b[at + $1]) } : 0
        locked {
            guard online, let s = session(peer, initiate: false) else { return }
            if generation != s.generation {      // the peer started over
                s.generation = generation
                s.sentCandidates = false
                s.remote = []
            }
            if kind == "udp" && type != "relay", let address = UDPAddress(ip, port), s.remote.count < 32 {
                s.remote.append(.init(address: address, ufrag: ufrag))
            }
            if !s.initiator && !s.accepted && !s.asked { s.asked = true; requests.append(peer) }
            if !s.sentCandidates { sendCandidates(s) }
        }
    }

    private func encoded(_ s: Session, _ ip: String, _ port: UInt16, _ type: String, _ preference: Float, _ network: String) -> Data {
        var d = Data()
        func text(_ t: String) { d.append(contentsOf: t.utf8); d.append(0) }
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        text("valvep2p"); text("udp"); text(ip)
        put(port); put(preference.bitPattern)
        text(s.ufrag); text(s.password); text(type); text(network)
        put(UInt32(truncatingIfNeeded: max(0, s.generation))); d.append(0)
        return d
    }

    // this device's IPv4 addresses
    private static func interfaces() -> [(name: String, ip: String)] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [(String, String)] = []
        var next = first
        while let i = next {
            next = i.pointee.ifa_next
            guard let a = i.pointee.ifa_addr, Int32(a.pointee.sa_family) == AF_INET else { continue }
            let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if ip >> 24 == 127 || ip >> 16 == 0xA9FE { continue }
            found.append((String(cString: i.pointee.ifa_name), UDPAddress(ip: ip, port: 0).host))
        }
        return found
    }

    private func sendCandidates(_ s: Session) {
        s.sentCandidates = true
        if s.generation < 0 {
            s.generation = s.initiator ? nextGeneration : 0
            if s.initiator { nextGeneration += 1 }
        }
        for i in Self.interfaces() { signal(s.peer, encoded(s, i.ip, s.port, "local", 1.0, i.name)) }
        if let m = s.mapped { signal(s.peer, encoded(s, m.host, m.port, "stun", 0.9, "en0")) }
    }

    // MARK: STUN (RFC 3489 framing, libjingle's ICE)

    private func transaction() -> Data { Data((0..<16).map { _ in UInt8.random(in: 0...255) }) }

    private func stun(_ type: UInt16, _ transaction: Data, user: String?, mapped: UDPAddress?) -> Data {
        var attributes = Data()
        func put<T: FixedWidthInteger>(_ v: T, _ d: inout Data) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        if let m = mapped {
            put(UInt16(1), &attributes); put(UInt16(8), &attributes); attributes.append(0); attributes.append(1)
            put(m.port, &attributes); put(m.ip, &attributes)
        }
        if let user {
            let u = Data(user.utf8)
            put(UInt16(6), &attributes); put(UInt16(u.count), &attributes); attributes.append(u)
            while attributes.count % 4 != 0 { attributes.append(0) }
        }
        var m = Data()
        put(type, &m); put(UInt16(attributes.count), &m)
        m.append(transaction)
        m.append(attributes)
        return m
    }

    private func stunReceived(_ s: Session, _ b: [UInt8], _ from: UDPAddress) {
        let type = Int(b[0]) << 8 | Int(b[1])
        var user: String?, mapped: UDPAddress?
        var at = 20
        while at + 4 <= b.count {
            let attribute = Int(b[at]) << 8 | Int(b[at + 1]), length = Int(b[at + 2]) << 8 | Int(b[at + 3])
            guard at + 4 + length <= b.count else { break }
            if attribute == 6 { user = String(decoding: b[(at + 4)..<(at + 4 + length)], as: UTF8.self) }
            if attribute == 1 && length >= 8 {
                mapped = UDPAddress(ip: (0..<4).reduce(0) { $0 << 8 | UInt32(b[at + 8 + $1]) }, port: UInt16(b[at + 6]) << 8 | UInt16(b[at + 7]))
            }
            at += 4 + (length + 3) & ~3
        }
        if type == 0x101 && from == Self.valveStun, let mapped {
            let had = s.mapped != nil
            s.mapped = mapped
            if !had && s.sentCandidates { signal(s.peer, encoded(s, mapped.host, mapped.port, "stun", 0.9, "en0")) }
            return
        }
        if type == 1 {
            // a check from the peer: maybe from an address it did not tell us
            if let user, user.count == 32, user.hasPrefix(s.ufrag) {
                let theirs = String(user.suffix(16))
                if !s.remote.contains(where: { $0.address == from && $0.ufrag == theirs }) && s.remote.count < 32 {
                    s.remote.append(.init(address: from, ufrag: theirs))
                }
            }
            transmit(s, stun(0x101, Data(b[4..<20]), user: user, mapped: from), to: from)
        } else if type == 0x101 && s.active == nil {
            s.active = from
            if s.initiator { s.tcp.connect() }
        }
    }

    // MARK: messages

    // the reliable stream: [u32 big-endian length][message]...
    private func stream(_ s: Session, _ data: Data) {
        s.stream.append(data)
        var all = [UInt8](s.stream)[...]
        while all.count >= 4 {
            let length = all.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            if length > 1 << 20 { s.stream = Data(); return }
            if all.count - 4 < length { break }
            message(s, Data(all.dropFirst(4).prefix(length)))
            all = all.dropFirst(4 + length)
        }
        s.stream = Data(all)
    }

    // a message: [0] + data (channel 0), or [1][u32 little-endian channel] + data
    private func message(_ s: Session, _ m: Data) {
        let b = [UInt8](m)
        var channel: Int32 = 0, from = 1
        if b.first == 1 && b.count >= 5 {
            channel = Int32(bitPattern: (0..<4).reduce(0) { $0 | UInt32(b[1 + $1]) << (8 * UInt32($1)) })
            from = 5
        } else if b.first != 0 { return }
        let data = Data(b[from...])
        if !s.accepted {
            if s.held.count < 256 { s.held.append((channel, data)) }
            return
        }
        deliver(s.peer, channel, data)
    }

    private func deliver(_ peer: UInt64, _ channel: Int32, _ data: Data) {
        if (inbox[channel]?.count ?? 0) < 4096 { inbox[channel, default: []].append((peer, data)) }
    }

    private func accept(_ s: Session) {
        s.accepted = true
        s.held.forEach { deliver(s.peer, $0.0, $0.1) }
        s.held = []
    }

    private func tick(_ count: Int) {
        locked {
            for s in sessions.values {
                // check the addresses: often while connecting, then every 2 seconds
                if !s.tcp.isUp || count % 8 == 0 {
                    for c in s.remote { transmit(s, stun(1, transaction(), user: c.ufrag + s.ufrag, mapped: nil), to: c.address) }
                }
                s.tcp.tick()
                let timedOut = s.tcp.isUp ? Date().timeIntervalSince(s.lastReceived) > 60 : Date().timeIntervalSince(s.created) > 25
                if timedOut {
                    failures.append(s.peer)
                    closeSession(s, tell: false)
                }
            }
        }
    }

    // MARK: what the game calls

    // type: 0 unreliable, 1 unreliable no delay, 2 reliable, 3 reliable with buffering
    func send(_ peer: UInt64, _ data: Data, type: Int32, channel: Int32) -> Bool {
        locked {
            guard online, let s = session(peer, initiate: true) else { return false }
            var m = Data()
            if channel == 0 { m.append(0) } else {
                m.append(1)
                withUnsafeBytes(of: channel.littleEndian) { m.append(contentsOf: $0) }
            }
            m.append(data)
            var framed = Data()
            withUnsafeBytes(of: UInt32(m.count).bigEndian) { framed.append(contentsOf: $0) }
            framed.append(m)
            if !s.accepted { accept(s) }
            if !s.sentCandidates && s.initiator { sendCandidates(s) }
            if !s.tcp.isUp {
                if s.pending.count < 512 { s.pending.append(framed) }
            } else if type >= 2 {
                s.tcp.write(framed)
            } else {
                sendRaw(s, 0, m)
            }
            return true
        }
    }

    // size of the next packet on a channel, -1 when there is none
    func available(_ channel: Int32) -> Int32 { locked { inbox[channel]?.first.map { Int32($0.1.count) } ?? -1 } }

    func read(_ channel: Int32) -> (UInt64, Data)? {
        locked { inbox[channel]?.isEmpty == false ? inbox[channel]!.removeFirst() : nil }
    }

    func accept(_ peer: UInt64) -> Bool {
        locked {
            guard let s = sessions[peer] else { return false }
            accept(s)
            return true
        }
    }

    func close(peer: UInt64) -> Bool {
        locked {
            guard let s = sessions[peer] else { return false }
            closeSession(s, tell: true)
            return true
        }
    }

    // {active, connecting, error, relay, bytes queued, packets queued, remote ip, remote port}
    func state(_ peer: UInt64) -> [Int32]? {
        locked {
            guard let s = sessions[peer] else { return nil }
            let up: Int32 = s.tcp.isUp ? 1 : 0
            return [up, 1 - up, 0, 0, 0, Int32(s.pending.count), Int32(bitPattern: s.active?.ip ?? 0), Int32(s.active?.port ?? 0)]
        }
    }

    func nextRequest() -> UInt64 { locked { requests.isEmpty ? 0 : requests.removeFirst() } }
    func nextFailure() -> UInt64? { locked { failures.isEmpty ? nil : failures.removeFirst() } }
}
