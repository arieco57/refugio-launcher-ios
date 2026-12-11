// Stick Fight's Steam stats and achievements for the signed-in account (the Android SteamStats): Steam sends the
// list (ids, names, types; achievements are bits of some stats) and the account's values; the game reads and changes
// them, and storing sends the changed ones back, like the Steam client does.
import Foundation

final class SteamStats: @unchecked Sendable {
    static let shared = SteamStats()

    private let lock = NSLock()
    private var stats: [String: (id: UInt32, type: Int)] = [:]
    private var achievements: [String: (id: UInt32, bit: Int)] = [:]
    private var values: [UInt32: UInt32] = [:]
    private var changed: Set<UInt32> = []
    private var crc: UInt64 = 0
    private var owner: UInt64 = 0
    private var app: UInt64 = 0
    private var cm: SteamCM?
    private var loaded = false

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    var ready: Bool { locked { loaded } }

    func load(_ cm: SteamCM, app: UInt32, steamId: UInt64) async throws {
        let answer = try await cm.request(818, proto { b in
            b.fixed64(1, UInt64(app))
            b.fixed64(4, steamId)
        })
        guard answer.body.int(2) == 1 else { throw SteamError("sin estadísticas", answer.body.int(2)) }
        var schema = BinaryKeyValues.read(answer.body.data(4))
        // the list is under "<appid>" -> "stats"
        var list = schema["stats"]?.children
        if list == nil { list = schema.values.compactMap { $0.children?["stats"]?.children }.first }
        if list == nil { schema = [:] }
        var names: [String: (UInt32, Int)] = [:], bits: [String: (UInt32, Int)] = [:]
        for (key, entry) in list ?? [:] {
            guard let id = UInt32(key), let fields = entry.children else { continue }
            if let name = fields["name"]?.text { names[name] = (id, Int(fields["type"]?.text ?? "") ?? 1) }
            for (bit, one) in fields["bits"]?.children ?? [:] {
                if let n = Int(bit), let name = one.children?["name"]?.text { bits[name] = (id, n) }
            }
        }
        locked {
            stats = names.mapValues { (id: $0.0, type: $0.1) }
            achievements = bits.mapValues { (id: $0.0, bit: $0.1) }
            values = [:]
            for s in answer.body.messages(5) { values[UInt32(truncatingIfNeeded: s.uint(1))] = UInt32(truncatingIfNeeded: s.uint(2)) }
            changed = []
            crc = answer.body.uint(3)
            owner = steamId
            self.app = UInt64(app)
            self.cm = cm
            loaded = true
        }
    }

    func forget() { locked { loaded = false; cm = nil; stats = [:]; achievements = [:]; values = [:]; changed = [] } }

    func has(_ name: String) -> Bool { locked { stats[name] != nil } }
    func int(_ name: String) -> Int32 { locked { stats[name].map { Int32(bitPattern: values[$0.id] ?? 0) } ?? 0 } }
    func float(_ name: String) -> Float { locked { stats[name].map { Float(bitPattern: values[$0.id] ?? 0) } ?? 0 } }

    private func set(_ id: UInt32, _ value: UInt32) {
        values[id] = value
        changed.insert(id)
    }
    func set(_ name: String, int value: Int32) -> Bool {
        locked { guard let s = stats[name] else { return false }; set(s.id, UInt32(bitPattern: value)); return true }
    }
    func set(_ name: String, float value: Float) -> Bool {
        locked { guard let s = stats[name] else { return false }; set(s.id, value.bitPattern); return true }
    }

    func hasAchievement(_ name: String) -> Bool { locked { achievements[name] != nil } }
    func achievement(_ name: String) -> Bool {
        locked { achievements[name].map { (values[$0.id] ?? 0) & (1 << UInt32($0.bit)) != 0 } ?? false }
    }
    func set(_ name: String, achieved: Bool) -> Bool {
        locked {
            guard let a = achievements[name] else { return false }
            let old = values[a.id] ?? 0, bit = UInt32(1) << UInt32(a.bit)
            set(a.id, achieved ? old | bit : old & ~bit)
            return true
        }
    }

    // sends what changed; true when it was sent (or nothing had to be)
    func store() -> Bool {
        let pending: (SteamCM, Data)? = locked {
            guard loaded, let cm, !changed.isEmpty else { return nil }
            let body = proto { b in
                b.fixed64(1, app)
                b.fixed64(2, owner)
                b.fixed64(3, owner)
                b.uint(4, crc)
                b.bool(5, false)
                for id in changed {
                    b.message(6) { s in s.uint(1, UInt64(id)); s.uint(2, UInt64(values[id] ?? 0)) }
                }
            }
            changed = []
            return (cm, body)
        }
        guard let (cm, body) = pending else { return ready }
        Task { try? await cm.send(5466, body) }
        return true
    }
}

// Valve's binary format: a type byte, a name, a value; 0 starts a group and 8 ends it
struct BinaryKeyValues {
    var text: String?
    var children: [String: BinaryKeyValues]?

    static func read(_ data: Data) -> [String: BinaryKeyValues] {
        let d = [UInt8](data)
        var at = 0
        func string() -> String {
            let from = at
            while at < d.count, d[at] != 0 { at += 1 }
            let s = String(decoding: d[from..<at], as: UTF8.self)
            at += 1
            return s
        }
        func number(_ n: Int) -> UInt64 {
            var v: UInt64 = 0
            for k in 0..<n where at + k < d.count { v |= UInt64(d[at + k]) << (8 * UInt64(k)) }
            at += n
            return v
        }
        func group(_ depth: Int) -> [String: BinaryKeyValues] {
            var found: [String: BinaryKeyValues] = [:]
            while at < d.count, depth < 32 {
                let type = d[at]
                at += 1
                if type == 8 || type == 11 { break }
                let name = string()
                var node = BinaryKeyValues()
                switch type {
                case 0: node.children = group(depth + 1)
                case 1: node.text = string()
                case 2, 4, 6: node.text = String(Int32(bitPattern: UInt32(truncatingIfNeeded: number(4))))
                case 3: node.text = String(Float(bitPattern: UInt32(truncatingIfNeeded: number(4))))
                case 7, 10: node.text = String(number(8))
                default: return found
                }
                found[name] = node
            }
            return found
        }
        return group(0)
    }
}
