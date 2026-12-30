import PautasCore
import PencilKit
import SwiftUI

/// Páginas com rolagem e zoom, e por cima uma camada do PencilKit que recebe a escrita.
struct ScoreCanvas: UIViewRepresentable {
    let editor: Editor
    // Lidos aqui para que o SwiftUI chame `updateUIView` quando mudarem.
    let revision: Int
    let selection: Set<UUID>
    let selectedStep: Int?
    let tool: Tool
    let ink: [Int: [InkStroke]]
    let cursor: Editor.Cursor
    let playhead: Playhead?
    let fingerDraws: Bool
    let delay: Double

    struct Playhead: Equatable {
        var measure: Int
        var tick: Int
    }

    func makeUIView(context: Context) -> ScoreCanvasView { ScoreCanvasView(editor: editor) }

    func updateUIView(_ view: ScoreCanvasView, context: Context) {
        view.fingerDraws = fingerDraws
        view.delay = delay
        view.show(revision: revision, selection: selection, step: selectedStep, tool: tool, ink: ink, cursor: cursor)
        view.show(playhead)
    }
}

final class ScoreCanvasView: UIView, UIScrollViewDelegate, PKCanvasViewDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    private let editor: Editor
    private let scroll = UIScrollView()
    private let content = UIView()
    private let canvas = PKCanvasView()
    private let playheadView = UIView()
    private let cursorView = UIView()
    private let cursorHead = UIView()
    private let marquee = UIView()
    private let more = UIButton(type: .system)
    private var pages: [Int: PageView] = [:]
    private var layout: ScoreLayout
    private var revision = -1
    private var selection: Set<UUID> = []
    private var selectedStep: Int?
    private var ink: [Int: [InkStroke]] = [:]
    private var tool: Tool = .pen
    private var timer: Timer?
    private var fitted = false
    /// Até o primeiro gesto, a página fica no começo mesmo que as barras mudem de tamanho.
    private var untouched = true
    private var dragStart = CGPoint.zero
    private var lastErased: CGPoint?
    private lazy var drag = UIPanGestureRecognizer(target: self, action: #selector(dragNotes))
    private lazy var pencilPan = UIPanGestureRecognizer(target: self, action: #selector(pencilDrag))
    private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(holdDrag))

    var delay = 0.8
    var fingerDraws = false { didSet { if fingerDraws != oldValue { updateInput() } } }

    private static let gap: CGFloat = 18

    init(editor: Editor) {
        self.editor = editor
        layout = editor.layout
        super.init(frame: .zero)
        backgroundColor = UIColor(named: "Mesa")
        scroll.delegate = self
        scroll.minimumZoomScale = 0.5
        scroll.maximumZoomScale = 5
        scroll.delaysContentTouches = false
        scroll.alwaysBounceVertical = true
        scroll.contentInsetAdjustmentBehavior = .always
        addSubview(scroll)
        scroll.addSubview(content)

        playheadView.backgroundColor = UIColor(named: "Latao")
        playheadView.layer.cornerRadius = 1.2
        playheadView.isHidden = true
        cursorView.backgroundColor = UIColor(named: "Latao")
        cursorView.layer.cornerRadius = 1.5
        cursorHead.backgroundColor = UIColor(named: "Latao")
        cursorHead.layer.cornerRadius = 4.5
        cursorHead.frame = CGRect(x: -3, y: -6, width: 9, height: 9)
        cursorView.addSubview(cursorHead)
        marquee.backgroundColor = UIColor(named: "Selecao")?.withAlphaComponent(0.12)
        marquee.layer.borderWidth = 1
        marquee.isHidden = true
        for v in [cursorView, playheadView, marquee] {
            v.layer.zPosition = 10
            v.isUserInteractionEnabled = false
            content.addSubview(v)
        }

        // A camada de tinta acompanha a janela visível e não rola sozinha.
        canvas.delegate = self
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.tool = PKInkingTool(.pen, color: UIColor(named: "Tinta") ?? .black, width: 3)
        canvas.accessibilityIdentifier = "papel"
        scroll.addSubview(canvas)

        // Fica acima da camada de tinta, para que a caneta também possa tocar nele.
        var look = UIButton.Configuration.filled()
        look.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(weight: .semibold))
        look.cornerStyle = .capsule
        look.contentInsets = .zero
        look.baseBackgroundColor = UIColor(named: "Palco")
        look.baseForegroundColor = .white
        more.configuration = look
        more.accessibilityLabel = "Acrescentar compassos"
        more.accessibilityHint = "Acrescenta 4 no fim. Segure para escolher quantos."
        more.addAction(UIAction { [weak self] _ in self?.append(4) }, for: .primaryActionTriggered)
        more.menu = UIMenu(title: "Acrescentar no fim", children: [1, 4, 8, 16].map { n in
            UIAction(title: n == 1 ? "1 compasso" : "\(n) compassos") { [weak self] _ in self?.append(n) }
        })
        scroll.addSubview(more)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        scroll.addGestureRecognizer(tap)
        drag.delegate = self
        drag.maximumNumberOfTouches = 1
        scroll.addGestureRecognizer(drag)
        scroll.panGestureRecognizer.require(toFail: drag)
        pencilPan.allowedTouchTypes = [UITouch.TouchType.pencil.rawValue as NSNumber]
        scroll.addGestureRecognizer(pencilPan)
        hold.delegate = self
        hold.minimumPressDuration = 0.3
        hold.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber, UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        scroll.addGestureRecognizer(hold)
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
        updateInput()
        editor.commitInk = { [weak self] in self?.commitInk() }
    }

    required init?(coder: NSCoder) { fatalError("não usado") }

    // MARK: Conteúdo

    private func pageFrame(_ i: Int) -> CGRect {
        CGRect(x: Self.gap, y: Self.gap + CGFloat(i) * (layout.pageSize.height + Self.gap), width: layout.pageSize.width, height: layout.pageSize.height)
    }

    private func resizeContent() {
        let size = CGSize(width: layout.pageSize.width + 2 * Self.gap, height: CGFloat(layout.pages.count) * (layout.pageSize.height + Self.gap) + Self.gap)
        guard content.bounds.size != size else { return }
        let zoom = scroll.zoomScale
        content.bounds = CGRect(origin: .zero, size: size)
        content.frame = CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom)
        scroll.contentSize = content.frame.size
    }

    func show(revision: Int, selection: Set<UUID>, step: Int?, tool: Tool, ink: [Int: [InkStroke]], cursor: Editor.Cursor) {
        let changed = revision != self.revision || selection != self.selection || step != selectedStep || ink != self.ink
        self.revision = revision
        layout = editor.layout
        self.selection = selection
        selectedStep = step
        self.ink = ink
        if tool != self.tool {
            commitInk()
            self.tool = tool
            updateInput()
        }
        // A reprodução atualiza 30 vezes por segundo: só redesenha páginas quando algo mudou.
        if changed {
            resizeContent()
            for (i, view) in pages where i < layout.pages.count { configure(view, i) }
            updatePages()
            placeMore()
        }

        cursorView.isHidden = true
        if selection.isEmpty, let (page, system, box) = layout.locate(measure: cursor.measure),
            let staff = layout.pages[page].systems[system].staves.first(where: { $0.part == cursor.part && $0.staff == cursor.staff })
        {
            let f = pageFrame(page)
            cursorView.isHidden = false
            cursorView.frame = CGRect(x: f.minX + box.x(at: cursor.tick) - layout.space * 0.6, y: f.minY + staff.top - layout.space, width: 3, height: 6 * layout.space)
        }
    }

    private func configure(_ view: PageView, _ i: Int) {
        view.set(page: layout.pages[i], space: layout.space, selection: selection, step: selectedStep, ink: ink[i] ?? [], marks: layout.scribbles(page: i, score: editor.score))
    }

    /// Só existem vistas para as páginas próximas da área visível.
    private func updatePages() {
        guard bounds.width > 0 else { return }
        let visible = content.convert(scroll.bounds, from: scroll).insetBy(dx: 0, dy: -layout.pageSize.height * 0.3)
        let needed = layout.pages.indices.filter { pageFrame($0).intersects(visible) }
        for (i, v) in pages where !needed.contains(i) {
            v.removeFromSuperview()
            pages[i] = nil
        }
        for i in needed {
            let v = pages[i] ?? PageView()
            if pages[i] == nil {
                pages[i] = v
                content.addSubview(v)
                configure(v, i)
            }
            v.frame = pageFrame(i)
            v.accessibilityLabel = "Página \(i + 1) de \(layout.pages.count)"
        }
        sharpen()
    }

    /// Redesenha na resolução do zoom atual, para a notação ficar nítida.
    private func sharpen() {
        guard !scroll.isZooming, !scroll.isZoomBouncing else { return }
        let scale = min(8, (window?.screen.scale ?? 2) * max(1, scroll.zoomScale))
        for v in pages.values where abs(v.contentScaleFactor - scale) > 0.01 {
            v.contentScaleFactor = scale
            v.setNeedsDisplay()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let old = scroll.frame.width
        scroll.frame = bounds
        guard bounds.width > 0 else { return }
        resizeContent()
        if !fitted || abs(old - bounds.width) > 1 {
            fitted = true
            scroll.zoomScale = min(2.2, bounds.width / content.bounds.width)
        }
        center()
        placeMore()
        if untouched { scroll.contentOffset = CGPoint(x: -scroll.adjustedContentInset.left, y: -scroll.adjustedContentInset.top) }
        pinCanvas()
        updatePages()
    }

    func scrollViewDidChangeAdjustedContentInset(_ s: UIScrollView) { setNeedsLayout() }

    private func center() {
        let x = max(0, (scroll.bounds.width - content.frame.width) / 2)
        content.frame.origin = CGPoint(x: x, y: 0)
    }

    /// Logo depois da última barra, na margem da página.
    private func placeMore() {
        guard let (page, system, box) = layout.locate(measure: editor.score.measures.count - 1) else { return more.isHidden = true }
        let s = layout.pages[page].systems[system]
        let f = pageFrame(page)
        let side = min(44, 30 * scroll.zoomScale)
        more.isHidden = false
        more.bounds.size = CGSize(width: side, height: side)
        more.center = scroll.convert(CGPoint(x: f.minX + (box.x1 + layout.pageSize.width) / 2, y: f.minY + (s.top + s.bottom) / 2), from: content)
    }

    private func append(_ count: Int) {
        untouched = false
        editor.edit { $0.appendMeasures(count) }
        // A tela só recebe a partitura nova no próximo ciclo do SwiftUI.
        DispatchQueue.main.async { [self] in
            scroll.scrollRectToVisible(more.frame.insetBy(dx: 0, dy: -80), animated: true)
        }
    }

    private func pinCanvas() { canvas.frame = CGRect(origin: scroll.contentOffset, size: scroll.bounds.size) }

    func show(_ playhead: ScoreCanvas.Playhead?) {
        guard let playhead, let (page, system, box) = layout.locate(measure: playhead.measure) else {
            playheadView.isHidden = true
            return
        }
        let s = layout.pages[page].systems[system]
        let f = pageFrame(page)
        playheadView.isHidden = false
        playheadView.frame = CGRect(x: f.minX + box.x(at: playhead.tick), y: f.minY + s.top - 2 * layout.space, width: 2.4, height: s.bottom - s.top + 4 * layout.space)
        // Mantém o sistema que está tocando à vista.
        let area = scroll.convert(playheadView.frame, from: content).insetBy(dx: 0, dy: -20)
        let visible = scroll.bounds.inset(by: scroll.adjustedContentInset)
        if !scroll.isDragging, !scroll.isZooming, area.minY < visible.minY || area.maxY > visible.maxY {
            untouched = false
            let limit = max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(limit, area.minY - scroll.adjustedContentInset.top - 40)), animated: true)
        }
    }

    // MARK: Rolagem

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidScroll(_ s: UIScrollView) {
        pinCanvas()
        updatePages()
    }
    func scrollViewDidZoom(_ s: UIScrollView) {
        center()
        placeMore()
        pinCanvas()
    }
    func scrollViewDidEndZooming(_ s: UIScrollView, with view: UIView?, atScale: CGFloat) { updatePages() }
    // A tinta está presa à janela: precisa virar notação antes que a página se mova.
    func scrollViewWillBeginDragging(_ s: UIScrollView) {
        untouched = false
        commitInk()
    }
    func scrollViewWillBeginZooming(_ s: UIScrollView, with view: UIView?) {
        untouched = false
        commitInk()
    }

    // MARK: Escrita

    private func updateInput() {
        let writing = tool == .pen
        canvas.isUserInteractionEnabled = writing
        canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        scroll.panGestureRecognizer.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber, UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        // Escrevendo com o dedo, a rolagem passa a pedir dois dedos.
        scroll.panGestureRecognizer.minimumNumberOfTouches = writing && fingerDraws ? 2 : 1
        pencilPan.isEnabled = !writing && tool != .insert
        hold.isEnabled = !(writing && fingerDraws)
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { timer?.invalidate() }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { waitForMore() }
    // Um traço cancelado, como o do começo de uma pinça, para o relógio e não muda o desenho.
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) { waitForMore() }

    private func waitForMore() {
        guard !canvas.drawing.strokes.isEmpty else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.commitInk() }
        }
    }

    private func commitInk() {
        timer?.invalidate()
        let strokes = canvas.drawing.strokes
        guard !strokes.isEmpty else { return }
        canvas.drawing = PKDrawing()
        var byPage: [Int: [InkStroke]] = [:]
        for s in strokes {
            let points = Ink.points(s).map { content.convert($0, from: canvas) }
            guard let first = points.first else { continue }
            let i = max(0, min(layout.pages.count - 1, Int((first.y - Self.gap / 2) / (layout.pageSize.height + Self.gap))))
            let f = pageFrame(i)
            byPage[i, default: []].append(InkStroke(points.map { CGPoint(x: $0.x - f.minX, y: $0.y - f.minY) }))
        }
        for (page, strokes) in byPage.sorted(by: { $0.key < $1.key }) { editor.write(strokes, page: page) }
    }

    // MARK: Toques

    private func locate(_ p: CGPoint) -> (page: Int, point: CGPoint)? {
        for i in layout.pages.indices where pageFrame(i).insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2).contains(p) {
            let f = pageFrame(i)
            return (i, CGPoint(x: p.x - f.minX, y: p.y - f.minY))
        }
        return nil
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let (page, p) = locate(g.location(in: content)) else { return }
        editor.tap(page: page, p)
    }

    @objc private func dragNotes(_ g: UIPanGestureRecognizer) {
        let steps = Int((-g.translation(in: content).y / (layout.space / 2)).rounded())
        switch g.state {
        case .changed: editor.drag(steps: steps)
        case .ended: editor.endDrag(cancelled: false)
        case .cancelled, .failed: editor.endDrag(cancelled: true)
        default: break
        }
    }

    @objc private func pencilDrag(_ g: UIPanGestureRecognizer) { sweep(g) }
    @objc private func holdDrag(_ g: UILongPressGestureRecognizer) { sweep(g) }

    /// Arrastar seleciona uma área, ou apaga o que tocar com a borracha.
    private func sweep(_ g: UIGestureRecognizer) {
        let p = g.location(in: content)
        if tool == .erase {
            // Depois de apagar algo, espera a borracha andar: a página muda e o vizinho não pode sair junto.
            if g.state == .began { lastErased = nil }
            if let l = lastErased, hypot(l.x - p.x, l.y - p.y) < layout.space { return }
            if let (page, q) = locate(p), editor.erase(page: page, q, tolerance: 0.5, sweeping: true) { lastErased = p }
            return
        }
        switch g.state {
        case .began:
            dragStart = p
            marquee.isHidden = false
            marquee.frame = CGRect(origin: p, size: .zero)
        case .changed:
            marquee.layer.borderColor = UIColor(named: "Selecao")?.cgColor
            marquee.frame = CGRect(x: min(p.x, dragStart.x), y: min(p.y, dragStart.y), width: abs(p.x - dragStart.x), height: abs(p.y - dragStart.y))
        case .ended:
            marquee.isHidden = true
            var ids: Set<UUID> = []
            for i in layout.pages.indices {
                let f = pageFrame(i)
                guard f.intersects(marquee.frame) else { continue }
                ids.formUnion(layout.events(page: i, in: marquee.frame.offsetBy(dx: -f.minX, dy: -f.minY)).map(\.id))
            }
            editor.select(ids)
        default: marquee.isHidden = true
        }
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === drag else { return true }
        // Só arrasta a partir de uma nota já selecionada; no resto a página rola.
        let start = CGPoint(x: g.location(in: content).x - drag.translation(in: content).x, y: g.location(in: content).y - drag.translation(in: content).y)
        guard tool == .select || tool == .pen, let (page, p) = locate(start), let hit = layout.pick(page: page, p, tolerance: 1.5) else { return false }
        return selection.contains(hit.box.id)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if touch.view?.isDescendant(of: more) == true { return false }
        // Na escrita, a caneta e o dedo que desenha pertencem à tinta.
        if tool == .pen, touch.type == .pencil || fingerDraws { return false }
        return true
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        if UIPencilInteraction.preferredTapAction != .ignore { editor.toggleEraser() }
    }
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended, UIPencilInteraction.preferredSqueezeAction != .ignore { editor.toggleEraser() }
    }
}

