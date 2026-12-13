// The launcher's Steam account (the Android SteamLogin): signing in, staying connected, what the page shows, and
// installing Stick Fight and The Forest from Steam. The refresh token stays in the app's private settings.
import Foundation
#if canImport(CoreImage)
import CoreImage
#endif
#if canImport(UIKit)
import UIKit
#endif

private let stickFightApp: UInt32 = 674940
private let stickFightDepot: UInt32 = 674945     // the Windows 64-bit depot

@MainActor
final class SteamStore {
    static let shared = SteamStore()
    nonisolated static let forestApp: UInt32 = 242760
    nonisolated static let raftApp: UInt32 = 648800

    struct Job {
        var active = false
        var failed = false
        var percent = 0
        var status = ""
        var state: [String: Any] { ["active": active, "failed": failed, "percent": percent, "status": status] }
    }

    var onChange: () -> Void = {}
    private(set) var cm: SteamCM?
    private(set) var loggedIn = false
    private(set) var owns = false
    private(set) var ownsForest = false      // the game asks (Forest Recomp)
    private(set) var ownsRaft = false
    private var downloadPart = ""    // which of the download rounds
    private(set) var licensesChecked = false // owns / ownsForest are Steam's answer, not just "not asked yet"
    private(set) var steamId: UInt64 = 0
    private(set) var name = ""
    private(set) var job: Job?
    private(set) var jobGame = ""
    private var busy = false
    private(set) var status = "Sin iniciar sesión"
    private var playing = false
    // the game that is running (or Stick Fight): the one lobbies, stats and connections are about
    private var gameApp = stickFightApp
    private var ownsGame: Bool { gameApp == Self.forestApp ? ownsForest : gameApp == Self.raftApp ? ownsRaft : owns }

    private static func appId(_ game: String) -> UInt32 { game == "theforest" ? forestApp : game == "raft" ? raftApp : stickFightApp }
    private var error = ""
    private var prompt = ""
    private var promptText = ""
    private var qr = ""
    private var attempt: Task<Void, Never>?
    private var download: Task<Void, Never>?
    private var codeWanted: CheckedContinuation<String, Error>?
    private var generation = 0       // a cancelled or replaced attempt must not touch the screen anymore
    private let saved = UserDefaults.standard

    var knownSteamId: UInt64 { steamId != 0 ? steamId : saved.string(forKey: "steam.id").flatMap { UInt64($0) } ?? 0 }

    func state() -> [String: Any] {
        return ["loggedIn": loggedIn, "busy": busy, "owns": owns, "status": status, "name": name,
                "online": SteamLobbies.shared.online(),
                "playing": SteamLobbies.shared.playing().map { $0.name },
                "error": error, "prompt": prompt, "promptText": promptText, "qr": qr]
    }

    // at start and when the app comes back: sign in with the saved session
    func resume() {
        guard !loggedIn, !busy, let account = saved.string(forKey: "steam.account"), let token = saved.string(forKey: "steam.token") else { return }
        start { _, _ in SteamSession(account: account, token: token, guardData: "") }
    }

    func signInWithQR() {
        start { store, cm in
            try await SteamAuth.qr(cm) { url in await store.show(qr: url) }
        }
    }

    func signIn(user: String, password: String) {
        let user = user.trimmingCharacters(in: .whitespaces)
        guard !user.isEmpty, !password.isEmpty else { return }
        let guardData = saved.string(forKey: "steam.guard") ?? ""
        start { store, cm in
            try await SteamAuth.password(cm, account: user, password: password, guardData: guardData) { wanted in
                try await store.ask(wanted)
            }
        }
    }

    func submit(code: String) {
        let code = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard !code.isEmpty, let waiting = codeWanted else { return }
        codeWanted = nil
        prompt = ""
        status = "Comprobando el código..."
        onChange()
        waiting.resume(returning: code)
    }

    func cancel() {
        guard !loggedIn else { return }
        drop()
        status = "Sin iniciar sesión"
        onChange()
    }

    func logout() {
        try? FileManager.default.removeItem(at: Self.cloudFolder.appendingPathComponent("user"))
        download?.cancel()
        drop()
        saved.removeObject(forKey: "steam.account")
        saved.removeObject(forKey: "steam.token")
        saved.removeObject(forKey: "steam.id")
        name = ""
        status = "Sin iniciar sesión"
        onChange()
    }

    // the game is starting: like the Steam client, tell Steam (friends see it)
    func gameStarted(_ game: String) {
        playing = true
        gameApp = Self.appId(game)
        guard let cm, loggedIn else { return }      // the logon, when it ends, uses gameApp
        SteamStats.shared.forget()
        connectOnline(cm)
        if ownsGame { Task { await startGame(cm) } }
    }

