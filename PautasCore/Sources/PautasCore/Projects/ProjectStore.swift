import Foundation

/// Projetos como arquivos `.pautas` em pastas comuns, visíveis no app Arquivos.
public struct ProjectStore: Sendable {
    public static let fileExtension = "pautas"
    private static let versionsFolder = ".versoes"
    public let root: URL

    public init(root: URL) { self.root = root }

    public struct Entry: Identifiable, Hashable, Sendable {
        public var url: URL
        public var isFolder: Bool
        public var modified: Date
        public var id: URL { url }
        public var name: String { isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }
    }

    public struct Version: Identifiable, Hashable, Sendable {
        public var url: URL
        public var date: Date
        public var label: String
        public var id: URL { url }
    }

    /// Pastas primeiro, depois projetos do mais recente ao mais antigo.
    public func entries(in folder: URL) throws -> [Entry] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: [.skipsHiddenFiles]
        )
        .compactMap { url in
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            let isFolder = v?.isDirectory ?? false
            guard isFolder || url.pathExtension == Self.fileExtension else { return nil }
            return Entry(url: url, isFolder: isFolder, modified: v?.contentModificationDate ?? .distantPast)
        }
        .sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.isFolder ? a.name.localizedCompare(b.name) == .orderedAscending : a.modified > b.modified
        }
    }

    public func folders() -> [URL] {
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        return [root] + (all?.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true } ?? [])
    }

    public func load(_ url: URL) throws -> Score {
        var score: Score
        do {
            score = try JSONDecoder().decode(Score.self, from: Data(contentsOf: url))
        } catch is DecodingError {
            throw ImportError.invalid("O projeto está danificado e não pôde ser aberto.")
        }
        score.moveOldChords()
        try score.validate()
        return score
    }

    /// Gravação atômica: se o app for encerrado no meio, o arquivo anterior continua inteiro.
    public func save(_ score: Score, to url: URL) throws {
        try JSONEncoder().encode(score).write(to: url, options: .atomic)
    }

    public func create(_ score: Score, in folder: URL, name: String? = nil) throws -> URL {
        let url = freeURL(name ?? score.title, in: folder, isFolder: false)
        try save(score, to: url)
        return url
    }

    public func createFolder(_ name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: freeURL(name, in: folder, isFolder: true), withIntermediateDirectories: true)
    }

    public func duplicate(_ url: URL) throws -> URL {
        var score = try load(url)
        score.id = UUID()
        score.title += " (cópia)"
        return try create(score, in: url.deletingLastPathComponent())
    }

    public func rename(_ entry: Entry, to name: String) throws -> URL {
        let target = freeURL(name, in: entry.url.deletingLastPathComponent(), isFolder: entry.isFolder, ignoring: entry.url)
        if target != entry.url { try FileManager.default.moveItem(at: entry.url, to: target) }
        return target
    }

    public func move(_ url: URL, to folder: URL) throws {
        let isFolder = url.pathExtension != Self.fileExtension
        // Uma pasta não pode ir para dentro de si mesma.
        guard !(folder.standardizedFileURL.path + "/").hasPrefix(url.standardizedFileURL.path + "/") else { return }
        let name = isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        try FileManager.default.moveItem(at: url, to: freeURL(name, in: folder, isFolder: isFolder))
    }

    // MARK: Levar para outro aparelho

    /// Um ZIP com `pasta/título.musicxml` para cada partitura, que o iPad e o Android leem.
    public func exportAll() throws -> Data {
        let base = root.standardizedFileURL.path + "/"
        var files: [(name: String, data: Data)] = []
        for folder in folders() {
            for e in try entries(in: folder) where !e.isFolder {
                let path = e.url.standardizedFileURL.deletingPathExtension().path
                files.append(((path.hasPrefix(base) ? String(path.dropFirst(base.count)) : e.name) + ".musicxml", MusicXML.export(try load(e.url))))
            }
        }
        return Zip.archive(files)
    }

    public struct Arrival: Equatable, Sendable {
        public var added = 0
        /// Já estavam aqui, iguais.
        public var repeated = 0
        public var failed: [String] = []
    }

    /// Acrescenta as partituras de um ZIP. Nenhuma das que já existem é alterada.
    public func importAll(_ data: Data, into folder: URL) throws -> Arrival {
        var out = Arrival()
        for f in try Zip.files(data) {
            let path = f.name.split(separator: "/").map(String.init)
            guard let file = path.last, !f.name.hasSuffix("/"), !path.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }),
                let dot = file.lastIndex(of: "."), ["musicxml", "xml", "mxl"].contains(file[dot...].dropFirst().lowercased())
            else { continue }
            let name = String(file[..<dot])
            do {
                var xml = try f.data()
                if file.lowercased().hasSuffix(".mxl") { xml = try Zip.score(xml) }
                let target = path.dropLast().reduce(folder) { $0.appendingPathComponent(Self.clean($1), isDirectory: true) }
                let twin = target.appendingPathComponent(Self.clean(name)).appendingPathExtension(Self.fileExtension)
                if let old = try? load(twin), MusicXML.export(old) == xml {
                    out.repeated += 1
                    continue
                }
                let score = try MusicXML.importScore(xml, fallbackTitle: name).score
                try score.validate()
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                _ = try create(score, in: target, name: name)
                out.added += 1
            } catch { out.failed.append(name) }
        }
        return out
    }

    // MARK: Versões

    private func versionsURL(_ score: Score) -> URL? {
        score.id.map { root.appendingPathComponent(Self.versionsFolder).appendingPathComponent($0.uuidString) }
    }

    public func saveVersion(_ score: Score, label: String, date: Date = Date()) throws {
        guard let folder = versionsURL(score) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(Int(date.timeIntervalSince1970 * 1000)) \(Self.clean(label))"
        try save(score, to: folder.appendingPathComponent(name).appendingPathExtension(Self.fileExtension))
    }

    public func versions(of score: Score) -> [Version] {
        guard let folder = versionsURL(score), let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { url in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: " ", maxSplits: 1)
            guard let ms = parts.first.flatMap({ Double($0) }) else { return nil }
            return Version(url: url, date: Date(timeIntervalSince1970: ms / 1000), label: parts.count > 1 ? String(parts[1]) : "")
        }
        .sorted { $0.date > $1.date }
    }

    // MARK: Nomes

    private static func clean(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|\n\r\0")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Sem título" : String(cleaned.prefix(100))
    }

    private func freeURL(_ name: String, in folder: URL, isFolder: Bool, ignoring: URL? = nil) -> URL {
        let base = Self.clean(name)
        var n = 1
        while true {
            let title = n == 1 ? base : "\(base) \(n)"
            let url = isFolder ? folder.appendingPathComponent(title, isDirectory: true) : folder.appendingPathComponent(title).appendingPathExtension(Self.fileExtension)
            if url.standardizedFileURL == ignoring?.standardizedFileURL || !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }
}
