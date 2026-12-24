import Foundation
import Testing

@testable import PautasCore

let q = ticksPerQuarter
func n(_ l: Character, _ o: Int, _ v: NoteValue = .quarter, alter: Int = 0, dots: Int = 0) -> Event {
    Event(Duration(v, dots: dots), pitches: [Pitch(l, o, alter: alter)])
}
func violin(_ bars: [[Event]], time: TimeSignature = TimeSignature(4, 4), key: Int = 0) -> Score {
    var s = Score(
        title: "Teste", instruments: [.with(id: "violin")], measureCount: bars.count, time: time, key: KeySignature(key))
    for (m, b) in bars.enumerated() { s.parts[0].staves[0][m].voices[0] = b }
    return s
}
extension Score {
    func bar(_ m: Int, part: Int = 0, staff: Int = 0, voice: Int = 0) -> [Event] { parts[part].staves[staff][m].voices[voice] }
    var shape: [[String]] {
        measures.indices.map { m in
            bar(m).map { e in
                (e.isRest ? "r" : e.notes.map { "\($0.pitch.letter)\($0.tied == true ? "~" : "")" }.joined())
                    + "\(1 << e.duration.value.rawValue)" + String(repeating: ".", count: e.duration.dots)
            }
        }
    }
}

@Suite struct ModelTests {
    @Test func deletingRestKeepsTheOthers() {
        var s = violin([(0..<4).map { _ in Event(Duration(.quarter)) }, []])
        s.delete([s.bar(0)[1].id])
        #expect(s.bar(0).count == 3)
        s.delete([s.bar(0)[2].id])
        #expect(s.bar(0).count == 2)
    }

    @Test func durations() {
        #expect(Duration(.quarter).ticks == q)
        #expect(Duration(.half, dots: 1).ticks == 3 * q)
        #expect(Duration(.quarter, dots: 2).ticks == q * 7 / 4)
        #expect(Duration(.eighth, tuplet: .usual(3)).ticks * 3 == q)
        #expect(Duration(.sixteenth, tuplet: .usual(7)).ticks * 7 == q)
        #expect(Duration.decompose(q * 5 / 2).map(\.ticks) == [2 * q, q / 2])
    }

    @Test func pitches() {
        #expect(Pitch("C", 4).midi == 60)
        #expect(Pitch("A", 4).midi == 69)
        #expect(Pitch("B", 3, alter: 1).midi == 60)
        #expect(Pitch.spelled(midi: 61, key: KeySignature(2)) == Pitch("C", 4, alter: 1))
        #expect(Pitch.spelled(midi: 61, key: KeySignature(-3)) == Pitch("D", 4, alter: -1))
        #expect(Pitch.spelled(midi: 60, key: KeySignature(7)) == Pitch("B", 3, alter: 1))
        #expect(KeySignature(0).written(forTransposition: -2).fifths == 2)
        #expect(KeySignature(0).written(forTransposition: -7).fifths == 1)
        #expect(KeySignature(0).written(forTransposition: -9).fifths == 3)
    }

    @Test func accidentalsFollowKeyAndMeasure() {
        let s = violin([[n("F", 5), n("F", 5, alter: 1), n("F", 5, alter: 1), n("F", 5)], [n("F", 5, alter: 1)]], key: 1)
        #expect(s.bar(0).map { s.shownAccidentals(part: 0, staff: 0, measure: 0).notes[$0.id]![0] } == [0, 1, nil, 0])
        #expect(s.shownAccidentals(part: 0, staff: 0, measure: 1).notes[s.bar(1)[0].id]! == [nil])
        #expect(s.impliedAlter(part: 0, staff: 0, measure: 0, tick: q, step: Pitch("F", 5).step) == 0)
    }

