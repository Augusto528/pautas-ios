import Foundation
import Testing

@testable import PautasCore

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Simula uma mão: desenha formas em espaços de pauta com inclinação, tremor e tamanho variáveis.
/// Os desenhos são independentes dos modelos do reconhecedor.
struct Hand {
    var random: SeededRandom
    var strokes: [InkStroke] = []
    let sloppiness: Double

    init(seed: Int, sloppiness: Double = 1) {
        random = SeededRandom(state: UInt64(seed) &* 7919)
        self.sloppiness = sloppiness
    }

    mutating func r(_ a: Double) -> Double { Double.random(in: -a...a, using: &random) * sloppiness }

    mutating func draw(_ shapes: [[(Double, Double)]], x: Double, y: Double) {
        let angle = r(0.07)
        let sx = 1 + r(0.14)
        let sy = 1 + r(0.12)
        let ox = r(0.1)
        let oy = r(0.1)
        for s in shapes {
            let k = InkStroke(s).resampled(max(3, Int(InkStroke(s).length * 8)))
            var nx = 0.0
            var ny = 0.0
            strokes.append(
                InkStroke(
                    k.map { p in
                        // Tremor correlacionado, como o de uma caneta real.
                        nx = nx * 0.8 + r(0.025)
                        ny = ny * 0.8 + r(0.025)
                        let px = Double(p.x) * sx
                        let py = Double(p.y) * sy
                        return CGPoint(x: x + ox + px * cos(angle) - py * sin(angle) + nx, y: y + oy + px * sin(angle) + py * cos(angle) + ny)
                    }))
        }
    }

    static func ellipse(_ rx: Double, _ ry: Double, turns: Double = 1, from: Double = 0) -> [(Double, Double)] {
        (0...Int(24 * turns)).map { i in
            let a = from + Double(i) / 24 * 2 * .pi
            let shrink = turns > 1 ? 1 - 0.5 * Double(i) / (24 * turns) : 1
            return (rx * cos(a) * shrink, ry * sin(a) * shrink)
        }
    }

    /// y do centro da cabeça para uma posição da pauta (0 = linha inferior).
    static func y(_ position: Int) -> Double { Double(8 - position) / 2 }

    mutating func filled(_ x: Double, _ position: Int) { draw([Hand.ellipse(0.6, 0.42, turns: 3)], x: x, y: Hand.y(position)) }
    mutating func open(_ x: Double, _ position: Int) { draw([Hand.ellipse(0.65, 0.45)], x: x, y: Hand.y(position)) }
    mutating func stem(_ x: Double, _ position: Int, up: Bool) {
        draw([[(0, 0), (0, up ? -3.4 : 3.4)]], x: x + (up ? 0.6 : -0.6), y: Hand.y(position))
    }
    mutating func quarter(_ x: Double, _ position: Int, up: Bool = true) {
        filled(x, position)
        stem(x, position, up: up)
    }
    mutating func flag(_ x: Double, _ position: Int, up: Bool = true, n: Double = 0) {
        let d = up ? 1.0 : -1.0
        draw([[(0, 0), (0.4, 0.5 * d), (0.9, 1.1 * d), (0.85, 1.7 * d)]], x: x + (up ? 0.6 : -0.6), y: Hand.y(position) - (3.4 - n * 0.8) * d)
    }
    mutating func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        // Em linhas longas a mão erra as pontas, não a proporção.
        let k = InkStroke([(x1 + r(0.35), y1 + r(0.35)), (x2 + r(0.35), y2 + r(0.35))]).resampled(24)
        strokes.append(InkStroke(k.map { CGPoint(x: $0.x + r(0.04), y: $0.y + r(0.04)) }))
    }

    static let sharp: [[(Double, Double)]] = [[(-0.25, -1.3), (-0.3, 1.3)], [(0.25, -1.4), (0.2, 1.2)], [(-0.65, -0.35), (0.65, -0.55)], [(-0.65, 0.5), (0.6, 0.3)]]
    static let flat: [[(Double, Double)]] = [[(-0.3, -1.9), (-0.3, 0.55), (0.15, 0.3), (0.4, -0.1), (0.2, -0.4), (-0.25, -0.1)]]
    static let natural: [[(Double, Double)]] = [[(-0.35, -1.3), (-0.35, 0.6), (0.35, 0.4)], [(-0.35, -0.4), (0.35, -0.6), (0.35, 1.3)]]
    static let quarterRest: [[(Double, Double)]] = [[(-0.25, -1.4), (0.35, -0.6), (-0.2, 0.05), (0.4, 0.75), (-0.1, 0.6), (-0.3, 0.95), (0.1, 1.45)]]
    static let eighthRest: [[(Double, Double)]] = [[(-0.45, -0.7), (-0.25, -0.45), (0.1, -0.45), (0.5, -0.8), (0.05, 1.0)]]
    static let bassClef: [[(Double, Double)]] = [[(0.1, 0.9), (0.45, 1.0), (0.4, 0.5), (0.1, 0.5), (0.4, 0.05), (1.1, 0.05), (1.65, 0.7), (1.5, 1.8), (0.9, 2.7), (0.1, 3.2)], [(2.1, 0.5), (2.12, 0.6)], [(2.1, 1.5), (2.15, 1.55)]]
    static let trebleClef: [[(Double, Double)]] = [[
        (1.15, 3.2), (1.1, 2.7), (1.6, 2.55), (2.0, 3.1), (1.6, 3.9), (0.9, 3.95), (0.3, 3.3), (0.4, 2.4), (1.1, 1.5), (1.7, 0.6), (1.75, -0.5), (1.45, -0.9), (1.15, -0.1),
        (1.3, 2), (1.6, 4.6), (1.3, 5.3), (0.8, 5.1),
    ]]
}