    private func startGame(_ cm: SteamCM) async {
        try? await SteamStats.shared.load(cm, app: gameApp, steamId: steamId)
        if gameApp == Self.forestApp { await cloudSaves(cm) }
        if playing { await tellPlaying(cm) }
    }

    private static var cloudFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("theforest/steamcloud")
    }

    // The Forest's saves from the PC, before its title screen asks for them
    private func cloudSaves(_ cm: SteamCM) async {
        do {
            let fetched = try await SteamCloud.download(cm, app: gameApp, user: steamId, into: Self.cloudFolder)
            NSLog("Steam Cloud: %d partidas nuevas", fetched)
        } catch { NSLog("Steam Cloud: %@", String(describing: error)) }
    }

    private func tellPlaying(_ cm: SteamCM) async {
        let app = gameApp
        try? await cm.send(5410, proto { b in
            b.message(1) { g in
                g.fixed64(2, UInt64(app))
                g.uint(9, UInt64(ProcessInfo.processInfo.processIdentifier))
            }
        })
    }

    private func drop() {
        generation += 1
        SteamStats.shared.forget()
        SteamLobbies.shared.forget()
        SteamP2P.shared.detach()
        SteamServers.shared.forget()
        attempt?.cancel()
        codeWanted?.resume(throwing: CancellationError())
        codeWanted = nil
        if let old = cm { Task { await old.close() } }
        cm = nil
        loggedIn = false
        owns = false
        ownsForest = false
        ownsRaft = false
        licensesChecked = false
        busy = false
        steamId = 0
        prompt = ""; promptText = ""; qr = ""; error = ""
    }

    private func start(_ authorize: @escaping @MainActor (SteamStore, SteamCM) async throws -> SteamSession) {
        drop()
        busy = true
        status = "Conectando con Steam..."
        onChange()
        let mine = generation
        attempt = Task {
            do {
                let cm = try await connect(mine)
                let session = try await authorize(self, cm)
                try check(mine)
                saved.set(session.account, forKey: "steam.account")
                saved.set(session.token, forKey: "steam.token")
                if !session.guardData.isEmpty { saved.set(session.guardData, forKey: "steam.guard") }
                prompt = ""; qr = ""
                status = "Iniciando sesión..."
                onChange()
                // Steam often answers the first logon with "try another server"; and the app may just be back from
                // another one, with the connection gone
                var tries = 0
                while true {
                    do {
                        if !(await cm.connected) { try await cm.connect() }
                        steamId = try await cm.logOn(account: session.account, token: session.token)
                        saved.set(String(steamId), forKey: "steam.id")
                        break
                    } catch {
                        try check(mine)
                        let result = (error as? SteamError)?.result ?? 0
                        guard result == 48 || result == 20 || result == 0, tries < 5 else { throw error }
                        tries += 1
                        status = "Reconectando con Steam (\(tries))..."
                        onChange()
                        await cm.close()
                        try await Task.sleep(nanoseconds: 1_500_000_000)
                    }
                }
                try check(mine)
                loggedIn = true
                busy = false
                connectOnline(cm)
                status = "Conectado, verificando licencias..."
                onChange()
                // appear online: Steam only sends friends' status after this
                try await cm.send(EMsg.changeStatus, proto { $0.uint(1, 1) })
                let has = try await SteamDepot(cm: cm, app: stickFightApp, depot: stickFightDepot).owned()
                try check(mine)
                owns = has
                describe()
                onChange()
                ownsForest = (try? await SteamDepot(cm: cm, app: Self.forestApp, depot: 242761).owned()) ?? false
                ownsRaft = (try? await SteamDepot(cm: cm, app: Self.raftApp, depot: 648801).owned()) ?? false
                try check(mine)
                licensesChecked = true
                onChange()
                if ownsGame { await startGame(cm) }
            } catch {
                guard mine == generation else { return }
                let result = (error as? SteamError)?.result ?? -1
                // the saved session no longer works: sign in again
                if [5, 15, 27].contains(result) { saved.removeObject(forKey: "steam.token") }
                let why = result == 5 ? "Usuario o contraseña incorrectos"
                    : result == 84 || result == 87 ? "Demasiados intentos: esperá un rato y probá de nuevo"
                    : "No se pudo iniciar sesión: \((error as? SteamError)?.description ?? error.localizedDescription)"
                drop()
                self.error = why
                status = why
                onChange()
            }
        }
    }

    // lobbies and the connections between players, over this session
    private func connectOnline(_ cm: SteamCM) {
        let me = steamId, app = gameApp
        SteamServers.shared.attach(cm, app: app, steamId: me, refreshToken: saved.string(forKey: "steam.token") ?? "")
        SteamLobbies.shared.attach(cm, app: app, steamId: me)
        SteamLobbies.shared.setName(name)
        SteamP2P.shared.attach { peer, candidate in
            Task {
                try? await cm.send(EMsg.p2pConnectionInfo, proto { b in
                    b.fixed64(1, peer)
                    b.fixed64(2, me)
                    b.uint(3, UInt64(app))
                    b.bytes(4, candidate)
                })
            }
        }
    }

    private func check(_ mine: Int) throws {
        if mine != generation { throw CancellationError() }
    }

    private func connect(_ mine: Int) async throws -> SteamCM {
        let new = SteamCM()
        await new.listen({ message in
            Task { @MainActor in SteamStore.shared.receive(message, mine) }
        }, closed: { [weak new] in
            Task { @MainActor in SteamStore.shared.lost(new, mine) }
        })
        cm = new
        SteamLobbies.shared.attach(new, app: gameApp, steamId: 0)
        try await new.connect()
        try check(mine)
        return new
    }

    private func receive(_ message: SteamMessage, _ mine: Int) {
        guard mine == generation else { return }
        switch message.type {
        case EMsg.accountInfo:
            name = message.body.string(1)
            SteamLobbies.shared.setName(name)
            if loggedIn { describe() }
        case EMsg.p2pConnectionInfo:
            if message.body.int(3) == Int(gameApp) && !message.body.data(4).isEmpty {
                SteamP2P.shared.candidate(from: message.body.uint(2), message.body.data(4))
            }
            return
        case SteamServers.gameConnectTokens:
            SteamServers.shared.receive(message.body)
            return
        default:
            // lobbies and friends (the friends list arrives right after the logon, before the game is verified)
            SteamLobbies.shared.receive(message)
            if message.type != EMsg.personaState { return }
        }
        onChange()
    }

    // an established session whose connection dropped
    private func lost(_ which: SteamCM?, _ mine: Int) {
        guard mine == generation, which === cm, loggedIn else { return }
        loggedIn = false
        status = "Sin conexión a Steam"
        onChange()
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if mine == generation { resume() }
        }
    }

    private func describe() {
        let who = name.isEmpty ? String(steamId) : name
        status = owns ? "Conectado como \(who) (Stick Fight verificado)" : "Conectado como \(who) - esta cuenta no tiene Stick Fight"
    }

    private func ask(_ wanted: SteamAuth.Guard) async throws -> String {
        switch wanted {
        case .confirm:
            prompt = "confirm"
            status = "Aprobá el inicio de sesión en la app de Steam..."
            onChange()
            return ""
        case .code(let why):
            return try await withCheckedThrowingContinuation { c in
                codeWanted = c
                prompt = "code"
                promptText = why
                status = "Esperando el código de Steam Guard..."
                onChange()
            }
        }
    }

    private func show(qr url: String) {
        #if canImport(CoreImage)
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return }
        filter.setValue(Data(url.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage else { return }
        // one pixel per square of the code, sent to the page as rows of 0/1
        let side = Int(image.extent.width)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        CIContext().render(image, toBitmap: &pixels, rowBytes: side * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        qr = (0..<side).map { y in String((0..<side).map { x in pixels[(y * side + x) * 4] < 128 ? "1" : "0" }) }.joined(separator: ",")
        #else
        qr = url
        #endif
        prompt = "qr"
        status = "Escaneá el código QR con la app de Steam"
        onChange()
    }

    // MARK: the games' files

    static func downloadFolder(_ game: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("\(game)-pc")
    }

    // The Forest: its data folder without the Windows programs and code (the code comes inside the app)
    nonisolated static func wantedForest(_ path: String) -> Bool {
        path.hasPrefix("TheForest_Data/") && !["Plugins/", "Mono/", "Managed/"].contains { path.hasPrefix("TheForest_Data/" + $0) }
    }

    // Raft: the same
    nonisolated static func wantedRaft(_ path: String) -> Bool {
        path.hasPrefix("Raft_Data/") && !["Plugins/", "Mono/", "Managed/"].contains { path.hasPrefix("Raft_Data/" + $0) }
    }

    // Raft is 7.5 GB of download for 1.6 GB of game: the big files (each with its .resS) are downloaded, converted
    // and deleted one at a time, so the phone never holds much more than the biggest of them
    private func installInParts(_ depot: SteamDepot, _ game: String, _ dataName: String,
                                _ wanted: (String) -> Bool) async throws {
        let folder = Self.downloadFolder(game)
        let data = folder.appendingPathComponent(dataName)
        let output = Games.documents.appendingPathComponent("\(game)/Data")
        let manager = FileManager.default
        try manager.createDirectory(at: data, withIntermediateDirectories: true)
        try manager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let all = try await depot.files().filter { wanted($0.path) }
        // what an earlier try already converted (and deleted) is not downloaded again
        let converted = Set((try? String(contentsOfFile: output.path + ".done", encoding: .utf8))?
            .split(separator: "\n").map { dataName + "/" + $0 } ?? [])
        func base(_ path: String) -> String { path.hasSuffix(".resS") ? String(path.dropLast(5)) : path }
        let big = Set(all.filter { $0.size > 100 << 20 && $0.path.hasSuffix(".resS") }.map { base($0.path) })
        var groups = [Set(all.map(\.path).filter { !big.contains(base($0)) && !converted.contains(base($0)) })]
        for name in big.sorted() where !converted.contains(name) {
            groups.append(Set(all.map(\.path).filter { base($0) == name }))
        }
        let more = data.appendingPathComponent(".more")
        manager.createFile(atPath: data.appendingPathComponent(".consume").path, contents: nil)
        for (i, group) in groups.enumerated() {
            let part = groups.count > 1 ? " (parte \(i + 1) de \(groups.count))" : ""
            downloadPart = part
            try await depot.download(to: folder, want: { group.contains($0) }) { got, total in
                await self.progress(got, total)
            }
            job = Job(active: true, percent: 100 * i / groups.count, status: "Convirtiendo el juego\(part)...")
            onChange()
            manager.createFile(atPath: more.path, contents: nil)
            try await Converter.convert(from: data, to: output) { _, _ in }
        }
        try? manager.removeItem(at: more)
        try await Converter.convert(from: data, to: output) { percent, text in
            Task { @MainActor in SteamStore.shared.converting(percent, text) }
        }
        downloadPart = ""
        try? manager.removeItem(at: folder)
    }

    // Stick Fight: the game's data folder, not the Windows programs
    nonisolated static func wanted(_ path: String) -> Bool {
        path.hasPrefix("StickFight_Data/") && !path.hasPrefix("StickFight_Data/Plugins/")
            && (!path.hasPrefix("StickFight_Data/Mono/") || path.hasPrefix("StickFight_Data/Mono/etc/"))
    }

    // download, then convert for the phone. Both go on where they were if something cuts them.
    func install(_ game: String) {
        guard job?.active != true else { return }
        let forest = game == "theforest"
        jobGame = game
        guard let cm, loggedIn, game == "raft" ? ownsRaft : forest ? ownsForest : owns else {
            job = Job(failed: true, status: "Primero iniciá sesión en Steam con una cuenta que tenga el juego.")
            onChange()
            return
        }
        job = Job(active: true, status: "Preparando la descarga...")
        keepAwake(true)
        onChange()
        download = Task {
            var step = "La descarga"
            do {
                if game == "raft" {
                    try await installInParts(SteamDepot(cm: cm, app: Self.raftApp, depot: 648801), game,
                                             "Raft_Data", Self.wantedRaft)
                    job = nil
                    keepAwake(false)
                    onChange()
                    return
                }
                let depot = forest ? SteamDepot(cm: cm, app: Self.forestApp, depot: 242761)
                    : SteamDepot(cm: cm, app: stickFightApp, depot: stickFightDepot)
                let folder = Self.downloadFolder(game)
                try await depot.download(to: folder, want: forest ? Self.wantedForest : Self.wanted) { got, total in
                    await self.progress(got, total)
                }
                step = "La conversión"
                job = Job(active: true, status: "Preparando la conversión...")
                onChange()
                // the converter tells the two games apart by the folder's name
                try await Converter.convert(from: folder.appendingPathComponent(forest ? "TheForest_Data" : "StickFight_Data"),
                                            to: Games.documents.appendingPathComponent("\(game)/Data")) { percent, text in
                    Task { @MainActor in SteamStore.shared.converting(percent, text) }
                }
                try? FileManager.default.removeItem(at: folder)
                job = nil
            } catch {
                let why = (error as? SteamError)?.description ?? error.localizedDescription
                job = Task.isCancelled ? nil : Job(failed: true, status: "\(step) se cortó (\(why)). Tocá Instalar para seguir.")
            }
            keepAwake(false)
            onChange()
        }
    }

    private func converting(_ percent: Int, _ text: String) {
        guard job?.active == true else { return }
        job = Job(active: true, percent: percent, status: text)
        onChange()
    }

    func removeDownload(_ game: String) {
        if jobGame == game {
            download?.cancel()
            job = nil
        }
        try? FileManager.default.removeItem(at: Self.downloadFolder(game))
    }

    private func progress(_ got: UInt64, _ total: UInt64) {
        let percent = total == 0 ? 0 : Int(got * 100 / total)
        if percent == job?.percent && job?.status.hasPrefix("Descargando") == true { return }
        job = Job(active: true, percent: percent, status: "Descargando de Steam\(downloadPart): \(got >> 20) de \(total >> 20) MB")
        onChange()
    }

    private func keepAwake(_ on: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }
}
