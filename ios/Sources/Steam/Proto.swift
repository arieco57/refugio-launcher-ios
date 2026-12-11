// Just enough of Protocol Buffers for the Steam messages used here: fields by number, written and read by hand.
import Foundation

struct Proto {
    private var numbers: [Int: [UInt64]] = [:]
    private var blobs: [Int: [Data]] = [:]

    init(_ data: Data = Data()) {
        let d = [UInt8](data)
        var i = 0
        func varint() -> UInt64? {
            var v: UInt64 = 0, shift: UInt64 = 0
            while i < d.count, shift < 64 {
                let b = d[i]; i += 1
                v |= UInt64(b & 0x7f) << shift
                if b < 0x80 { return v }
                shift += 7
            }
            return nil
        }
        func fixed(_ n: Int) -> UInt64? {
            guard i + n <= d.count else { return nil }
            var v: UInt64 = 0
            for k in 0..<n { v |= UInt64(d[i + k]) << (8 * UInt64(k)) }
            i += n
            return v
        }
        while i < d.count, let tag = varint() {
            let field = Int(tag >> 3)
            switch tag & 7 {
            case 0: guard let v = varint() else { return }; numbers[field, default: []].append(v)
            case 1: guard let v = fixed(8) else { return }; numbers[field, default: []].append(v)
            case 5: guard let v = fixed(4) else { return }; numbers[field, default: []].append(v)
            case 2:
                guard let n = varint(), n <= UInt64(d.count - i) else { return }
                blobs[field, default: []].append(Data(d[i..<i + Int(n)]))
                i += Int(n)
            default: return
            }
        }
    }

    func has(_ f: Int) -> Bool { numbers[f] != nil || blobs[f] != nil }
    func uint(_ f: Int) -> UInt64 { numbers[f]?.last ?? 0 }
    func int(_ f: Int) -> Int { Int(truncatingIfNeeded: uint(f)) }
    func bool(_ f: Int) -> Bool { uint(f) != 0 }
    func float(_ f: Int) -> Float { Float(bitPattern: UInt32(truncatingIfNeeded: uint(f))) }
    func data(_ f: Int) -> Data { blobs[f]?.last ?? Data() }
    func string(_ f: Int) -> String { String(decoding: data(f), as: UTF8.self) }
    func message(_ f: Int) -> Proto { Proto(data(f)) }
    func messages(_ f: Int) -> [Proto] { (blobs[f] ?? []).map { Proto($0) } }
    func blobList(_ f: Int) -> [Data] { blobs[f] ?? [] }
    func numberList(_ f: Int) -> [UInt64] { numbers[f] ?? [] }
}

struct ProtoWriter {
    private(set) var data = Data()

    private mutating func raw(_ v: UInt64) {
        var v = v
        while v >= 0x80 { data.append(UInt8(v & 0x7f) | 0x80); v >>= 7 }
        data.append(UInt8(v))
    }
    mutating func uint(_ f: Int, _ v: UInt64) { raw(UInt64(f << 3)); raw(v) }
    mutating func bool(_ f: Int, _ v: Bool) { uint(f, v ? 1 : 0) }
    mutating func fixed64(_ f: Int, _ v: UInt64) {
        raw(UInt64(f << 3 | 1))
        withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func fixed32(_ f: Int, _ v: UInt32) {
        raw(UInt64(f << 3 | 5))
        withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func bytes(_ f: Int, _ v: Data) { raw(UInt64(f << 3 | 2)); raw(UInt64(v.count)); data.append(v) }
    mutating func string(_ f: Int, _ v: String) { bytes(f, Data(v.utf8)) }
    mutating func message(_ f: Int, _ build: (inout ProtoWriter) -> Void) {
        var w = ProtoWriter()
        build(&w)
        bytes(f, w.data)
    }
}

func proto(_ build: (inout ProtoWriter) -> Void) -> Data {
    var w = ProtoWriter()
    build(&w)
    return w.data
}
