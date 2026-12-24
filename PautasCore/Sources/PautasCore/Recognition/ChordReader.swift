import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Lê uma cifra escrita à mão, como "F#m7" ou "C/E": entre as divisões dos traços que formam uma cifra,
/// fica a que a rede acha mais provável. A ordem das peças desempata formas parecidas: depois da letra, "b" é bemol, e não 6.
struct ChordReader: Sendable {
    /// Traços da própria pessoa.
    private let own: [Character: [PointCloud]]

    init(_ profile: InkProfile = InkProfile()) {
        var t: [Character: [PointCloud]] = [:]
        for x in profile.templates { if let c = x.symbol.chordText { t[c, default: []].append(PointCloud(x.strokes)) } }
        own = t
    }

    struct Reading {
        var text: String
        /// De 0 a 1, média por traço.
        var confidence: CGFloat
        /// Altura da letra, que dá a medida do resto.
        var height: CGFloat
    }

    // shortcut: sufixos com parênteses, sus e dim só pelo menu; treinar mais letras se fizerem falta.
    /// O que pode vir depois da letra e do acidente.
    private static let kinds = [
        "", "m", "7", "m7", "7M", "M7", "m7M", "6", "m6", "9", "m9", "2", "4", "5", "11", "m11", "13", "°", "°7", "+", "+7", "7M9", "7b5", "m7b5", "7#5", "7b9", "7#9", "7#11", "7b13",
    ]

    /// Texto da cifra que usa todos os traços. Com `after`, lê só a continuação de uma cifra já escrita, cuja letra tem altura `height`.
    func read(_ strokes: [InkStroke], after prefix: String = "", height: CGFloat = 0) -> Reading? {
        guard (1...20).contains(strokes.count), strokes.allSatisfy({ !$0.points.isEmpty }) else { return nil }
        var search = Search(self, strokes.sorted { $0.bounds.midX < $1.bounds.midX })
        search.run(after: prefix, height: height)
        return search.best
    }

    /// A letra ou sinal mais parecido, sem o resto da cifra. Letras maiúsculas valem em qualquer tamanho.
    func letter(_ s: [InkStroke], capital: Bool) -> Character? {
        likely(s, height: capital ? s.bounds.height : 2.5).max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Probabilidade de cada letra ou sinal. Na rede, maiúsculas têm 2,5 espaços de altura.
    private func likely(_ s: [InkStroke], height: CGFloat) -> [Character: CGFloat] {
        let k = 2.5 / max(height, 0.1)
        var out: [Character: CGFloat] = [:]
        for (c, p) in zip(SymbolNet.chordClasses, SymbolNet.chords.probabilities(s.map { $0.mapped { CGPoint(x: $0.x * k, y: $0.y * k) } })) {
            out[c == "0" ? "°" : c] = CGFloat(p)
        }
        guard !own.isEmpty else { return out }
        let cloud = PointCloud(s)
        for (c, list) in own {
            let far = list.map { pow(cloud.distance(to: $0) / 0.09, 2) }.min()!
            out[c] = max(out[c] ?? 0, 0.9 * exp(-far))
        }
        return out
    }

    private struct Search {
        /// Traços por letra.
        private static let most = 4
        private let reader: ChordReader
        private let strokes: [InkStroke]
        private var seen: [Int: [Character: CGFloat]] = [:]
        private var height: CGFloat = 1
        private var top = -CGFloat.infinity
        private(set) var best: Reading?

        init(_ reader: ChordReader, _ strokes: [InkStroke]) {
            self.reader = reader
            self.strokes = strokes
        }

        mutating func run(after prefix: String, height given: CGFloat) {
            if !prefix.isEmpty {
                height = given
                walk(0, prefix, 0)
                return
            }
            for n in 1...min(Self.most, strokes.count) {
                let root = Array(strokes[..<n]).bounds
                height = root.height
                guard height > 0.85, root.width < 2.1 * height else { continue }
                seen = [:]
                for (c, p) in likely(0, n) where Pitch.letters.contains(c) && p > 0.2 { walk(n, String(c), log(p) * CGFloat(n)) }
            }
        }

        private mutating func likely(_ i: Int, _ j: Int) -> [Character: CGFloat] {
            if let p = seen[i * 64 + j] { return p }
            let p = reader.likely(Array(strokes[i..<j]), height: height)
            seen[i * 64 + j] = p
            return p
        }

        private mutating func walk(_ i: Int, _ text: String, _ score: CGFloat) {
            guard score > top else { return }
            let next = ChordReader.next(text)
            if i == strokes.count {
                if next.whole {
                    top = score
                    best = Reading(text: text, confidence: exp(score / CGFloat(i)), height: height)
                }
                return
            }
            for j in i + 1...min(i + Self.most, strokes.count) {
                let b = Array(strokes[i..<j]).bounds
                let h = b.height / height
                let p = likely(i, j)
                for c in next.letters {
                    var own = p[c] ?? 0
                    if c == "m" || c == "M" {
                        // Quase iguais. Depois do 7 só cabe a maiúscula; antes, ela precisa ter altura de letra.
                        let (small, big) = (p["m"] ?? 0, p["M"] ?? 0)
                        own = small + big
                        if !text.hasSuffix("7"), (c == "M") != (h > 0.85 && big > small) { continue }
                    }
                    guard own > 0.004 else { continue }
                    // Dó e fá bemóis, mi e si sustenidos quase não aparecem.
                    let rare = ["Cb", "Fb", "E#", "B#"].contains { (text + String(c)).hasSuffix($0) }
                    walk(j, text + String(c), score + (log(own) - (rare ? 1.5 : 0)) * CGFloat(j - i))
                }
            }
        }
    }

    /// O que pode continuar este começo de cifra, e se ele já é uma cifra inteira.
    private static func next(_ text: String) -> (letters: Set<Character>, whole: Bool) {
        let halves = text.split(separator: "/", omittingEmptySubsequences: false)
        let accident = halves.last!.dropFirst().first.map { "#b".contains($0) } ?? false
        if halves.count > 1 {
            let bass = halves[1]
            return bass.isEmpty ? (Set(Pitch.letters), false) : (bass.count == 1 ? ["#", "b"] : [], true)
        }
        let kind = String(text.dropFirst(accident ? 2 : 1))
        var letters: Set<Character> = Set(kinds.filter { $0.count > kind.count && $0.hasPrefix(kind) }.map { $0[$0.index($0.startIndex, offsetBy: kind.count)] })
        if kind.isEmpty, !accident { letters.formUnion(["#", "b"]) }
        let whole = kinds.contains(kind)
        if whole { letters.insert("/") }
        return (letters, whole)
    }
}
