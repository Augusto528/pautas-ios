import Foundation
import Testing

@testable import PautasCore

@Suite struct RoadmapTests {
    private func marked(_ marks: [Int: [Landmark]], count: Int, _ more: (inout [MeasureInfo]) -> Void = { _ in }) -> [Int] {
        var m = Array(repeating: MeasureInfo(), count: count)
        for (i, l) in marks { l.forEach { m[i].set($0, true) } }
        more(&m)
        return Performance.order(m)
    }

    @Test func jumps() {
        #expect(marked([3: [.dc]], count: 4) == [0, 1, 2, 3, 0, 1, 2, 3])
        #expect(marked([1: [.fine], 3: [.dcFine]], count: 4) == [0, 1, 2, 3, 0, 1])
        #expect(marked([1: [.segno], 2: [.toCoda], 4: [.dsCoda], 5: [.coda]], count: 7) == [0, 1, 2, 3, 4, 1, 2, 5, 6])
        // Na volta não se repete, e vale a última casa.
        #expect(
            marked([4: [.dcFine], 3: [.fine]], count: 5) {
                $0[2].repeatEnd = 2
                $0[2].ending = [1]
                $0[3].ending = [2]
            } == [0, 1, 2, 0, 1, 3, 4, 0, 1, 3])
        // O salto espera a repetição terminar. Sinais que faltam não travam.
        #expect(marked([1: [.ds]], count: 2) { $0[1].repeatEnd = 2 } == [0, 1, 0, 1, 0, 1])
        #expect(marked([0: [.dsCoda]], count: 2) == [0, 0, 1])
        var i = MeasureInfo()
        i.set(.dc, true)
        i.set(.dsFine, true)
        i.set(.fine, true)
        #expect(i.landmarks == [.fine, .dsFine])
    }

    @Test func landmarksSurviveXMLAndErase() throws {
        var s = violin([[n("C", 5)], [], [], []])
        s.measures[0].set(.segno, true)
        s.measures[1].set(.toCoda, true)
        s.measures[2].set(.dsCoda, true)
        s.measures[3].set(.coda, true)
        s.measures[3].set(.fine, true)
        let back = try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "").score
        #expect(back.measures.map(\.landmarks) == s.measures.map(\.landmarks))
        let drawn = Set(ScoreLayout(s).pages.flatMap(\.items).compactMap(\.symbol))
        #expect(drawn.contains(.landmark(measure: 2, .dsCoda)) && drawn.contains(.landmark(measure: 3, .coda)))
        s.erase(.landmark(measure: 3, .fine))
        #expect(s.measures[3].landmarks == [.coda])
        s.splitMeasure(2, atTick: q)
        #expect(s.measures[2].landmarks == nil && s.measures[3].landmarks == [.dsCoda])
    }

    @Test func chordTones() {
        let kinds: [(String, [Int])] = [
            ("", [0, 4, 7]), ("m", [0, 3, 7]), ("7", [0, 4, 7, 10]), ("m7", [0, 3, 7, 10]), ("7M", [0, 4, 7, 11]), ("maj7", [0, 4, 7, 11]), ("M7", [0, 4, 7, 11]),
            ("m(7M)", [0, 3, 7, 11]), ("°", [0, 3, 6]), ("°7", [0, 3, 6, 9]), ("dim", [0, 3, 6]), ("ø", [0, 3, 6, 10]), ("m7(b5)", [0, 3, 6, 10]), ("+", [0, 4, 8]), ("+7", [0, 4, 8, 10]),
            ("7(#5)", [0, 4, 8, 10]), ("6", [0, 4, 7, 9]), ("m6", [0, 3, 7, 9]), ("9", [0, 2, 4, 7]), ("m9", [0, 2, 3, 7]), ("7(9)", [0, 2, 4, 7, 10]), ("7M(9)", [0, 2, 4, 7, 11]),
            ("6/9", [0, 2, 4, 7, 9]), ("4", [0, 5, 7]), ("sus4", [0, 5, 7]), ("sus", [0, 5, 7]), ("2", [0, 2, 7]), ("sus2", [0, 2, 7]), ("7sus4", [0, 5, 7, 10]), ("5", [0, 7]),
            ("7(b9)", [0, 1, 4, 7, 10]), ("7(#11)", [0, 4, 6, 7, 10]), ("7(b13)", [0, 4, 7, 8, 10]), ("7(13)", [0, 4, 7, 9, 10]), ("7+", [0, 4, 7, 11]), ("m7+", [0, 3, 7, 11]),
        ]
        for (k, tones) in kinds { #expect(ChordName.intervals(k) == tones, "\(k) \(ChordName.intervals(k))") }
        #expect(ChordName.midi("C/E", transposition: 0) == [40, 55, 60, 64])
        #expect(ChordName.midi("D", transposition: -2).map { $0 % 12 } == [0, 7, 0, 4])
        #expect(ChordName.midi("N.C.", transposition: 0).isEmpty)
    }

    @Test func chordsPlayUntilTheNext() {
        var s = violin([[], [], []])
        s.setChord("C", part: 0, staff: 0, measure: 0, tick: 0)
        s.setChord("G7", part: 0, staff: 0, measure: 1, tick: 2 * q)
        let c = Performance(s).chords
        #expect(Set(c.map(\.start)) == [0, 4 * q, 6 * q, 8 * q])
        #expect(c.filter { $0.start == 4 * q }.map { $0.midi % 12 }.sorted() == [0, 0, 4, 7])
        #expect(c.allSatisfy { $0.start + $0.length <= 12 * q })
        // A harmonia de outra pauta substitui a anterior, e a repetida no mesmo tempo toca uma vez.
        var piano = Score(title: "", instruments: [Instrument.with(id: "piano")], measureCount: 2)
        piano.setChord("C", part: 0, staff: 0, measure: 0, tick: 0)
        piano.setChord("C", part: 0, staff: 1, measure: 0, tick: 0)
        piano.setChord("G", part: 0, staff: 1, measure: 1, tick: 0)
        #expect(Performance(piano).chords.map { $0.midi % 12 }.sorted() == [0, 0, 2, 4, 7, 7, 7, 11])
        // O arquivo exportado não leva as cifras.
        #expect(MIDIFile.export(s).count < MIDIFile.export(s, metronome: true).count)
    }

    @Test func transposesEverything() {
        var s = violin([[n("C", 5), n("F", 5, alter: 1)], [n("E", 5)]])
        s.measures[1].key = KeySignature(3)
        s.setChord("Am7/G", part: 0, staff: 0, measure: 0, tick: 0)
        let before = Performance(s).notes.map(\.midi)
        let old = s
        s.transpose(semitones: 3)
        #expect(s.measures.map(\.key) == [KeySignature(-3), KeySignature(0)])
        #expect(s.bar(0).map { $0.notes[0].pitch } == [Pitch("E", 5, alter: -1), Pitch("A", 5)] && s.bar(1)[0].notes[0].pitch == Pitch("G", 5))
        #expect(s.parts[0].staves[0][0].chords?.first?.text == "Cm7/Bb")
        #expect(Performance(s).notes.map(\.midi) == before.map { $0 + 3 })
        s.transpose(semitones: -3)
        #expect(s == old)
        for k in -12...12 {
            var c = Score(title: "", instruments: [.with(id: "clarinet"), .with(id: "drums")], measureCount: 1, key: KeySignature(2))
            c.parts[0].staves[0][0].voices[0] = [n("E", 4), n("G", 4, alter: 1)]
            c.parts[1].staves[0][0].voices[0] = [n("C", 5)]
            let m = Performance(c).notes
            c.transpose(semitones: k)
            #expect(Performance(c).notes.map { $0.midi - ($0.part == 0 ? k : 0) } == m.map(\.midi), "\(k)")
            #expect(c.bar(0).allSatisfy { abs($0.notes[0].pitch.alter) < 2 }, "\(k)")
            #expect(c.shownAccidentals(part: 0, staff: 0, measure: 0).notes.values.joined().allSatisfy { $0 == nil }, "\(k)")
        }
    }

    @Test func countInAndExcerpt() {
        var s = violin([[n("C", 5)], [n("D", 5), n("E", 5)], [n("F", 5)]], time: TimeSignature(3, 4))
        s.measures[0].length = q
        let p = Performance(s)
        #expect(p.range(1...1) == q..<4 * q)
        let whole = p.excerpt(from: 0, countIn: s)
        // Um compasso e os dois tempos que faltam na anacruse.
        #expect(whole.lead == 5 * q && whole.performance.beats.prefix(6).map(\.accented) == [true, false, false, true, false, false])
        #expect(whole.performance.notes.first?.start == 5 * q)
        let part = p.excerpt(from: q, to: 4 * q)
        #expect(part.lead == 0 && part.performance.notes.map(\.midi) == [74, 76] && part.performance.totalTicks == 3 * q)
        #expect(part.performance.tempos.first?.tick == 0)
    }

    /// Mesmo que a leitura saia errada, a resposta da pessoa vale e vira amostra.
    @Test func answersWin() {
        let t = RecognitionTests()
        let s = t.empty()
        let l = ScoreLayout(s)
        let (page, system, box) = l.locate(measure: 0)!
        let top = l.pages[page].systems[system].staves[0].top
        func paper(_ h: Hand) -> [InkStroke] { h.strokes.map { $0.mapped { CGPoint(x: box.contentX + $0.x * l.space, y: top + $0.y * l.space) } } }
        func ask(_ h: Hand, _ from: Int, _ m: InkAnswer.Meaning, _ score: Score? = nil) -> (InkResult, [InkSample]) {
            let ink = paper(h)
            let a = InkAnswer(m, Array(ink[from...]))
            return (InkInterpreter().interpret(ink, score: score ?? s, layout: l, page: page, voice: 0, answers: [a]), a.samples(Array(h.strokes[from...])))
        }
        // Semínima normal e, ao lado, uma mínima que ninguém reconheceria.
        var h = Hand(seed: 3)
        h.quarter(2, 2)
        let normal = h.strokes.count
        h.draw([[(0, 0), (0.7, 0.1), (0.2, 0.5), (0.8, 0.6), (0, 0.9)]], x: 7, y: Hand.y(5) - 0.45)
        h.draw([[(0, 0), (0.4, -3.4)]], x: 7.8, y: Hand.y(5))
        var (r, samples) = ask(h, normal, .figure(.half, dots: 1, rest: false))
        #expect(t.describe(r.score, 0) == "G4:4 C5:2." && r.leftover.isEmpty)
        #expect(samples.count == 1 && samples[0].esperado == [InkFigure(2, [3], pontos: 1)] && samples[0].exercicio == InkSample.corrected)
        (r, samples) = ask(h, normal, .figure(.eighth, dots: 0, rest: false))
        #expect(t.describe(r.score, 0) == "G4:4 C5:8" && samples[0].simbolo == "Eighth-Note")
        (r, samples) = ask(h, normal, .figure(.quarter, dots: 0, rest: true))
        #expect(t.describe(r.score, 0) == "G4:4 r:4" && samples[0].simbolo == "Quarter-Rest")
        // Um sinal qualquer antes da nota vale o sustenido que a pessoa disse.
        h = Hand(seed: 4)
        h.quarter(6, 2)
        let note = h.strokes.count
        h.draw([[(0, 0), (0.6, 0.5), (0, 0.9), (0.7, 1.2)]], x: 4.2, y: Hand.y(2) - 0.6)
        (r, samples) = ask(h, note, .symbol(.sharp))
        #expect(t.describe(r.score, 0) == "G#4:4" && samples[0].simbolo == "Sharp")
        // Cifra ditada: cada letra vira uma amostra.
        h = Hand(seed: 5)
        _ = ChordInkTests.write("Am7", &h, x: 1, y: -2, size: 2, variant: 0)
        (r, samples) = ask(h, 0, .chord("Am7"))
        #expect(r.score.parts[0].staves[0][0].chords?.map(\.text) == ["Am7"] && samples.map(\.symbol) == [.chordA, .chordMinor, .digit7])
        (r, samples) = ask(h, 0, .chord("Gsus4(b9)"))
        #expect(r.score.parts[0].staves[0][0].chords?.map(\.text) == ["Gsus4(b9)"] && samples.isEmpty)
    }

    @Test func libraryTravels() throws {
        func place() throws -> ProjectStore {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return ProjectStore(root: root)
        }
        let a = try place(), b = try place()
        var s = violin([[n("C", 5)], []])
        s.title = "Canção"
        s.setChord("Am7", part: 0, staff: 0, measure: 1, tick: 0)
        var other = violin([[n("G", 5), n("E", 5)]])
        other.title = "Valsa"
        _ = try a.create(s, in: a.root)
        try a.createFolder("Coral São José", in: a.root)
        _ = try a.create(other, in: a.root.appendingPathComponent("Coral São José"))
        let zip = try a.exportAll().data
        #expect(try Set(Zip.files(zip).map(\.name)) == ["Canção.musicxml", "Coral São José/Valsa.musicxml"])
        func arrive(_ data: Data, _ choice: ScoreMatch.Choice? = nil) throws -> (ScoreMatch, ProjectStore.Arrival, [String]) {
            let r = try TravelingScore.read("x.zip", data)
            let m = ScoreMatch(r.scores, existing: try b.library())
            return (m, try b.receive(m, choice.map { c in m.twins.mapValues { _ in c } } ?? m.suggested, into: b.root), r.failed)
        }
        var (m, r, failed) = try arrive(zip)
        #expect(m.twins.isEmpty && r.added.count == 2 && failed.isEmpty)
        let url = b.root.appendingPathComponent("Canção.pautas")
        #expect(try b.load(url).shape == s.shape && b.load(url).parts[0].staves[0][1].chords == s.parts[0].staves[0][1].chords)
        // De novo: são as mesmas, e o padrão é pular.
        (m, r, _) = try arrive(zip)
        #expect(m.twins.values.map(\.same) == [true, true] && r == .init(skipped: 2))
        // Mudou aqui: o título é o mesmo, a música não, e a sugestão é ficar com as duas.
        s.parts[0].staves[0][0].voices[0] = [n("D", 5)]
        s.title = "CANÇÃO"
        let changed = Zip.archive([("Canção.musicxml", MusicXML.export(s))])
        (m, r, _) = try arrive(changed)
        #expect(m.twins.values.map(\.same) == [false] && r.added.map(\.lastPathComponent) == ["Canção (2).pautas"])
        #expect(try b.load(r.added[0]).title == "CANÇÃO (2)")
        try FileManager.default.removeItem(at: r.added[0])
        // Substituir guarda a anterior nas versões.
        (m, r, _) = try arrive(changed, .replace)
        #expect(r.added.isEmpty && r.replaced.map(\.lastPathComponent) == ["Canção.pautas"])
        let new = try b.load(url)
        #expect(new.bar(0)[0].notes[0].pitch == Pitch("D", 5))
        #expect(try b.versions(of: new).map { try b.load($0.url).bar(0)[0].notes[0].pitch } == [Pitch("C", 5)])
        // Caminhos que tentam sair da pasta e arquivos estragados não entram.
        let bad = Zip.archive([("../fora.musicxml", MusicXML.export(s)), ("ruim.musicxml", Data("x".utf8)), ("foto.png", Data())])
        (_, r, failed) = try arrive(bad)
        #expect(r == .init() && failed == ["ruim"])
        #expect(throws: (any Error).self) { try arrive(Data("nada".utf8)) }
        #expect(throws: (any Error).self) { try arrive(Zip.archive([("foto.png", Data())])) }
    }

    @Test func twinsInTheSameBatch() throws {
        func item(_ title: String, _ letter: Character) -> TravelingScore {
            var s = violin([[n(letter, 5)]])
            s.title = title
            return TravelingScore(name: title, score: s)
        }
        let a = item("Hino", "C"), b = item("Outro nome", "C"), c = item("hino ", "D"), d = item("Hino (2)", "E")
        let m = ScoreMatch([a, b, c, d], existing: [])
        #expect(m.twins.count == 2 && m.twins[b.id]?.same == true && m.twins[c.id]?.same == false && m.twins[c.id]?.inBatch == true)
        // "Hino (2)" já é o título de outra.
        #expect(m.files(m.suggested).map(\.name) == ["Hino.musicxml", "hino (3).musicxml", "Hino (2).musicxml"])
        #expect(m.files([c.id: .replace]).map(\.name) == ["Hino.musicxml", "Hino (2).musicxml"])
        #expect(m.files([c.id: .replace])[0].data == MusicXML.export(c.score))
        // No envio, quem substitui leva o nome do arquivo que já está na pasta.
        var there = item("Hino", "F")
        there.name = "hino antigo"
        #expect(ScoreMatch([a], existing: [there]).files([a.id: .replace]).map(\.name) == ["hino antigo.musicxml"])
    }

    /// A comparação não pode depender do que o MusicXML arredonda.
    @Test func fingerprintSurvivesTheTrip() throws {
        var s = Score(title: "Viagem", composer: "Alguém", instruments: [.with(id: "clarinet"), .with(id: "piano"), .with(id: "drums")], measureCount: 3, key: KeySignature(2), tempo: Tempo(bpm: 92))
        s.parts[0].staves[0][0].voices[0] = [n("E", 4), n("G", 4, alter: 1), Event(Duration(.half))]
        s.measures[1].set(.segno, true)
        s.measures[2].set(.dsFine, true)
        s.setChord("F#m7(b5)", part: 1, staff: 0, measure: 0, tick: q)
        let once = try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "").score
        let twice = try MusicXML.importScore(MusicXML.export(once), fallbackTitle: "").score
        let prints = [s, once, twice].map { TravelingScore(name: "", score: $0).music }
        #expect(Set(prints).count == 1)
    }
}