    @Test func overwriteCrossesBarlinesWithTies() {
        var s = violin([[], []])
        s.overwrite(part: 0, staff: 0, voice: 0, measure: 0, offset: 3 * q, with: [n("G", 4, .half), n("A", 4)])
        #expect(s.shape == [["r2.", "G~4"], ["G4", "A4"]])
        s.overwrite(part: 0, staff: 0, voice: 0, measure: 1, offset: 3 * q, with: [n("B", 4, .whole)])
        #expect(s.measures.count == 3)
        #expect(s.shape[2] == ["B2."])
        #expect(s.measures[2].barline == .final && s.measures[1].barline == nil)
    }

    @Test func overwriteTrimsNeighbours() {
        var s = violin([[n("C", 5, .half), n("D", 5, .half)]])
        s.overwrite(part: 0, staff: 0, voice: 0, measure: 0, offset: q, with: [n("E", 5)])
        #expect(s.shape == [["C4", "E4", "D2"]])
        s.overwrite(part: 0, staff: 0, voice: 0, measure: 0, offset: q, with: [n("F", 5, .half)])
        #expect(s.shape == [["C4", "F2", "r4"]])
    }

    @Test func deleteKeepsPositions() {
        var s = violin([[n("C", 5), n("D", 5), n("E", 5)]])
        s.delete([s.bar(0)[1].id])
        #expect(s.shape == [["C4", "r4", "E4"]])
        s.delete([s.bar(0)[2].id])
        #expect(s.shape == [["C4", "r4"]])
    }

    @Test func tiesNeedSamePitch() {
        var s = violin([[n("C", 5), n("C", 5)], [n("D", 5)]])
        let ids = Set(s.bar(0).map(\.id))
        s.toggleTie(ids)
        #expect(s.shape == [["C~4", "C4"], ["D4"]])
        s.moveDiatonic([s.bar(0)[1].id], by: 1)
        #expect(s.shape == [["C4", "D4"], ["D4"]])
    }

    @Test func tuplets() {
        var s = violin([[n("C", 5, .eighth), n("D", 5, .eighth), n("E", 5, .eighth), n("F", 5)]])
        let made = s.makeTuplet(Set(s.bar(0)[0..<3].map(\.id)), actual: 3)
        #expect(made)
        #expect(s.parts[0].staves[0][0].ticks(voice: 0) == 2 * q)
        let single = s.makeTuplet([s.bar(0)[3].id], actual: 3)
        #expect(!single)
    }

    @Test func timeChangeRebars() {
        var s = violin([[n("C", 5), n("D", 5), n("E", 5), n("F", 5)], [n("G", 5, .whole)]])
        s.setTime(TimeSignature(3, 4), at: 0)
        #expect(s.shape == [["C4", "D4", "E4"], ["F4", "G~2"], ["G2"]])
        #expect(s.measures.count == 3)
    }

    @Test func measuresKeepSignatures() {
        var s = violin([[], [n("C", 5)], []], time: TimeSignature(3, 4), key: 2)
        s.insertMeasures(1, at: 0)
        #expect(s.measures[0].time == TimeSignature(3, 4) && s.measures[1].time == nil)
        #expect(s.clef(part: 0, staff: 0, measure: 0) == .treble)
        s.deleteMeasures(0...1)
        #expect(s.time(at: 0) == TimeSignature(3, 4) && s.key(at: 0).fifths == 2)
        #expect(s.shape == [["C4"], []])
        s.splitMeasure(0, atTick: q)
        #expect(s.capacity(at: 0) == q && s.capacity(at: 1) == 2 * q)
        #expect(s.imbalance(part: 0, staff: 0, measure: 0) == 0)
    }

    @Test func copyPasteRemapsIDs() {
        var s = violin([[n("C", 5), n("D", 5), n("E", 5)], []])
        s.parts[0].staves[0][0].voices[0][0].slurTo = s.bar(0)[2].id
        let clip = s.copy([s.bar(0)[0].id, s.bar(0)[2].id])!
        let ids = s.paste(clip, part: 0, staff: 0, measure: 1, offset: 0)
        #expect(ids.count == 3)
        #expect(s.shape[1] == ["C4", "r4", "E4"])
        #expect(s.bar(1)[0].slurTo == s.bar(1)[2].id)
    }

