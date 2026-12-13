// Downloading a game's files with the account's license, like the Steam client (the Android SteamDownloader): the
// app's info says the current manifest of a depot; with the depot's key and a request code the manifest and its
// chunks come from Steam's content servers, get decrypted and unpacked. Resumes: finished files are listed in .done.
import Foundation

struct DepotFile: Sendable {
    struct Chunk: Sendable {
        let id: String
        let offset: UInt64
        let size: Int
    }
    let path: String
    let size: UInt64
    let chunks: [Chunk]
}

struct SteamDepot: Sendable {
    let cm: SteamCM
    let app: UInt32
    let depot: UInt32

    // pieces (up to 1 MB each) asked for at the same time
    static let atOnce = 20

    // does the account have the game?
    func owned() async throws -> Bool {
        let r = try await cm.request(EMsg.appOwnershipTicket, proto { $0.uint(1, UInt64(app)) })
        return r.body.int(1) == 1
    }

    private func key() async throws -> Data {
        let r = try await cm.request(EMsg.depotKey, proto { $0.uint(1, UInt64(depot)); $0.uint(2, UInt64(app)) })
        guard r.body.int(1) == 1 else { throw SteamError("Esta cuenta no tiene el juego", r.body.int(1)) }
        return r.body.data(3)
    }

    private func manifestId() async throws -> UInt64 {
        let tokens = try await cm.request(EMsg.accessTokens, proto { $0.uint(2, UInt64(app)) })
        let token = tokens.body.messages(3).first { $0.uint(1) == UInt64(app) }?.uint(2) ?? 0
        let info = try await cm.request(EMsg.productInfo, proto { b in
            b.message(2) { a in a.uint(1, UInt64(app)); a.uint(2, token) }
        })
        guard let found = info.body.messages(1).first else { throw SteamError("Steam no dio la información del juego") }
        var text = String(decoding: found.data(5), as: UTF8.self)
        if text.isEmpty {   // big descriptions come over HTTP
            let sha = found.data(4).map { String(format: "%02x", $0) }.joined()
            let host = info.body.string(8).isEmpty ? "clientconfig.akamai.steamstatic.com" : info.body.string(8)
            guard let url = URL(string: "https://\(host)/appinfo/\(app)/sha/\(sha).txt.gz") else { throw SteamError("Sin información del juego") }
            let packed = try await SteamHTTP.get(url)
            let size = packed.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
            text = String(decoding: SteamBytes.gunzip(packed, size: size) ?? Data(), as: UTF8.self)
        }
        let public_ = KeyValues(text)["appinfo"]["depots"][String(depot)]["manifests"]["public"]
        guard let id = UInt64(public_["gid"].value ?? public_.value ?? "") else { throw SteamError("No encuentro la versión actual del juego") }
        return id
    }

