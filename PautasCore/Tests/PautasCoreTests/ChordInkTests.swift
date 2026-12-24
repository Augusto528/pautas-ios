import Foundation
import Testing

@testable import PautasCore

/// Cifras escritas à mão acima da pauta. Os desenhos são independentes dos modelos do leitor.
@Suite struct ChordInkTests {
    typealias Shape = [[(Double, Double)]]

    /// Altura 1, base em y = 0, largura solta.
    static let letters: [Character: [Shape]] = [
        "A": [
            [[(0, 0), (0.35, -1), (0.7, 0)], [(0.12, -0.4), (0.6, -0.4)]], [[(0.38, -1), (0, 0)], [(0.38, -1), (0.75, 0)], [(0.15, -0.33), (0.65, -0.36)]],
            [[(0, 0), (0.3, -0.9), (0.4, -1), (0.5, -0.9), (0.72, 0), (0.6, -0.4), (0.12, -0.38)]],
        ],
        "B": [
            [[(0, -1), (0, 0)], [(0, -1), (0.35, -0.97), (0.45, -0.77), (0.33, -0.56), (0, -0.52), (0.4, -0.47), (0.52, -0.24), (0.38, -0.02), (0, 0)]],
            [[(0.02, 0), (0.05, -1), (0.35, -0.98), (0.45, -0.75), (0.1, -0.53), (0.45, -0.42), (0.5, -0.15), (0.3, 0), (0, 0)]],
        ],
        "C": [
            [[(0.66, -0.83), (0.45, -1), (0.18, -0.9), (0, -0.5), (0.15, -0.1), (0.42, 0), (0.68, -0.15)]],
            [[(0.55, -0.95), (0.3, -0.97), (0.05, -0.7), (0, -0.35), (0.2, -0.03), (0.6, -0.05)]],
        ],
        "D": [
            [[(0, -1), (0, 0)], [(0, -1), (0.35, -0.95), (0.62, -0.7), (0.62, -0.3), (0.35, -0.03), (0, 0)]],
            [[(0.03, 0), (0.03, -1), (0.4, -0.93), (0.65, -0.55), (0.5, -0.12), (0.05, 0)]],
        ],
        "E": [
            [[(0, -1), (0, 0)], [(0, -1), (0.5, -1)], [(0, -0.52), (0.42, -0.52)], [(0, 0), (0.52, 0)]], [[(0.5, -1), (0, -0.98), (0, -0.02), (0.52, 0)], [(0, -0.5), (0.42, -0.52)]],
            [[(0, -1), (0, 0), (0.5, 0)], [(0, -1), (0.5, -1.02)], [(0, -0.5), (0.4, -0.5)]],
        ],
        "F": [
            [[(0, -1), (0, 0)], [(0, -1), (0.52, -1)], [(0, -0.52), (0.42, -0.52)]], [[(0.55, -1), (0.02, -0.97), (0, 0)], [(0, -0.5), (0.4, -0.53)]],
        ],
        "G": [
            [[(0.66, -0.83), (0.45, -1), (0.18, -0.9), (0, -0.5), (0.15, -0.1), (0.42, 0), (0.68, -0.15), (0.7, -0.45), (0.42, -0.45)]],
            [[(0.6, -0.9), (0.3, -1), (0.02, -0.6), (0.08, -0.2), (0.35, 0), (0.62, -0.2)], [(0.38, -0.45), (0.66, -0.45), (0.66, 0.02)]],
        ],
        "#": [[[(0.18, -0.95), (0.12, 0)], [(0.42, -1), (0.38, -0.03)], [(0, -0.62), (0.58, -0.7)], [(0, -0.3), (0.56, -0.36)]]],
        "b": [[[(0, -1), (0.02, 0), (0.25, -0.05), (0.38, -0.25), (0.25, -0.48), (0.03, -0.35)]]],
        "m": [[[(0, 0), (0, -0.45), (0.05, -0.35), (0.18, -0.46), (0.28, -0.35), (0.28, 0), (0.3, -0.33), (0.44, -0.46), (0.55, -0.34), (0.56, 0)]]],
        "M": [[[(0, 0), (0.05, -1), (0.38, -0.4), (0.7, -1), (0.76, 0)]], [[(0, -0.95), (0, 0)], [(0, -0.95), (0.35, -0.35), (0.7, -0.95), (0.72, 0)]]],
        "7": [[[(0, -0.95), (0.5, -1), (0.2, 0)]], [[(0.02, -1), (0.52, -0.98), (0.18, 0)], [(0.12, -0.5), (0.48, -0.5)]]],
        "6": [[[(0.42, -1), (0.12, -0.65), (0, -0.25), (0.2, 0), (0.45, -0.2), (0.3, -0.45), (0.05, -0.3)]]],
        "9": [[[(0.45, -0.85), (0.2, -1), (0.02, -0.75), (0.2, -0.52), (0.45, -0.75), (0.45, -0.9), (0.4, 0)]]],
        "4": [[[(0.3, -1), (0, -0.35), (0.55, -0.35)], [(0.4, -0.65), (0.4, 0)]]],
        "°": [[[(0.12, -1), (0, -0.88), (0.12, -0.75), (0.25, -0.87), (0.13, -1)]]],
        "+": [[[(0, -0.4), (0.45, -0.4)], [(0.22, -0.65), (0.22, -0.15)]]],
        "/": [[[(0.45, -1.1), (0, 0.1)]]],
    ]

