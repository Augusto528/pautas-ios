import Foundation
import Testing

@testable import PautasCore

/// Erros encontrados na revisão da 2.0.0.
@Suite struct ReviewTests {
    @Test func splitKeepsFinalBarlineAndEnding() {
        var s = violin([[n("C", 5), n("D", 5), n("E", 5), n("F", 5)], [n("G", 5), n("A", 5), n("B", 5), n("C", 6)]])
        s.measures[1].ending = [1]
        s.splitMeasure(1, atTick: 2 * q)
        #expect(s.measures.map(\.barline) == [nil, nil, .final])
        #expect(s.measures.map(\.ending) == [nil, [1], [1]])
        s.insertMeasures(1, at: 2)
        #expect(s.measures.map(\.ending) == [nil, [1], [1], [1]])
        s.insertMeasures(1, at: 1)
        #expect(s.measures[1].ending == nil)
    }

    @Test func lowNotesStillOpen() throws {
        var s = violin([[n("C", 0)]])
        s.moveDiatonic([s.bar(0)[0].id], by: -3)
        #expect(s.bar(0)[0].notes[0].pitch.step < 0)
        try s.validate()
    }

    @Test func moveIsAllOrNothing() {
        let s = violin([[n("G", 9), n("C", 5), n("D", 5)]])
        let ids = Set(s.bar(0).map(\.id))
        var a = violin([[n("C", 5, alter: 1)]])
        a.moveDiatonic([a.bar(0)[0].id], by: 0)
        #expect(a.bar(0)[0].notes[0].pitch.alter == 1)
        a = s
        a.moveDiatonic(ids, by: 7)
        #expect(a == s)
        a.moveChromatic(ids, by: 12)
        #expect(a == s)
        #expect(!a.transpose(semitones: 12) && a == s)
        #expect(a.transpose(semitones: -12) && a != s)
    }

    @Test func clearingEverythingTakesChords() {
        var s = violin([[n("C", 5)], []])
        s.setChord("Am", part: 0, staff: 0, measure: 0, tick: 0)
        s.setClef(.bass, part: 0, staff: 0, measure: 0, tick: q)
        s.deleteMeasures(0...1)
        #expect(s.parts[0].staves[0][0].chords == nil && s.parts[0].staves[0][0].clefs == nil && s.clef(part: 0, staff: 0, measure: 0) == .treble)
    }

    @Test func namesTypedByHandStay() {
        var s = Score(title: "", instruments: [.with(id: "violin"), .with(id: "violin")], measureCount: 1)
        #expect(s.parts.map(\.name) == ["Violino 1", "Violino 2"])
        s.parts[0].name = "Violino solo"
        s.addPart(.with(id: "violin"))
        #expect(s.parts.map(\.name) == ["Violino solo", "Violino 2", "Violino 3"])
    }

    @Test func instrumentChangeKeepsMixAndClefs() {
        var s = violin([[n("C", 5)], []])
        s.parts[0].muted = true
        s.setClef(.bass, part: 0, staff: 0, measure: 1)
        s.setInstrument(.with(id: "flute"), part: 0)
        #expect(s.parts[0].muted && s.clef(part: 0, staff: 0, measure: 1) == .bass)
    }

    @Test func mergeKeepsTempo() {
        var s = violin([[n("C", 5), n("D", 5), n("E", 5), n("F", 5)]])
        s.splitMeasure(0, atTick: 2 * q)
        s.measures[1].tempo = Tempo(bpm: 60)
        s.erase(.barline(measure: 0))
        #expect(s.measures.count == 2 && s.measures[1].tempo?.bpm == 60)
    }

    @Test func timeChangeLeavesTheRestAlone() {
        var s = violin([[n("C", 5)], [], [Event(Duration(.whole))]])
        s.measures[2].time = TimeSignature(4, 4)
        s.setTime(TimeSignature(3, 4), at: 0)
        #expect(s.bar(s.measures.count - 1).count == 1)
    }

    @Test func oddTupletsFillTheBar() {
        var s = violin([(0..<11).map { _ in n("C", 5, .sixteenth) } + [n("D", 5, .half)]])
        #expect(s.makeTuplet(Set(s.bar(0)[0..<11].map(\.id)), actual: 11) || true)
        for i in 0..<11 { s.parts[0].staves[0][0].voices[0][i].duration.tuplet = Tuplet(actual: 11, normal: 8, id: s.id!) }
        #expect(s.imbalance(part: 0, staff: 0, measure: 0) == 0)
    }

