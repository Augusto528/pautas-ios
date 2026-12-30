import Foundation

/// Partitura lida de um arquivo ou separada para envio.
public struct TravelingScore: Identifiable, Sendable {
    public let id = UUID()
    public var name: String
    /// Pastas dentro de um ZIP.
    public var folder: [String] = []
    public var score: Score
    public var warnings: [String] = []
    public var modified: Date?
    /// Arquivo de origem, quando é da biblioteca.
    public var url: URL?

    public init(name: String, folder: [String] = [], score: Score, warnings: [String] = [], modified: Date? = nil, url: URL? = nil) {
        self.name = name
        self.folder = folder
        self.score = score
        self.warnings = warnings
        self.modified = modified
        self.url = url
    }

    var titleKey: String { (score.title.isEmpty ? name : score.title).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// A música sem o título, como fica depois de ir e voltar por MusicXML.
    var music: Data {
        var s = score
        s.title = ""
        if let back = try? MusicXML.importScore(MusicXML.export(s), fallbackTitle: "").score { s = back }
        s.title = ""
        return MusicXML.export(s)
    }

    /// Lê um arquivo, que no caso do ZIP pode ter várias partituras. `failed` são as que não puderam ser lidas.
    public static func read(_ file: String, _ data: Data, modified: Date? = nil) throws -> (scores: [TravelingScore], failed: [String]) {
        let path = file.split(separator: "/").map(String.init)
        guard let last = path.last else { throw ImportError.invalid("Arquivo sem nome.") }
        let dot = last.lastIndex(of: ".") ?? last.endIndex
        let name = String(last[..<dot])
        var imported: Imported
        switch last[dot...].dropFirst().lowercased() {
        case "zip":
            var out: (scores: [TravelingScore], failed: [String]) = ([], [])
            for f in try Zip.files(data) {
                let inside = f.name.split(separator: "/").map(String.init)
                guard let entry = inside.last, !f.name.hasSuffix("/"), !inside.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }),
                    [".musicxml", ".xml", ".mxl", ".pautas"].contains(where: entry.lowercased().hasSuffix)
                else { continue }
                do {
                    for var s in try read(entry, f.data()).scores {
                        s.folder = inside.dropLast()
                        out.scores.append(s)
                    }
                } catch { out.failed.append(String(entry[..<(entry.lastIndex(of: ".") ?? entry.endIndex)])) }
            }
            guard !out.scores.isEmpty || !out.failed.isEmpty else { throw ImportError.invalid("Este ZIP não tem partituras.") }
            return out
        case ProjectStore.fileExtension: imported = Imported(score: try ProjectStore.decode(data), warnings: [])
        case "mid", "midi": imported = try MIDIFile.importScore(data, title: name)
        case "mxl": imported = try MusicXML.importScore(Zip.score(data), fallbackTitle: name)
        default: imported = try MusicXML.importScore(data, fallbackTitle: name)
        }
        if imported.score.title == "Sem título" { imported.score.title = "" }
        try imported.score.validate()
        return ([TravelingScore(name: name, score: imported.score, warnings: imported.warnings, modified: modified)], [])
    }
}

/// Partituras de um lado comparadas com as que já existem do outro. Nada é substituído sem uma resposta da pessoa.
public struct ScoreMatch: Identifiable, Sendable {
    public enum Choice: Sendable { case skip, replace, keepBoth }

    public struct Twin: Sendable {
        /// A mesma música, ainda que com outro título. Senão, só o título é igual.
        public var same: Bool
        public var other: TravelingScore
        /// A outra também está neste lote, e não entre as que já existiam.
        public var inBatch: Bool
    }

    public let id = UUID()
    public let scores: [TravelingScore]
    public private(set) var twins: [UUID: Twin] = [:]
    private let titles: Set<String>

    public init(_ scores: [TravelingScore], existing: [TravelingScore]) {
        self.scores = scores
        titles = Set((existing + scores).map(\.titleKey))
        var known: [UUID: Data] = [:]
        // Ida e volta por MusicXML custa caro: só vale para quem tem o mesmo tamanho.
        func same(_ a: TravelingScore, _ b: TravelingScore) -> Bool {
            guard a.score.measures.count == b.score.measures.count, a.score.parts.count == b.score.parts.count else { return false }
            for s in [a, b] where known[s.id] == nil { known[s.id] = s.music }
            return known[a.id] == known[b.id]
        }
        var seen = existing.map { ($0, false) }
        for s in scores {
            if let twin = seen.first(where: { same($0.0, s) }) {
                twins[s.id] = Twin(same: true, other: twin.0, inBatch: twin.1)
            } else if let twin = seen.first(where: { $0.0.titleKey == s.titleKey }) {
                twins[s.id] = Twin(same: false, other: twin.0, inBatch: twin.1)
            }
            seen.append((s, true))
        }
    }