@Suite struct RecognitionTests {
    /// Escreve em um compasso vazio e devolve a partitura. x = 0 é o começo da música do compasso.
    func write(
        _ score: Score, measure: Int = 0, seed: Int = 1, sloppiness: Double = 1, user: [InkTemplate] = [], staff: Int = 0,
        _ body: (inout Hand) -> Void
    ) -> InkResult {
        let l = ScoreLayout(score)
        let (page, system, box) = l.locate(measure: measure)!
        let top = l.pages[page].systems[system].staves[staff].top
        var hand = Hand(seed: seed, sloppiness: sloppiness)
        body(&hand)
        let strokes = hand.strokes.map { s in InkStroke(s.points.map { CGPoint(x: box.contentX + $0.x * l.space, y: top + $0.y * l.space) }) }
        return InkInterpreter(handwriting: user).interpret(strokes, score: score, layout: l, page: page, voice: 0)
    }

    func empty(_ measures: Int = 2, key: Int = 0) -> Score { violin(Array(repeating: [], count: measures), key: key) }

    /// Taxa de acerto em várias "mãos", com o primeiro erro para diagnóstico.
    func accuracy(_ name: String, _ expected: String, score: Score? = nil, measure: Int = 0, atLeast: Double = 0.9, staff: Int = 0, _ body: (inout Hand) -> Void) {
        var good = 0
        var failures: [String: Int] = [:]
        let total = 60
        for seed in 1...total {
            let r = write(score ?? empty(), measure: measure, seed: seed, staff: staff, body)
            let got = describe(r.score, measure, staff) + (r.leftover.isEmpty ? "" : " +\(r.leftover.count)?")
            let detail = got + " {" + r.symbols.map(\.rawValue).joined(separator: ",") + "}"
            if got == expected { good += 1 } else { failures[detail, default: 0] += 1 }
        }
        let rate = Double(good) / Double(total)
        let worst = failures.sorted { $0.value > $1.value }.prefix(3).map { "\($0.value)× \($0.key)" }.joined(separator: " | ")
        print("reconhecimento", name, "\(Int(rate * 100))%", worst)
        #expect(rate >= atLeast, "\(name): \(worst)")
    }

    func describe(_ s: Score, _ m: Int, _ staff: Int = 0) -> String {
        s.bar(m, staff: staff).map { e in
            let pitch = e.isRest ? "r" : e.notes.map { n in
                "\(n.pitch.letter)\([-2: "bb", -1: "b", 0: "", 1: "#", 2: "x"][n.pitch.alter]!)\(n.pitch.octave)\(n.tied == true ? "~" : "")"
            }.joined(separator: "+")
            var t = "\(pitch):\(1 << e.duration.value.rawValue)" + String(repeating: ".", count: e.duration.dots)
            if let u = e.duration.tuplet { t += "t\(u.actual)" }
            if let marks = e.marks { t += "(" + marks.map(\.rawValue).joined(separator: ",") + ")" }
            if let d = e.dynamic { t += "[\(d.rawValue)]" }
            if e.slurTo != nil { t += "S" }
            if let h = e.hairpin { t += h.crescendo ? "<" : ">" }
            return t
        }.joined(separator: " ")
    }