    @Test func instrumentChangeKeepsSound() {
        var s = violin([[n("C", 5), n("F", 5, alter: 1)]])
        let before = Performance(s).notes.map(\.midi)
        s.setInstrument(.with(id: "clarinet"), part: 0)
        #expect(s.bar(0)[0].notes[0].pitch == Pitch("D", 5))
        #expect(Performance(s).notes.map(\.midi) == before)
    }

    @Test func fileRoundTrip() throws {
        let s = Score(title: "Orquestra", instruments: Ensemble.all.last!.instruments, measureCount: 4)
        #expect(try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(s)) == s)
        #expect(s.parts[16].name == "Violino 1" && s.parts[17].name == "Violino 2")
    }
}

@Suite struct PerformanceTests {
    @Test func repeatsAndEndings() {
        var m = Array(repeating: MeasureInfo(), count: 6)
        m[1].repeatStart = true
        m[2].ending = [1]
        m[2].repeatEnd = 2
        m[3].ending = [2]
        m[5].repeatEnd = 3
        #expect(Performance.order(m) == [0, 1, 2, 1, 3, 4, 5, 4, 5, 4, 5])
    }

    @Test func tiesMergeAndDynamicsApply() {
        var s = violin([[n("C", 5, .whole)], [n("C", 5, .half), n("D", 5, .half)]])
        s.toggleTie([s.bar(0)[0].id])
        s.parts[0].staves[0][0].voices[0][0].dynamic = .pp
        s.parts[0].staves[0][1].voices[0][1].dynamic = .ff
        let p = Performance(s)
        #expect(p.notes.count == 2)
        #expect(p.notes[0].length > 5 * q && p.notes[0].velocity == Dynamic.pp.velocity)
        #expect(p.notes[1].velocity == Dynamic.ff.velocity)
        #expect(abs(p.seconds(at: 4 * q) - 2.4) < 0.001)
        #expect(p.beats.filter(\.accented).count == 2 && p.beats.count == 8)
    }

    @Test func hairpinRises() {
        var s = violin([[n("C", 5), n("D", 5), n("E", 5), n("F", 5)]])
        s.parts[0].staves[0][0].voices[0][0].dynamic = .p
        s.parts[0].staves[0][0].voices[0][3].dynamic = .f
        s.parts[0].staves[0][0].voices[0][0].hairpin = Hairpin(crescendo: true, to: s.bar(0)[3].id)
        let v = Performance(s).notes.map(\.velocity)
        #expect(v == v.sorted() && Set(v).count == 4)
    }
}

@Suite struct MIDITests {
    @Test func roundTrip() throws {
        var s = violin([
            [n("C", 5), n("D", 5, .eighth), n("E", 5, .eighth), n("F", 5, .half)],
            [n("G", 5, .eighth), n("G", 5, .eighth), n("A", 5, .eighth), n("B", 5, .half)],
        ])
        s.makeTuplet(Set(s.bar(1)[0..<3].map(\.id)), actual: 3)
        s.measures[1].key = KeySignature(2)
        let back = try MIDIFile.importScore(MIDIFile.export(s), title: "x").score
        #expect(back.shape == [["C4", "D8", "E8", "F2"], ["G8", "G8", "A8", "B2"]])
        #expect(back.bar(1)[0].duration.tuplet?.actual == 3)
        #expect(back.parts[0].instrumentID == "violin")
        #expect(back.key(at: 1).fifths == 2)
        #expect(back.measures[0].tempo?.bpm == 100)
    }

    @Test func rejectsGarbage() {
        #expect(throws: ImportError.self) { try MIDIFile.importScore(Data("nada".utf8), title: "") }
        let good = MIDIFile.export(violin([[n("C", 5)]]))
        for cut in stride(from: 1, to: good.count, by: 3) {
            _ = try? MIDIFile.importScore(good.prefix(cut), title: "")
        }
    }
}
