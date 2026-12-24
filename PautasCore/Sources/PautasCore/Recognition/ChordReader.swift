import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Lê uma cifra escrita à mão, como "F#m7" ou "C/E". A ordem em que as peças podem vir desempata formas parecidas:
/// depois da letra, "b" é bemol, e não 6.
struct ChordReader: Sendable {
    private let templates: [Character: [(cloud: PointCloud, user: Bool)]]

    init(_ profile: InkProfile = InkProfile()) {
        var t: [Character: [(cloud: PointCloud, user: Bool)]] = [:]
        for (c, strokes) in Self.shapes { t[c, default: []].append((PointCloud(strokes), false)) }
        for x in InkTemplates.builtIn { if let c = x.symbol.chordText { t[c, default: []].append((PointCloud(x.strokes), false)) } }
        for x in profile.templates { if let c = x.symbol.chordText { t[c, default: []].append((PointCloud(x.strokes), true)) } }
        templates = t
    }

    /// O que pode vir depois da letra e do acidente.
    private static let kinds = ["", "m", "7", "m7", "7M", "M7", "m7M", "6", "m6", "9", "m9", "2", "4", "5", "11", "m11", "13", "°", "°7", "+", "+7"]
    /// O que mais se escreve sozinho acima da pauta e não é cifra.
    private static let rivals: [PointCloud] = {
        let marks: Set<InkSymbol> = [
            .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9, .fermata, .trill, .upBow, .downBow, .marcato, .accent,
            .letterP, .letterF, .letterS, .letterM, .letterZ, .quarterRest, .sharp, .flat, .natural,
        ]
        let head = arc(0.6, 0.45, 0.6, 0.42, 0, 360)
        return InkTemplates.builtIn.filter { marks.contains($0.symbol) }.map { PointCloud($0.strokes) }
            + [[head], [head, [(1.2, 0.4), (1.2, -3)]], [head, [(0, 0.5), (0, 3.6)]]].map { PointCloud($0.map(InkStroke.init)) }
    }()

    /// Texto da cifra que usa todos os traços, na ordem em que foram escritos ou da esquerda para a direita.
    func read(_ strokes: [InkStroke]) -> String? {
        guard (1...16).contains(strokes.count), strokes.allSatisfy({ !$0.points.isEmpty }) else { return nil }
        let sorted = strokes.sorted { $0.bounds.minX < $1.bounds.minX }
        let options = (sorted == strokes ? [strokes] : [strokes, sorted]).compactMap { Search(self, $0).best }
        guard let best = options.min(by: { $0.cost < $1.cost }) else { return nil }
        if best.pieces == 1 {
            let cloud = PointCloud(strokes)
            guard Self.rivals.allSatisfy({ Self.cost(cloud, $0) > best.cost }) else { return nil }
        }
        return best.text
    }

    /// A letra ou sinal mais parecido, sem o resto da cifra.
    func letter(_ s: [InkStroke]) -> Character? { costs(s).min { ($0.value, $0.key) < ($1.value, $1.key) }?.key }

    private static func cost(_ a: PointCloud, _ b: PointCloud) -> CGFloat {
        0.4 * pow(a.distance(to: b) / 0.07, 2) + 0.5 * abs(a.width / max(a.width, a.height) - b.width / max(b.width, b.height))
    }

    /// Custo de cada letra ou sinal para um grupo de traços. Acima de 1 não parece.
    fileprivate func costs(_ s: [InkStroke]) -> [Character: CGFloat] {
        let b = s.bounds
        var out: [Character: CGFloat] = [:]
        if s.count == 1, s[0].straightness > 0.95, b.height > 0.6 {
            // Riscos: a barra do baixo cai para a esquerda, o 1 é em pé.
            let top = s[0].points.min { $0.y < $1.y }!
            if b.width > 0.12 * b.height, b.width < 1.2 * b.height, top.x > b.midX { out["/"] = 0.1 }
            if b.width < 0.3 * b.height { out["1"] = 0.15 }
        }
        guard max(b.width, b.height) > 0.2 else { return out }
        // Um anel pequeno treme demais para comparar a forma: basta ser fechado.
        let side = max(b.width, b.height)
        if s.count == 1, side < 1, min(b.width, b.height) > 0.45 * side, let f = s[0].points.first, let l = s[0].points.last, hypot(f.x - l.x, f.y - l.y) < 0.55 * side {
            out["°"] = 0.2
        }
        let cloud = PointCloud(s)
        for (c, list) in templates {
            let best = list.map { Self.cost(cloud, $0.cloud) - ($0.user ? 0.08 : 0) }.min()!
            if best < 1 { out[c] = min(out[c] ?? 1, max(0.02, best)) }
        }
        return out
    }