    @Test func basicFigures() {
        accuracy("semínimas", "G4:4 B4:4 D5:4 F5:4") { h in
            h.quarter(2, 2)
            h.quarter(6, 4)
            h.quarter(10, 6, up: false)
            h.quarter(14, 8, up: false)
        }
        accuracy("mínimas e semibreve", "A4:2 C5:2") { h in
            h.open(2, 3)
            h.stem(2, 3, up: true)
            h.open(9, 5)
            h.stem(9, 5, up: false)
        }
        accuracy("semibreve", "E4:1") { h in h.open(3, 0) }
        accuracy("linhas suplementares", "C4:4 A5:4") { h in
            h.quarter(2, -2)
            h.quarter(8, 10, up: false)
        }
        accuracy("haste antes da cabeça", "G4:4") { h in
            h.stem(3, 2, up: true)
            h.filled(3, 2)
        }
    }

    @Test func flagsAndBeams() {
        accuracy("bandeirolas", "G4:8 C5:16") { h in
            h.quarter(2, 2)
            h.flag(2, 2)
            h.quarter(8, 5, up: false)
            h.flag(8, 5, up: false)
            h.flag(8, 5, up: false, n: 1)
        }
        accuracy("barra de ligação", "G4:8 A4:8 B4:8 C5:8") { h in
            for (i, p) in [2, 3, 4, 5].enumerated() { h.quarter(2 + Double(i) * 3, p) }
            h.line(2.6, -0.4, 11.6, -1.9)
        }
        accuracy("semicolcheias", "G4:16 G4:16") { h in
            h.quarter(2, 2)
            h.quarter(5, 2)
            h.line(2.6, -0.4, 5.6, -0.4)
            h.line(2.6, 0.4, 5.6, 0.4)
        }
        accuracy("tercina", "G4:8t3 A4:8t3 B4:8t3") { h in
            for (i, p) in [2, 3, 4].enumerated() { h.quarter(2 + Double(i) * 3, p) }
            h.line(2.6, -0.4, 8.6, -1.4)
            h.draw([[(-0.4, -0.7), (0.2, -0.9), (0.45, -0.5), (0, -0.1), (0.5, 0.35), (0.2, 0.9), (-0.45, 0.7)]], x: 5.6, y: -2.8)
        }
    }

    @Test func accidentals() {
        accuracy("sustenido", "F#5:4") { h in
            h.draw(Hand.sharp, x: 2, y: Hand.y(8))
            h.quarter(3.9, 8, up: false)
        }
        accuracy("bemol", "Bb4:4") { h in
            h.draw(Hand.flat, x: 2, y: Hand.y(4))
            h.quarter(3.7, 4, up: false)
        }
        accuracy("bequadro", "F5:4", score: empty(key: 2)) { h in
            h.draw(Hand.natural, x: 2, y: Hand.y(8))
            h.quarter(3.8, 8, up: false)
        }
        accuracy("armadura implícita", "F#5:4", score: empty(key: 2)) { h in h.quarter(3, 8, up: false) }
    }

    @Test func rests() {
        accuracy("pausas", "r:4 r:8 G4:4") { h in
            h.draw(Hand.quarterRest, x: 2, y: 2)
            h.draw(Hand.eighthRest, x: 6, y: 2)
            h.quarter(10, 2)
        }
        accuracy("pausa de mínima", "r:2 G4:4") { h in
            h.draw([[(-0.6, 0.2), (0.6, 0.2), (0.6, -0.2), (-0.6, -0.2), (-0.6, 0.1), (0.6, 0.05), (0.5, -0.1), (-0.5, -0.05)]], x: 3, y: 1.8)
            h.quarter(9, 2)
        }
    }

    @Test func chordsDotsAndMarks() {
        accuracy("acorde", "G4+B4+D5:4") { h in
            h.filled(3, 2)
            h.filled(3, 4)
            h.filled(3, 6)
            h.draw([[(0, 0), (0, -5.2)]], x: 3.6, y: 3)
        }
        accuracy("ponto de aumento", "A4:4.") { h in
            h.quarter(3, 3)
            h.draw([[(0, 0), (0.08, 0.05), (0, 0.1)]], x: 4.4, y: Hand.y(3))
        }
        accuracy("staccato e acento", "G4:4(staccato) D5:4(accent)") { h in
            h.quarter(3, 2)
            h.draw([[(0, 0), (0.08, 0.05), (0, 0.1)]], x: 3, y: 4.3)
            h.quarter(8, 6, up: false)
            h.draw([[(-0.6, -0.4), (0.7, 0), (-0.6, 0.4)]], x: 8, y: -1)
        }
    }

