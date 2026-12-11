// native/steam_native.c from Swift
import Foundation
#if canImport(SteamNative)
import SteamNative
#endif

enum SteamBytes {
    static func gunzip(_ d: Data, size: Int) -> Data? {
        guard size > 0, size < 64 << 20 else { return nil }
        var out = [UInt8](repeating: 0, count: size)
        let n = d.withUnsafeBytes { sn_gunzip($0.bindMemory(to: UInt8.self).baseAddress, d.count, &out, size) }
        return n < 0 ? nil : Data(out[0..<n])
    }

    static func decrypt(_ d: Data, key: Data) -> Data? {
        var out = [UInt8](repeating: 0, count: d.count + 32)
        let n = d.withUnsafeBytes { input in
            key.withUnsafeBytes { k in
                sn_decrypt(k.bindMemory(to: UInt8.self).baseAddress, input.bindMemory(to: UInt8.self).baseAddress, d.count, &out)
            }
        }
        return n < 0 ? nil : Data(out[0..<n])
    }

    static func unpackChunk(_ d: Data, size: Int) -> Data? {
        var out = [UInt8](repeating: 0, count: max(size, 1))
        let n = d.withUnsafeBytes { sn_unpack_chunk($0.bindMemory(to: UInt8.self).baseAddress, d.count, &out, size) }
        return n == size ? Data(out[0..<size]) : nil
    }

    static func unzipFirst(_ d: Data) -> Data? {
        var out: UnsafeMutablePointer<UInt8>?
        let n = d.withUnsafeBytes { sn_unzip_first($0.bindMemory(to: UInt8.self).baseAddress, d.count, &out) }
        guard n >= 0, let out else { return nil }
        defer { free(out) }
        return Data(bytes: out, count: n)
    }

    // the password as Steam wants it: RSA with PKCS#1 v1.5 padding, under the account's public key (hex)
    static func encryptPassword(_ password: String, modulus: String, exponent: String) -> String? {
        func hex(_ s: String) -> [UInt8] {
            let c = Array(s.count % 2 == 0 ? s : "0" + s)
            return stride(from: 0, to: c.count, by: 2).compactMap { UInt8(String(c[$0...$0 + 1]), radix: 16) }
        }
        let mod = Array(hex(modulus).drop { $0 == 0 }), exp = hex(exponent), text = [UInt8](password.utf8)
        guard mod.count >= 128, mod.count <= 512, !exp.isEmpty, text.count <= mod.count - 11 else { return nil }
        var block: [UInt8] = [0, 2]
        var random = SystemRandomNumberGenerator()
        for _ in 0..<(mod.count - text.count - 3) { block.append(UInt8.random(in: 1...255, using: &random)) }
        block.append(0)
        block += text
        var out = [UInt8](repeating: 0, count: mod.count)
        sn_modpow(block, mod, mod.count, exp, exp.count, &out)
        return Data(out).base64EncodedString()
    }
}
