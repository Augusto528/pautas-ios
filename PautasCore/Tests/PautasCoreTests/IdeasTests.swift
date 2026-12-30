import Foundation
import Testing

@testable import PautasCore

/// O que entrou na 2.1.0.
struct IdeasTests {
    private let q = ticksPerQuarter
    private func store() throws -> ProjectStore {
        let s = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try FileManager.default.createDirectory(at: s.root, withIntermediateDirectories: true)
        return s
    }

    @Test func swingMovesOnlyTheOffbeatEighths() {
        var s = violin([[n("C", 5, .eighth), n("D", 5, .eighth), n("E", 5, .sixteenth), n("E", 5, .sixteenth), n("E", 5, .eighth), n("F", 5, .half)]])
        s.swing = true
        #expect(Performance(s).notes.map(\.start) == [0, q * 2 / 3, q, q * 5 / 4, q * 3 / 2, 2 * q])
        // Na anacruse de uma colcheia, ela é o contratempo.
        s = violin([[n("C", 5, .eighth)], [n("D", 5, .whole)]])
        s.measures[0].length = q / 2
        s.swing = true
        #expect(Performance(s).notes[0].start == q / 6)
    }

    @Test func pastingRewritesForTheOtherInstrument() throws {
        var s = Score(title: "", instruments: [.with(id: "flute"), .with(id: "clarinet")], measureCount: 2)
        s.parts[0].staves[0][0].voices[0] = [n("C", 5), n("E", 5)]
        s.setChord("C", part: 0, staff: 0, measure: 0, tick: 0)
        let clip = try #require(s.copy(Set(s.bar(0).map(\.id))))
        s.paste(clip, part: 1, staff: 0, measure: 0, offset: 0)
        #expect(s.bar(0, part: 1).filter { !$0.isRest }.map(\.notes[0].pitch) == [Pitch("D", 5), Pitch("F", 5, alter: 1)])
        #expect(s.parts[1].staves[0][0].chords?.map(\.text) == ["D"])
    }

    @Test func chordsArePastedAlone() throws {
        var s = violin([[n("C", 5, .whole)], [], [n("D", 5, .whole)], [n("E", 5, .whole)]])
        s.setChord("Am", part: 0, staff: 0, measure: 0, tick: 0)
        s.setChord("G", part: 0, staff: 0, measure: 1, tick: 2 * q)
        s.setChord("F", part: 0, staff: 0, measure: 3, tick: q)
        let ids = Set([s.bar(0)[0].id, s.bar(2)[0].id])
        let clip = try #require(s.copy(ids))
        let done = s.pasteChords(clip, part: 0, staff: 0, measure: 2, offset: 0)
        #expect(done)
        #expect(s.parts[0].staves[0].map { ($0.chords ?? []).map(\.text) } == [["Am"], ["G"], ["Am"], ["G"]])
        #expect(s.bar(3)[0].notes[0].pitch == Pitch("E", 5))
        s.setChord(nil, part: 0, staff: 0, measure: 0, tick: 0)
        let other = try #require(s.copy([s.bar(0)[0].id]))
        let nothing = s.pasteChords(other, part: 0, staff: 0, measure: 2, offset: 0)
        #expect(!nothing && s.parts[0].staves[0][2].chords?.count == 1)
    }

    @Test func keyboardWritesAndAdvances() {
        var s = Score(title: "", instruments: [.with(id: "clarinet")], measureCount: 1)
        var at = s.enter([60, 64], Duration(.half), part: 0, staff: 0, voice: 0, measure: 0, tick: 0)
        #expect(at == (0, 2 * q) && s.bar(0)[0].notes.map(\.pitch.midi) == [62, 66])
        at = s.enter([60], Duration(.whole), part: 0, staff: 0, voice: 0, measure: at.measure, tick: at.tick)
        #expect(at == (1, 2 * q) && s.shape == [["DF2", "D~2"], ["D2"]])
        at = s.enter([], Duration(.half), part: 0, staff: 0, voice: 0, measure: at.measure, tick: at.tick)
        #expect(at == (2, 0) && s.measures.count == 3)
    }