    @Test func linesBetweenNotes() {
        accuracy("ligadura de expressão", "G4:4S A4:4 B4:4") { h in
            for (i, p) in [2, 3, 4].enumerated() { h.quarter(2 + Double(i) * 4, p) }
            h.draw([(0...12).map { i in (Double(i) / 12 * 8, 1.2 * sin(Double(i) / 12 * .pi)) }], x: 2, y: 4.1)
        }
        accuracy("ligadura de valor", "G4~:4 G4:4") { h in
            h.quarter(2, 2)
            h.quarter(7, 2)
            h.draw([(0...12).map { i in (Double(i) / 12 * 4.4, 0.7 * sin(Double(i) / 12 * .pi)) }], x: 2.3, y: 3.8)
        }
        accuracy("crescendo", "G4:4< A4:4 B4:4") { h in
            for (i, p) in [2, 3, 4].enumerated() { h.quarter(2 + Double(i) * 4, p) }
            h.draw([[(8, -0.7), (0, 0), (8, 0.7)]], x: 2, y: 6.2)
        }
        accuracy("dinâmica mf", "G4:4[mf]") { h in
            h.quarter(3, 2)
            h.draw([[(0, 0.2), (0.1, 1.1), (0.2, 0.4), (0.5, 0.1), (0.6, 1.1), (0.75, 0.4), (1.05, 0.15), (1.2, 1.1)]], x: 2, y: 5.6)
            h.draw([[(1.1, 0.1), (0.75, 0.05), (0.55, 0.7), (0.4, 2.1)], [(0.1, 0.9), (1.0, 0.85)]], x: 3.6, y: 5.2)
        }
    }

    @Test func signatures() {
        for (name, shape, clef) in [("clave de fá", Hand.bassClef, Clef.bass), ("clave de sol", Hand.trebleClef, .treble)] {
            var good = 0
            for seed in 1...60 {
                var s = empty()
                s.parts[0].staves[0][0].clef = .alto
                let r = write(s, seed: seed) { h in h.draw(shape, x: 1, y: 0) }
                if r.score.clef(part: 0, staff: 0, measure: 0) == clef, r.leftover.isEmpty { good += 1 }
            }
            print("reconhecimento", name, "\(good * 100 / 60)%")
            #expect(good >= 54, "\(name) \(good)")
        }
        var good = 0
        for seed in 1...60 {
            let r = write(empty(), seed: seed) { h in
                h.draw([[(0, 0.4), (0.4, 0.05), (0.9, 0.35), (0.5, 0.85), (1.0, 1.3), (0.6, 1.85), (0, 1.6)]], x: 1.5, y: 0)
                h.draw([[(0.6, 0), (0, 1.15), (1.1, 1.15)], [(0.75, 0.6), (0.75, 1.9)]], x: 1.5, y: 2.05)
            }
            if r.score.time(at: 0) == TimeSignature(3, 4) { good += 1 } else if seed < 4 { print("3/4:", r.symbols, r.leftover.count) }
        }
        print("reconhecimento", "fórmula 3/4", "\(good * 100 / 60)%")
        #expect(good >= 54, "3/4: \(good)")
    }

    @Test func editsExistingNotes() {
        let s = violin([[n("G", 4), n("A", 4)], []])
        let l = ScoreLayout(s)
        let e = l.pages[0].systems[0].events[1]
        let contentX = l.locate(measure: 0)!.box.contentX
        let x = Double((e.heads[0].rect.midX - contentX) / l.space)
        accuracy("sustenido em nota existente", "G4:4 A#4:4", score: s) { h in h.draw(Hand.sharp, x: x - 1.8, y: Hand.y(3)) }
        accuracy("bandeirola em nota existente", "G4:4 A4:8", score: s) { h in h.flag(x, 3) }
        accuracy("apagar com rabisco", "G4:4", score: s) { h in
            h.draw([[(-1.2, -0.6), (1.2, 0.6), (-1.2, 0.3), (1.2, -0.7), (-1.2, -0.1), (1.2, 0.8), (-1.1, 0.7), (1.2, -0.2)]], x: x, y: Hand.y(3))
        }
        accuracy("nota acrescentada a acorde", "G4:4 A4+C5:4", score: s) { h in h.filled(x, 5) }
        accuracy("nota no meio", "G4:4 B4:4 A4:4", score: s) { h in h.quarter((x + 0.6) / 2 + 0.7, 4) }
    }