enum Ink {
    /// Pontos do traço como foram desenhados, a cada 1,5 ponto de tela.
    static func points(_ s: PKStroke) -> [CGPoint] {
        let p = s.path.interpolatedPoints(by: .distance(1.5)).map { $0.location.applying(s.transform) }
        return p.isEmpty ? s.path.map { $0.location.applying(s.transform) } : Array(p)
    }
}

final class PageView: UIView {
    private var page = PageLayout()
    private var space: CGFloat = 5
    private var highlight = ScoreRenderer.Highlight()
    private var ink: [InkStroke] = []
    private var marks: [(measure: Int, mark: Scribble, points: [CGPoint])] = []

    init() {
        super.init(frame: .zero)
        backgroundColor = .white
        isOpaque = true
        contentMode = .redraw
        layer.shadowColor = UIColor(named: "Palco")?.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 9
        layer.shadowOffset = CGSize(width: 0, height: 4)
        isAccessibilityElement = true
        overrideUserInterfaceStyle = .light
    }
    required init?(coder: NSCoder) { fatalError("não usado") }

    func set(page: PageLayout, space: CGFloat, selection: Set<UUID> = [], step: Int? = nil, ink: [InkStroke] = [], marks: [(measure: Int, mark: Scribble, points: [CGPoint])]) {
        self.marks = marks
        self.page = page
        self.space = space
        highlight = ScoreRenderer.Highlight(events: selection, step: step)
        self.ink = ink
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        for system in page.systems {
            for i in system.imbalances {
                // Vermelho: sobra música. Âmbar: falta.
                ctx.setFillColor((i.excess > 0 ? UIColor.systemRed.withAlphaComponent(0.13) : UIColor.systemOrange.withAlphaComponent(0.09)).cgColor)
                ctx.fill(i.rect)
            }
        }
        ScoreRenderer.draw(page, space: space, in: ctx, highlight: highlight)
        ScoreRenderer.draw(marks, space: space, in: ctx)
        ctx.setStrokeColor(UIColor.systemOrange.cgColor)
        ctx.setLineWidth(1.4)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for s in ink {
            guard s.points.count > 1 else { continue }
            ctx.addLines(between: s.points)
            ctx.strokePath()
        }
    }
}
