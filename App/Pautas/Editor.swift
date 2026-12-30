import Observation
import PautasCore
import SwiftUI

enum Tool: CaseIterable {
    case pen, select, insert, erase

    var name: String {
        switch self {
        case .pen: "Escrever"
        case .select: "Selecionar"
        case .insert: "Inserir nota"
        case .erase: "Apagar"
        }
    }
    var icon: String {
        switch self {
        case .pen: "pencil.tip"
        case .select: "lasso"
        case .insert: "plus.square"
        case .erase: "eraser"
        }
    }
}

/// Estado de uma partitura aberta. Toda mudança passa por `edit`, que cuida de desfazer, diagramar e salvar.
@MainActor @Observable
final class Editor {
    private(set) var score: Score
    private(set) var layout: ScoreLayout
    /// Muda a cada diagramação, para a tela saber quando redesenhar.
    private(set) var revision = 0
    private(set) var url: URL
    let store: ProjectStore
    let player = Player()

    var tool: Tool = .pen {
        didSet { if tool != .erase { previousTool = tool } }
    }
    @ObservationIgnored private var previousTool: Tool = .pen
    var voice = 0
    /// Partes visíveis. Nulo = grade completa.
    private(set) var visibleParts: [Int]? { didSet { relayout() } }

    private(set) var selection: Set<UUID> = []
    /// Altura escolhida dentro de um acorde.
    private(set) var selectedStep: Int?
    /// Lugar tocado por último: destino de colar, tocar e das ferramentas de compasso.
    private(set) var cursor = Cursor()

    var insertDuration = Duration(.quarter)
    var insertRest = false

    /// Traços ainda sem significado, por página.
    private(set) var pendingInk: [Int: [InkStroke]] = [:]
    /// Última escrita, enquanto nada mudou depois dela, para poder corrigir a leitura.
    private(set) var lastInk: Correction?
    /// Exibido quando algo dá errado ou precisa de atenção.
    var message: String?
    /// Há algo copiado para colar.
    private(set) var hasClip = false
    /// Tela pedida por um toque na partitura.
    var request: Request?

    enum Request: Equatable {
        case clef, measure
    }
    /// Clave tocada por último.
    private(set) var tappedClef: ClefBox?

    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored private var undoStack: [Score] = []
    @ObservationIgnored private var redoStack: [Score] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var dragOrigin: Score?
    @ObservationIgnored private var dragSteps = 0
    /// Converte a tinta que ainda espera na tela. Sem isto, sair ou desfazer logo depois de escrever a perderia.
    @ObservationIgnored var commitInk: () -> Void = {}

    struct Correction {
        var page: Int
        var strokes: [InkStroke]
        /// Como estava antes de escrever.
        var before: Score
        var layout: ScoreLayout
        var voice: Int
        var answers: [InkAnswer] = []
    }

    struct Cursor: Equatable {
        var part = 0
        var staff = 0
        var measure = 0
        var tick = 0
    }

    init(url: URL, store: ProjectStore) throws {
        let score = try store.load(url)
        self.url = url
        self.store = store
        self.score = score
        layout = ScoreLayout(score)
    }

    // MARK: Edição

    func edit(_ change: (inout Score) -> Void) {
        commitInk()
        var new = score
        change(&new)
        apply(new)
    }

    private func apply(_ new: Score) {
        guard new != score else { return }
        // Cópias compartilham memória até serem alteradas, então guardar estados inteiros é barato.
        undoStack.append(score)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack = []
        replace(new)
    }

    private func replace(_ new: Score) {
        let shown = visibleParts?.map { score.parts[$0].id }
        score = new
        lastInk = nil
        if let shown {
            // Partes removidas ou reordenadas: continua à vista a mesma, e não a que ficou no lugar dela.
            let now = shown.compactMap { id in new.parts.firstIndex { $0.id == id } }
            visibleParts = now.isEmpty ? nil : now
        } else {
            relayout()
        }
        cursor.part = min(cursor.part, max(0, new.parts.count - 1))
        if new.parts.indices.contains(cursor.part) { cursor.staff = min(cursor.staff, new.parts[cursor.part].staves.count - 1) }
        cursor.measure = min(cursor.measure, new.measures.count - 1)
        selection = selection.filter { layout.event($0) != nil }
        if selection.isEmpty { selectedStep = nil }
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        player.updateMix(new)
        scheduleSave()
    }

