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
        for (i, c) in ["C", "Bbm7", "F#7M/A#", "N.C."].enumerated() { s.parts[0].staves[0][0].voices[0][i].chord = c }
        s.parts[0].staves[0][0].voices[0][1].grace = Grace([Note(Pitch("F", 5, alter: 1))])
        s.parts[0].staves[0][1].voices[0][0].grace = Grace([Note(Pitch("A", 4)), Note(Pitch("B", 4))], slash: false)
        let r = try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "")
        #expect(r.warnings.isEmpty)
        for m in 0..<2 {
            #expect(r.score.bar(m).map(\.lyrics) == s.bar(m).map(\.lyrics))
            #expect(r.score.bar(m).map(\.chord) == s.bar(m).map(\.chord))
            #expect(r.score.bar(m).map(\.grace) == s.bar(m).map(\.grace))
        }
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
            s.parts[0].staves[0][0].voices[0][0].chord = "A7"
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
        s.parts[0].staves[0][0].voices[0][1].chord = "G7M(9)"
        s.parts[0].staves[0][0].voices[0][2].grace = Grace([Note(Pitch("F", 5, alter: 1)), Note(Pitch("G", 5))])
        let l = ScoreLayout(s)
        for symbol in [ScoreSymbol.lyric(ids[0], verse: 0), .lyric(ids[1], verse: 0), .chord(ids[1]), .grace(ids[2])] {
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
