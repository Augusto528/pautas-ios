import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// O que a pessoa disse que alguns traços eram, quando a leitura saiu errada.
public struct InkAnswer: Equatable, Sendable {
    public enum Meaning: Hashable, Sendable {
        case figure(NoteValue, dots: Int, rest: Bool)
        case symbol(InkSymbol)
        case chord(String)
    }
    /// Os mesmos traços entregues à leitura.
    public var strokes: [InkStroke]
    public var meaning: Meaning

    public init(_ meaning: Meaning, _ strokes: [InkStroke]) {
        self.meaning = meaning
        self.strokes = strokes
    }

    /// Sinais oferecidos na correção.
    public static let symbols: [InkSymbol] = [
        .sharp, .flat, .natural, .doubleSharp, .dot, .arc, .stem, .crescendo, .diminuendo, .accent, .marcato, .fermata, .trill, .upBow, .downBow,
        .letterP, .letterM, .letterF, .letterS, .letterZ, .gClef, .fClef, .cClef, .commonTime, .cutTime, .time24, .time34, .time44, .time38, .time68,
        .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9, .beam, .flag, .scribble,
    ]

    /// Exemplos para o treino da letra, com os traços em espaços de pauta e y = 0 na linha de cima.
    public func samples(_ local: [InkStroke]) -> [InkSample] {
        switch meaning {
        case .symbol(let s): return [InkSample(symbol: s, strokes: local)]
        case .chord(let text): return ChordReader().split(local, as: text).map { InkSample(symbol: $0.symbol, strokes: $0.strokes) }
        case .figure(let value, let dots, let rest):
            if rest {
                let symbols: [NoteValue: InkSymbol] = [.whole: .barRest, .half: .barRest, .quarter: .quarterRest, .eighth: .eighthRest, .sixteenth: .sixteenthRest, .thirtySecond: .thirtySecondRest]
                // Com ponto, os traços não são só a pausa.
                return dots == 0 ? symbols[value].map { [InkSample(symbol: $0, strokes: local)] } ?? [] : []
            }
            let figure = InkFigure(1 << value.rawValue, InkClassifier().heads(local, value).map { Int((2 * $0.midY).rounded()) }, pontos: dots)
            return [InkSample(figure: figure, strokes: local)]
        }
    }
}

extension InkClassifier {
    /// Onde estão as cabeças de uma nota que se sabe qual é.
    func heads(_ s: [InkStroke], _ value: NoteValue) -> [CGRect] {
        let found = classify(s).units.filter { $0.symbol == .filledHead || $0.symbol == .openHead }.map(\.bounds)
        // Cabeças de um acorde ficam em alturas diferentes.
        if !found.isEmpty, Set(found.map { Int((2 * $0.midY).rounded()) }).count == found.count { return found }
        let b = s.bounds
        guard value != .whole, b.height > 2.3 else { return [b] }
        // A ponta com mais tinta é a cabeça.
        let points = s.flatMap { $0.resampled(64) }
        let top = points.filter { $0.y < b.minY + 1.2 }
        let bottom = points.filter { $0.y > b.maxY - 1.2 }
        return [InkStroke(top.count > bottom.count ? top : bottom).bounds]
    }
}

extension ChordReader {
    /// Quais traços formam cada letra de uma cifra conhecida. Vazio quando a divisão não convence.
    func split(_ strokes: [InkStroke], as text: String) -> [(symbol: InkSymbol, strokes: [InkStroke])] {
        let letters = Array(text)
        let s = strokes.sorted { $0.bounds.midX < $1.bounds.midX }
        guard !letters.isEmpty, letters.count <= s.count else { return [] }
        var best: (cost: CGFloat, cuts: [Int], doubts: Int)?
        for first in 1...min(4, s.count) {
            let height = Array(s[..<first]).bounds.height
            guard height > 0.5 else { continue }
            func walk(_ i: Int, _ k: Int, _ cost: CGFloat, _ cuts: [Int], _ doubts: Int) {
                guard cost < best?.cost ?? .infinity else { return }
                if k == letters.count {
                    if i == s.count { best = (cost, cuts, doubts) }
                    return
                }
                for j in i + 1...max(i + 1, min(i + 4, s.count - (letters.count - k - 1))) where j <= s.count && (k > 0 || j == first) {
                    let p = likely(Array(s[i..<j]), height: height)[letters[k]] ?? 0.05
                    walk(j, k + 1, cost - log(max(p, 0.001)) * CGFloat(j - i), cuts + [j], doubts + (p < 0.05 ? 1 : 0))
                }
            }
            walk(0, 0, 0, [], 0)
        }
        guard let best, best.doubts * 2 <= letters.count else { return [] }
        return zip(letters, zip([0] + best.cuts, best.cuts)).compactMap { c, cut in
            InkSymbol.allCases.first { $0.chordText == c }.map { ($0, Array(s[cut.0..<cut.1])) }
        }
    }
}
