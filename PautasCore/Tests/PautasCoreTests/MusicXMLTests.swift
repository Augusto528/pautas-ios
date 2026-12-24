import Foundation
import Testing

@testable import PautasCore

@Suite struct MusicXMLTests {
    /// Compara ignorando ids, que são gerados na importação.
    func canonical(_ s: Score) -> Score {
        var s = s
        var map: [UUID: UUID] = [:]
        var tuplets: [UUID: UUID] = [:]
        var next = 1
        func fresh() -> UUID {
            defer { next += 1 }
            return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", next))!
        }
        func each(_ f: (inout Event) -> Void) {
            for p in s.parts.indices { for st in s.parts[p].staves.indices { for m in s.measures.indices { for v in 0..<2 {
                for i in s.parts[p].staves[st][m].voices[v].indices { f(&s.parts[p].staves[st][m].voices[v][i]) }
            } } } }
        }
        for p in s.parts.indices { s.parts[p].id = fresh() }
        each { e in
            map[e.id] = fresh()
            e.id = map[e.id]!
            if let t = e.duration.tuplet?.id {
                if tuplets[t] == nil { tuplets[t] = fresh() }
                e.duration.tuplet!.id = tuplets[t]!
            }
            e.marks?.sort { $0.rawValue < $1.rawValue }
        }
        each { e in
            e.slurTo = e.slurTo.flatMap { map[$0] }
            if let h = e.hairpin { e.hairpin = map[h.to].map { Hairpin(crescendo: h.crescendo, to: $0) } }
        }
        return s
    }

    static func rich() -> Score {
        var s = Score(
            title: "Prelúdio & Fuga <1>", composer: "Zé", instruments: ["clarinet", "piano", "drums"].map(Instrument.with),
            measureCount: 5, time: TimeSignature(3, 4), key: KeySignature(-3), tempo: Tempo(bpm: 72, beat: Duration(.quarter), text: "Lento"))
        s.subtitle = "op. 1"
        var a = [n("C", 5, .eighth), n("D", 5, .eighth), n("E", 5, .eighth), n("F", 5, .half, alter: 1)]
        a[0].dynamic = .mp
        a[0].hairpin = Hairpin(crescendo: true, to: a[3].id)
        a[0].slurTo = a[2].id
        a[2].slurTo = a[3].id
        a[3].marks = [.accent, .fermata, .trill, .upBow]
        a[3].dynamic = .f
        a[3].notes[0].tied = true
        a[1].text = "solo"
        a[2].expression = "dolce"
        s.parts[0].staves[0][0].voices[0] = a
        s.makeTuplet(Set(a[0..<3].map(\.id)), actual: 3)
        s.parts[0].staves[0][1].voices[0] = [n("F", 5, .half, alter: 1, dots: 1)]
        s.parts[1].staves[0][0].voices = [
            [Event(Duration(.half, dots: 1), pitches: [Pitch("E", 4, alter: -1), Pitch("G", 4), Pitch("C", 5)])],
            [Event(Duration(.quarter)), n("A", 3, .half)],
        ]
        s.parts[1].staves[1][0].voices[0] = [n("C", 3, .quarter, dots: 2), n("D", 3, .sixteenth), n("E", 3, alter: -1)]
        s.parts[1].staves[1][2].clef = .treble
        s.parts[1].staves[1][2].voices[0] = [n("G", 4)]
        s.parts[2].staves[0][0].voices[0] = [n("F", 4), n("C", 5), n("G", 5)]
        s.measures[1].repeatStart = true
        s.measures[2].ending = [1]
        s.measures[2].repeatEnd = 2
        s.measures[3].ending = [2]
        s.measures[3].barline = .double
        s.measures[4].time = TimeSignature(4, 4, symbol: .common)
        s.measures[4].key = KeySignature(1)
        s.measures[4].tempo = Tempo(bpm: 60, beat: Duration(.quarter, dots: 1))
        s.measures[4].rehearsal = "A"
        return s
    }

    @Test func roundTripPreservesEverything() throws {
        let s = MusicXMLTests.rich()
        let back = try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "")
        #expect(back.warnings.isEmpty)
        let a = canonical(s)
        let b = canonical(back.score)
        #expect(a.measures == b.measures)
        #expect(a.title == b.title && a.subtitle == b.subtitle && a.composer == b.composer)
        for p in a.parts.indices {
            #expect(a.parts[p].instrumentID == b.parts[p].instrumentID)
            #expect(a.parts[p].name == b.parts[p].name)
            for s in a.parts[p].staves.indices { for m in a.measures.indices { #expect(a.parts[p].staves[s][m] == b.parts[p].staves[s][m], "p\(p) s\(s) m\(m)") } }
        }
    }

    @Test func importsForeignFile() throws {
        let xml = """
            <score-partwise version="3.1"><part-list><score-part id="X"><part-name>Trumpet</part-name></score-part></part-list>
            <part id="X"><measure number="0" implicit="yes"><attributes><divisions>2</divisions><key><fifths>2</fifths></key>
            <time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef>
            <transpose><diatonic>-1</diatonic><chromatic>-2</chromatic></transpose></attributes>
            <note><grace/><pitch><step>B</step><octave>4</octave></pitch><type>eighth</type></note>
            <note><pitch><step>D</step><octave>5</octave></pitch><duration>2</duration><type>quarter</type></note></measure>
            <measure number="1"><note><rest/><duration>8</duration></note></measure></part></score-partwise>
            """
        let r = try MusicXML.importScore(Data(xml.utf8), fallbackTitle: "Sem nome")
        #expect(r.score.title == "Sem nome")
        #expect(r.score.key(at: 0).fifths == 0)
        #expect(r.score.capacity(at: 0) == q)
        #expect(Performance(r.score).notes.map(\.midi) == [69, 72])
        #expect(r.score.bar(0).first?.grace?.slash == false)
        #expect(r.warnings.isEmpty)
        #expect(r.score.bar(1).isEmpty)
    }

    @Test func rejectsGarbage() {
        #expect(throws: ImportError.self) { try MusicXML.importScore(Data("<a>".utf8), fallbackTitle: "") }
        #expect(throws: ImportError.self) { try MusicXML.importScore(Data("<html/>".utf8), fallbackTitle: "") }
    }
}
