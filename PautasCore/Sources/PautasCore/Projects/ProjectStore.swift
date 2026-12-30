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

    public func load(_ url: URL) throws -> Score { try Self.decode(Data(contentsOf: url)) }

    static func decode(_ data: Data) throws -> Score {
        var score: Score
        do {
            score = try JSONDecoder().decode(Score.self, from: data)
        } catch is DecodingError {
            throw ImportError.invalid("O projeto está danificado e não pôde ser aberto.")
        }
        score.moveOldChords()
        // Até a 2.0 era gravado como título e saía impresso.
        if score.title == "Sem título" { score.title = "" }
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
        score.title = (score.title.isEmpty ? url.deletingPathExtension().lastPathComponent : score.title) + " (cópia)"
        return try create(score, in: url.deletingLastPathComponent())
    }

    /// O nome do arquivo e o título da partitura são sempre o mesmo.
    public func rename(_ entry: Entry, to name: String) throws -> URL {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !entry.isFolder, !title.isEmpty, var score = try? load(entry.url), score.title != title {
            score.title = title
            try save(score, to: entry.url)
        }
        let target = freeURL(name, in: entry.url.deletingLastPathComponent(), isFolder: entry.isFolder, ignoring: entry.url)
        if target != entry.url { try FileManager.default.moveItem(at: entry.url, to: target) }
        return target
    }

    /// Dá ao arquivo o nome do título.
    public func follow(title: String, _ url: URL) throws -> URL {
        guard !title.isEmpty else { return url }
        let target = freeURL(title, in: url.deletingLastPathComponent(), isFolder: false, ignoring: url)
        if target.standardizedFileURL != url.standardizedFileURL { try FileManager.default.moveItem(at: url, to: target) }
        return target
    }

    /// Todas as partituras, com o texto em que a busca procura: nome, título, subtítulo e compositor.
    public func index() -> [(entry: Entry, text: String)] {
        folders().flatMap { (try? entries(in: $0)) ?? [] }.filter { !$0.isFolder }.map { e in
            let s = try? load(e.url)
            return (e, Self.searchable([e.name, s?.title, s?.subtitle, s?.composer].compactMap { $0 }.joined(separator: " ")))
        }
    }

    /// Sem acentos nem maiúsculas.
    public static func searchable(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }

    public func move(_ url: URL, to folder: URL) throws {
        let isFolder = url.pathExtension != Self.fileExtension
        // Uma pasta não pode ir para dentro de si mesma.
        guard !(folder.standardizedFileURL.path + "/").hasPrefix(url.standardizedFileURL.path + "/"),
            url.deletingLastPathComponent().standardizedFileURL.path != folder.standardizedFileURL.path
        else { return }
        let name = isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        try FileManager.default.moveItem(at: url, to: freeURL(name, in: folder, isFolder: isFolder))
    }

    // MARK: Levar para outro aparelho

    /// Um ZIP com `pasta/título.musicxml` para cada partitura, que o iPad e o Android leem. `failed` são as que não puderam ser lidas.
    public func exportAll() throws -> (data: Data, failed: [String]) {
        let out = try pack { (".musicxml", MusicXML.export($0)) }
        return (Zip.archive(out.files), out.failed)
    }

    func pack(_ make: (Score) throws -> (ext: String, data: Data)) throws -> (files: [(name: String, data: Data)], failed: [String]) {
        let base = root.standardizedFileURL.path + "/"
        var files: [(name: String, data: Data)] = []
        var failed: [String] = []
        for folder in folders() {
            for e in try entries(in: folder) where !e.isFolder {
                let path = e.url.standardizedFileURL.deletingPathExtension().path
                guard let score = try? load(e.url) else {
                    failed.append(e.name)
                    continue
                }
                let made = try make(score)
                files.append(((path.hasPrefix(base) ? String(path.dropFirst(base.count)) : e.name) + made.ext, made.data))
            }
        }
        return (files, failed)
    }

    // MARK: Versões

    func versionsURL(_ score: Score) -> URL? {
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

    /// Nome que serve para um arquivo em qualquer sistema.
    public static func clean(_ name: String) -> String {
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
