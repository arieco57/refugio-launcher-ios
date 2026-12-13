// The projects the launcher shows: the Swift side of java/com/refugio/Catalog.java (see there for launcher.json).
// Only projects with an iOS version are listed: inside this app (Games.swift), with an .ipa in a release, or saying
// so in their launcher.json ("ios": true). The ones this app does not carry yet ask to update it.
import Foundation

private let owner = "arieco57"
private let stickFightId = 674940
// built into the app or not offered: GitHub's copy of them is not listed (and not asked about)
private let notFromGitHub: Set<String> = ["theforest", "raft", "raft-recomp", "bo3-recomp"]

private struct Refused: Error { let status: Int }

@MainActor
final class Catalog {
    var onChange: () -> Void = {}
    private var projects: [[String: Any]] = []
    private var steam: [String: Any] = [:]
    private var loading = false
    private var error = ""
    private var lastFetch = Date.distantPast
    private let saved = UserDefaults.standard

    init() {
        projects = Self.decode(saved.data(forKey: "projects")) as? [[String: Any]] ?? [Self.stickFight]
        steam = Self.decode(saved.data(forKey: "steam")) as? [String: Any] ?? [:]
    }

    func state() -> [String: Any] {
        // The Forest is not on GitHub: it shows when this build of the app carries it
        var listed = projects.filter { !notFromGitHub.contains($0["id"] as? String ?? "") }
        if !Games.modes("theforest").isEmpty { listed.append(Self.theForest) }
        if !Games.modes("raft").isEmpty { listed.append(Self.raft) }
        let shown = listed.map { project -> [String: Any] in
            var p = project
            let id = p["id"] as? String ?? ""
            var local = Games.state(id)
            if let job = SteamStore.shared.job, SteamStore.shared.jobGame == id { local["job"] = job.state }
            if SteamStore.shared.licensesChecked {
                if id == "stickfight" { p["owned"] = SteamStore.shared.owns }
                if id == "theforest" { p["owned"] = SteamStore.shared.ownsForest }
                if id == "raft" { p["owned"] = SteamStore.shared.ownsRaft }
            }
            p["local"] = local
            return p
        }
        return ["platform": "ios", "projects": shown, "steam": SteamStore.shared.state(), "info": steam, "loading": loading, "error": error]
    }

    // force: the refresh button; otherwise at most every 10 minutes (GitHub allows 60 anonymous requests per hour)
    func refresh(force: Bool) {
        if loading || (!force && Date().timeIntervalSince(lastFetch) < 600) { return }
        loading = true
        onChange()
        Task {
            do {
                projects = try await fetch()
                saved.set(Self.encode(projects), forKey: "projects")
                lastFetch = Date()
                error = ""
            } catch let refused as Refused where refused.status == 403 || refused.status == 429 {
                // GitHub's hourly limit for the whole connection: nothing is lost, the games are in the app
                lastFetch = Date()
                error = ""
            } catch let refused as Refused {
                self.error = "GitHub contestó con un error (\(refused.status)). Los juegos funcionan igual."
            } catch {
                self.error = "No se pudo leer la lista de GitHub: \(error.localizedDescription) Los juegos funcionan igual."
            }
            loading = false
            onChange()
            for p in projects { if let id = p["steamAppId"] as? Int { await steamInfo(id) } }
        }
    }

    private static var stickFight: [String: Any] {
        ["id": "stickfight", "name": "Stick Fight: The Game", "kind": "steam", "label": "Steam", "state": "beta", "steamAppId": stickFightId,
         "description": "El juego original de Steam en tu teléfono.",
         "art": "https://shared.steamstatic.com/store_item_assets/steam/apps/\(stickFightId)/header.jpg"]
    }

    private static var raft: [String: Any] {
        ["id": "raft", "name": "Raft", "kind": "steam", "label": "Steam", "state": "alfa", "steamAppId": 648800,
         "description": "El juego original de Steam en tu teléfono.",
         "downloadNote": "son unos 7,5 GB de descarga y 1,6 GB instalado (dejá 5 GB libres).",
         "art": "https://shared.steamstatic.com/store_item_assets/steam/apps/648800/header.jpg"]
    }

    private static var theForest: [String: Any] {
        ["id": "theforest", "name": "The Forest", "kind": "steam", "label": "Steam", "state": "alfa", "steamAppId": 242760,
         "description": "El juego original de Steam en tu teléfono. Todavía sin sonido ni juego en línea.",
         "downloadNote": "son unos 2 GB de descarga y 1 GB instalado (dejá 4 GB libres).",
         "art": "https://shared.steamstatic.com/store_item_assets/steam/apps/242760/header.jpg"]
    }