    private struct Search {
        struct Reading {
            var cost: CGFloat
            var text: String
            var pieces: Int
        }
        private let strokes: [InkStroke]
        /// Por começo e quantidade de traços.
        private let table: [[(bounds: CGRect, costs: [Character: CGFloat])]]
        private(set) var best: Reading?

        init(_ reader: ChordReader, _ strokes: [InkStroke]) {
            self.strokes = strokes
            table = strokes.indices.map { i in
                (1...4).filter { i + $0 <= strokes.count }.map { n in
                    let s = Array(strokes[i..<i + n])
                    return (s.bounds, reader.costs(s))
                }
            }
            for (n, first) in table[0].enumerated() where first.bounds.height > 1.2 && first.bounds.width < 1.15 * first.bounds.height {
                root = first.bounds
                for (c, cost) in first.costs where Pitch.letters.contains(c) {
                    walk(n + 1, String(c), .accidental, cost, 1, first.bounds, first.bounds.height)
                }
            }
        }

        private enum Stage: Equatable {
            case accidental, bass, bassAccidental, end
            /// Quanto do tipo já foi lido.
            case kind(String)
        }

        private mutating func walk(_ i: Int, _ text: String, _ stage: Stage, _ cost: CGFloat, _ pieces: Int, _ last: CGRect, _ height: CGFloat) {
            // Peça a mais precisa valer a pena, senão um E vira "F" e um risco.
            let mean = cost / CGFloat(pieces)
            guard mean < 0.62 else { return }
            if i == strokes.count {
                let done: Bool = switch stage {
                case .bass: false
                case .kind(let k): ChordReader.kinds.contains(k)
                default: true
                }
                let total = mean + 0.05 * CGFloat(pieces)
                if done, total < best?.cost ?? .infinity { best = Reading(cost: total, text: text, pieces: pieces) }
                return
            }
            for (n, piece) in table[i].enumerated() {
                let b = piece.bounds
                // As peças andam para a direita.
                guard b.midX > last.midX + 0.1, b.minX > last.minX + 0.3 * last.width else { continue }
                let h = b.height / height
                func go(_ c: Character, _ next: Stage) {
                    guard let own = piece.costs[c] else { return }
                    walk(i + n + 1, text + String(c), next, cost + own, pieces + 1, b, height)
                }
                let read: String? = switch stage {
                case .accidental: ""
                case .kind(let k): k
                default: nil
                }
                if stage == .accidental || stage == .bassAccidental, (0.35...1.4).contains(h) {
                    go("#", stage == .accidental ? .kind("") : .end)
                    go("b", stage == .accidental ? .kind("") : .end)
                }
                if let read {
                    for kind in ChordReader.kinds where kind.count > read.count && kind.hasPrefix(read) {
                        let c = kind[kind.index(kind.startIndex, offsetBy: read.count)]
                        let fits = switch c {
                        case "m": (0.15...0.85).contains(h)
                        case "M": (0.5...1.3).contains(h)
                        case "°": (0.1...0.6).contains(h) && b.midY < root.maxY - 0.45 * height
                        case "+": (0.2...0.9).contains(h)
                        default: (0.35...1.3).contains(h)
                        }
                        if fits { nextKinds.insert(read + String(c)) }
                    }
                    for k in nextKinds { go(k.last!, .kind(k)) }
                    nextKinds = []
                    if ChordReader.kinds.contains(read), (0.6...1.9).contains(h) { go("/", .bass) }
                }
                if stage == .bass, (0.4...1.4).contains(h) { for c in Pitch.letters { go(c, .bassAccidental) } }
            }
        }
        private var nextKinds: Set<String> = []
        private var root = CGRect.zero
    }

    // MARK: Formas

    private static func arc(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ from: Double, _ to: Double, _ n: Int = 14) -> [(Double, Double)] {
        (0...n).map { i in
            let a = (from + (to - from) * Double(i) / Double(n)) * .pi / 180
            return (cx + rx * cos(a), cy + ry * sin(a))
        }
    }

