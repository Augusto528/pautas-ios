import Foundation
import Testing

@testable import PautasCore

/// Quem escreve miúdo: a mesma figura, reduzida em torno da cabeça.
@Suite struct SmallWritingTests {
    private struct Figure {
        var name: String
        var expected: String
        var write: (inout Hand, Double) -> Void
    }

    /// Escreve em tamanho normal e encolhe em torno de um ponto.
    private static func small(_ h: inout Hand, _ k: Double, x: Double, y: Double, _ body: (inout Hand) -> Void) {
        let from = h.strokes.count
        body(&h)
        // O tremor da mão não encolhe junto com a figura.
        for i in from..<h.strokes.count { h.strokes[i] = h.strokes[i].mapped { CGPoint(x: x + ($0.x - x) * k + h.r(0.015), y: y + ($0.y - y) * k + h.r(0.015)) } }
    }

    private static var figures: [Figure] { [
        Figure(name: "semínimas", expected: "G4:4 C5:4") { h, k in
            small(&h, k, x: 2, y: Hand.y(2)) { $0.quarter(2, 2) }
            small(&h, k, x: 6, y: Hand.y(5)) { $0.quarter(6, 5, up: false) }
        },
        Figure(name: "mínimas", expected: "G4:2 C5:2") { h, k in
            small(&h, k, x: 2, y: Hand.y(2)) { $0.open(2, 2); $0.stem(2, 2, up: true) }
            small(&h, k, x: 8, y: Hand.y(5)) { $0.open(8, 5); $0.stem(8, 5, up: false) }
        },
        Figure(name: "semibreve", expected: "A4:1") { h, k in small(&h, k, x: 3, y: Hand.y(3)) { $0.open(3, 3) } },
        Figure(name: "colcheias soltas", expected: "G4:8 C5:8") { h, k in
            small(&h, k, x: 2, y: Hand.y(2)) { $0.quarter(2, 2); $0.flag(2, 2) }
            small(&h, k, x: 6, y: Hand.y(5)) { $0.quarter(6, 5, up: false); $0.flag(6, 5, up: false) }
        },
        Figure(name: "colcheias ligadas", expected: "G4:8 G4:8") { h, k in
            small(&h, k, x: 3, y: Hand.y(2)) { $0.quarter(2, 2); $0.quarter(5, 2); $0.line(2.6, -0.4, 5.6, -0.4) }
        },
        Figure(name: "semicolcheias ligadas", expected: "G4:16 G4:16 G4:16 G4:16") { h, k in
            small(&h, k, x: 6, y: Hand.y(2)) { h in
                for i in 0..<4 { h.quarter(2 + Double(i) * 2.6, 2) }
                h.line(2.6, -0.4, 10.4, -0.4)
                h.line(2.6, 0.5, 10.4, 0.5)
            }
        },
        Figure(name: "pausas", expected: "r:4 r:8") { h, k in
            small(&h, k, x: 2, y: 2) { $0.draw(Hand.quarterRest, x: 2, y: 2) }
            small(&h, k, x: 6, y: 2) { $0.draw(Hand.eighthRest, x: 6, y: 2) }
        },
        Figure(name: "sustenido", expected: "F#5:4") { h, k in
            small(&h, k, x: 3, y: Hand.y(8)) { $0.draw(Hand.sharp, x: 1.8, y: Hand.y(8)); $0.quarter(3.7, 8, up: false) }
        },
        Figure(name: "pontuada", expected: "G4:4.") { h, k in
            small(&h, k, x: 2, y: Hand.y(2)) { $0.quarter(2, 2); $0.draw([[(0, 0), (0.1, 0.1)]], x: 3.4, y: Hand.y(2) - 0.4) }
        },
    ] }