    /// Escolhe as partes à vista. A tinta que espera foi escrita sobre a página atual, e a seleção não pode guardar notas escondidas.
    func show(_ parts: [Int]?) {
        commitInk()
        visibleParts = parts
        selection = selection.filter { layout.event($0) != nil }
        if selection.isEmpty { selectedStep = nil }
        if let parts, !parts.contains(cursor.part), let first = parts.first { cursor = Cursor(part: first, measure: cursor.measure) }
    }

    /// Põe ou tira uma parte da tela. Com todas, volta a ser a grade completa.
    func toggle(part i: Int) {
        let all = Array(score.parts.indices)
        let now = Set(visibleParts ?? all).symmetricDifference([i])
        guard !now.isEmpty else { return }
        show(now.count == all.count ? nil : now.sorted())
    }

    // shortcut: diagrama tudo a cada edição; se passar de ~50 ms em obras grandes, refazer só os sistemas alterados.
    private func relayout() {
        layout = ScoreLayout(score, parts: visibleParts)
        revision += 1
    }

    func undo() {
        commitInk()
        guard let last = undoStack.popLast() else { return }
        redoStack.append(score)
        replace(last)
    }

    func redo() {
        commitInk()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(score)
        replace(next)
    }

    // MARK: Gravação

    private func scheduleSave() {
        dirty = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { saveNow() }
        }
    }

    func saveNow() {
        guard dirty else { return }
        do {
            try store.save(score, to: url)
            dirty = false
        } catch {
            message = "Não foi possível salvar: \(error.localizedDescription)"
        }
    }

    /// Guarda tudo, inclusive a tinta que ainda não virou nota.
    func suspend() {
        commitInk()
        saveNow()
    }

    /// Falso quando não foi possível salvar: fechar agora perderia o trabalho.
    @discardableResult
    func close() -> Bool {
        player.stop()
        suspend()
        return !dirty
    }

    /// O arquivo acompanha o título. Só ao sair, para o endereço não mudar com a partitura aberta.
    func matchName() {
        do { url = try store.follow(title: score.title, url) } catch { message = error.localizedDescription }
    }

    func restore(_ version: ProjectStore.Version) {
        commitInk()
        do {
            var old = try store.load(version.url)
            old.id = score.id
            apply(old)
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Escrita à mão

    func write(_ strokes: [InkStroke], page: Int) {
        // Toque da caneta em uma clave, armadura ou fórmula é um pedido para alterá-la.
        if strokes.count == 1, let p = strokes[0].points.first, strokes[0].points.allSatisfy({ hypot($0.x - p.x, $0.y - p.y) < 0.5 * layout.space }),
            layout.clef(page: page, p) != nil || layout.signature(page: page, p) != nil
        {
            tap(page: page, p)
            return
        }
        let all = (pendingInk[page] ?? []) + strokes
        let ink = Correction(page: page, strokes: all, before: score, layout: layout, voice: voice)
        let result = InkInterpreter(Handwriting.shared.profile).interpret(all, score: score, layout: layout, page: page, voice: voice)
        pendingInk[page] = result.leftover.isEmpty ? nil : result.leftover
        apply(result.score)
        if score != ink.before { lastInk = ink }
    }

    /// Traços à espera de explicação ou, sem nenhum, a última escrita.
    var correction: Correction? {
        guard let page = pendingInk.keys.min() else { return lastInk }
        return Correction(page: page, strokes: pendingInk[page]!, before: score, layout: layout, voice: voice)
    }

    /// Refaz a leitura com o que a pessoa disse. O engano some do histórico e os traços viram amostras da letra dela.
    func correct(_ c: Correction, _ strokes: [InkStroke], _ meaning: InkAnswer.Meaning) {
        guard let first = strokes.first?.points.first else { return }
        var c = c
        let answer = InkAnswer(meaning, strokes)
        c.answers.removeAll { a in a.strokes.contains(where: strokes.contains) }
        c.answers.append(answer)
        let result = InkInterpreter(Handwriting.shared.profile).interpret(c.strokes, score: c.before, layout: c.layout, page: c.page, voice: c.voice, answers: c.answers)
        let space = c.layout.space
        let top = c.layout.hit(page: c.page, first)?.staffTop ?? first.y
        for s in answer.samples(strokes.map { s in InkStroke(s.points.map { CGPoint(x: $0.x / space, y: ($0.y - top) / space) }) }) { Handwriting.shared.add(s) }
        Task { await Handwriting.shared.refit() }
        // Uma etapa só de desfazer: a leitura errada nunca aconteceu.
        if c.before != score, undoStack.last == c.before {
            undoStack.removeLast()
            redoStack = []
            if result.score != c.before { undoStack.append(c.before) }
            replace(result.score)
        } else {
            apply(result.score)
        }
        pendingInk[c.page] = result.leftover.isEmpty ? nil : result.leftover
        if result.leftover.contains(where: strokes.contains) {
            message = "O Pautas guardou como você escreve este sinal, mas não achou a que nota ele pertence. Escreva-o mais perto da nota ou descarte."
        }
        if score != c.before {
            lastInk = c
        } else if result.leftover.isEmpty {
            message = "O Pautas guardou como você escreve este sinal, mas a partitura não mudou: ele já estava ali."
        }
    }

    func discardInk() { pendingInk = [:] }

    // MARK: Seleção

    func select(_ ids: Set<UUID>, step: Int? = nil) {
        selection = ids
        selectedStep = ids.count == 1 ? step : nil
        if let id = ids.first, ids.count == 1, let e = layout.event(id)?.box {
            cursor = Cursor(part: e.location.part, staff: e.location.staff, measure: e.location.measure, tick: e.tick)
        }
    }

    func tap(page: Int, _ p: CGPoint) {
        if tool == .erase {
            erase(page: page, p, tolerance: 1.2)
            return
        }
        if tool != .insert, let c = layout.clef(page: page, p) {
            select([])
            cursor = Cursor(part: c.part, staff: c.staff, measure: c.measure, tick: c.tick)
            tappedClef = c
            request = .clef
            return
        }
        if tool == .pen || tool == .select, let m = layout.signature(page: page, p) {
            select([])
            cursor = Cursor(part: layout.hit(page: page, p)?.part ?? 0, staff: layout.hit(page: page, p)?.staff ?? 0, measure: m, tick: 0)
            request = .measure
            return
        }
        let hit = layout.pick(page: page, p, tolerance: 1.2)
        if tool == .insert {
            insert(page: page, p, over: hit?.box)
            return
        }
        if let hit {
            select([hit.box.id], step: hit.box.heads.count > 1 ? hit.step : nil)
        } else {
            select([])
            moveCursor(page: page, p)
        }
    }

    private func moveCursor(page: Int, _ p: CGPoint) {
        guard let h = layout.hit(page: page, p) else { return }
        let before = h.measure.columns.last { $0.x <= p.x + layout.space }
        cursor = Cursor(part: h.part, staff: h.staff, measure: h.measure.index, tick: before?.tick ?? 0)
    }

    func selectMeasure() {
        let c = cursor
        guard score.parts.indices.contains(c.part) else { return }
        select(Set(score.parts[c.part].staves.flatMap { $0[c.measure].voices.joined() }.map(\.id)))
    }

    func selectAll() {
        let parts = visibleParts ?? Array(score.parts.indices)
        select(Set(parts.flatMap { score.parts[$0].staves.joined().flatMap(\.voices).joined() }.map(\.id)))
    }

    /// Apaga só o que está sob o ponto: traço não reconhecido, sinal ou nota. Verdadeiro se algo saiu.
    @discardableResult
    func erase(page: Int, _ p: CGPoint, tolerance: CGFloat, sweeping: Bool = false) -> Bool {
        let near = 0.8 * layout.space
        if let i = pendingInk[page]?.firstIndex(where: { $0.points.contains { hypot($0.x - p.x, $0.y - p.y) < near } }) {
            pendingInk[page]?.remove(at: i)
            if pendingInk[page]?.isEmpty == true { pendingInk[page] = nil }
            return true
        }
        let before = score
        if let symbol = layout.symbol(page: page, p) {
            // Passar a borracha não rearranja compassos; para isso é preciso tocar no sinal.
            switch symbol {
            case .time, .barline, .key, .clef, .repeatStart: if sweeping { return false }
            default: break
            }
            edit { $0.erase(symbol) }
            guard score == before else { return true }
            switch symbol {
            case .barline: message = "Esta barra separa dois compassos completos. Para excluir um deles, use “Apagar compasso” nos ajustes do compasso."
            case .clef, .key, .time: message = "A partitura precisa deste sinal no começo. Para trocá-lo, toque nele com a ferramenta Escrever ou Selecionar."
            default: break
            }
            return false
        }
        guard let hit = layout.pick(page: page, p, tolerance: tolerance) else { return false }
        edit { s in if let step = hit.step { s.deleteNote(step, in: hit.box.id) } else { s.delete([hit.box.id]) } }
        return score != before
    }

    // MARK: Inserção convencional

    private func insert(page: Int, _ p: CGPoint, over existing: EventBox?) {
        guard let h = layout.hit(page: page, p) else { return }
        let clef = layout.clef(page: page, hit: h, x: p.x)
        let step = clef.bottomLineStep + Int((8 - 2 * (p.y - h.staffTop) / layout.space).rounded())
        let voice = voice
        let m = h.measure.index
        let boxes = layout.pages[page].systems[h.system].events.filter {
            $0.location.part == h.part && $0.location.staff == h.staff && $0.location.measure == m && $0.location.voice == voice
        }
        let column = boxes.first { abs($0.rect.midX - p.x) < layout.space }
        let index = boxes.filter { $0.rect.midX < p.x }.count
        let duration = insertDuration
        let rest = insertRest
        var created: UUID?
        edit { s in
            let tick = column?.tick ?? s.parts[h.part].staves[h.staff][m].voices[voice][..<index].reduce(0) { $0 + $1.ticks }
            let note = Note(Pitch(step: step, alter: s.impliedAlter(part: h.part, staff: h.staff, measure: m, tick: tick, step: step)))
            if let column, !column.isRest, !rest {
                s[column.location].add(note)
                created = column.id
            } else {
                let event = Event(duration, rest ? [] : [note])
                if let column {
                    // Sobre uma pausa ou nota, ocupa o tempo dela.
                    s.overwrite(part: h.part, staff: h.staff, voice: voice, measure: m, offset: column.tick, with: [event])
                } else {
                    s.insert(event, at: Location(part: h.part, staff: h.staff, measure: m, voice: voice, index: index))
                }
                created = event.id
            }
        }
        if let created { select([created]) }
    }

    // MARK: Ações sobre a seleção

    /// Na ordem da partitura, para a primeira ser sempre a mesma.
    var selectedEvents: [Event] {
        score.locations(selection).map { score[$0] }
    }

    func setDuration(_ value: NoteValue) {
        insertDuration.value = value
        if !selection.isEmpty { edit { $0.setDuration(selection, value: value) } }
    }

    func toggleDot() {
        let next = ((selectedEvents.first?.duration.dots ?? insertDuration.dots) + 1) % 3
        insertDuration.dots = next
        if !selection.isEmpty { edit { $0.setDuration(selection, dots: next) } }
    }

    func setAccidental(_ alter: Int) {
        let step = selectedStep
        edit { s in
            s.update(selection) { e in
                for i in e.notes.indices where step == nil || e.notes[i].pitch.step == step { e.notes[i].pitch.alter = alter }
            }
            // Alturas mudaram: ligaduras de valor podem ter perdido o par.
            s.dropBrokenTies()
        }
    }

    func toggle(_ mark: Mark) { edit { $0.update(selection) { $0.toggle(mark) } } }

    func setDynamic(_ d: Dynamic?) {
        guard let first = ordered.first else { return }
        edit { $0.update([first]) { $0.dynamic = d } }
    }

    /// Ids selecionados em ordem de leitura, dentro da primeira parte selecionada.
    private var ordered: [UUID] {
        let l = score.locations(selection)
        guard let first = l.min(by: { ($0.part, $0.staff, $0.voice) < ($1.part, $1.staff, $1.voice) }) else { return [] }
        return l.filter { $0.part == first.part && $0.staff == first.staff && $0.voice == first.voice }.map { score[$0].id }
    }

    func toggleSlur() {
        let ids = ordered
        guard let a = ids.first, let b = ids.last, a != b else {
            message = "Selecione da primeira à última nota da ligadura."
            return
        }
        edit { s in s.update([a]) { $0.slurTo = $0.slurTo == b ? nil : b } }
    }

    func toggleHairpin(_ crescendo: Bool) {
        let ids = ordered
        guard let a = ids.first, let b = ids.last, a != b else {
            message = "Selecione da primeira à última nota do regulador."
            return
        }
        let h = Hairpin(crescendo: crescendo, to: b)
        edit { s in s.update([a]) { $0.hairpin = $0.hairpin == h ? nil : h } }
    }

    func toggleTie() { edit { $0.toggleTie(selection) } }

    func tuplet(_ n: Int) {
        var made = false
        edit { made = $0.makeTuplet(selection, actual: n) }
        if !made { message = "Selecione notas vizinhas que somem \(n) figuras iguais, no mesmo compasso." }
    }

    /// Instante da primeira nota selecionada, onde a cifra do menu entra.
    private var chordPlace: (at: Location, tick: Int)? {
        ordered.first.flatMap { score.location(of: $0) }.map { ($0, score.tick(of: $0)) }
    }

    var chord: String {
        guard let (l, tick) = chordPlace else { return "" }
        return score.parts[l.part].staves[l.staff][l.measure].chords?.first { $0.tick == tick }?.text ?? ""
    }

    func setChord(_ text: String) {
        guard let (l, tick) = chordPlace else { return }
        edit { $0.setChord(text, part: l.part, staff: l.staff, measure: l.measure, tick: tick) }
    }

    func setText(_ text: String, _ field: WritableKeyPath<Event, String?>) {
        guard let first = ordered.first else { return }
        edit { $0.update([first]) { $0[keyPath: field] = text.isEmpty ? nil : text } }
    }

    func move(steps: Int) {
        let step = selectedStep
        let before = score
        edit { $0.moveDiatonic(selection, by: steps, onlyStep: step) }
        if let step, score != before { selectedStep = step + steps }
    }

    func transpose(_ semitones: Int) { edit { $0.moveChromatic(selection, by: semitones) } }

    func deleteSelection() {
        if let step = selectedStep, let id = selection.first {
            edit { $0.deleteNote(step, in: id) }
        } else {
            edit { $0.delete(selection) }
        }
        select([])
    }

    /// Arrastar mostra o resultado ao vivo e vira uma única etapa de desfazer.
    func drag(steps: Int) {
        if dragOrigin == nil { dragOrigin = score }
        // O gesto avisa muitas vezes por grau, e cada aviso diagramaria tudo de novo.
        guard steps != dragSteps, var s = dragOrigin else { return }
        dragSteps = steps
        s.moveDiatonic(selection, by: steps, onlyStep: selectedStep)
        score = s
        relayout()
    }

    func endDrag(cancelled: Bool) {
        guard let origin = dragOrigin else { return }
        dragOrigin = nil
        // As notas foram até o último aviso do arrasto, e não até onde o dedo saiu.
        let steps = dragSteps
        dragSteps = 0
        let moved = score
        score = origin
        if cancelled { relayout() } else {
            apply(moved)
            if let step = selectedStep, moved != origin { selectedStep = step + steps }
        }
    }

    // MARK: Área de transferência

    private static let clipType = "app.pautas.trecho"

    func copy() {
        guard let clip = score.copy(selection), let data = try? JSONEncoder().encode(clip) else { return }
        UIPasteboard.general.setData(data, forPasteboardType: Self.clipType)
        hasClip = true
    }

    /// Outro app pode ter trocado o que estava copiado.
    func checkClip() { hasClip = UIPasteboard.general.contains(pasteboardTypes: [Self.clipType]) }

    private var clip: Clip? {
        let clip = UIPasteboard.general.data(forPasteboardType: Self.clipType).flatMap { try? JSONDecoder().decode(Clip.self, from: $0) }
        if clip == nil { message = "Não há notas copiadas." }
        return clip
    }

    func cut() {
        copy()
        deleteSelection()
    }

    func paste() {
        guard let clip else { return }
        let c = cursor
        var ids: Set<UUID> = []
        edit { ids = $0.paste(clip, part: c.part, staff: c.staff, measure: c.measure, offset: c.tick) }
        select(ids)
    }

    func pasteChords() {
        guard let clip else { return }
        let c = cursor
        var found = false
        edit { found = $0.pasteChords(clip, part: c.part, staff: c.staff, measure: c.measure, offset: c.tick) }
        if !found { message = "O trecho copiado não tem cifras." }
    }

    // MARK: Teclado MIDI

    @ObservationIgnored private var struck: (at: Cursor, notes: Set<Int>, time: Date)?

    /// Nota tocada num teclado ligado ao iPad. Só escreve com a ferramenta de inserir.
    func strike(_ midi: Int) {
        guard tool == .insert, score.parts.indices.contains(cursor.part) else { return }
        // Notas quase juntas são um acorde.
        if let s = struck, Date().timeIntervalSince(s.time) < 0.12 {
            struck!.notes.insert(midi)
            enter(struck!.notes, at: s.at)
        } else {
            struck = (cursor, [midi], Date())
            enter([midi], at: cursor)
        }
    }

    func enterRest() { enter([], at: cursor) }

    private func enter(_ notes: Set<Int>, at c: Cursor) {
        var next = (measure: c.measure, tick: c.tick)
        edit { next = $0.enter(notes, insertDuration, part: c.part, staff: c.staff, voice: voice, measure: c.measure, tick: c.tick) }
        select([])
        cursor = Cursor(part: c.part, staff: c.staff, measure: next.measure, tick: next.tick)
    }

    // MARK: Anotações

    /// A última mudança foi só de anotações: na leitura, desfazer não pode mexer na música.
    var canUndoScribble: Bool {
        // Lido antes, para a tela saber quando perguntar de novo.
        let now = score
        guard canUndo, let last = undoStack.last else { return false }
        func bare(_ m: [MeasureInfo]) -> [MeasureInfo] { m.map { var m = $0; m.scribbles = nil; return m } }
        return last.parts == now.parts && last.measures != now.measures && bare(last.measures) == bare(now.measures)
    }

    func annotate(_ strokes: [(page: Int, points: [CGPoint])], ink: Scribble.Ink) {
        let layout = layout
        edit { s in for t in strokes { if let r = layout.scribble(t.points, ink: ink, page: t.page, score: s) { s.add(r.mark, measure: r.measure) } } }
    }

    func eraseScribble(page: Int, _ p: CGPoint) {
        let near = 1.2 * layout.space
        let ids = layout.scribbles(page: page, score: score).filter { $0.points.contains { hypot($0.x - p.x, $0.y - p.y) < near } }.map(\.mark.id)
        if !ids.isEmpty { edit { $0.removeScribbles(Set(ids)) } }
    }

    // MARK: Reprodução

    func togglePlay() {
        if player.isPlaying { return player.stop() }
        commitInk()
        // Continua de onde parou.
        player.play(score, from: player.tick)
        if let e = player.error { message = e }
    }

    func playFromCursor() {
        commitInk()
        let p = Performance(score)
        let bar = p.bars.first { $0.measure == cursor.measure }
        player.play(score, from: (bar?.start ?? 0) + min(cursor.tick, bar?.length ?? 0))
        if let e = player.error { message = e }
    }

    /// Do primeiro ao último compasso com algo selecionado.
    func playSelection() {
        let measures = score.locations(selection).map(\.measure)
        guard let a = measures.min(), let b = measures.max(), let r = Performance(score).range(a...b) else { return }
        player.play(score, from: r.lowerBound, to: r.upperBound)
        if let e = player.error { message = e }
    }

    func toggleEraser() { tool = tool == .erase ? previousTool : .erase }
}
