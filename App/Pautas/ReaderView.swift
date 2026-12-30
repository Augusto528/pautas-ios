import PautasCore
import PencilKit
import SwiftUI

/// O que está na estante: uma partitura ou um repertório inteiro.
@MainActor @Observable final class Reading: Identifiable {
    private(set) var editor: Editor
    private(set) var index: Int
    let urls: [URL]

    init(_ editor: Editor) {
        self.editor = editor
        urls = [editor.url]
        index = 0
    }

    init(_ urls: [URL], at index: Int, store: ProjectStore) throws {
        editor = try Editor(url: urls[index], store: store)
        self.urls = urls
        self.index = index
    }

    /// Passa para a música vizinha. Falso quando não há.
    func go(_ step: Int) -> Bool {
        guard urls.indices.contains(index + step), editor.close() else { return false }
        do {
            editor = try Editor(url: urls[index + step], store: editor.store)
            index += step
            return true
        } catch {
            editor.message = error.localizedDescription
            return false
        }
    }
}

/// Tela cheia para tocar lendo. Vira a página com um toque, com o dedo, pelas setas ou por um pedal Bluetooth, que o iPad vê como teclado.
struct ReaderView: View {
    let reading: Reading
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("dedoEscreve") private var fingerDraws = false
    @State private var page = 0
    @State private var controls = true
    @State private var annotating = false
    /// Nulo é a borracha.
    @State private var ink: Scribble.Ink? = .red