    private func fetch() async throws -> [[String: Any]] {
        guard let repos = Self.decode(try await get("https://api.github.com/users/\(owner)/repos?per_page=100&type=owner&sort=pushed")) as? [[String: Any]]
        else { throw URLError(.cannotParseResponse) }
        var found = [Self.stickFight]
        for repo in repos {
            guard let name = repo["name"] as? String, !(repo["private"] as? Bool ?? false), !(repo["fork"] as? Bool ?? false),
                  !(repo["archived"] as? Bool ?? false), !name.lowercased().contains("launcher"), !notFromGitHub.contains(name) else { continue }
            if let project = try await project(repo, name) { found.append(project) }
        }
        return found
    }

    private func project(_ repo: [String: Any], _ id: String) async throws -> [String: Any]? {
        guard let releases = Self.decode(try await get("https://api.github.com/repos/\(owner)/\(id)/releases?per_page=10")) as? [[String: Any]]
        else { return nil }
        func has(_ release: [String: Any], _ type: String) -> Bool {
            !(release["draft"] as? Bool ?? false) &&
                (release["assets"] as? [[String: Any]] ?? []).contains { ($0["name"] as? String ?? "").lowercased().hasSuffix(type) }
        }
        let ipa = releases.first { has($0, ".ipa") }
        guard let release = ipa ?? releases.first(where: { has($0, ".apk") }) else { return nil }

        let branch = repo["default_branch"] as? String ?? "main"
        let own = Self.decode(try? await get("https://raw.githubusercontent.com/\(owner)/\(id)/\(branch)/launcher.json")) as? [String: Any] ?? [:]
        if own["hidden"] as? Bool ?? false { return nil }
        if ipa == nil && Games.all[id] == nil && !(own["ios"] as? Bool ?? false) { return nil }

        let about = repo["description"] as? String ?? ""
        let words = (about + " " + (repo["topics"] as? [String] ?? []).joined(separator: " ")).lowercased()
        var name = id.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        var label = words.contains("steam") ? "Steam" : id.contains("recomp") ? "Recomp" : "Proyecto propio"
        var state = words.contains("jugable") ? "jugable" : words.contains("muy beta") || words.contains("alfa") || words.contains("alpha") ? "alfa"
            : words.contains("beta") ? "beta" : "alfa"
        var appId = 0
        appId = own["steamAppId"] as? Int ?? appId

        var p: [String: Any] = ["id": id, "kind": "apk",
                                "name": own["name"] as? String ?? name, "state": own["state"] as? String ?? state,
                                "label": own["label"] as? String ?? label, "description": own["description"] as? String ?? about,
                                "url": repo["html_url"] as? String ?? "", "version": release["tag_name"] as? String ?? "",
                                "published": release["published_at"] as? String ?? ""]
        if appId != 0 {
            p["steamAppId"] = appId
            p["art"] = "https://shared.steamstatic.com/store_item_assets/steam/apps/\(appId)/header.jpg"
        }
        if let art = own["art"] as? String { p["art"] = art }
        return p
    }

    private func steamInfo(_ appId: Int) async {
        guard let data = try? await get("https://store.steampowered.com/api/appdetails?appids=\(appId)&l=spanish"),
              let all = Self.decode(data) as? [String: Any], let entry = all[String(appId)] as? [String: Any],
              let d = entry["data"] as? [String: Any] else { return }
        var info: [String: Any] = ["name": d["name"] as? String ?? "", "description": d["short_description"] as? String ?? "",
                                   "header": d["header_image"] as? String ?? "", "developers": d["developers"] as? [String] ?? [],
                                   "genres": (d["genres"] as? [[String: Any]] ?? []).compactMap { $0["description"] as? String },
                                   "screenshots": (d["screenshots"] as? [[String: Any]] ?? []).prefix(6).compactMap { $0["path_thumbnail"] as? String }]
        if let date = (d["release_date"] as? [String: Any])?["date"] as? String { info["released"] = date }
        if let score = (d["metacritic"] as? [String: Any])?["score"] as? Int { info["metacritic"] = score }
        steam[String(appId)] = info
        saved.set(Self.encode(steam), forKey: "steam")
        onChange()
    }

    private func get(_ address: String) async throws -> Data {
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: 20)
        request.setValue("RefugioLauncher", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Refused(status: status) }
        guard data.count < 4 << 20 else { throw URLError(.badServerResponse) }
        return data
    }

    private static func decode(_ data: Data?) -> Any? { data.flatMap { try? JSONSerialization.jsonObject(with: $0) } }
    private static func encode(_ value: Any) -> Data? { try? JSONSerialization.data(withJSONObject: value) }
}
