import Foundation
import Testing

@testable import PautasCore

@Suite struct ErasingTests {
    let q = ticksPerQuarter

    func quarters(_ measures: Int = 3) -> Score {
        violin((0..<measures).map { _ in ["C", "D", "E", "F"].map { Event(Duration(.quarter), pitches: [Pitch($0, 4)]) } })
    }

    /// Toca no centro de cada desenho do sinal: a borracha precisa achá-lo e devolver a partitura ao que era.
    func check(_ symbol: ScoreSymbol, _ original: Score, _ write: (inout Score) -> Void) throws {
        var s = original
        write(&s)
        #expect(s != original, "\(symbol)")
        let layout = ScoreLayout(s)
        var seen = 0
        for (page, content) in layout.pages.enumerated() {
            for i in content.items where i.symbol == symbol {
                seen += 1
                let samples = i.op.samples
                let b = i.op.bounds(layout.space)
                let p = samples.count > 1 ? samples[samples.count / 2] : CGPoint(x: b.midX, y: b.midY)
                #expect(layout.symbol(page: page, p) == symbol, "\(symbol)")
            }
        }
        #expect(seen > 0, "\(symbol) não foi desenhado")
        s.erase(symbol)
        #expect(s == original, "\(symbol)")
    }

    @Test func eachSymbolAlone() throws {
        let s = quarters()
        let e = s.bar(1)
        let id = e[1].id
        try check(.accidental(id, step: e[1].notes[0].pitch.step), s) { $0.update([id]) { $0.notes[0].pitch.alter = 1 } }
        try check(.dot(id), s) { $0.setDuration([id], dots: 1) }
        for m in Mark.allCases { try check(.mark(id, m), s) { $0.update([id]) { $0.toggle(m) } } }
        for d in Dynamic.allCases { try check(.dynamic(id), s) { $0.update([id]) { $0.dynamic = d } } }
        try check(.hairpin(id), s) { $0.update([id]) { $0.hairpin = Hairpin(crescendo: true, to: e[3].id) } }
        try check(.slur(id), s) { $0.update([id]) { $0.slurTo = e[3].id } }
        try check(.text(id), s) { $0.update([id]) { $0.text = "pizz." } }
        try check(.expression(id), s) { $0.update([id]) { $0.expression = "dolce" } }
        try check(.clef(part: 0, staff: 0, measure: 1, tick: 2 * q), s) { $0.setClef(.bass, part: 0, staff: 0, measure: 1, tick: 2 * self.q) }
        try check(.clef(part: 0, staff: 0, measure: 1, tick: 0), s) { $0.setClef(.alto, part: 0, staff: 0, measure: 1) }
        try check(.clef(part: 0, staff: 0, measure: 0, tick: 0), s) { $0.setClef(.bass, part: 0, staff: 0, measure: 0) }
        try check(.key(measure: 1), s) { $0.setKey(KeySignature(3), at: 1) }
        try check(.time(measure: 1), s) { $0.setTime(TimeSignature(2, 2), at: 1) }
        try check(.barline(measure: 0), s) { $0.measures[0].barline = .double }
        try check(.barline(measure: 0), s) { $0.measures[0].barline = .final }
        try check(.barline(measure: 0), s) { $0.measures[0].repeatEnd = 2 }
        try check(.repeatStart(measure: 1), s) { $0.measures[1].repeatStart = true }

        var same = s
        same.update([e[2].id]) { $0.notes = e[1].notes }
        try check(.tie(id, step: e[1].notes[0].pitch.step), same) { $0.toggleTie([id]) }
        let eighths = violin([(0..<3).map { _ in Event(Duration(.eighth), pitches: [Pitch("G", 4)]) }])
        var t = eighths
        t.makeTuplet(Set(t.bar(0).map(\.id)), actual: 3)
        let group = try #require(t.bar(0)[0].duration.tuplet?.id)
        try check(.tuplet(group), eighths) { $0 = t }
    }

    /// A música volta aos compassos de antes. Os compassos criados para a fórmula menor sobram vazios no fim.
    @Test func timeSignatureRebars() {
        var s = quarters()
        let before = s
        s.setTime(TimeSignature(2, 4), at: 1)
        s.erase(.time(measure: 1))
        #expect(s.measures.allSatisfy { $0.length == nil } && s.measures[1].time == nil)
        #expect((0..<3).allSatisfy { m in s.bar(m).map(\.notes) == before.bar(m).map(\.notes) })
        #expect((3..<s.measures.count).allSatisfy { s.bar($0).isEmpty })
    }

    @Test func barlineJoinsWhatItSplit() throws {
        var s = quarters()
        s.setClef(.bass, part: 0, staff: 0, measure: 1, tick: 3 * q)
        let before = s
        s.splitMeasure(1, atTick: 2 * q)
        #expect(s.measures.count == 4)
        s.erase(.barline(measure: 1))
        #expect(s == before)
        // Entre compassos completos a barra fica.
        s.erase(.barline(measure: 0))
        #expect(s == before)
        // A que criou o último compasso o leva junto.
        s.appendMeasures(1)
        s.erase(.barline(measure: 2))
        #expect(s == before)
    }

    @Test func noteStaysWithinReach() throws {
        var s = quarters()
        let e = s.bar(0)[0]
        s.update([e.id]) { $0.notes[0].pitch.alter = 1; $0.toggle(.staccato) }
        let l = ScoreLayout(s)
        let head = try #require(l.event(e.id)?.box.heads[0].rect)
        #expect(l.symbol(page: 0, CGPoint(x: head.midX, y: head.midY)) == nil)
    }

    /// Rabisco da caneta sobre um sinal, sem tocar a nota.
    @Test func scribbleErasesSymbol() throws {
        var s = quarters()
        s.setClef(.bass, part: 0, staff: 0, measure: 1)
        s.measures[2].barline = .final
        for symbol in [ScoreSymbol.clef(part: 0, staff: 0, measure: 1, tick: 0), .barline(measure: 2)] {
            var good = 0
            for seed in 1...20 {
                let l = ScoreLayout(s)
                let item = try #require(l.pages[0].items.first { $0.symbol == symbol })
                let top = l.pages[0].systems[0].staves[0].top
                let b = item.op.bounds(l.space)
                var hand = Hand(seed: seed, sloppiness: 1)
                let w = 1.1
                hand.draw([[(-w, -1.6), (w, 1.4), (-w, 1), (w, -1.3), (-w, -0.4), (w, 1.7), (-w, 1.6), (w, -0.6), (-w, 0.2)]], x: 0, y: 0)
                let ink = hand.strokes.map { s in InkStroke(s.points.map { CGPoint(x: b.midX + $0.x * l.space, y: (symbol == .barline(measure: 2) ? top + 2 * l.space : b.midY) + $0.y * l.space) }) }
                let r = InkInterpreter().interpret(ink, score: s, layout: l, page: 0, voice: 0)
                var expected = s
                expected.erase(symbol)
                if r.score == expected, r.leftover.isEmpty { good += 1 }
            }
            #expect(good >= 18, "\(symbol) \(good)")
        }
    }
}