    private static let shapes: [(Character, [InkStroke])] = {
        var t: [(Character, [InkStroke])] = []
        func add(_ c: Character, _ strokes: [(Double, Double)]...) { t.append((c, strokes.map(InkStroke.init))) }
        add("A", [(0, 2), (0.75, 0), (1.5, 2)], [(0.3, 1.3), (1.2, 1.3)])
        add("A", [(0, 2), (0.5, 0.3), (0.75, 0), (1.0, 0.3), (1.4, 2)], [(0.2, 1.15), (1.25, 1.1)])
        add("A", [(0, 2), (0.05, 0.7), (0.3, 0.1), (0.7, 0), (1.05, 0.2), (1.2, 0.8), (1.25, 2)], [(0.05, 1.1), (1.2, 1.1)])
        add("B", [(0, 0), (0, 2)], [(0, 0), (0.7, 0.05), (0.95, 0.45), (0.7, 0.9), (0, 1), (0.8, 1.1), (1.1, 1.5), (0.8, 1.95), (0, 2)])
        add("B", [(0.1, 0.1), (0, 2)], [(0, 0.2), (0.5, 0), (0.9, 0.3), (0.7, 0.75), (0.2, 0.95), (0.8, 1.05), (1.0, 1.5), (0.6, 1.9), (0, 1.95)])
        add("C", [(1.3, 0.35), (0.95, 0.03), (0.5, 0.1), (0.12, 0.55), (0, 1.1), (0.2, 1.7), (0.65, 2), (1.3, 1.7)])
        add("C", arc(0.8, 1, 0.8, 1, -55, -305))
        add("D", [(0, 0), (0, 2)], [(0, 0), (0.6, 0.05), (1.1, 0.4), (1.3, 1), (1.1, 1.6), (0.6, 1.95), (0, 2)])
        add("D", [(0.1, 0.1), (0.1, 2)], [(-0.1, 0.1), (0.7, 0.1), (1.15, 0.7), (1.1, 1.4), (0.6, 1.95), (0, 2)])
        add("E", [(1.1, 0), (0, 0), (0, 2), (1.1, 2)], [(0, 1), (0.9, 1)])
        add("E", [(1.0, 0.2), (0.5, 0), (0.1, 0.35), (0.25, 0.8), (0.65, 0.92), (0.15, 1.1), (0, 1.55), (0.4, 2), (1.05, 1.8)])
        add("F", [(1.1, 0), (0, 0), (0, 2)], [(0, 0.95), (0.85, 0.95)])
        add("F", [(0.1, 0.1), (0, 2)], [(-0.15, 0.1), (1.05, 0)], [(0, 1), (0.8, 0.95)])
        add("G", arc(0.85, 1, 0.85, 1, -50, -345) + [(1.65, 1.1), (0.95, 1.1)])
        add("G", arc(0.8, 1, 0.8, 1, -55, -330) + [(1.45, 1.1), (1.45, 2.05)], [(0.9, 1.15), (1.5, 1.1)])
        add("G", [(1.3, 0.3), (0.8, 0), (0.25, 0.4), (0, 1.1), (0.3, 1.8), (0.8, 1.95), (1.25, 1.6), (1.3, 1.05), (0.75, 1.05), (1.7, 1.05)])
        add("m", [(0, 1), (0.02, 0.1), (0.1, 0.35), (0.35, 0.02), (0.55, 0.3), (0.55, 1), (0.6, 0.35), (0.85, 0.02), (1.1, 0.3), (1.1, 1)])
        add("m", [(0, 0.1), (0.05, 1), (0.15, 0.35), (0.4, 0.05), (0.55, 0.4), (0.55, 1), (0.7, 0.35), (0.95, 0.05), (1.1, 0.4), (1.15, 1), (1.3, 0.9)])
        add("M", [(0, 2), (0.1, 0), (0.8, 1.3), (1.5, 0), (1.6, 2)])
        add("M", [(0, 2), (0, 0), (0.7, 1), (1.4, 0), (1.4, 2)])
        add("°", arc(0.35, 0.35, 0.35, 0.35, -90, 270))
        add("+", [(0, 0.5), (1, 0.5)], [(0.5, 0), (0.5, 1)])
        return t
    }()
}
