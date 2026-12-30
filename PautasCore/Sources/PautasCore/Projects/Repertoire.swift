import Foundation

/// Partituras em ordem, para uma missa ou uma apresentação.
public struct Repertoire: Codable, Hashable, Identifiable, Sendable {
    public struct Item: Codable, Hashable, Identifiable, Sendable {
        /// O `id` da partitura, que sobrevive a renomear e mover.
        public var id: UUID
        public var name: String
        /// Onde estava, a partir da raiz da biblioteca, para não precisar procurar.
        public var path: String
    }
    public var id = UUID()
    public var name: String
    public var items: [Item] = []

    public init(name: String) { self.name = name }
}

extension ProjectStore {
    private var repertoiresURL: URL { root.appendingPathComponent(".repertorios.json") }
    static let repertoiresInBackup = "repertorios.json"

    public func repertoires() throws -> [Repertoire] {
        guard FileManager.default.fileExists(atPath: repertoiresURL.path) else { return [] }
        return try JSONDecoder().decode([Repertoire].self, from: Data(contentsOf: repertoiresURL))
    }

    public func save(_ all: [Repertoire]) throws { try JSONEncoder().encode(all).write(to: repertoiresURL, options: .atomic) }

    public func item(for url: URL) throws -> Repertoire.Item {
        var score = try load(url)
        if score.id == nil {
            score.id = UUID()
            try save(score, to: url)
        }
        let base = root.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return Repertoire.Item(id: score.id!, name: url.deletingPathExtension().lastPathComponent, path: path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent)
    }

    /// A partitura de um item, mesmo que tenha mudado de nome ou de pasta.
    public func url(of item: Repertoire.Item) -> URL? {
        let hint = root.appendingPathComponent(item.path)
        if let score = try? load(hint), score.id == item.id { return hint }
        let all = (try? library()) ?? []
        // Pelo nome quando veio de outro aparelho e aqui já havia a mesma música.
        return (all.first { $0.score.id == item.id } ?? all.first { $0.name == item.name })?.url
    }

    /// Troca o `id` de uma partitura, levando junto as versões e os repertórios.
    public func adopt(_ id: UUID, _ url: URL) throws {
        var score = try load(url)
        let old = score.id
        guard old != id else { return }
        let from = versionsURL(score)
        score.id = id
        if let from, let to = versionsURL(score), FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) { try FileManager.default.moveItem(at: from, to: to) }
        try save(score, to: url)
        var lists = try repertoires()
        for r in lists.indices { for i in lists[r].items.indices where lists[r].items[i].id == old { lists[r].items[i].id = id } }
        if !lists.isEmpty { try save(lists) }
    }

    // MARK: Backup

    /// Tudo o que há na biblioteca, no formato do próprio app: volumes, anotações e repertórios vão junto. As versões não vão.
    public func backup() throws -> (data: Data, failed: [String]) {
        var out = try pack { ("." + Self.fileExtension, try JSONEncoder().encode($0)) }
        let lists = try repertoires()
        if !lists.isEmpty { out.files.append((Self.repertoiresInBackup, try JSONEncoder().encode(lists))) }
        return (Zip.archive(out.files), out.failed)
    }

    /// Acrescenta os repertórios de um backup que ainda não existem aqui.
    public func receiveRepertoires(_ zip: Data) throws {
        guard let file = try Zip.files(zip).first(where: { $0.name == Self.repertoiresInBackup }) else { return }
        let mine = try repertoires()
        let new = try JSONDecoder().decode([Repertoire].self, from: file.data()).filter { r in !mine.contains { $0.id == r.id } }
        if !new.isEmpty { try save(mine + new) }
    }
}