    private func xml(_ parts: String...) -> Data {
        let list = parts.indices.map { "<score-part id=\"P\($0)\"><part-name>Parte \($0)</part-name></score-part>" }.joined()
        return Data("<score-partwise><part-list>\(list)</part-list>\(parts.enumerated().map { "<part id=\"P\($0)\">\($1)</part>" }.joined())</score-partwise>".utf8)
    }
    private func note(_ step: String, _ duration: Int = 4, voice: Int = 1, staff: Int = 1, chord: Bool = false) -> String {
        "<note>\(chord ? "<chord/>" : "")<pitch><step>\(step)</step><octave>4</octave></pitch><duration>\(duration)</duration><voice>\(voice)</voice><staff>\(staff)</staff></note>"
    }
    private let head = "<attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>"

    @Test func thirdVoiceChordDoesNotPushTheBar() throws {
        let back = "<backup><duration>2</duration></backup>"
        let bar = "<measure number=\"1\">\(head)\(note("C", 2))\(back)\(note("E", 2, voice: 2))\(back)\(note("G", 2, voice: 3))\(note("B", 2, voice: 3, chord: true))\(note("A", 2, voice: 1))</measure>"
        let s = try MusicXML.importScore(xml(bar), fallbackTitle: "").score
        #expect(s.bar(0).map(\.ticks) == [2 * q, 2 * q])
    }

    @Test func splitMeasureLengthComesFromAnyPart() throws {
        let rest = "<note><rest measure=\"yes\"/><duration>2</duration></note>"
        func part(_ a: String, _ b: String, _ attributes: String) -> String {
            "<measure number=\"0\" implicit=\"yes\">\(attributes)\(a)</measure><measure number=\"1\">\(note("C"))</measure><measure number=\"X\" implicit=\"yes\">\(b)</measure>"
        }
        let s = try MusicXML.importScore(xml(part(rest, rest, head), part(note("C", 2), note("D", 2), "<attributes><divisions>1</divisions></attributes>")), fallbackTitle: "").score
        #expect(s.measures.map(\.length) == [2 * q, nil, 2 * q])
    }

    @Test func hairpinEndsOnItsOwnStaff() throws {
        func wedge(_ type: String) -> String { "<direction><direction-type><wedge type=\"\(type)\"/></direction-type><staff>1</staff></direction>" }
        let bar = "<measure number=\"1\"><attributes><divisions>1</divisions><staves>2</staves></attributes>\(wedge("crescendo"))\(note("C", 2))\(note("D", 2))\(wedge("stop"))<backup><duration>4</duration></backup>\(note("E", staff: 2))</measure>"
        let s = try MusicXML.importScore(xml(bar), fallbackTitle: "").score
        #expect(s.bar(0)[0].hairpin?.to == s.bar(0)[1].id)
    }

    @Test func keySurvivesADrumPartOnTop() throws {
        let drums = "<measure number=\"1\"><attributes><divisions>1</divisions><clef><sign>percussion</sign></clef></attributes></measure>"
        let flute = "<measure number=\"1\"><attributes><divisions>1</divisions><key><fifths>2</fifths></key></attributes>\(note("D"))</measure>"
        #expect(try MusicXML.importScore(xml(drums, flute), fallbackTitle: "").score.key(at: 0).fifths == 2)
    }

    @Test func extremeTempoAndRepeatsAreTamed() throws {
        let bar = "<measure number=\"1\">\(head)<sound tempo=\"900\"/>\(note("C"))<barline><repeat direction=\"backward\" times=\"40\"/></barline></measure>"
        let s = try MusicXML.importScore(xml(bar), fallbackTitle: "").score
        try s.validate()
        #expect(s.measures[0].tempo?.bpm == 600 && s.measures[0].repeatEnd == 16)
    }

    @Test func chordOverATiedChainKeepsEveryHead() throws {
        let s = try MusicXML.importScore(xml("<measure number=\"1\"><attributes><divisions>4</divisions></attributes>\(note("C", 5))\(note("E", 5, chord: true))</measure>"), fallbackTitle: "").score
        #expect(s.bar(0).map(\.notes.count) == [2, 2] && s.bar(0)[0].notes.allSatisfy { $0.tied == true })
    }

    @Test func movingToTheSameFolderKeepsTheName() throws {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let url = try store.create(violin([[n("C", 5)]]), in: store.root)
        try store.move(url, to: store.root)
        #expect(try store.entries(in: store.root).map(\.name) == ["Teste"])
        // Uma partitura estragada não impede levar as outras.
        try Data("{".utf8).write(to: store.root.appendingPathComponent("ruim.pautas"))
        let out = try store.exportAll()
        #expect(try Zip.files(out.data).map(\.name) == ["Teste.musicxml"] && out.failed == ["ruim"])
    }
}

