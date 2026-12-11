// The Refugio account: the Swift side of java/com/refugio/Account.java (same server, same requests as Black Ops'
// account.cpp). Black Ops runs inside this app, so its account.txt is written straight into Documents.
// The server's address is in web/account.json (written by build.sh). Never stores the password.
import Foundation

private struct Problem: Error {
    let text: String
    init(_ text: String) { self.text = text }
}

private struct Reply {
    let status: Int
    let data: Data
    var json: [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }
    var body: String { String(data: data, encoding: .utf8) ?? "" }
    func string(_ key: String) -> String { json[key] as? String ?? "" }
    var problem: Problem {
        for key in ["msg", "error_description", "message", "error"] where !string(key).isEmpty { return Problem(string(key)) }
        return Problem("Error \(status)")
    }
}

@MainActor
final class Account {
    var onChange: () -> Void = {}
    private var busy = false
    private var error = ""
    private var step = ""
    private var recoverEmail = ""
    private var recovered: (token: String, session: String)?     // signed in by the email, password not changed yet
    private let saved = UserDefaults.standard

    private var name: String { saved.string(forKey: "account.name") ?? "" }

    func state() -> [String: Any] {
        ["loggedIn": !name.isEmpty, "name": name, "busy": busy, "error": error, "step": step]
    }

    // {action: login | register | recover | reset | logout | clear, ...}
    func run(_ json: String) {
        guard let a = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: String], let action = a["action"] else { return }
        if action == "clear" { error = ""; step = ""; recovered = nil; onChange(); return }
        if action == "logout" { save("", ""); return }
        guard !busy else { return }
        busy = true
        error = ""
        onChange()
        Task {
            do {
                switch action {
                case "login": try await login(a["user"] ?? "", a["password"] ?? "")
                case "register": try await register(a["user"] ?? "", a["password"] ?? "", a["repeat"] ?? "", a["email"] ?? "")
                case "recover": try await recover(a["email"] ?? "")
                case "reset": try await reset(a["code"] ?? "", a["password"] ?? "", a["repeat"] ?? "")
                default: break
                }
            } catch let p as Problem {
                error = p.text
            } catch {
                self.error = "Sin conexión. Probá de nuevo."
            }
            busy = false
            onChange()
        }
    }

    // Black Ops reads account.txt; it is written when the account changes, not on every start (its session rotates)
    private func save(_ name: String, _ session: String) {
        let file = Games.documents.appendingPathComponent("account.txt")
        if name.isEmpty {
            try? FileManager.default.removeItem(at: file)
        } else {
            let text = "# BO3 Recomp online account (delete this file to sign out / be asked again)\nusername=\(name)\nrefresh=\(session)\n"
            try? text.write(to: file, atomically: true, encoding: .utf8)
        }
        saved.set(name, forKey: "account.name")
        error = ""
        step = ""
        recovered = nil
        onChange()
    }

    private func call(_ method: String, _ path: String, token: String? = nil, body: [String: Any]? = nil) async throws -> Reply {
        let file = Bundle.main.bundleURL.appendingPathComponent("web/account.json")
        guard let data = try? Data(contentsOf: file), let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
              let base = config["url"], let key = config["key"], !base.isEmpty, !key.isEmpty, let url = URL(string: base + path)
        else { throw Problem("Esta versión no tiene servidor de cuentas.") }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (answer, response) = try await URLSession.shared.data(for: request)
        return Reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: answer)
    }

    // the name as it was written when the account was made
    private func nameOf(_ token: String, _ fallback: String) async throws -> String {
        let r = try await call("GET", "/rest/v1/profiles?select=username", token: token)
        let rows = (try? JSONSerialization.jsonObject(with: r.data)) as? [[String: Any]]
        return rows?.first?["username"] as? String ?? fallback
    }

    private func login(_ user: String, _ password: String) async throws {
        let r = try await call("POST", "/rest/v1/rpc/resolve_login", body: ["p_username": user, "p_password": password])
        guard r.status == 200 else { throw r.problem }
        let email = r.body.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, email != "null" else { throw Problem("Usuario o contraseña incorrectos.") }
        let t = try await call("POST", "/auth/v1/token?grant_type=password", body: ["email": email, "password": password])
        let session = t.string("refresh_token")
        guard t.status == 200, !session.isEmpty else { throw Problem("No se pudo iniciar sesión, probá de nuevo.") }
        save(try await nameOf(t.string("access_token"), user), session)
    }

    private func check(_ password: String, _ repeated: String) throws {
        if password.count < 6 { throw Problem("La contraseña tiene que tener al menos 6 caracteres.") }
        if password != repeated { throw Problem("Las contraseñas no coinciden.") }
    }

    private func register(_ user: String, _ password: String, _ repeated: String, _ email: String) async throws {
        guard user.range(of: "^[A-Za-z0-9_]{3,15}$", options: .regularExpression) != nil else {
            throw Problem("Nombre inválido: entre 3 y 15 caracteres, solo letras, números y _.")
        }
        try check(password, repeated)
        guard email.contains("@"), email.contains(".") else { throw Problem("Email inválido.") }
        let free = try await call("POST", "/rest/v1/rpc/username_available", body: ["p_username": user])
        guard free.status == 200 else { throw free.problem }
        let taken = Problem("El nombre \"\(user)\" ya está en uso.")
        guard free.body.contains("true") else { throw taken }
        let su = try await call("POST", "/auth/v1/signup", body: ["email": email, "password": password, "data": ["username": user]])
        let token = su.string("access_token")
        guard su.status == 200, !token.isEmpty else {
            if su.body.contains("already") { throw Problem("Ese email ya tiene una cuenta.") }
            throw su.status == 200 ? Problem("La cuenta necesita confirmar el email.") : su.problem
        }
        let profile = try await call("POST", "/rest/v1/profiles", token: token, body: ["username": user])
        guard (200..<300).contains(profile.status) else { throw profile.status == 409 ? taken : profile.problem }
        save(user, su.string("refresh_token"))
    }

    private func recover(_ email: String) async throws {
        guard email.contains("@") else { throw Problem("Email inválido.") }
        let r = try await call("POST", "/auth/v1/recover", body: ["email": email])
        guard r.status == 200 else { throw r.problem }
        recoverEmail = email
        recovered = nil
        step = "code"
    }

    // the code of the email, or the copied link of Supabase's default template (token=<hash>)
    private func reset(_ code: String, _ password: String, _ repeated: String) async throws {
        try check(password, repeated)
        if recovered == nil {
            let hash = code.range(of: "[?&]token=[^&#\\s]+", options: .regularExpression)
                .map { String(code[$0].dropFirst("?token=".count)).removingPercentEncoding ?? "" }
            let body: [String: Any] = hash.map { ["type": "recovery", "token_hash": $0] }
                ?? ["type": "recovery", "email": recoverEmail, "token": code.trimmingCharacters(in: .whitespacesAndNewlines)]
            let v = try await call("POST", "/auth/v1/verify", body: body)
            let token = v.string("access_token")
            guard v.status == 200, !token.isEmpty else {
                throw Problem(hash != nil ? "El link ya se usó o venció. Pedí otro email y copialo sin abrirlo." : "Código incorrecto o vencido.")
            }
            recovered = (token, v.string("refresh_token"))
        }
        guard let r = recovered else { return }
        let u = try await call("PUT", "/auth/v1/user", token: r.token, body: ["password": password])
        guard u.status == 200 else { throw u.problem }
        save(try await nameOf(r.token, "Jugador"), r.session)
    }
}