    static func write(_ text: String, _ h: inout Hand, x: Double, y: Double, size: Double, variant: Int) -> Double {
        var at = x
        for c in text {
            let v = letters[c]!
            let shape = v[variant % v.count].map { $0.map { ($0.0 * size, $0.1 * size) } }
            h.draw(shape, x: at, y: y)
            at += (shape.joined().map(\.0).max()! + 0.2 * size)
        }
        return at
    }

    static let texts = [
        "A", "B", "C", "D", "E", "F", "G", "Bb", "Eb", "Ab", "Db", "F#", "C#", "G#", "Am", "Em", "F#m", "Bbm", "C7", "G7", "Am7", "C#m7", "F7M", "Bb7M", "D6", "Gm6", "C9", "A4", "B°", "C#°", "E+", "C/E",
        "D/F#", "Am7/G", "G/B",
    ]

    @Test func lettersAndKinds() {
        let reader = ChordReader()
        var right = 0
        var total = 0
        var wrong: [String: Int] = [:]
        for t in Self.texts {
            for seed in 0..<12 {
                var h = Hand(seed: seed * 31)
                _ = Self.write(t, &h, x: 0, y: -1.5, size: [1.6, 2.2, 3][seed % 3], variant: seed)
                let got = reader.read(h.strokes)?.text
                total += 1
                if got == t { right += 1 } else { wrong["\(t)→\(got ?? "?")", default: 0] += 1 }
            }
        }
        print("reconhecimento cifras \(100 * right / total)%", wrong.sorted { $0.value > $1.value }.prefix(25).map { "\($0.value)× \($0.key)" })
        #expect(Double(right) / Double(total) > 0.93)
    }