    @Test func barlineClosesMeasure() {
        let r = write(empty(3)) { h in
            h.quarter(2, 2)
            h.line(6, -0.2, 6, 4.3)
        }
        #expect(r.score.capacity(at: 0) == q && r.score.measures.count == 3, "\(r.symbols)")
    }

    @Test func userHandwritingIsLearned() {
        // Uma pausa de semínima bem pessoal, que os modelos não conhecem.
        let odd: [[(Double, Double)]] = [[(0.8, 0), (0, 0.2), (0.7, 1.2), (-0.2, 1.4), (0.6, 2.6), (1.0, 1.9)]]
        let sample = InkTemplate(.quarterRest, odd.map(InkStroke.init))
        var good = 0
        for seed in 1...30 { if describe(write(empty(), seed: seed, user: [sample]) { h in h.draw(odd, x: 3, y: 0.6) }.score, 0) == "r:4" { good += 1 } }
        #expect(good >= 27, "\(good)")
    }

    @Test func nonsenseIsKept() {
        let r = write(empty()) { h in h.draw([[(0, 0), (3, 3), (0, 3), (3, 0), (1.5, 5), (0, 0)]], x: 3, y: 0) }
        #expect(r.leftover.count == 1 && r.score.bar(0).isEmpty, "\(r.symbols)")
    }

    // MARK: Escrita apressada

    /// Cabeça vazia como sai na prática: começa em qualquer ponto, não fecha ou passa do início, mais redonda ou achatada.
    static func hurried(_ h: inout Hand, _ x: Double, _ position: Int, wide: Double = 0) {
        let turns = 0.86 + Double.random(in: 0...0.4, using: &h.random)
        let from = Double.random(in: 0...(2 * .pi), using: &h.random)
        let rx = Double.random(in: 0.42...0.8, using: &h.random) + wide
        let ry = rx * Double.random(in: 0.55...1, using: &h.random)
        let d = Bool.random(using: &h.random) ? 1.0 : -1.0
        let n = Int(24 * turns)
        // A volta não termina exatamente onde começou.
        h.draw([(0...n).map { i in
            let a = from + d * Double(i) / 24 * 2 * .pi
            let k = 1 + 0.12 * (Double(i) / Double(n) - 0.5)
            return (rx * k * cos(a), min(0.62, ry) * k * sin(a))
        }], x: x, y: Hand.y(position))
    }

    /// Ponto: toque, risquinho, bolinha ou rabisco pequeno.
    static func hurriedDot(_ h: inout Hand, _ x: Double, _ y: Double) {
        let ox = x + Double.random(in: -0.2...0.5, using: &h.random)
        let oy = y + Double.random(in: -0.35...0.45, using: &h.random)
        switch Int.random(in: 0...3, using: &h.random) {
        case 0: h.strokes.append(InkStroke([CGPoint(x: ox, y: oy)]))
        case 1: h.draw([[(0, 0), (0.12, 0.3)]], x: ox, y: oy)
        case 2: h.draw([Hand.ellipse(0.22, 0.22, turns: 1.2)], x: ox, y: oy)
        default: h.draw([Hand.ellipse(0.26, 0.24, turns: 2.5)], x: ox, y: oy)
        }
    }

    @Test func hurriedOpenHeads() {
        for (name, position) in [("semibreve na linha", 4), ("semibreve no espaço", 1), ("semibreve suplementar", -2)] {
            accuracy(name, ["B4:1", "F4:1", "C4:1"][[4, 1, -2].firstIndex(of: position)!]) { h in RecognitionTests.hurried(&h, 3, position, wide: 0.15) }
        }
        accuracy("mínimas apressadas", "A4:2 C5:2") { h in
            RecognitionTests.hurried(&h, 2, 3)
            h.stem(2, 3, up: true)
            RecognitionTests.hurried(&h, 9, 5)
            h.stem(9, 5, up: false)
        }
        accuracy("mínima num traço só", "A4:2") { h in
            // Desce a haste e dá a volta na cabeça, à esquerda.
            let head = (0...22).map { i in (-0.6 + 0.6 * cos(Double(i) / 22 * 2 * .pi), 0.42 * sin(Double(i) / 22 * 2 * .pi)) }
            h.draw([[(0, -3.3)] + head], x: 3.6, y: Hand.y(3))
        }
        accuracy("mínima em dois arcos", "A4:2") { h in
            h.draw([(0...12).map { i in (0.6 * cos(Double(i) / 12 * .pi), 0.42 * sin(Double(i) / 12 * .pi)) }], x: 3, y: Hand.y(3))
            h.draw([(0...12).map { i in (0.6 * cos(Double(i) / 12 * .pi), -0.42 * sin(Double(i) / 12 * .pi)) }], x: 3, y: Hand.y(3))
            h.stem(3, 3, up: true)
        }
    }

