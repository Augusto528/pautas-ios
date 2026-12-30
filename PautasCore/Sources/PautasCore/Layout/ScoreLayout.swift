import Foundation

public enum TextStyle: Sendable { case title, subtitle, roman, italic, bold }
public enum TextAlign: Sendable { case left, center, right }

public enum DrawOp: Sendable {
    /// Posição da linha de base. `scale` é relativa ao tamanho normal da pauta.
    case glyph(Glyph, CGPoint, scale: CGFloat)
    case line(CGPoint, CGPoint, width: CGFloat)
    case polygon([CGPoint])
    /// Ligadura: curva cúbica com espessura máxima no meio.
    case curve(CGPoint, CGPoint, CGPoint, CGPoint, thickness: CGFloat)
    case text(String, CGPoint, TextStyle, size: CGFloat, TextAlign)

    func offset(_ dx: CGFloat, _ dy: CGFloat) -> DrawOp {
        func o(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        switch self {
        case .glyph(let g, let p, let s): return .glyph(g, o(p), scale: s)
        case .line(let a, let b, let w): return .line(o(a), o(b), width: w)
        case .polygon(let ps): return .polygon(ps.map(o))
        case .curve(let a, let b, let c, let d, let t): return .curve(o(a), o(b), o(c), o(d), thickness: t)
        case .text(let s, let p, let st, let z, let a): return .text(s, o(p), st, size: z, a)
        }
    }
}

extension DrawOp {
    func bounds(_ space: CGFloat) -> CGRect {
        switch self {
        case .glyph(let g, let p, let s):
            let m = g.metrics
            let k = s * space
            return CGRect(x: p.x + CGFloat(m.left) * k, y: p.y - CGFloat(m.top) * k, width: CGFloat(m.right - m.left) * k, height: CGFloat(m.top - m.bottom) * k)
        case .text(let t, let p, _, let size, let align):
            let w = CGFloat(t.count) * size * 0.5
            return CGRect(x: p.x - (align == .left ? 0 : align == .center ? w / 2 : w), y: p.y - 0.75 * size, width: w, height: size)
        default:
            let s = samples
            let x = s.map(\.x)
            let y = s.map(\.y)
            return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        }
    }

    /// Pontos ao longo de uma linha, curva ou contorno.
    var samples: [CGPoint] {
        let t = (0...40).map { CGFloat($0) / 40 }
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        switch self {
        case .line(let a, let b, _): return t.map { mix(a, b, $0) }
        case .curve(let a, let b, let c, let d, _):
            return t.map { t in
                let m = mix(b, c, t)
                return mix(mix(mix(a, b, t), m, t), mix(m, mix(c, d, t), t), t)
            }
        case .polygon(let p): return p
        case .glyph(_, let p, _), .text(_, let p, _, _, _): return [p]
        }
    }

    func distance(to p: CGPoint, space: CGFloat) -> CGFloat {
        switch self {
        case .glyph, .text:
            let r = bounds(space)
            return hypot(max(r.minX - p.x, p.x - r.maxX, 0), max(r.minY - p.y, p.y - r.maxY, 0))
        default:
            let s = samples
            return zip(s, s.dropFirst()).map { a, b in
                let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
                let t = max(0, min(1, ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / max(0.0001, d.x * d.x + d.y * d.y)))
                return hypot(a.x + t * d.x - p.x, a.y + t * d.y - p.y)
            }.min() ?? .infinity
        }
    }
}

public struct DrawItem: Sendable {
    public var op: DrawOp
    /// Evento a que o desenho pertence, para destacar a seleção.
    public var event: UUID?
    /// Altura da nota, quando o desenho é de uma única cabeça.
    public var step: Int?
    /// O que some quando este desenho é apagado sozinho. Nulo = só com a nota.
    public var symbol: ScoreSymbol?
}

/// Área ocupada por um evento na página.
public struct EventBox: Sendable {
    public struct Head: Sendable {
        public var step: Int
        public var rect: CGRect
    }
    public var id: UUID
    public var location: Location
    /// Início dentro do compasso.
    public var tick: Int
    public var ticks: Int
    public var rect: CGRect
    public var heads: [Head]
    public var stemUp: Bool
    /// Ponta da haste, se houver.
    public var stemTip: CGPoint?
    public var isRest: Bool { heads.isEmpty }
}

public struct StaffBox: Sendable {
    public var part: Int
    public var staff: Int
    /// y da linha superior.
    public var top: CGFloat
}

public struct MeasureBox: Sendable {
    public var index: Int
    public var x0: CGFloat
    public var x1: CGFloat
    /// Onde começa a música, depois de clave, armadura e fórmula.
    public var contentX: CGFloat
    public var columns: [(tick: Int, x: CGFloat)]
    public var ticks: Int

