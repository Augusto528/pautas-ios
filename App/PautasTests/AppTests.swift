import AVFoundation
import PDFKit
import PautasCore
import PencilKit
import Testing
import UIKit

@testable import Pautas

@MainActor struct AppTests {
    private func score(_ ids: [String] = ["violin", "piano"]) -> Score {
        var s = Score(title: "Teste", instruments: ids.map(Instrument.with), measureCount: 2, tempo: Tempo(bpm: 240))
        s.parts[0].staves[0][0].voices[0] = ["C", "E", "G", "B"].map { Event(PautasCore.Duration(.quarter), pitches: [Pitch($0, 5)]) }
        return s
    }

    private func editor(_ s: Score) throws -> Editor {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = ProjectStore(root: root)
        return try Editor(url: store.create(s, in: root), store: store)
    }

    private func peak(_ url: URL) throws -> Float {
        let file = try AVAudioFile(forReading: url)
        let b = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: b)
        let p = try #require(b.floatChannelData)[0]
        return (0..<Int(b.frameLength)).reduce(0) { max($0, abs(p[$1])) }
    }

    @Test func fontsAndSounds() {
        #expect(UIFont(name: "Bravura", size: 20) != nil)
        #expect(Bundle.main.url(forResource: "GeneralUser-GS", withExtension: "sf2") != nil)
    }

    /// Todos os instrumentos existem no banco de sons.
    @Test func everyInstrumentLoads() throws {
        for i in Instrument.all { #expect(throws: Never.self) { try SoundRack(instruments: [i], click: false) } }
    }

    @Test func wavHasSoundAndRespectsMute() throws {
        let url = URL.temporaryDirectory.appending(path: "a.wav")
        try AudioExport.wav(score(), to: url)
        let loud = try peak(url)
        #expect(loud > 0.02 && loud <= 1)
        var s = score()
        s.parts[0].muted = true
        try AudioExport.wav(s, to: url)
        let silent = try peak(url)
        #expect(silent < 0.001)
    }

    /// Cada faixa do MIDI precisa cair no sampler da sua parte.
    @Test func sequencerTracks() throws {
        let rack = try SoundRack(instruments: score().parts.map(\.instrument), click: true)
        let q = AVAudioSequencer(audioEngine: rack.engine)
        try q.load(from: MIDIFile.export(score(), metronome: true), options: [])
        // A faixa de andamento pode aparecer antes das partes. Só o violino e o metrônomo tocam aqui.
        let parts = q.tracks.suffix(4).map { $0.lengthInBeats }
        #expect(q.tracks.count >= 4)
        #expect(parts[0] > 3 && parts[3] > 3, "\(parts)")
    }

    @Test func playbackAdvancesAndPauses() async throws {
        // Os outros testes ocupam a tela por alguns segundos: a música precisa durar mais que isso, senão acaba e volta ao começo.
        var long = score()
        long.appendMeasures(60)
        let e = try editor(long)
        e.togglePlay()
        #expect(e.player.error == nil)
        #expect(e.player.isPlaying)
        try await Task.sleep(for: .seconds(1))
        e.togglePlay()
        let t = e.player.tick
        #expect(t > ticksPerQuarter && !e.player.isPlaying)
        try await Task.sleep(for: .milliseconds(200))
        #expect(e.player.tick == t)
    }

    /// Toca só o trecho, com a contagem antes, e volta ao começo dele.
    @Test func excerptPlaysWithCountIn() async throws {
        var s = score()
        s.appendMeasures(4)
        // Devagar, porque carregar os sons pode prender o teste por alguns segundos.
        s.measures[0].tempo = Tempo(bpm: 10)
        s.setChord("Am7", part: 0, staff: 0, measure: 1, tick: 0)
        let e = try editor(s)
        e.player.countsIn = true
        defer { e.player.countsIn = false }
        e.player.play(s, from: 4 * ticksPerQuarter, to: 8 * ticksPerQuarter)
        #expect(e.player.error == nil && e.player.isPlaying)
        try await Task.sleep(for: .milliseconds(300))
        // Ainda na contagem.
        #expect(e.player.position?.measure == 1 && e.player.tick == 4 * ticksPerQuarter)
        e.player.stop()
    }

    @Test func chordsSoundInTheAudioFile() throws {
        var s = Score(title: "Cifras", instruments: [Instrument.with(id: "violin")], measureCount: 1, tempo: Tempo(bpm: 240))
        s.setChord("Am7", part: 0, staff: 0, measure: 0, tick: 0)
        let url = URL.temporaryDirectory.appending(path: "c.wav")
        try AudioExport.wav(s, to: url)
        #expect(try peak(url) > 0.01)
        try AudioExport.wav(s, to: url, chords: false)
        #expect(try peak(url) < 0.001)
    }

    /// A correção troca a leitura errada em uma etapa só e vira amostra.
    @Test func correctionReplacesTheReading() throws {
        let e = try editor(Score(title: "Tinta", instruments: [Instrument.with(id: "violin")], measureCount: 4))
        let (page, system, box) = try #require(e.layout.locate(measure: 1))
        let (sp, top) = (e.layout.space, e.layout.pages[page].systems[system].staves[0].top)
        let x = (box.contentX + box.x1) / 2
        let middle = top + 2 * sp
        let head = InkStroke((0...30).map { (i: Int) -> CGPoint in
            let a = Double(i) / 4
            return CGPoint(x: x + cos(a) * 0.6 * sp, y: middle + sin(a) * 0.4 * sp)
        })
        let stem = InkStroke((0...20).map { (i: Int) -> CGPoint in
            CGPoint(x: x + 0.6 * sp, y: middle - Double(i) * 0.17 * sp)
        })
        let before = e.score
        e.write([head, stem], page: page)
        let c = try #require(e.correction)
        let known = Handwriting.shared.samples.count
        e.correct(c, c.strokes, .figure(.half, dots: 1, rest: false))
        let notes = e.score.parts[0].staves[0][1].voices[0].filter { !$0.isRest }
        #expect(notes.map(\.duration) == [PautasCore.Duration(.half, dots: 1)])
        #expect(Handwriting.shared.samples.count == known + 1)
        e.undo()
        #expect(e.score == before && !e.canUndo)
        Handwriting.shared.removeAll()
    }

    @Test func samplesComeBack() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let a = Handwriting(folder: folder.appending(path: "a")), b = Handwriting(folder: folder.appending(path: "b"))
        let dot = InkStroke([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 2)])
        a.add(InkSample(exercise: InkExercise.all[0], strokes: [dot]))
        let data = try Data(contentsOf: a.url)
        #expect(try b.importSamples(data) == 1)
        #expect(try b.importSamples(data) == 0)
        #expect(Handwriting(folder: folder.appending(path: "b")).samples == a.samples)
        #expect(throws: (any Error).self) { try b.importSamples(Data("{}".utf8)) }
    }

    /// Nada é gravado antes da resposta. Uma pasta vale pelos arquivos dela.
    @Test func arrivingAsksBeforeWriting() async throws {
        let e = try editor(score())
        let reception = Reception(store: e.store)
        var opened: [URL] = []
        reception.open = { opened.append($0) }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var s = e.score
        s.transpose(semitones: 2)
        try MusicXML.export(s).write(to: folder.appending(path: "Teste.musicxml"))
        try Data("x".utf8).write(to: folder.appending(path: "foto.png"))
        reception.take([folder], into: e.store.root)
        for _ in 0..<100 where reception.match == nil { try await Task.sleep(for: .milliseconds(50)) }
        let m = try #require(reception.match)
        #expect(m.twins.values.map(\.same) == [false] && opened.isEmpty)
        // Sem resposta, nada muda.
        reception.answered(m)
        #expect(try e.store.library().count == 1)
        reception.choices = m.twins.mapValues { _ in .replace }
        reception.answered(m)
        #expect(opened.map(\.lastPathComponent) == [e.url.lastPathComponent])
        let new = try e.store.load(e.url)
        #expect(new.parts[0].staves[0][0].voices[0].map { $0.notes.map(\.pitch) } == s.parts[0].staves[0][0].voices[0].map { $0.notes.map(\.pitch) })
        #expect(try e.store.library().count == 1 && e.store.versions(of: new).count == 1)
    }

    /// Escrever texto antes não pode deslocar os símbolos musicais.
    @Test func glyphsStayInPlaceAfterText() throws {
        let layout = ScoreLayout(score())
        var page = layout.pages[0]
        var head: CGPoint?
        page.items = page.items.filter {
            switch $0.op {
            case .text: return true
            case .glyph(.noteheadBlack, let p, _) where head == nil:
                head = p
                return true
            default: return false
            }
        }
        let p = try #require(head)
        var pixel: UInt8 = 255
        let ctx = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        ctx.translateBy(x: -(p.x + 0.6 * layout.space), y: -p.y + 0.5)
        ScoreRenderer.draw(page, space: layout.space, in: ctx)
        ctx.flush()
        #expect(pixel < 60)
    }

    @Test func pdfPages() throws {
        let s = Score(title: "Longa", instruments: Ensemble.all.last!.instruments, measureCount: 40)
        let pdf = try #require(PDFDocument(data: ScoreRenderer.pdf(s)))
        #expect(pdf.pageCount == ScoreLayout(s).pages.count)
        #expect(pdf.string?.contains("Longa") == true)
        #expect(PDFDocument(data: ScoreRenderer.pdf(s, parts: [0]))!.pageCount < pdf.pageCount)
    }

    /// Do traço no PencilKit até a nota na partitura e o arquivo salvo.
    @Test func handwritingPersistsAndMigrates() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dot = InkStroke([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 2)])
        try JSONEncoder().encode([InkTemplate(.sharp, [dot])]).write(to: folder.appending(path: "caligrafia.json"))
        let first = Handwriting(folder: folder)
        #expect(first.samples.map(\.symbol) == [.sharp])
        first.add(InkSample(exercise: InkExercise.all[0], strokes: [dot]))
        await first.refit()
        let second = Handwriting(folder: folder)
        #expect(second.samples == first.samples)
        #expect(second.fit?.total == 2)
        second.removeAll()
        #expect(Handwriting(folder: folder).samples.isEmpty)
        try Data("quebrado".utf8).write(to: second.url)
        #expect(Handwriting(folder: folder).samples.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("pautas-amostras-") })
    }

    @Test func inkBecomesNotation() async throws {
        let e = try editor(Score(title: "Tinta", instruments: [Instrument.with(id: "violin")], measureCount: 4))
        let view = ScoreCanvasView(editor: e)
        view.delay = 0.1
        view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        view.show(revision: e.revision, selection: [], step: nil, tool: .pen, ink: [:], cursor: e.cursor)
        view.layoutIfNeeded()
        let canvas = try #require(find(PKCanvasView.self, in: view))
        // Cabeça preenchida e haste, no meio do segundo compasso, terceira linha da pauta.
        let page = e.layout.pages[0]
        let m = page.systems[0].measures[1]
        let space = e.layout.space
        let c = CGPoint(x: m.x(at: 0) + 3 * space, y: page.systems[0].staves[0].top + 2 * space)
        var points: [CGPoint] = (0..<40).map { i in
            let a = Double(i) * 0.63
            let r = 0.15 + 0.4 * Double(i) / 40
            return CGPoint(x: c.x + space * r * 1.2 * cos(a), y: c.y + space * r * 0.8 * sin(a))
        }
        points += (0..<20).map { CGPoint(x: c.x + 0.6 * space, y: c.y - Double($0) * space * 0.18) }
        let content = try #require(canvas.superview?.subviews.first)
        let stroke = PKStroke(
            ink: PKInk(.pen, color: .black),
            path: PKStrokePath(
                controlPoints: points.enumerated().map {
                    PKStrokePoint(location: canvas.convert(CGPoint(x: $1.x + 18, y: $1.y + 18), from: content), timeOffset: Double($0) * 0.01, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
                }, creationDate: Date()))
        canvas.drawing = PKDrawing(strokes: [stroke])
        try await Task.sleep(for: .seconds(1))
        let events = e.score.parts[0].staves[0][1].voices[0]
        let note = try #require(events.first { !$0.isRest }, "pendente: \(e.pendingInk)")
        #expect(note.duration.value == .quarter)
        #expect(note.notes[0].pitch == Pitch("B", 4))
        #expect(canvas.drawing.strokes.isEmpty)
        e.undo()
        let undone = e.score.parts[0].staves[0][1].voices[0].allSatisfy(\.isRest)
        #expect(undone)
        e.redo()
        e.saveNow()
        let saved = try e.store.load(e.url)
        #expect(saved == e.score)
        // Sair logo depois de escrever não perde a tinta que ainda esperava.
        e.undo()
        view.delay = 60
        canvas.drawing = PKDrawing(strokes: [stroke])
        #expect(e.close())
        let left = try e.store.load(e.url)
        #expect(left.parts[0].staves[0][1].voices[0].contains { !$0.isRest })
    }

    @Test func visiblePartFollowsReordering() throws {
        let e = try editor(score())
        e.show([1])
        e.edit { $0.parts.swapAt(0, 1) }
        #expect(e.visibleParts == [0])
        e.edit { $0.parts.remove(at: 0) }
        #expect(e.visibleParts == nil)
        e.undo()
        // Pasta que sumiu: não dá para salvar, e fechar avisa.
        try FileManager.default.removeItem(at: e.store.root)
        #expect(!e.close() && e.message != nil)
    }

    @Test func hiddenNotesLeaveTheSelection() throws {
        let e = try editor(score())
        e.selectAll()
        #expect(!e.selection.isEmpty)
        var committed = false
        e.commitInk = { committed = true }
        e.show([1])
        #expect(committed && e.selection.isEmpty && e.cursor.part == 1)
    }

    /// A partitura aberta é gravada antes de abrir outra, ou ela mesma, pelo app Arquivos.
    @Test func openingFromTheLibraryClosesFirst() throws {
        let e = try editor(score())
        let reception = Reception(store: e.store)
        var steps: [String] = []
        reception.prepare = { steps.append("fecha") }
        reception.open = { _ in steps.append("abre") }
        reception.take([e.url], into: e.store.root)
        #expect(steps == ["fecha", "abre"])
    }

    @Test func eraserTakesOneSymbol() throws {
        let e = try editor(score(["violin"]))
        let last = e.score.measures.count - 1
        e.edit { $0.setClef(.bass, part: 0, staff: 0, measure: 1) }
        func tap(_ symbol: ScoreSymbol) throws {
            let (page, item) = try #require(e.layout.pages.enumerated().lazy.compactMap { n, p in p.items.first { $0.symbol == symbol }.map { (n, $0) } }.first)
            switch item.op {
            case .line(let a, let b, _): e.tap(page: page, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
            case .glyph(_, let p, _): e.tap(page: page, CGPoint(x: p.x + e.layout.space, y: p.y))
            default: Issue.record("desenho inesperado")
            }
        }
        e.tool = .erase
        try tap(.clef(part: 0, staff: 0, measure: 1, tick: 0))
        #expect(e.score.parts[0].staves[0][1].clef == nil)
        try tap(.barline(measure: last))
        #expect(e.score.measures[last].barline == nil && e.score.measures.count == last + 1 && e.message == nil)
        // A clave inicial não sai, e a pessoa fica sabendo.
        try tap(.clef(part: 0, staff: 0, measure: 0, tick: 0))
        #expect(e.message != nil)
    }

    private func find<T: UIView>(_ type: T.Type, in v: UIView) -> T? { v as? T ?? v.subviews.lazy.compactMap { self.find(type, in: $0) }.first }

    /// Arquivo .mxl compactado de verdade, feito com `zip`.
    @Test func compressedMusicXML() throws {
        let data = try #require(Data(base64Encoded: MXLSample.base64))
        let s = try MusicXML.importScore(Zip.score(data), fallbackTitle: "x").score
        #expect(s.parts[0].staves[0][0].voices[0].first?.notes.first?.pitch == Pitch("G", 4))
        #expect(throws: (any Error).self) { try Zip.score(data.prefix(60)) }
    }

    @Test func everyPartFitsInOnePDF() throws {
        let s = score()
        func pages(_ d: Data) -> Int { PDFDocument(data: d)?.pageCount ?? 0 }
        #expect(pages(ScoreRenderer.pdf(s, sets: [[0], [1]])) == pages(ScoreRenderer.pdf(s, parts: [0])) + pages(ScoreRenderer.pdf(s, parts: [1])))
    }

    @Test func togglingPartsShowsAnyMix() throws {
        let e = try editor(score(["violin", "flute", "piano"]))
        e.toggle(part: 1)
        #expect(e.visibleParts == [0, 2])
        e.toggle(part: 1)
        #expect(e.visibleParts == nil)
        e.show([2])
        // A última não sai: a tela ficaria vazia.
        e.toggle(part: 2)
        #expect(e.visibleParts == [2])
    }

    @Test func keyboardWritesChords() throws {
        #expect(Keyboard.note(0x2090_3C40) == 60 && Keyboard.note(0x2090_3C00) == nil && Keyboard.note(0x2080_3C40) == nil)
        let e = try editor(Score(title: "Teclas", instruments: [Instrument.with(id: "violin")], measureCount: 2))
        e.strike(60)
        #expect(!e.canUndo)
        e.tool = .insert
        e.strike(60)
        e.strike(64)
        #expect(e.score.parts[0].staves[0][0].voices[0][0].notes.map(\.pitch.midi) == [60, 64])
        #expect(e.cursor.tick == ticksPerQuarter)
    }

    /// O traço feito na leitura fica guardado, não vira nota, e desfazer ali só mexe em anotações.
    @Test func readerKeepsScribbles() throws {
        let e = try editor(score())
        e.edit { $0.title = "Outro" }
        #expect(!e.canUndoScribble)
        let view = ReaderCanvas()
        view.frame = CGRect(x: 0, y: 0, width: 1366, height: 1024)
        view.show(e, revision: e.revision, first: 0, spread: 2, pen: .some(.red), fingerDraws: true)
        view.layoutIfNeeded()
        let page = try #require(find(PageView.self, in: view))
        let canvas = try #require(find(PKCanvasView.self, in: view))
        let staff = e.layout.pages[0].systems[0]
        let from = CGPoint(x: staff.measures[0].contentX, y: staff.top)
        let points = (0...12).map { i in
            PKStrokePoint(location: canvas.convert(CGPoint(x: from.x + CGFloat(i) * 3, y: from.y), from: page), timeOffset: Double(i) / 60, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        canvas.drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.monoline, color: .red), path: PKStrokePath(controlPoints: points, creationDate: .now))])
        #expect(e.close())
        let saved = try e.store.load(e.url)
        #expect(saved.measures[0].scribbles?.map(\.ink) == [.red])
        #expect(saved.parts[0].staves[0][0].voices[0].count == 4)
        let drawn = try #require(e.layout.scribbles(page: 0, score: e.score).first?.points.first)
        #expect(abs(drawn.x - from.x) < 1 && abs(drawn.y - from.y) < 1)
        #expect(e.canUndoScribble)
        e.eraseScribble(page: 0, from)
        #expect(e.score.measures[0].scribbles == nil)
        view.release()
    }

    @Test func driveAsksOnlyForItsOwnFiles() throws {
        let d = DriveSync(store: ProjectStore(root: .temporaryDirectory))
        let old = d.client
        defer { d.client = old }
        d.client = "qualquer"
        #expect(!d.validClient)
        d.client = " 123-abc.apps.googleusercontent.com\n"
        #expect(d.validClient && d.scheme == "com.googleusercontent.apps.123-abc")
        let items = try #require(URLComponents(url: d.loginURL(), resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "scope" }?.value == "https://www.googleapis.com/auth/drive.file")
        #expect(items.first { $0.name == "code_challenge" }?.value?.count == 43)
    }
}
