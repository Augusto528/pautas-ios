import Foundation
import Testing

@testable import PautasCore

/// Letra, cifra, apojatura e sons reais.
@Suite struct LyricsTests {
    let q = ticksPerQuarter

    func song(_ instrument: String = "violin") -> Score {
        var s = Score(title: "Canção", instruments: [.with(id: instrument)], measureCount: 2)
        for m in 0..<2 { s.parts[0].staves[0][m].voices[0] = ["C", "D", "E", "F"].map { Event(Duration(.quarter), pitches: [Pitch($0, 5)]) } }
        return s
    }

    @Test func syllablesFollowNotes() {
        var s = song()
        let ids = s.bar(0).map(\.id)
        s.parts[0].staves[0][0].voices[0][2].notes = []
        #expect(s.setLyrics("A-mi-go  _ eu", on: [ids[0]], verse: 0) == 0)
        #expect(s.bar(0).map { $0.lyric(0) } == ["A-", "mi-", nil, "go"])
        #expect(s.bar(1).map { $0.lyric(0) } == ["_", "eu", nil, nil])
        #expect(s.lyrics([ids[0]], verse: 0) == "A-mi-go _ eu")
        s.setLyrics("um dois", on: [ids[1]], verse: 1)
        #expect(s.bar(0)[1].lyrics == ["mi-", "um"])
        // Só nas escolhidas, e avisa o que não coube.
        #expect(s.setLyrics("la la la", on: [ids[0], ids[1]], verse: 0) == 1)
        #expect(s.bar(1)[1].lyric(0) == "eu")
        s.setLyrics("", on: [ids[0]], verse: 0)
        s.setLyrics("", on: [ids[0]], verse: 1)
        #expect(s.bar(0).allSatisfy { $0.lyrics == nil })
    }