    /// A mesma música, ainda que com outro título.
    public static func same(_ a: Score, _ b: Score) -> Bool {
        a.measures.count == b.measures.count && a.parts.count == b.parts.count && TravelingScore(name: "", score: a).music == TravelingScore(name: "", score: b).music
    }

    /// Pular o que já existe igual e não perder uma música diferente.
    public var suggested: [UUID: Choice] { twins.mapValues { $0.same ? .skip : .keepBoth } }

    /// O que fazer com cada partitura, com o título já trocado quando as duas ficam. `over` é a que sai.
    func plan(_ choices: [UUID: Choice]) -> [(item: TravelingScore, over: Twin?)] {
        var taken = titles
        return scores.compactMap { s in
            guard let twin = twins[s.id] else { return (s, nil) }
            switch choices[s.id] ?? .skip {
            case .skip: return nil
            case .replace: return (s, twin)
            case .keepBoth:
                var s = s
                // As duas não podem dividir as versões guardadas.
                s.score.id = UUID()
                let name = s.name.trimmingCharacters(in: .whitespaces)
                let title = s.score.title.isEmpty ? name : s.score.title.trimmingCharacters(in: .whitespaces)
                var n = 2
                repeat {
                    s.score.title = "\(title) (\(n))"
                    s.name = "\(name) (\(n))"
                    n += 1
                } while !taken.insert(s.titleKey).inserted
                return (s, nil)
            }
        }
    }

    /// Arquivos para enviar, um MusicXML por partitura. Quem substitui sai com o nome do arquivo que já estava lá.
    public func files(_ choices: [UUID: Choice]) -> [(name: String, data: Data)] {
        var out: [(id: UUID, name: String, data: Data)] = []
        var used = Set<String>()
        for (item, over) in plan(choices) {
            var name = ProjectStore.clean(item.name)
            if let over {
                name = ProjectStore.clean(over.other.name)
                if let i = out.firstIndex(where: { $0.id == over.other.id }) { used.remove(out.remove(at: i).name.lowercased()) }
            }
            // Duas partituras de pastas diferentes podem ter o mesmo nome de arquivo.
            let base = name
            var n = 2
            while !used.insert(name.lowercased()).inserted {
                name = "\(base) (\(n))"
                n += 1
            }
            out.append((item.id, name, MusicXML.export(item.score)))
        }
        return out.map { ($0.name + ".musicxml", $0.data) }
    }
}

extension ProjectStore {
    public struct Arrival: Equatable, Sendable {
        public var added: [URL] = []
        public var replaced: [URL] = []
        public var skipped = 0
    }

    /// Todas as partituras da biblioteca que podem ser lidas.
    public func library() throws -> [TravelingScore] {
        try folders().flatMap(entries).filter { !$0.isFolder }.compactMap { e in
            (try? load(e.url)).map { TravelingScore(name: e.name, score: $0, modified: e.modified, url: e.url) }
        }
    }

    /// Guarda as partituras que chegaram, conforme as respostas. A substituída vai para as versões da nova.
    public func receive(_ match: ScoreMatch, _ choices: [UUID: ScoreMatch.Choice], into folder: URL) throws -> Arrival {
        var out = Arrival()
        var placed: [UUID: URL] = [:]
        let plan = match.plan(choices)
        out.skipped = match.scores.count - plan.count
        for (item, over) in plan {
            if let over, let url = over.inBatch ? placed[over.other.id] : over.other.url {
                var old = try load(url)
                let id = old.id ?? UUID()
                old.id = id
                try saveVersion(old, label: "Antes de substituir")
                var score = item.score
                score.id = id
                try save(score, to: url)
                placed[item.id] = url
                if !over.inBatch { out.replaced.append(url) }
                continue
            }
            let target = item.folder.reduce(folder) { $0.appendingPathComponent(Self.clean($1), isDirectory: true) }
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let url = try create(item.score, in: target, name: item.score.title.isEmpty ? item.name : nil)
            placed[item.id] = url
            out.added.append(url)
        }
        return out
    }
}