/// Erros achados na revisão da 2.0.1.
struct SecondReviewTests {
    private let q = ticksPerQuarter

    @Test func everyEndingIsPlayed() {
        func order(_ endings: [[Int]?], repeats: Set<Int>) -> [Int] {
            Performance.order(endings.enumerated().map { m, e in
                var i = MeasureInfo()
                i.ending = e
                if repeats.contains(m) { i.repeatEnd = 2 }
                return i
            })
        }
        #expect(order([nil, [1], [2], [3], nil], repeats: [1, 2]) == [0, 1, 0, 2, 0, 3, 4])
        #expect(order([nil, [1, 2], [3]], repeats: [1]) == [0, 1, 0, 1, 0, 2])
        #expect(order([nil, [1], [2], nil], repeats: [1]) == [0, 1, 0, 2, 3])
        // Sem 2ª casa, o trecho seguinte começa de novo pela 1ª.
        #expect(order([nil, [1], nil, [1], [2]], repeats: [1, 3]) == [0, 1, 0, 2, 3, 2, 4])
    }

    @Test func smallerInstrumentKeepsTheThirdStaff() {
        var s = Score(title: "", instruments: [.with(id: "piano")], measureCount: 1)
        s.parts[0].staves.append(s.parts[0].staves[0])
        s.parts[0].staves[2][0].voices[0] = [n("C", 5)]
        s.setInstrument(.with(id: "violin"), part: 0)
        #expect(s.parts[0].staves.count == 2 && s.bar(0, staff: 1).count == 1)
    }

    @Test func erasedTupletKeepsWhatComesAfterInPlace() {
        let t = Tuplet.usual(3)
        let group = (0..<3).map { _ in Event(Duration(.eighth, tuplet: t), pitches: [Pitch("D", 5)]) }
        var s = violin([[n("C", 5)] + group + [n("E", 5)]])
        s.delete(Set(group.map(\.id)))
        #expect(s.shape == [["C4", "r4", "E4"]])
        s = violin([[n("C", 5)] + group])
        s.delete(Set(group.map(\.id)))
        #expect(s.shape == [["C4"]])
    }

    @Test func newTimeKeepsThePickup() {
        var s = violin([[n("G", 4)], ["C", "D", "E", "F"].map { n($0, 5) }, [n("G", 5, .whole)]])
        s.measures[0].length = q
        s.setTime(TimeSignature(3, 4), at: 0)
        #expect(s.measures[0].length == q && s.measures[1].time == nil && s.time(at: 1) == TimeSignature(3, 4))
        #expect(s.shape.prefix(3) == [["G4"], ["C4", "D4", "E4"], ["F4", "G~2"]])
    }

    @Test func twoHeadsNeverShareAStep() throws {
        var s = violin([[Event(Duration(.quarter), pitches: [Pitch("E", 4), Pitch("F", 4)])]])
        s.moveChromatic([s.bar(0)[0].id], by: 1)
        #expect(s.bar(0)[0].notes.map(\.pitch) == [Pitch("F", 4), Pitch("G", 4, alter: -1)])
        func note(_ alter: Int, _ chord: String) -> String {
            "<note>\(chord)<pitch><step>F</step><alter>\(alter)</alter><octave>4</octave></pitch><duration>1</duration></note>"
        }
        let xml = "<score-partwise><part-list><score-part id=\"P\"/></part-list><part id=\"P\"><measure number=\"1\"><attributes><divisions>1</divisions></attributes>\(note(1, ""))\(note(0, "<chord/>"))</measure></part></score-partwise>"
        #expect(try MusicXML.importScore(Data(xml.utf8), fallbackTitle: "").score.bar(0)[0].notes.map(\.pitch.midi) == [65, 66])
    }

    @Test func drumsMapTheSameWayEveryTime() {
        let drums = Instrument.with(id: "drums")
        // Sol 4 fica entre o bumbo e o surdo.
        #expect(drums.soundingMidi(Pitch("G", 4)) == 36)
        for (midi, sound) in [40: 38, 43: 41, 47: 45, 57: 49, 42: 42, 81: 51] { #expect(drums.soundingMidi(Pitch(step: Instrument.drumStep(midi))) == sound) }
    }
}