    /// Letras de pessoas de verdade, que não participaram do treino da rede. O sustenido e o + são simulados.
    /// Vêm de papel digitalizado (NIST SD19); ficaram as de até 4 traços, porque mais que isso é falha da conversão em traços.
    @Test func realLetters() throws {
        let url = Bundle.module.url(forResource: "letras-nist", withExtension: "json")!
        let bank = try JSONDecoder().decode([String: [[[Double]]]].self, from: Data(contentsOf: url))
        let reader = ChordReader()
        var right = 0
        var total = 0
        var wrong: [String: Int] = [:]
        for t in Self.texts {
            for n in 0..<20 {
                var h = Hand(seed: n * 31)
                var at = 0.0
                for (i, c) in t.enumerated() {
                    let k: Double = c.isNumber && i > 0 ? 0.8 : c == "°" ? 0.35 : 1
                    if let list = bank[c == "°" ? "0" : String(c)] {
                        let s = list[(n * 7 + i * 3) % list.count].map { p in stride(from: 0, to: p.count, by: 2).map { (p[$0] * k, p[$0 + 1] * k) } }
                        let x0 = s.joined().map(\.0).min()!
                        let y1 = c == "°" ? s.joined().map(\.1).min()! + 2.5 : s.joined().map(\.1).max()!
                        h.strokes += s.map { InkStroke($0.map { CGPoint(x: $0.0 - x0 + at, y: $0.1 - y1) }) }
                        at += s.joined().map(\.0).max()! - x0 + 0.4
                    } else {
                        at = Self.write(String(c), &h, x: at, y: -2.2, size: 2, variant: n) + 0.1
                    }
                }
                let got = reader.read(h.strokes)?.text
                total += 1
                if got == t { right += 1 } else { wrong["\(t)→\(got ?? "?")", default: 0] += 1 }
            }
        }
        print("reconhecimento cifras reais \(100 * right / total)%", wrong.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(40).map { "\($0.value)× \($0.key)" })
        #expect(Double(right) / Double(total) > 0.8)
    }

    /// Escreve sobre a primeira página e devolve o resultado. `x` em espaços a partir do começo do compasso.
    private func ink(_ score: Score, seed: Int = 1, _ body: (inout Hand) -> Void) -> InkResult {
        var h = Hand(seed: seed)
        body(&h)
        let layout = ScoreLayout(score)
        let system = layout.pages[0].systems[0]
        let strokes = h.strokes.map { $0.mapped { CGPoint(x: system.measures[0].contentX + $0.x * layout.space, y: system.staves[0].top + $0.y * layout.space) } }
        return InkInterpreter().interpret(strokes, score: score, layout: layout, page: 0, voice: 0)
    }

    private func violin(_ bar: [Event]) -> Score {
        var s = Score(title: "", instruments: [.with(id: "violin")], measureCount: 2)
        s.parts[0].staves[0][0].voices[0] = bar
        return s
    }

    private func x(_ s: Score, _ tick: Int) -> Double {
        let l = ScoreLayout(s)
        let b = l.pages[0].systems[0].measures[0]
        return Double((b.columns.first { $0.tick == tick }!.x - b.contentX) / l.space)
    }

    @Test func chordsLandOnBeatsAndNotes() {
        let q = ticksPerQuarter
        // Compasso vazio: começo e metade, sem criar pausas.
        var s = violin([])
        let b = ScoreLayout(s).pages[0].systems[0].measures[0]
        let width = Double((b.x1 - b.contentX) / ScoreLayout(s).space)
        var r = ink(s) { h in
            _ = Self.write("Am", &h, x: 0.8, y: -2, size: 2, variant: 0)
            _ = Self.write("F#", &h, x: width * 0.52, y: -2, size: 2, variant: 0)
        }
        #expect(r.leftover.isEmpty)
        #expect(r.score.parts[0].staves[0][0].chords == [.init(tick: 0, text: "Am"), .init(tick: 2 * q, text: "F#")])
        #expect(r.score.parts[0].staves[0][0].voices == [[], []])
        // Sobre a terceira semínima, escrita junto com uma nota nova.
        s = violin(["C", "D", "E", "F"].map { Event(Duration(.quarter), pitches: [Pitch($0, 5)]) })
        r = ink(s) { h in _ = Self.write("Bb7", &h, x: x(s, 2 * q) - 0.3, y: -2.2, size: 2, variant: 1) }
        #expect(r.score.parts[0].staves[0][0].chords == [.init(tick: 2 * q, text: "Bb7")] && r.leftover.isEmpty)
        #expect(r.score.parts[0].staves[0][0].voices == s.parts[0].staves[0][0].voices)
        // Escrever por cima troca.
        s = r.score
        r = ink(s) { h in _ = Self.write("G", &h, x: x(s, 2 * q) - 0.2, y: -2, size: 2, variant: 0) }
        #expect(r.score.parts[0].staves[0][0].chords == [.init(tick: 2 * q, text: "G")])
        // Sufixo escrito depois, ao lado da cifra impressa.
        let l = ScoreLayout(r.score)
        let g = l.pages[0].items.first { $0.symbol == .chord(part: 0, staff: 0, measure: 0, tick: 2 * q) }!.op.bounds(l.space)
        let (gx, gy) = (Double((g.maxX - l.pages[0].systems[0].measures[0].contentX) / l.space), Double((g.maxY - l.pages[0].systems[0].staves[0].top) / l.space))
        r = ink(r.score) { h in _ = Self.write("m7", &h, x: gx + 0.4, y: gy, size: 2, variant: 0) }
        #expect(r.score.parts[0].staves[0][0].chords == [.init(tick: 2 * q, text: "Gm7")] && r.leftover.isEmpty, "\(String(describing: r.score.parts[0].staves[0][0].chords)) \(r.leftover.count)")
        r = ink(violin([])) { h in
            h.quarter(1.5, 3)
            h.quarter(5, 4)
            _ = Self.write("D", &h, x: 4.6, y: -2, size: 2, variant: 0)
        }
        #expect(r.score.parts[0].staves[0][0].voices[0].filter { !$0.isRest }.count == 2)
        #expect(r.score.parts[0].staves[0][0].chords == [.init(tick: q, text: "D")])
    }