    /// Posição horizontal de um instante, interpolada entre as colunas.
    public func x(at tick: Int) -> CGFloat {
        var a: (tick: Int, x: CGFloat) = (0, contentX)
        for c in columns + [(ticks, x1)] {
            if c.tick >= tick {
                if c.tick == a.tick { return c.x }
                return a.x + (c.x - a.x) * CGFloat(tick - a.tick) / CGFloat(c.tick - a.tick)
            }
            a = c
        }
        return x1
    }
}

/// Clave desenhada, com o instante em que ela aparece.
public struct ClefBox: Sendable {
    public var part: Int
    public var staff: Int
    public var measure: Int
    public var tick: Int
    public var clef: Clef
    public var rect: CGRect
}

public struct SystemBox: Sendable {
    public var staves: [StaffBox]
    public var clefs: [ClefBox] = []
    /// Armaduras e fórmulas desenhadas, por compasso.
    public var signatures: [(measure: Int, rect: CGRect)] = []
    public var measures: [MeasureBox]
    public var events: [EventBox]
    public var top: CGFloat
    public var bottom: CGFloat
    /// Compassos com duração errada: positivo = sobra, negativo = falta.
    public var imbalances: [(rect: CGRect, excess: Int)]
}

public struct PageLayout: Sendable {
    public var items: [DrawItem] = []
    public var systems: [SystemBox] = []

    public init() {}
}

public struct ScoreLayout: Sendable {
    public var pageSize: CGSize
    /// Distância entre duas linhas da pauta, em pontos.
    public var space: CGFloat
    public var pages: [PageLayout]

    public static let a4 = CGSize(width: 595, height: 842)

    /// `parts` limita a partitura a algumas partes (nulo = grade completa).
    public init(_ score: Score, parts: [Int]? = nil) {
        let visible = parts ?? Array(score.parts.indices)
        let size = score.landscape == true ? CGSize(width: Self.a4.height, height: Self.a4.width) : Self.a4
        let staves = visible.reduce(0) { $0 + score.parts[$1].staves.count }
        let available = size.height - 90
        var space = CGFloat(score.staffSpace ?? 5.2)
        if score.staffSpace == nil { space = max(2.2, min(space, available / CGFloat(max(1, staves) * 10))) }
        // Um sistema precisa caber em uma página: reduz até caber.
        while true {
            var engraver = Engraver(score: score, visible: visible, size: size, space: space)
            engraver.run()
            if engraver.crowding <= 1 || space < 1.2 {
                pageSize = size
                self.space = space
                self.pages = engraver.pages
                return
            }
            space *= max(0.8, min(0.97, 1 / engraver.crowding))
        }
    }

    // MARK: Consultas

    public func locate(measure: Int) -> (page: Int, system: Int, box: MeasureBox)? {
        for (p, page) in pages.enumerated() {
            for (s, system) in page.systems.enumerated() {
                if let b = system.measures.first(where: { $0.index == measure }) { return (p, s, b) }
            }
        }
        return nil
    }

    public func event(_ id: UUID) -> (page: Int, box: EventBox)? {
        for (p, page) in pages.enumerated() {
            for s in page.systems { if let e = s.events.first(where: { $0.id == id }) { return (p, e) } }
        }
        return nil
    }

    public struct Hit: Sendable {
        public var system: Int
        public var part: Int
        public var staff: Int
        public var staffTop: CGFloat
        public var measure: MeasureBox
    }

    /// Clave tocada.
    public func clef(page: Int, _ p: CGPoint) -> ClefBox? {
        guard pages.indices.contains(page) else { return nil }
        return pages[page].systems.lazy.flatMap(\.clefs).first { $0.rect.insetBy(dx: -0.3 * space, dy: -0.3 * space).contains(p) }
    }

