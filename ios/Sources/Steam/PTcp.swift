// Minimal libjingle PseudoTcp, the old variant Steam's legacy P2P uses (24-byte header, connect without options,
// 60 KB window): enough for a reliable byte stream with one peer. (Port of the Android PTcp.java.)
// Not thread safe: SteamP2P calls it under its own lock.
import Foundation

final class PTcp {
    private static let ctl: UInt8 = 2, rst: UInt8 = 4, header = 24, window: UInt16 = 0xF000, segment = 1100

    private struct Sent {
        let seq: UInt32
        let data: Data
        let flags: UInt8
        var at: UInt32
    }

    var send: (Data) -> Void = { _ in }
    var received: (Data) -> Void = { _ in }
    var established: () -> Void = {}
    private(set) var isUp = false
    private var sndNxt: UInt32 = 0, sndUna: UInt32 = 0, rcvNxt: UInt32 = 0, tsRecent: UInt32 = 0
    private var connectSent = false, connectReceived = false
    private var unacked: [Sent] = []
    private var early: [UInt32: Data] = [:]        // arrived before what comes before it
    private let start = Date()

    private func now() -> UInt32 { UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince(start) * 1000)) &+ 1 }

    // sequence numbers wrap around: a is at or after b
    private static func reached(_ a: UInt32, _ b: UInt32) -> Bool { Int32(bitPattern: a &- b) >= 0 }

    private func packet(_ seq: UInt32, _ flags: UInt8, _ data: Data) {
        var p = Data(capacity: Self.header + data.count)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { p.append(contentsOf: $0) } }
        put(UInt32(0)); put(seq); put(rcvNxt); put(UInt8(0)); put(flags); put(Self.window); put(now()); put(tsRecent)
        p.append(data)
        send(p)
    }

    private func queue(_ flags: UInt8, _ data: Data) {
        let seq = sndNxt
        sndNxt &+= UInt32(data.count)
        unacked.append(Sent(seq: seq, data: data, flags: flags, at: now()))
        packet(seq, flags, data)
    }

    func connect() {
        if connectSent { return }
        connectSent = true
        queue(Self.ctl, Data([0]))
    }

    func write(_ data: Data) {
        let bytes = [UInt8](data)
        var at = 0
        while at < bytes.count {
            let end = min(bytes.count, at + Self.segment)
            queue(0, Data(bytes[at..<end]))
            at = end
        }
    }

    func receive(_ p: Data) {
        let b = [UInt8](p)
        guard b.count >= Self.header else { return }
        func word(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 << 8 | UInt32(b[at + $1]) } }
        let seq = word(4), ack = word(8), flags = b[13], stamp = word(16)
        let data = Data(b[Self.header...])
        if flags & Self.rst != 0 { isUp = false; return }
        if flags & Self.ctl != 0 {
            if data.first == 0 {
                if !connectReceived { connectReceived = true; rcvNxt = seq &+ 1 }
                connect()
            }
        } else if !data.isEmpty {
            if seq == rcvNxt {
                deliver(data)
                while let next = early.removeValue(forKey: rcvNxt) { deliver(next) }
            } else if Self.reached(seq, rcvNxt), early.count < 512 {
                early[seq] = data
            }
        }
        if Self.reached(rcvNxt, seq) { tsRecent = stamp }
        while let first = unacked.first, Self.reached(ack, first.seq &+ UInt32(first.data.count)) {
            sndUna = first.seq &+ UInt32(first.data.count)
            unacked.removeFirst()
        }
        if !isUp && connectSent && connectReceived && sndUna >= 1 {
            isUp = true
            established()
        }
        if !data.isEmpty || flags & Self.ctl != 0 { packet(sndNxt, 0, Data()) }      // acknowledge
    }

    private func deliver(_ data: Data) {
        rcvNxt &+= UInt32(data.count)
        received(data)
    }

    // sends again what nobody acknowledged (call it a few times a second)
    func tick() {
        let t = now()
        for i in unacked.indices.prefix(64) where t &- unacked[i].at > 400 {
            unacked[i].at = t
            packet(unacked[i].seq, unacked[i].flags, unacked[i].data)
        }
    }
}