    @Test func readsSmallWriting() {
        let t = RecognitionTests()
        for k in [1, 0.8, 0.65, 0.5, 0.4] {
            for f in Self.figures {
                var good = 0
                for seed in 1...40 where t.describe(t.write(t.empty(), seed: seed, sloppiness: 0.8) { f.write(&$0, k) }.score, 0) == f.expected { good += 1 }
                // Uma semibreve com menos da metade do tamanho é igual a um ponto.
                if k > 0.4 || f.name != "semibreve" { #expect(good >= 34, "\(f.name) a \(k): \(good) de 40") }
            }
        }
    }
}

/// O compasso não pode faltar para quem ainda está escrevendo nele.
@Suite struct RoomTests {
    private func width(_ s: Score, _ m: Int = 0) -> (free: CGFloat, whole: CGFloat) {
        let l = ScoreLayout(s)
        let (page, system, box) = l.locate(measure: m)!
        let last = l.pages[page].systems[system].events.filter { $0.location.measure == m }.map(\.rect.maxX).max() ?? box.contentX
        return ((box.x1 - last) / l.space, (box.x1 - box.contentX) / l.space)
    }

    @Test func unfinishedMeasureKeepsRoom() {
        let eighths = { (k: Int) in (0..<k).map { _ in Event(Duration(.eighth), pitches: [Pitch("B", 4)]) } }
        for k in 1...7 {
            var s = violin(Array(repeating: [], count: 6))
            s.parts[0].staves[0][0].voices[0] = eighths(k)
            #expect(width(s).free > 7.5, "\(k) colcheias: \(width(s))")
        }
        // Só a última semicolcheia faltando também conta. Completo, o compasso volta ao normal.
        var s = violin(Array(repeating: [], count: 6))
        s.parts[0].staves[0][0].voices[0] = eighths(7) + [Event(Duration(.sixteenth), pitches: [Pitch("B", 4)])]
        #expect(width(s).free > 7.5)
        s.parts[0].staves[0][0].voices[0] = eighths(8)
        #expect(width(s).free < 7.5)
        let before = width(s).whole
        s.measures[0].extraSpace = 12
        #expect(width(s).whole > before + 6)
    }

    @Test func figurePastTheBarlineComesBack() {
        let t = RecognitionTests()
        func write(_ first: [Event], past: Double) -> [String] {
            var s = t.empty()
            s.parts[0].staves[0][0].voices[0] = first
            let l = ScoreLayout(s)
            let (_, _, box) = l.locate(measure: 0)!
            let edge = Double((box.x1 - box.contentX) / l.space)
            let r = t.write(s) { h in
                h.quarter(edge + past - 2.6, 2)
                h.quarter(edge + past, 2)
                h.line(edge + past - 2, -0.4, edge + past + 0.6, -0.4)
            }
            return [t.describe(r.score, 0), t.describe(r.score, 1)]
        }
        let three = (0..<3).map { _ in Event(Duration(.quarter), pitches: [Pitch("B", 4)]) }
        #expect(write(three, past: 1.4) == ["B4:4 B4:4 B4:4 G4:8 G4:8", ""])
        // Sem lugar para as duas, a segunda é mesmo do compasso seguinte.
        #expect(write(three + [Event(Duration(.eighth), pitches: [Pitch("B", 4)])], past: 1.4) == ["B4:4 B4:4 B4:4 B4:8 G4:8", "G4:8"])
    }

    @Test func manyChordsInOneMeasure() throws {
        let t = RecognitionTests()
        var s = t.empty()
        s.measures[0].extraSpace = 30
        // Seis cifras de uma vez em um compasso vazio de quatro tempos, e depois mais uma no meio.
        let names = ["A", "D", "G", "C", "F", "E"]
        var r = t.write(s) { h in for (i, n) in names.enumerated() { _ = ChordInkTests.write(n, &h, x: 1.5 + Double(i) * 6, y: -3, size: 2, variant: 0) } }
        var got = r.score.parts[0].staves[0][0].chords ?? []
        #expect(got.map(\.text) == names, "\(got)")
        let l = ScoreLayout(r.score)
        let (_, _, box) = l.locate(measure: 0)!
        let x = got.map { c in (box.columns.first { $0.tick == c.tick }!.x - box.contentX) / l.space }
        // O compasso abre espaço: nenhuma cifra encosta na outra.
        #expect(zip(x, x.dropFirst()).allSatisfy { $1 - $0 > 1.8 })
        let middle = Double(x[0] + x[1]) / 2 + 0.6
        r = t.write(r.score) { h in _ = ChordInkTests.write("B", &h, x: middle, y: -3, size: 1.2, variant: 0) }
        got = r.score.parts[0].staves[0][0].chords ?? []
        #expect(got.map(\.text) == ["A", "B", "D", "G", "C", "F", "E"], "\(got) \(x)")
    }
}