    /// Compasso cuja armadura ou fórmula foi tocada.
    public func signature(page: Int, _ p: CGPoint) -> Int? {
        guard pages.indices.contains(page) else { return nil }
        return pages[page].systems.lazy.flatMap(\.signatures).first { $0.rect.contains(p) }?.measure
    }

    /// Clave que vale para o que se escreve em um ponto.
    public func clef(page: Int, hit: Hit, x: CGFloat) -> Clef {
        pages[page].systems[hit.system].clefs.last { $0.part == hit.part && $0.staff == hit.staff && $0.rect.midX < x }?.clef ?? .treble
    }

    /// Pauta e compasso mais próximos de um ponto.
    public func hit(page: Int, _ p: CGPoint, reach: CGFloat = 8) -> Hit? {
        guard pages.indices.contains(page) else { return nil }
        let systems = pages[page].systems
        func distance(_ y: CGFloat, _ top: CGFloat) -> CGFloat { max(top - y, y - top - 4 * space, 0) }
        var best: (d: CGFloat, system: Int, staff: StaffBox)?
        for (i, s) in systems.enumerated() {
            for staff in s.staves {
                let d = distance(p.y, staff.top)
                if d < best?.d ?? .infinity { best = (d, i, staff) }
            }
        }
        guard let best, best.d < reach * space else { return nil }
        let measures = systems[best.system].measures
        guard let m = measures.last(where: { $0.x0 <= p.x }) ?? measures.first else { return nil }
        return Hit(system: best.system, part: best.staff.part, staff: best.staff.staff, staffTop: best.staff.top, measure: m)
    }

    /// Símbolo sob um ponto que pode ser apagado sem apagar a nota. Nulo quando a nota está mais perto.
    public func symbol(page: Int, _ p: CGPoint, tolerance: CGFloat = 0.8) -> ScoreSymbol? {
        guard pages.indices.contains(page) else { return nil }
        var best: (d: CGFloat, symbol: ScoreSymbol)?
        for i in pages[page].items {
            guard let s = i.symbol else { continue }
            let d = i.op.distance(to: p, space: space)
            if d < best?.d ?? tolerance * space { best = (d, s) }
        }
        guard let best else { return nil }
        if let note = nearest(page: page, p, tolerance: tolerance), note.d <= best.d { return nil }
        return best.symbol
    }

    /// Símbolos cobertos por um rabisco. Linhas e curvas, que passam perto de outras coisas, só com `lines`.
    func symbols(page: Int, in rect: CGRect, lines: Bool) -> Set<ScoreSymbol> {
        Set(pages[page].items.compactMap { i in
            guard let s = i.symbol else { return nil }
            switch i.op {
            case .glyph, .text:
                let b = i.op.bounds(space)
                return rect.contains(CGPoint(x: b.midX, y: b.midY)) ? s : nil
            default: return lines && i.op.samples.contains(where: rect.contains) ? s : nil
            }
        })
    }

    /// Evento sob um ponto, com a cabeça tocada quando houver.
    public func pick(page: Int, _ p: CGPoint, tolerance: CGFloat = 1) -> (box: EventBox, step: Int?)? {
        nearest(page: page, p, tolerance: tolerance).map { ($0.box, $0.step) }
    }

    private func nearest(page: Int, _ p: CGPoint, tolerance: CGFloat) -> (d: CGFloat, box: EventBox, step: Int?)? {
        guard pages.indices.contains(page) else { return nil }
        var best: (d: CGFloat, box: EventBox, step: Int?)?
        func distance(_ r: CGRect) -> CGFloat {
            hypot(max(r.minX - p.x, p.x - r.maxX, 0), max(r.minY - p.y, p.y - r.maxY, 0))
        }
        for e in pages[page].systems.flatMap(\.events) {
            for h in e.heads {
                let d = distance(h.rect)
                if d < best?.d ?? tolerance * space { best = (d, e, h.step) }
            }
            // Haste e pausas contam um pouco menos que cabeças.
            let d = distance(e.rect) + 0.2 * space
            if d < best?.d ?? tolerance * space { best = (d, e, nil) }
        }
        return best
    }

    public func events(page: Int, in rect: CGRect) -> [EventBox] {
        guard pages.indices.contains(page) else { return [] }
        return pages[page].systems.flatMap(\.events).filter { e in
            e.isRest ? rect.intersects(e.rect) : e.heads.contains { rect.intersects($0.rect) }
        }
    }
}
