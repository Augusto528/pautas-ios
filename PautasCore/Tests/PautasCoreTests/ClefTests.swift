import Foundation
import Testing

@testable import PautasCore

@Suite struct ClefTests {
    let q = ticksPerQuarter

    func quarters() -> Score { violin((0..<4).map { _ in ["C", "D", "E", "F"].map { Event(Duration(.quarter), pitches: [Pitch($0, 4)]) } }) }

    @Test func linesAndNames() throws {
        #expect([Clef.treble, .bass, .alto, .tenor, .treble8vb, .percussion].map(\.bottomLineStep) == [30, 18, 24, 22, 23, 30])
        #expect(Clef(.g, line: 1).bottomLineStep == 32)
        #expect(Clef(.f, line: 3).name == "Fá na 3ª linha")
        for sign in Clef.Sign.allCases {
            for line in 1...5 {
                for octave in -1...1 {
                    let c = Clef(sign, line: line, octave: octave)
                    #expect(Clef(rawValue: c.rawValue) == c)
                    guard sign != .percussion else { continue }
                    // A nota de referência fica na linha pedida.
                    #expect(c.reference.step - c.bottomLineStep == 2 * (line - 1))
                    // Cada acidente da armadura cai na letra certa e perto da pauta.
                    for (sharps, letters) in [(true, [3, 0, 4, 1, 5, 2, 6]), (false, [6, 2, 5, 1, 4, 0, 3])] {
                        let p = c.keyPositions(sharps: sharps)
                        #expect(p.map { (c.bottomLineStep + $0) % 7 } == letters, "\(c.rawValue)")
                        #expect(p.allSatisfy { (-1...9).contains($0) }, "\(c.rawValue) \(p)")
                    }
                }
            }
        }
        #expect(["treble", "treble8vb"].map { Clef(rawValue: $0) } == [.treble, .treble8vb])
        #expect(["", "G9", "G2+7", "X1", "G2x"].allSatisfy { Clef(rawValue: $0) == nil })
    }

    @Test func midMeasureChange() throws {
        var s = quarters()
        s.setClef(.bass, part: 0, staff: 0, measure: 1, tick: 2 * q)
        #expect(s.clef(part: 0, staff: 0, measure: 1) == .treble)
        #expect(s.clef(part: 0, staff: 0, measure: 1, tick: 2 * q) == .bass)
        #expect(s.clef(part: 0, staff: 0, measure: 3) == .bass)
        #expect(s.clefOrigin(part: 0, staff: 0, measure: 3) == (1, 2 * q))
        // As alturas ficam; só a posição na pauta muda.
        #expect(s.bar(1) == quarters().bar(1).enumerated().map { i, e in Event(e.duration, e.notes, id: s.bar(1)[i].id) })
        let saved = try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(s))
        #expect(saved == s)
        try s.validate()

        let l = ScoreLayout(s)
        let sys = l.pages[0].systems[0]
        let c = try #require(sys.clefs.first { $0.tick == 2 * q })
        let e = sys.events.filter { $0.location.measure == 1 }
        #expect(c.clef == .bass && c.rect.minX > e[1].heads[0].rect.maxX && c.rect.maxX < e[2].heads[0].rect.minX)
        // Mi 4 na clave de fá fica duas linhas suplementares acima; na de sol, na primeira linha.
        #expect(e[2].heads[0].rect.midY < sys.staves[0].top)
        #expect(l.clef(page: 0, CGPoint(x: c.rect.midX, y: c.rect.midY))?.tick == 2 * q)

        s.removeClef(part: 0, staff: 0, measure: 1, tick: 2 * q)
        #expect(s.clef(part: 0, staff: 0, measure: 3) == .treble)
        #expect(s.parts[0].staves[0][1].clefs == nil)
    }

    @Test func editingKeepsClefsWithTheMusic() {
        var s = quarters()
        s.setClef(.bass, part: 0, staff: 0, measure: 1, tick: 2 * q)
        s.setClef(.alto, part: 0, staff: 0, measure: 3)
        // 4/4 para 3/4: a semínima 6 vai para o começo do compasso 2; a 12, para o 4.
        s.setTime(TimeSignature(3, 4), at: 0)
        #expect(s.parts[0].staves[0][2].clef == .bass && s.parts[0].staves[0][4].clef == .alto)
        #expect(s.parts[0].staves[0].allSatisfy { $0.clefs == nil })

        var t = quarters()
        t.setClef(.bass, part: 0, staff: 0, measure: 1, tick: 2 * q)
        t.setClef(.alto, part: 0, staff: 0, measure: 1, tick: 3 * q)
        var cut = t
        cut.splitMeasure(1, atTick: 2 * q)
        #expect(cut.parts[0].staves[0][2].clef == .bass && cut.parts[0].staves[0][2].clefs?.map(\.tick) == [q])
        // Apagar o compasso da mudança mantém a leitura do que vem depois.
        t.deleteMeasures(1...1)
        #expect(t.parts[0].staves[0][1].clef == .alto)
    }

    @Test func musicXMLKeepsEveryClef() throws {
        var s = quarters()
        s.setClef(.bass, part: 0, staff: 0, measure: 1, tick: 2 * q)
        s.setClef(Clef(.g, line: 1, octave: 1), part: 0, staff: 0, measure: 1, tick: 3 * q + q / 2)
        s.setClef(Clef(.c, line: 1), part: 0, staff: 0, measure: 2)
        s.parts[0].staves[0][3].voices[0] = []
        s.setClef(.tenor, part: 0, staff: 0, measure: 3, tick: q)
        s.setKey(KeySignature(-3), at: 2)
        s.setTime(TimeSignature(4, 4, symbol: .common), at: 2)
        let back = try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "").score
        #expect(back.parts[0].staves[0].map(\.clef) == s.parts[0].staves[0].map(\.clef))
        #expect(back.parts[0].staves[0].map(\.clefs) == s.parts[0].staves[0].map(\.clefs))
        #expect(back.measures.map(\.key) == s.measures.map(\.key))
        #expect((0..<4).map { back.bar($0).map(\.notes) } == (0..<4).map { s.bar($0).map(\.notes) })
    }
}