    @Test func roundTrip() throws {
        var s = song("clarinet")
        let ids = s.bar(0).map(\.id)
        s.setLyrics("A-mi-go _ meu bem", on: [ids[0]], verse: 0)
        s.setLyrics("Ou-tra vez", on: [ids[0]], verse: 1)
        for (i, c) in ["C", "Bbm7", "F#7M/A#", "N.C."].enumerated() { s.setChord(c, part: 0, staff: 0, measure: 0, tick: i * q) }
        // Sem nota embaixo e no meio de um compasso vazio.
        s.appendMeasures(1)
        s.setChord("E7", part: 0, staff: 0, measure: 2, tick: 2 * q)
        s.parts[0].staves[0][0].voices[0][1].grace = Grace([Note(Pitch("F", 5, alter: 1))])
        s.parts[0].staves[0][1].voices[0][0].grace = Grace([Note(Pitch("A", 4)), Note(Pitch("B", 4))], slash: false)
        let r = try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "")
        #expect(r.warnings.isEmpty)
        for m in 0..<2 {
            #expect(r.score.bar(m).map(\.lyrics) == s.bar(m).map(\.lyrics))
            #expect(r.score.bar(m).map(\.grace) == s.bar(m).map(\.grace))
        }
        #expect(r.score.parts[0].staves[0].map(\.chords) == s.parts[0].staves[0].map(\.chords))
        // Em sons reais o arquivo sai igual, porque MusicXML guarda a parte escrita.
        var concert = s
        concert.setConcert(true)
        #expect(MusicXML.export(concert) == MusicXML.export(s))
        try s.validate()
    }

    @Test func concertPitchKeepsSound() {
        for id in ["clarinet", "horn", "contrabass", "flute"] {
            var s = song(id)
            s.setKey(KeySignature(2), at: 0)
            s.setChord("A7", part: 0, staff: 0, measure: 0, tick: 0)
            let before = s
            s.setConcert(true)
            #expect(Performance(s).notes == Performance(before).notes)
            #expect(s.writtenKey(part: 0, measure: 0) == KeySignature(2))
            #expect((s == before) == false)
            s.setConcert(false)
            #expect(s == before, "\(id)")
        }
        var s = song("clarinet")
        s.setConcert(true)
        #expect(s.bar(0)[0].notes[0].pitch == Pitch("B", 4, alter: -1))
        // Trocar de instrumento em sons reais não mexe no que está escrito.
        let notes = s.bar(0).map(\.notes)
        s.setInstrument(.with(id: "violin"), part: 0)
        #expect(s.bar(0).map(\.notes) == notes)
    }

    /// A cifra fica no instante em que foi escrita, mesmo quando os compassos mudam.
    @Test func chordsFollowTheMusic() throws {
        func chords(_ s: Score) -> [[ChordMark]] { s.parts[0].staves[0].map { $0.chords ?? [] } }
        var s = song()
        s.setChord("C", part: 0, staff: 0, measure: 0, tick: 0)
        s.setChord("G", part: 0, staff: 0, measure: 0, tick: 3 * q)
        s.setChord("Am", part: 0, staff: 0, measure: 1, tick: 2 * q)
        var t = s
        t.setTime(TimeSignature(3, 4), at: 0)
        #expect(chords(t).prefix(3) == [[.init(tick: 0, text: "C")], [.init(tick: 0, text: "G")], [.init(tick: 0, text: "Am")]])
        t = s
        t.splitMeasure(0, atTick: 2 * q)
        #expect(chords(t) == [[.init(tick: 0, text: "C")], [.init(tick: q, text: "G")], [.init(tick: 2 * q, text: "Am")]])
        t.erase(.barline(measure: 0))
        #expect(chords(t) == chords(s))
        // Copiar leva as cifras, inclusive para compassos novos.
        t.paste(try #require(s.copy(Set(s.bar(0).map(\.id)))), part: 0, staff: 0, measure: 1, offset: 2 * q)
        #expect(chords(t) == [chords(s)[0], [.init(tick: 2 * q, text: "C")], [.init(tick: q, text: "G")]])
        t.setChord("", part: 0, staff: 0, measure: 2, tick: q)
        #expect(t.parts[0].staves[0][2].chords == nil)
        // Projeto da 0.11.0, com a cifra na nota.
        var old = song()
        old.parts[0].staves[0][0].voices[0][3].chord = "F"
        old.moveOldChords()
        #expect(chords(old)[0] == [.init(tick: 3 * q, text: "F")] && old.bar(0)[3].chord == nil)
    }

    @Test func chordNames() {
        func up(_ t: String) -> String { ChordName.map(t) { $0.transposed(steps: 1, semitones: 2) } }
        #expect(["C", "Am7", "Bb7M/D", "F#m7(b5)", "C6/9", "N.C."].map(up) == ["D", "Bm7", "C7M/E", "G#m7(b5)", "D6/9", "N.C."])
        #expect(up("B#") == "D")
    }

    @Test func gracesStealFromTheNote() {
        var s = song()
        s.parts[0].staves[0][0].voices[0][1].grace = Grace([Note(Pitch("E", 5)), Note(Pitch("C", 5))])
        let n = Performance(s).notes.filter { $0.start >= q && $0.start < 2 * q }
        #expect(n.map(\.midi) == [76, 72, 74])
        #expect(n[2].start == q + 2 * (q / 10) && n[2].start + n[2].length <= 2 * q)
    }

    /// Tudo aparece na página, sem sílabas encostadas, e a borracha acha cada item.
    @Test func drawnAndErasable() throws {
        var s = song()
        let ids = s.bar(0).map(\.id)
        s.setLyrics("Constantemente incompreensivelmente pa-ra", on: [ids[0]], verse: 0)
        s.setChord("G7M(9)", part: 0, staff: 0, measure: 0, tick: q)
        s.parts[0].staves[0][0].voices[0][2].grace = Grace([Note(Pitch("F", 5, alter: 1)), Note(Pitch("G", 5))])
        let l = ScoreLayout(s)
        for symbol in [ScoreSymbol.lyric(ids[0], verse: 0), .lyric(ids[1], verse: 0), .chord(part: 0, staff: 0, measure: 0, tick: q), .grace(ids[2])] {
            let item = try #require(l.pages[0].items.first { $0.symbol == symbol })
            let b = item.op.bounds(l.space)
            #expect(l.symbol(page: 0, CGPoint(x: b.midX, y: b.midY)) == symbol)
            var t = s
            t.erase(symbol)
            #expect(t != s && !ScoreLayout(t).pages[0].items.contains { $0.symbol == symbol })
        }
        func box(_ i: Int) throws -> CGRect { try #require(l.pages[0].items.first { $0.symbol == .lyric(ids[i], verse: 0) }).op.bounds(l.space) }
        #expect(try box(0).maxX < box(1).minX && box(1).maxX < box(2).minX)
        let grace = l.pages[0].items.filter { $0.symbol == .grace(ids[2]) }.map { $0.op.bounds(l.space) }
        let heads = try [1, 2].map { try #require(l.event(ids[$0])).box.heads[0].rect }
        #expect(grace.allSatisfy { $0.minX > heads[0].maxX && $0.maxX < heads[1].minX + 0.5 })
    }
}