    var body: some View {
        let editor = reading.editor
        let layout = editor.layout
        GeometryReader { area in
            // Deitado, cabem duas páginas em pé.
            let spread = area.size.width > area.size.height && layout.pageSize.width < layout.pageSize.height ? 2 : 1
            let first = min(page, layout.pages.count - 1)
            ReaderPages(
                editor: editor, revision: editor.revision, first: first, spread: spread, pen: annotating ? .some(ink) : nil, fingerDraws: fingerDraws,
                turn: { turn($0, spread) }, middle: { if !annotating { controls.toggle() } }
            )
            .ignoresSafeArea()
            .overlay(alignment: .top) { if controls { bar(first, spread) } }
            .background { keys(spread) }
        }
        .background(Color("Mesa").ignoresSafeArea())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: phase) { if phase != .active { editor.suspend() } }
        .alert("Pautas", isPresented: .init(get: { editor.message != nil }, set: { if !$0 { editor.message = nil } })) {} message: { Text(editor.message ?? "") }
    }

    private func turn(_ step: Int, _ spread: Int) {
        let count = reading.editor.layout.pages.count
        let target = min(page, count - 1) + step * spread
        if target >= count {
            if reading.go(1) { page = 0 }
        } else if target < 0, page == 0 {
            // Volta para o fim da anterior, como num caderno.
            if reading.go(-1) { page = max(0, reading.editor.layout.pages.count - spread) }
        } else {
            page = max(0, target)
        }
    }

    private func bar(_ first: Int, _ spread: Int) -> some View {
        let editor = reading.editor
        let count = editor.layout.pages.count
        let last = min(count, first + spread)
        return HStack(spacing: 16) {
            Button("Fechar leitura", systemImage: "xmark") {
                editor.suspend()
                dismiss()
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(editor.score.title.isEmpty ? editor.url.deletingPathExtension().lastPathComponent : editor.score.title).font(.system(.headline, design: .serif)).lineLimit(1)
                Text((reading.urls.count > 1 ? "Música \(reading.index + 1) de \(reading.urls.count), " : "") + (last > first + 1 ? "páginas \(first + 1) e \(last)" : "página \(first + 1)") + " de \(count)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if annotating {
                ForEach(Scribble.Ink.allCases, id: \.self) { i in
                    Button { ink = i } label: {
                        Circle().fill(Color(i.color)).frame(width: 24, height: 24).padding(5).overlay { if ink == i { Circle().stroke(.primary, lineWidth: 2) } }
                    }
                    .accessibilityLabel(i.name)
                    .accessibilityAddTraits(ink == i ? .isSelected : [])
                }
                Button("Borracha", systemImage: ink == nil ? "eraser.fill" : "eraser") { ink = nil }.accessibilityAddTraits(ink == nil ? .isSelected : [])
                Button("Desfazer anotação", systemImage: "arrow.uturn.backward", action: editor.undo).disabled(!editor.canUndoScribble)
            }
            Button("Anotar", systemImage: annotating ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle") { annotating.toggle() }.accessibilityAddTraits(annotating ? .isSelected : [])
            Button("Página anterior", systemImage: "chevron.left") { turn(-1, spread) }.disabled(first == 0 && reading.index == 0)
            Button("Próxima página", systemImage: "chevron.right") { turn(1, spread) }.disabled(last >= count && reading.index == reading.urls.count - 1)
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
        .floatingBar()
        .padding(.horizontal, 24)
        .padding(.top, 6)
    }

    /// O que os pedais costumam mandar.
    private func keys(_ spread: Int) -> some View {
        ZStack {
            ForEach([KeyEquivalent.rightArrow, .downArrow, .pageDown, .space, .return], id: \.character) { k in Button("Avançar") { turn(1, spread) }.keyboardShortcut(k, modifiers: []) }
            ForEach([KeyEquivalent.leftArrow, .upArrow, .pageUp], id: \.character) { k in Button("Voltar") { turn(-1, spread) }.keyboardShortcut(k, modifiers: []) }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private struct ReaderPages: UIViewRepresentable {
    let editor: Editor
    let revision: Int
    let first: Int
    let spread: Int
    /// Nulo fora do modo de anotar; dentro dele, a cor, ou nulo para a borracha.
    let pen: Scribble.Ink??
    let fingerDraws: Bool
    let turn: (Int) -> Void
    let middle: () -> Void

    func makeUIView(context: Context) -> ReaderCanvas { ReaderCanvas() }

    func updateUIView(_ view: ReaderCanvas, context: Context) {
        view.turn = turn
        view.middle = middle
        view.show(editor, revision: revision, first: first, spread: spread, pen: pen, fingerDraws: fingerDraws)
    }

    static func dismantleUIView(_ view: ReaderCanvas, coordinator: ()) { view.release() }
}

final class ReaderCanvas: UIView, PKCanvasViewDelegate {
    var turn: (Int) -> Void = { _ in }
    var middle: () -> Void = {}
    private var editor: Editor?
    /// O que o editor fazia com a tinta antes de abrir a leitura.
    private var previous: () -> Void = {}
    private var views: [(page: Int, view: PageView)] = []
    private var first = 0
    private var spread = 1
    private var revision = -1
    private var pen: Scribble.Ink??
    private let canvas = PKCanvasView()
    private var timer: Timer?
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    private lazy var erase = UIPanGestureRecognizer(target: self, action: #selector(erased))
    private lazy var swipes = [UISwipeGestureRecognizer.Direction.left, .right].map { d in
        let s = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
        s.direction = d
        return s
    }

    init() {
        super.init(frame: .zero)
        canvas.delegate = self
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.layer.zPosition = 10
        addSubview(canvas)
        for g in [tap, erase] + swipes { addGestureRecognizer(g) }
    }
    required init?(coder: NSCoder) { fatalError("não usado") }

    func show(_ editor: Editor, revision: Int, first: Int, spread: Int, pen: Scribble.Ink??, fingerDraws: Bool) {
        // O que espera na tela foi escrito nas páginas e com a cor de antes.
        if editor !== self.editor || first != self.first || spread != self.spread || pen != self.pen { commit() }
        if editor !== self.editor {
            release()
            self.editor = editor
            previous = editor.commitInk
            editor.commitInk = { [weak self] in self?.commit() }
            self.revision = -1
        }
        if (pen == nil) != (self.pen == nil) { setNeedsLayout() }
        let changed = revision != self.revision || first != self.first || spread != self.spread
        (self.revision, self.first, self.spread, self.pen) = (revision, first, spread, pen)
        let draws = pen.map { $0 != nil } ?? false
        let erases = pen.map { $0 == nil } ?? false
        canvas.isUserInteractionEnabled = draws
        canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        erase.isEnabled = erases
        // Escrevendo com o dedo, ele não pode também virar a página.
        tap.isEnabled = erases || !(draws && fingerDraws)
        swipes.forEach { $0.isEnabled = !erases && !(draws && fingerDraws) }
        if changed { rebuild() }
        updatePen()
    }

    /// Devolve o editor como estava, com o que foi escrito guardado.
    func release() {
        commit()
        editor?.commitInk = previous
        editor = nil
    }

    private func rebuild() {
        guard let editor else { return }
        views.forEach { $0.view.removeFromSuperview() }
        views = (first..<min(first + spread, editor.layout.pages.count)).map { i in
            let v = PageView()
            var page = editor.layout.pages[i]
            // Avisos de compasso incompleto só ajudam quem escreve.
            for s in page.systems.indices { page.systems[s].imbalances = [] }
            v.set(page: page, space: editor.layout.space, marks: editor.layout.scribbles(page: i, score: editor.score))
            v.accessibilityLabel = "Página \(i + 1) de \(editor.layout.pages.count)"
            insertSubview(v, belowSubview: canvas)
            return (i, v)
        }
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Anotando, a página desce para o alto dela não ficar atrás dos botões.
    private var area: CGRect { bounds.inset(by: UIEdgeInsets(top: pen == nil ? 0 : safeAreaInsets.top + 66, left: 0, bottom: 0, right: 0)) }

    private var scale: CGFloat {
        guard let size = editor?.layout.pageSize, bounds.width > 0 else { return 1 }
        return min((bounds.width - 8 * CGFloat(spread + 1)) / (size.width * CGFloat(spread)), (area.height - 12) / size.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = editor?.layout.pageSize, bounds.width > 0 else { return }
        canvas.frame = bounds
        let area = area
        let k = scale
        let step = size.width * k + 8
        let left = bounds.midX - step * CGFloat(views.count - 1) / 2
        for (n, v) in views.enumerated() {
            v.view.bounds = CGRect(origin: .zero, size: size)
            v.view.transform = CGAffineTransform(scaleX: k, y: k)
            v.view.center = CGPoint(x: left + CGFloat(n) * step, y: area.midY)
            v.view.contentScaleFactor = k * traitCollection.displayScale
        }
        updatePen()
    }

    private func updatePen() {
        guard case .some(.some(let ink)) = pen, let editor else { return }
        canvas.tool = PKInkingTool(ink == .marker ? .marker : .monoline, color: ink.color.withAlphaComponent(1), width: ink.width * editor.layout.space * scale)
    }

    // MARK: Escrita

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { timer?.invalidate() }
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { wait() }
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) { wait() }

    /// Trocar o desenho no meio de um traço o perderia.
    private func wait() {
        guard !canvas.drawing.strokes.isEmpty else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.commit() } }
    }

    private func commit() {
        timer?.invalidate()
        let strokes = canvas.drawing.strokes
        guard !strokes.isEmpty, let editor, case .some(.some(let ink)) = pen else { return }
        canvas.drawing = PKDrawing()
        editor.annotate(strokes.compactMap { s in
            let points = Ink.points(s)
            guard let p = points.first, let v = nearest(p) else { return nil }
            return (v.page, points.map { v.view.convert($0, from: canvas) })
        }, ink: ink)
    }

    private func nearest(_ p: CGPoint) -> (page: Int, view: PageView)? { views.min { abs($0.view.center.x - p.x) < abs($1.view.center.x - p.x) } }

    // MARK: Toques

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        if erase.isEnabled { return rub(g.location(in: self)) }
        let x = g.location(in: self).x / max(1, bounds.width)
        if x < 0.3 { turn(-1) } else if x > 0.7 { turn(1) } else { middle() }
    }

    @objc private func swiped(_ g: UISwipeGestureRecognizer) { turn(g.direction == .left ? 1 : -1) }

    @objc private func erased(_ g: UIPanGestureRecognizer) { if g.state == .began || g.state == .changed { rub(g.location(in: self)) } }

    private func rub(_ p: CGPoint) {
        guard let v = nearest(p) else { return }
        editor?.eraseScribble(page: v.page, v.view.convert(p, from: self))
    }
}