    private func servers() async throws -> [String] {
        let url = URL(string: "https://api.steampowered.com/IContentServerDirectoryService/GetServersForSteamPipe/v1/?cell_id=0&max_servers=20")!
        let json = try JSONSerialization.jsonObject(with: try await SteamHTTP.get(url)) as? [String: Any]
        let list = (json?["response"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []
        let usable = list.filter { ($0["type"] as? String == "SteamCache" || $0["type"] as? String == "CDN")
            && !($0["steam_china_only"] as? Bool ?? false) && $0["allowed_app_ids"] == nil }
        let hosts = usable.compactMap { $0["host"] as? String }
        guard !hosts.isEmpty else { throw SteamError("Steam no dio servidores de descarga") }
        return Array(hosts.prefix(10))      // Steam lists the best ones for this connection first
    }

    private func fetch(_ path: String, _ servers: [String], from: Int) async throws -> Data {
        var last: Error = SteamError("Sin servidores")
        for attempt in 0..<(servers.count + 2) {
            let host = servers[(from + attempt) % servers.count]
            do { return try await SteamHTTP.get(URL(string: "https://\(host)\(path)")!, timeout: 60, session: SteamHTTP.content) } catch { last = error }
            if Task.isCancelled { break }
        }
        throw last
    }

    private func manifest(_ id: UInt64, key: Data, servers: [String]) async throws -> [DepotFile] {
        let r = try await cm.call("ContentServerDirectory.GetManifestRequestCode#1", proto { b in
            b.uint(1, UInt64(app))
            b.uint(2, UInt64(depot))
            b.uint(3, id)
            b.string(4, "public")
        })
        let packed = try await fetch("/depot/\(depot)/manifest/\(id)/5/\(r.uint(1))", servers, from: 0)
        guard let plain = SteamBytes.unzipFirst(packed) else { throw SteamError("No se pudo leer la lista de archivos") }
        // sections: a magic number, a length, a protobuf
        var payload = Proto(), encrypted = false
        var rest = [UInt8](plain)[...]
        while rest.count >= 8 {
            let at = rest.startIndex
            func word(_ o: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(rest[at + o + $1]) << (8 * UInt32($1)) } }
            let magic = word(0), n = Int(word(4))
            guard n >= 0, rest.count - 8 >= n else { break }
            let part = Data(rest[(at + 8)..<(at + 8 + n)])
            if magic == 0x71F6_17D0 { payload = Proto(part) }
            if magic == 0x1F48_12BE { encrypted = Proto(part).bool(4) }
            rest = rest.dropFirst(8 + n)
        }
        return try payload.messages(1).compactMap { f in
            if f.int(3) & 64 != 0 { return nil }     // a folder
            var name = f.string(1)
            if encrypted {
                guard let raw = Data(base64Encoded: name, options: .ignoreUnknownCharacters), let plain = SteamBytes.decrypt(raw, key: key)
                else { throw SteamError("No se pudieron leer los nombres de los archivos") }
                name = String(decoding: plain.prefix { $0 != 0 }, as: UTF8.self)
            }
            let chunks = f.messages(6).map { c in
                DepotFile.Chunk(id: c.data(1).map { String(format: "%02x", $0) }.joined(), offset: c.uint(3), size: c.int(4))
            }
            return DepotFile(path: name.replacingOccurrences(of: "\\", with: "/"), size: f.uint(2), chunks: chunks)
        }
    }

    // the depot's files and their sizes
    func files() async throws -> [(path: String, size: UInt64)] {
        let key = try await key()
        let id = try await manifestId()
        let servers = try await servers()
        return try await manifest(id, key: key, servers: servers).map { ($0.path, $0.size) }
    }

    // want: which files; progress: bytes done and in all
    func download(to folder: URL, want: (String) -> Bool, progress: @Sendable (UInt64, UInt64) async -> Void) async throws {
        let key = try await key()
        let id = try await manifestId()
        let servers = try await servers()
        let files = try await manifest(id, key: key, servers: servers).filter { want($0.path) }
        // a path from outside must stay inside the folder
        guard !files.contains(where: { $0.path.hasPrefix("/") || $0.path.split(separator: "/").contains("..") }) else {
            throw SteamError("Lista de archivos no válida")
        }
        let total = files.reduce(0) { $0 + $1.size }
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let doneList = folder.appendingPathComponent(".done-\(id)")
        var done = Set((try? String(contentsOf: doneList, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [])
        var got: UInt64 = 0
        let todo = files.filter { file in
            let have = (try? manager.attributesOfItem(atPath: folder.appendingPathComponent(file.path).path))?[.size] as? NSNumber
            if done.contains(file.path), have?.uint64Value == file.size { got += file.size; return false }
            return true
        }
        if !manager.fileExists(atPath: doneList.path) { manager.createFile(atPath: doneList.path, contents: nil) }
        let list = try FileHandle(forWritingTo: doneList)
        defer { try? list.close() }
        try list.seekToEnd()
        // The pieces of all the files in one queue, many at a time: with a few big files or thousands of small ones
        // the connection stays full. The files being written are the ones with pieces on the way.
        var writing: [Int: (handle: FileHandle, left: Int)] = [:]
        defer { writing.values.forEach { try? $0.handle.close() } }
        func finished(_ file: Int) throws {
            done.insert(todo[file].path)
            try list.write(contentsOf: Data("\n\(todo[file].path)".utf8))
        }
        try await withThrowingTaskGroup(of: (Int, UInt64, Data).self) { group in
            var file = 0, piece = 0, started = 0
            // starts the next piece; false when there are none left
            func add() throws -> Bool {
                while file < todo.count {
                    if piece == 0 {
                        let url = folder.appendingPathComponent(todo[file].path)
                        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        manager.createFile(atPath: url.path, contents: nil)
                        let handle = try FileHandle(forWritingTo: url)
                        try handle.truncate(atOffset: todo[file].size)
                        if todo[file].chunks.isEmpty {
                            try handle.close()
                            try finished(file)
                            file += 1
                            continue
                        }
                        writing[file] = (handle, todo[file].chunks.count)
                    }
                    let chunk = todo[file].chunks[piece], at = file, start = started
                    started += 1
                    piece += 1
                    if piece == todo[file].chunks.count { file += 1; piece = 0 }
                    group.addTask {
                        var last: Error = SteamError("Descarga fallida")
                        for attempt in 0..<4 {
                            do {
                                let packed = try await fetch("/depot/\(depot)/chunk/\(chunk.id)", servers, from: start + attempt)
                                guard let plain = SteamBytes.decrypt(packed, key: key), let data = SteamBytes.unpackChunk(plain, size: chunk.size)
                                else { throw SteamError("Un pedazo llegó dañado") }
                                return (at, chunk.offset, data)
                            } catch { last = error }
                            try Task.checkCancellation()
                        }
                        throw last
                    }
                    return true
                }
                return false
            }
            for _ in 0..<Self.atOnce { if try !add() { break } }
            while let (at, offset, data) = try await group.next() {
                guard var target = writing[at] else { continue }
                try target.handle.seek(toOffset: offset)
                try target.handle.write(contentsOf: data)
                target.left -= 1
                if target.left == 0 {
                    try target.handle.close()
                    writing[at] = nil
                    try finished(at)
                } else {
                    writing[at] = target
                }
                got += UInt64(data.count)
                await progress(got, total)
                _ = try add()
            }
        }
        await progress(total, total)
    }
}

// Valve's text format: "key" "value" or "key" { ... }
struct KeyValues {
    var value: String?
    private var children: [String: KeyValues] = [:]

    subscript(_ key: String) -> KeyValues { children[key.lowercased()] ?? KeyValues() }

    private init() {}

    init(_ text: String) {
        var tokens: [(String, Bool)] = []      // text, is a brace
        var i = text.unicodeScalars.makeIterator()
        while let c = i.next() {
            if c == "{" || c == "}" { tokens.append((String(c), true)) }
            else if c == "\"" {
                var s = String.UnicodeScalarView()
                while let d = i.next(), d != "\"" {
                    if d == "\\", let e = i.next() { s.append(e == "n" ? "\n" : e == "t" ? "\t" : e) } else { s.append(d) }
                }
                tokens.append((String(s), false))
            }
        }
        var at = 0
        func block() -> KeyValues {
            var node = KeyValues()
            while at < tokens.count {
                let (key, brace) = tokens[at]
                at += 1
                if brace { if key == "}" { break } else { continue } }
                guard at < tokens.count else { break }
                let (next, isBrace) = tokens[at]
                at += 1
                if isBrace && next == "{" { node.children[key.lowercased()] = block() }
                else { var leaf = KeyValues(); leaf.value = next; node.children[key.lowercased()] = leaf }
            }
            return node
        }
        self = block()
    }
}