    @Test func hurriedDots() {
        accuracy("semínima pontuada", "A4:4.") { h in
            h.quarter(3, 3)
            RecognitionTests.hurriedDot(&h, 4.4, Hand.y(3))
        }
        accuracy("semínima pontuada na linha", "G4:4. D5:4.") { h in
            h.quarter(3, 2)
            RecognitionTests.hurriedDot(&h, 4.4, Hand.y(2) - 0.3)
            h.quarter(9, 6, up: false)
            RecognitionTests.hurriedDot(&h, 10.4, Hand.y(6))
        }
        accuracy("mínima pontuada", "A4:2.") { h in
            RecognitionTests.hurried(&h, 3, 3)
            h.stem(3, 3, up: true)
            RecognitionTests.hurriedDot(&h, 4.5, Hand.y(3))
        }
        accuracy("semibreve pontuada", "B4:1.") { h in
            RecognitionTests.hurried(&h, 3, 4, wide: 0.15)
            RecognitionTests.hurriedDot(&h, 4.6, Hand.y(4) - 0.2)
        }
        accuracy("pontos escritos no fim", "G4:4. C5:2.") { h in
            h.quarter(3, 2)
            h.open(9, 5)
            h.stem(9, 5, up: false)
            RecognitionTests.hurriedDot(&h, 4.4, Hand.y(2))
            RecognitionTests.hurriedDot(&h, 10.5, Hand.y(5))
        }
        let s = violin([[n("G", 4), n("A", 4)], []])
        let l = ScoreLayout(s)
        let head = l.pages[0].systems[0].events[1].heads[0].rect
        let x = Double((head.midX - l.locate(measure: 0)!.box.contentX) / l.space)
        accuracy("ponto em nota existente", "G4:4 A4:4.", score: s) { h in RecognitionTests.hurriedDot(&h, x + 1.3, Hand.y(3)) }
    }

    /// Quem escreve maior que a pauta. A haste e a distância até o ponto crescem junto.
    @Test func largeHandwriting() {
        func big(_ k: Double, _ x: Double, _ position: Int, open: Bool, stem: Bool, dot: Bool = false) -> (inout Hand) -> Void {
            { h in
                h.draw([Hand.ellipse(0.65 * k, 0.45 * k, turns: open ? 1.05 : 3)], x: x, y: Hand.y(position))
                if stem { h.draw([[(0, 0), (0, -3.4 * min(k, 1.3))]], x: x + 0.6 * k, y: Hand.y(position)) }
                if dot { h.draw([Hand.ellipse(0.2 * k, 0.2 * k, turns: 2)], x: x + 1.4 * k, y: Hand.y(position)) }
            }
        }
        for k in [1.4, 1.8] {
            accuracy("semibreve ×\(k)", "B4:1", big(k, 4, 4, open: true, stem: false))
            accuracy("mínima ×\(k)", "A4:2", big(k, 4, 3, open: true, stem: true))
            accuracy("semínima ×\(k)", "A4:4", big(k, 4, 3, open: false, stem: true))
            accuracy("mínima pontuada ×\(k)", "A4:2.", big(k, 4, 3, open: true, stem: true, dot: true))
            accuracy("semibreve pontuada ×\(k)", "B4:1.", big(k, 4, 4, open: true, stem: false, dot: true))
        }
    }

    @Test func quarterInOneStroke() {
        let r = write(empty()) { h in
            let spiral = (0..<40).map { i in
                let a = Double(i) * 0.63
                let k = 0.15 + 0.4 * Double(i) / 40
                return (k * 1.2 * cos(a), k * 0.8 * sin(a))
            }
            h.strokes = [InkStroke((spiral + (0..<20).map { (0.6, -Double($0) * 0.18) }).map { CGPoint(x: 3 + $0.0, y: 2 + $0.1) })]
        }
        #expect(describe(r.score, 0) == "B4:4", "\(r.symbols)")
    }
}
