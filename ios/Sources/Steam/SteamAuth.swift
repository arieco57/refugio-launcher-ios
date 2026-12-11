// Signing in: with a QR code approved in the Steam app, or name + password (+ Steam Guard). Both end with a refresh
// token, which logs on from then on. The password only goes to Steam, encrypted; it is not stored.
import Foundation

struct SteamSession {
    let account: String
    let token: String
    let guardData: String
}

private struct Pending {
    var client: UInt64
    var request: Data
    var interval: Double
}

enum SteamAuth {
    private static func device(_ w: inout ProtoWriter) {
        w.string(1, "Refugio (iPhone)")
        w.uint(2, 1)      // platform: Steam client
        w.uint(3, UInt64(bitPattern: -203))
    }

    // Signing in means leaving the app (to approve in Steam's, to read a code): iOS freezes it and the connection
    // drops. The sign-in itself waits on Steam's side, so on a new connection it goes on where it was.
    private static func persistent(_ cm: SteamCM, _ method: String, _ body: Data) async throws -> Proto {
        var tries = 0
        while true {
            do {
                if !(await cm.connected) { try await cm.connect() }
                return try await cm.call(method, body, timeout: 12)
            } catch {
                if let e = error as? SteamError, e.result != 0 { throw e }       // Steam's own answer
                try Task.checkCancellation()
                tries += 1
                if tries > 6 { throw error }
                await cm.close()
                try await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    // url: what the QR code says; it changes now and then while waiting
    static func qr(_ cm: SteamCM, show: @Sendable (String) async -> Void) async throws -> SteamSession {
        let r = try await cm.call("Authentication.BeginAuthSessionViaQR#1", proto { b in
            b.string(1, "Refugio (iPhone)")
            b.uint(2, 1)
            b.message(3, device)
            b.string(4, "Client")
        })
        await show(r.string(2))
        return try await poll(cm, Pending(client: r.uint(1), request: r.data(3), interval: Double(r.float(4))), show: show)
    }

    enum Guard {
        case code(String)             // ask for a code: why
        case confirm                  // approve in the Steam app
    }

    // ask: shows what Steam wants; for .code it returns what the user typed
    static func password(_ cm: SteamCM, account: String, password: String, guardData: String,
                         ask: @Sendable (Guard) async throws -> String) async throws -> SteamSession {
        let key = try await cm.call("Authentication.GetPasswordRSAPublicKey#1", proto { $0.string(1, account) })
        guard let encrypted = SteamBytes.encryptPassword(password, modulus: key.string(1), exponent: key.string(2)) else {
            throw SteamError("Usuario o contraseña incorrectos", 5)
        }
        let r = try await cm.call("Authentication.BeginAuthSessionViaCredentials#1", proto { b in
            b.string(2, account)
            b.string(3, encrypted)
            b.uint(4, key.uint(3))
            b.bool(5, true)
            b.uint(6, 1)
            b.uint(7, 1)          // a persistent session
            b.string(8, "Client")
            b.message(9, device)
            if !guardData.isEmpty { b.string(10, guardData) }
        })
        let pending = Pending(client: r.uint(1), request: r.data(2), interval: Double(r.float(3)))
        let steamId = r.uint(5)
        let ways = r.messages(4).map { $0.int(1) }        // 2 e-mail code, 3 app code, 4 approve in the app
        let message = r.messages(4).first { $0.int(1) == 2 }?.string(2) ?? ""
        if ways.contains(4) {
            _ = try await ask(.confirm)
        } else if ways.contains(2) || ways.contains(3) {
            let email = !ways.contains(3)
            var why = email ? "Steam mandó un código a tu correo\(message.isEmpty ? "" : " (\(message))"). Escribilo acá."
                : "Escribí el código de Steam Guard de la app de Steam."
            while true {
                let code = try await ask(.code(why))
                do {
                    _ = try await persistent(cm, "Authentication.UpdateAuthSessionWithSteamGuardCode#1", proto { b in
                        b.uint(1, pending.client)
                        b.fixed64(2, steamId)
                        b.string(3, code.trimmingCharacters(in: .whitespaces).uppercased())
                        b.uint(4, email ? 2 : 3)
                    })
                    break
                } catch let e as SteamError where e.result == 29 {     // already got it (the answer was lost)
                    break
                } catch let e as SteamError where e.result == 65 || e.result == 88 {     // wrong code
                    if !why.hasPrefix("Código incorrecto") { why = "Código incorrecto. " + why }
                }
            }
        }
        return try await poll(cm, pending, show: { _ in })
    }

    private static func poll(_ cm: SteamCM, _ start: Pending, show: @Sendable (String) async -> Void) async throws -> SteamSession {
        var p = start
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(max(p.interval, 2) * 1e9))
            let r = try await persistent(cm, "Authentication.PollAuthSessionStatus#1", proto { b in
                b.uint(1, p.client)
                b.bytes(2, p.request)
            })
            if r.uint(1) != 0 { p.client = r.uint(1) }
            if !r.string(2).isEmpty { await show(r.string(2)) }
            if !r.string(3).isEmpty { return SteamSession(account: r.string(6), token: r.string(3), guardData: r.string(7)) }
        }
        throw SteamError("Se venció el tiempo para iniciar sesión")
    }
}
