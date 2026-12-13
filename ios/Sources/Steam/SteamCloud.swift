// The Forest's saves from Steam Cloud, downloaded only: nothing is ever sent, so what is played on the phone can never
// overwrite what the PC has. They go to a folder the game's Steam stand-in (ForestSteam) shows it as its cloud;
// what the game saves "to the cloud" stays there.
//   <folder>/<steam id>/<file>            a file as Steam has it, dated as Steam dates it (or saved here, later)
//   <folder>/<steam id>/<file>.deleted    deleted on the phone: not brought back unless the PC saves it again
//   <folder>/user                         whose folder the game sees
import Foundation

enum SteamCloud {
    static func download(_ cm: SteamCM, app: UInt32, user: UInt64, into folder: URL) async throws -> Int {
        let files = FileManager.default
        let own = folder.appendingPathComponent(String(user))
        try files.createDirectory(at: own, withIntermediateDirectories: true)
        func date(_ url: URL) -> Date? { (try? files.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }

        var all: [Proto] = []
        while true {
            let r = try await cm.call("Cloud.EnumerateUserFiles#1", proto { b in
                b.uint(1, UInt64(app))
                b.uint(3, 500)
                b.uint(4, UInt64(all.count))
            })
            let page = r.messages(1)
            all += page
            if page.isEmpty || all.count >= r.int(2) { break }
        }

        var fetched = 0, failed: Error?
        for file in all {
            let name = file.string(3)
            if name.isEmpty || name.hasPrefix("/") || name.contains("..") { continue }
            let target = own.appendingPathComponent(name)
            let saved = Date(timeIntervalSince1970: TimeInterval(file.uint(4)))
            if let here = date(target), here >= saved { continue }
            let tombstone = own.appendingPathComponent(name + ".deleted")
            if let gone = date(tombstone), gone >= saved { continue }
            do {
                let data = try await fetch(cm, app: app, name: name)
                try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
                try files.setAttributes([.modificationDate: saved], ofItemAtPath: target.path)
                try? files.removeItem(at: tombstone)
                fetched += 1
            } catch { failed = error }
        }
        // a half downloaded save is not shown: the game would take it for the whole one
        if let failed { throw failed }
        try Data(String(user).utf8).write(to: folder.appendingPathComponent("user"), options: .atomic)
        return fetched
    }

    private static func fetch(_ cm: SteamCM, app: UInt32, name: String) async throws -> Data {
        let r = try await cm.call("Cloud.ClientFileDownload#1", proto { b in
            b.uint(1, UInt64(app))
            b.string(2, name)
        })
        guard !r.bool(11), let url = URL(string: (r.bool(9) ? "https://" : "http://") + r.string(7) + r.string(8)) else {
            throw SteamError("Steam no dio la partida " + name)
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        for header in r.messages(10) { request.setValue(header.string(2), forHTTPHeaderField: header.string(1)) }
        let (body, answer) = try await URLSession.shared.data(for: request)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw SteamError("No bajó la partida " + name) }
        // stored zipped when that is smaller
        let size = r.int(3)
        if body.count == size { return body }
        guard let plain = SteamBytes.unzipFirst(body), plain.count == size else { throw SteamError("Partida dañada: " + name) }
        return plain
    }
}
