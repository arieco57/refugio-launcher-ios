// The games that live inside the app. iOS does not let an app download code, so each game's code is a framework in
// Frameworks/ that ships with the launcher; what gets downloaded or imported, per game and only if wanted, is its data
// (in Documents/). A game runs inside this same process: its framework is loaded and its entry point called.
import UIKit

struct GameMode {
    let id: String          // what the page sends back: "<project>:<mode>"
    let name: String
    let framework: String
}

struct Game {
    let modes: [GameMode]
    let data: String        // inside Documents/: there when the game's files are installed
}

enum Games {
    static let all: [String: Game] = [
        "stickfight": Game(modes: [GameMode(id: "play", name: "Jugar", framework: "SFGame")], data: "stickfight/Data/globalgamemanagers"),
        // built from ios/prepare.sh of Forest Recomp; its files are copied in with the Files app
        "theforest": Game(modes: [GameMode(id: "play", name: "Jugar", framework: "ForestGame")], data: "theforest/Data/globalgamemanagers"),
    ]

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private static func binary(_ framework: String) -> URL? {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let file = frameworks.appendingPathComponent("\(framework).framework/\(framework)")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    static func modes(_ id: String) -> [GameMode] { all[id]?.modes.filter { binary($0.framework) != nil } ?? [] }

    static func installed(_ id: String) -> Bool {
        guard let game = all[id], !modes(id).isEmpty else { return false }
        // the Unity games draw with Metal: files converted by an older app (for OpenGL) do not count, they are
        // downloaded and converted again
        if id == "stickfight" || id == "theforest",
           !FileManager.default.fileExists(atPath: documents.appendingPathComponent("\(id)/Data/metal").path) { return false }
        return FileManager.default.fileExists(atPath: documents.appendingPathComponent(game.data).path)
    }

    // what the page shows for this project
    static func state(_ id: String) -> [String: Any] {
        let available = modes(id)
        return ["installed": installed(id), "compatible": !available.isEmpty,
                "modes": available.map { ["id": $0.id, "name": $0.name] }]
    }

    // Stick Fight's code comes with the app and part of its data is made from it: after updating the app the
    // installed game gets the new one
    static func refreshStickFight() { refresh("sfconvert/il2cpp", "stickfight/Data/Managed") }

    static func refreshForest() { refresh("forestmeta", "theforest/Data/Managed") }

    private static func refresh(_ resource: String, _ installed: String) {
        let from = Bundle.main.bundleURL.appendingPathComponent(resource)
        let to = documents.appendingPathComponent(installed)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: from.path)) ?? [] {
            try? FileManager.default.removeItem(at: to.appendingPathComponent(name))
            try? FileManager.default.copyItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
        }
    }

    // What older apps left behind, which no longer works and only takes space: Unity games converted for OpenGL, and
    // The Forest's sound when the rest of the game is not there (installing copies it again). Only for when the app
    // opens: nothing is being installed then.
    static func removeLeftovers() {
        let files = FileManager.default
        for id in ["stickfight", "theforest"] where !files.fileExists(atPath: documents.appendingPathComponent("\(id)/Data/metal").path) {
            let data = documents.appendingPathComponent("\(id)/Data")
            // without this file it is a conversion that got cut, which goes on from where it was
            if files.fileExists(atPath: data.appendingPathComponent("globalgamemanagers").path) { try? files.removeItem(at: data) }
            try? files.removeItem(at: documents.appendingPathComponent("\(id)/banks"))
        }
        // what the converter was working on when the app got closed: hundreds of MB, made again if needed
        let temporary = NSTemporaryDirectory()
        for name in (try? files.contentsOfDirectory(atPath: temporary)) ?? [] {
            try? files.removeItem(atPath: (temporary as NSString).appendingPathComponent(name))
        }
    }

    static func uninstall(_ id: String) {
        // the game's files only: saves and settings stay
        guard let game = all[id] else { return }
        let files = id == "stickfight" || id == "theforest" ? id : game.data
        try? FileManager.default.removeItem(at: documents.appendingPathComponent(files))
    }
}

// The launcher's settings that are a game's: kept in that game's own file, so its options screen agrees.
enum Settings {
    private static var ini: URL { Games.documents.appendingPathComponent("bo3recomp.ini") }

    // Black Ops: [input] swap_face_buttons (A/B and X/Y), on by default on iOS
    static var swapAB: Bool {
        get {
            let lines = ((try? String(contentsOf: ini, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline)
            let line = lines.first { $0.hasPrefix("swap_face_buttons=") }
            return line.map { $0.dropFirst("swap_face_buttons=".count).trimmingCharacters(in: .whitespaces) == "1" } ?? true
        }
        set { set("swap_face_buttons", "input", newValue ? "1" : "0") }
    }

    private static func set(_ key: String, _ section: String, _ value: String) {
        var lines = ((try? String(contentsOf: ini, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let entry = "\(key)=\(value)"
        if let i = lines.firstIndex(where: { $0.hasPrefix("\(key)=") }) {
            lines[i] = entry
        } else if let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[\(section)]" }) {
            lines.insert(entry, at: i + 1)
        } else {
            lines += ["[\(section)]", entry]
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: ini, atomically: true, encoding: .utf8)
    }
}

// Loads a game's framework and runs it. Only one game per run of the app: when it ends, the app ends.
final class GameRunner: NSObject {
    private typealias Entry = @convention(c) () -> Int32
    private var entry: Entry?

    // nil when the game is starting, else what went wrong
    func start(_ mode: GameMode) -> String? {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return "No encuentro los juegos dentro de la app." }
        let path = frameworks.appendingPathComponent("\(mode.framework).framework/\(mode.framework)").path
        Diag.starting(mode.framework, reportsAlive: mode.framework == "SFGame" || mode.framework == "ForestGame")
        StickFight.forest = mode.framework == "ForestGame"
        if StickFight.forest { TouchPad.use(.xbox) }        // it opens on a menu
        Diag.step("cargando el codigo del juego")
        guard let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return String(cString: dlerror()) }
        guard let symbol = dlsym(library, "refugio_run") else { return "Este juego es de una versión que no se puede abrir desde el launcher." }
        Diag.step("codigo cargado")
        entry = unsafeBitCast(symbol, to: Entry.self)
        // a game that talks to the launcher while it runs (Stick Fight)
        if let setter = dlsym(library, "refugio_set_bridge") {
            unsafeBitCast(setter, to: (@convention(c) (StickFight.Handler) -> Void).self)(StickFight.handler)
        }
        // Black Ops has a launcher screen of its own: go straight into the game, without asking for an account
        // (it is signed in here)
        for flag in ["mode_autoplay", "from_launcher"] {
            FileManager.default.createFile(atPath: Games.documents.appendingPathComponent(flag).path, contents: nil)
        }
        // from the run loop, not from a dispatch block: the game keeps the main thread, and while it pumps events the
        // main queue has to keep working
        perform(#selector(run), with: nil, afterDelay: 0.1)
        return nil
    }

    @objc private func run() {
        let launcher = UIApplication.shared.windows
        Diag.step("arrancando el juego")
        let code = entry?() ?? 1
        Diag.step("el arranque devolvio \(code)")
        // -1: the game runs on from the app's run loop (Unity), the launcher's screen goes away
        if code >= 0 { exit(code) }
        launcher.forEach { $0.isHidden = true }
    }
}