    /// O que já se escrevia acima da pauta continua sendo o que era.
    @Test func otherSignsAreNotChords() {
        let notes = ["C", "D", "E", "F"].map { Event(Duration(.quarter), pitches: [Pitch($0, 5)]) }
        var wrong: [String] = []
        for symbol in [InkSymbol.digit3, .digit5, .digit6, .fermata, .trill, .accent, .marcato, .upBow, .downBow, .letterP, .letterM, .sharp, .natural, .quarterRest] {
            for t in InkTemplates.builtIn where t.symbol == symbol {
                for seed in 0..<8 {
                    let r = ink(violin(notes), seed: seed) { h in
                        h.draw(t.strokes.map { $0.points.map { (Double($0.x), Double($0.y)) } }, x: 3, y: -3.4)
                    }
                    if let c = r.score.parts[0].staves[0][0].chords { wrong.append("\(symbol.rawValue)→\(c[0].text)") }
                }
            }
        }
        // Notas em linhas suplementares, com haste para baixo e para cima, e um rabisco.
        for seed in 0..<12 {
            for position in 11...15 {
                for up in [true, false] {
                    let r = ink(violin([]), seed: seed) { h in
                        h.open(3, position)
                        h.stem(3, position, up: up)
                        h.filled(7, position)
                    }
                    if let c = r.score.parts[0].staves[0][0].chords { wrong.append("nota \(position) \(up)→\(c[0].text)") }
                }
            }
        }
        print("cifras indevidas", wrong)
        #expect(wrong.isEmpty)
        var s = violin(notes)
        s.setChord("Am7", part: 0, staff: 0, measure: 0, tick: 0)
        let l = ScoreLayout(s)
        let box = l.pages[0].items.first { $0.symbol == .chord(part: 0, staff: 0, measure: 0, tick: 0) }!.op.bounds(l.space)
        let top = l.pages[0].systems[0].staves[0].top
        let left = l.pages[0].systems[0].measures[0].contentX
        let r = ink(s) { h in
            let (x0, y0, w, k) = (Double((box.minX - left) / l.space), Double((box.midY - top) / l.space), Double(box.width / l.space), 9)
            h.draw([(0...k).map { (Double($0) / Double(k) * w, $0 % 2 == 0 ? -1.2 : 1.2) }], x: x0, y: y0)
        }
        #expect(r.score.parts[0].staves[0][0].chords == nil && r.score.parts[0].staves[0][0].voices[0].count == 4)
    }
}