    @Test func scribblesFollowTheMeasure() throws {
        var s = violin([[n("C", 5, .whole)], [n("D", 5, .whole)]])
        let l = ScoreLayout(s)
        let box = l.pages[0].systems[0].measures[1]
        let top = l.pages[0].systems[0].staves[0].top
        let stroke = [CGPoint(x: box.x0 + 10, y: top - 12), CGPoint(x: box.x0 + 20, y: top - 8)]
        let (m, mark) = try #require(l.scribble(stroke, ink: .red, page: 0, score: s))
        #expect(m == 1)
        s.add(mark, measure: m)
        let back = l.scribbles(page: 0, score: s)[0].points
        #expect(zip(back, stroke).allSatisfy { abs($0.x - $1.x) < 0.05 && abs($0.y - $1.y) < 0.05 })
        s.insertMeasures(1, at: 0)
        #expect(ScoreLayout(s).scribbles(page: 0, score: s).map(\.measure) == [2])
        s = try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(s))
        s.removeScribbles([mark.id])
        #expect(s.measures.allSatisfy { $0.scribbles == nil })
    }

    @Test func nameAndTitleStayTogether() throws {
        let store = try store()
        let url = try store.create(violin([[n("C", 5)]]), in: store.root)
        let new = try store.rename(store.entries(in: store.root)[0], to: "Ave Maria")
        #expect(try new != url && store.load(new).title == "Ave Maria" && new.lastPathComponent == "Ave Maria.pautas")
        #expect(try store.follow(title: "Outra", new).lastPathComponent == "Outra.pautas")
        #expect(store.index().map(\.entry.name) == ["Outra"] && store.index()[0].text.contains("ave maria"))
        var blank = violin([[]])
        blank.title = "Sem título"
        #expect(try store.load(store.create(blank, in: store.root)).title.isEmpty)
    }

    @Test func backupBringsEverythingBack() throws {
        let (a, b) = (try store(), try store())
        var s = violin([[n("C", 5)]])
        s.parts[0].volume = 0.3
        s.staffSpace = 7
        try a.createFolder("Missa", in: a.root)
        let url = try a.create(s, in: a.root.appendingPathComponent("Missa"))
        var list = Repertoire(name: "Domingo")
        list.items = [try a.item(for: url)]
        try a.save([list])
        let zip = try a.backup().data
        let read = try TravelingScore.read("backup.zip", zip)
        let match = ScoreMatch(read.scores, existing: [])
        let added = try b.receive(match, [:], into: b.root).added
        try b.receiveRepertoires(zip)
        try b.receiveRepertoires(zip)
        #expect(read.failed.isEmpty && added.count == 1)
        #expect(try b.load(added[0]) == s)
        #expect(try b.repertoires() == [list] && b.url(of: list.items[0])?.lastPathComponent == "Teste.pautas")
        // Mudou de pasta e de nome: ainda é achada.
        try b.move(added[0], to: b.root)
        let moved = try b.rename(b.entries(in: b.root).first { !$0.isFolder }!, to: "Outra")
        #expect(b.url(of: list.items[0])?.standardizedFileURL == moved.standardizedFileURL)
    }

    @Test func syncNeverDeletesNorLosesASide() {
        let id = (0..<7).map { _ in UUID() }
        func r(_ l: String, _ d: String) -> SyncStep.Record { .init(local: l, remote: d) }
        let plan = SyncStep.plan(
            local: [id[0]: "a", id[1]: "b2", id[2]: "c", id[3]: "d2", id[4]: "e", id[6]: "g"],
            remote: [id[1]: "B", id[2]: "C2", id[3]: "D2", id[5]: "F", id[6]: "g"],
            last: [id[1]: r("b", "B"), id[2]: r("c", "C"), id[3]: r("d", "D"), id[4]: r("e", "E"), id[5]: r("f", "F")])
        // Apagadas de um lado e iguais do outro (4 e 5) ficam como estão.
        #expect(plan == [id[0]: .upload, id[1]: .upload, id[2]: .download, id[3]: .both, id[6]: .same])
    }

    @Test func arrivalKeepsWhatMusicXMLLoses() throws {
        var s = violin([[n("C", 5)]])
        s.parts[0].volume = 0.2
        s.staffSpace = 7
        var other = s
        other.parts[0].staves[0][0].voices[0] = [n("D", 5)]
        let new = s.updated(with: try MusicXML.importScore(MusicXML.export(other), fallbackTitle: "").score)
        #expect(new.id == s.id && new.staffSpace == 7 && new.parts[0].volume == 0.2 && new.bar(0)[0].notes[0].pitch == Pitch("D", 5))
    }

    /// A mesma música que já veio de outro aparelho passa a usar o id de lá, sem perder versões nem repertórios.
    @Test func adoptingAnIdKeepsVersionsAndRepertoires() throws {
        let store = try store()
        let url = try store.create(violin([[n("C", 5)]]), in: store.root)
        try store.saveVersion(store.load(url), label: "um")
        var list = Repertoire(name: "Domingo")
        list.items = [try store.item(for: url)]
        try store.save([list])
        let id = UUID()
        try store.adopt(id, url)
        let s = try store.load(url)
        #expect(try s.id == id && store.versions(of: s).count == 1 && store.repertoires()[0].items[0].id == id)
        #expect(ScoreMatch.same(s, try MusicXML.importScore(MusicXML.export(s), fallbackTitle: "").score))
    }
}
