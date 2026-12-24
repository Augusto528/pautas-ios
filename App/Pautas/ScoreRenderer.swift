import PautasCore
import UIKit

/// Desenha uma página já diagramada. O mesmo código serve à tela, ao PDF e às miniaturas.
enum ScoreRenderer {
    struct Highlight {
        var events: Set<UUID> = []
        /// Quando só uma cabeça do acorde está selecionada.
        var step: Int?
        var color = UIColor(named: "Selecao") ?? .tintColor
    }

    static func draw(_ page: PageLayout, space: CGFloat, in ctx: CGContext, clip: CGRect? = nil, highlight: Highlight = Highlight()) {
        var fonts: [CGFloat: CTFont] = [:]
        func font(_ scale: CGFloat) -> CTFont {
            if let f = fonts[scale] { return f }
            let f = CTFontCreateWithName("Bravura" as CFString, 4 * space * scale, nil)
            fonts[scale] = f
            return f
        }
        ctx.saveGState()
        ctx.setLineCap(.butt)
        let ink = UIColor.black.cgColor
        let marked = highlight.color.cgColor
        for item in page.items {
            let selected = item.event.map { highlight.events.contains($0) } ?? false
                && (highlight.step == nil || item.step == nil || item.step == highlight.step)
            let color = selected ? marked : ink
            switch item.op {
            case .glyph(let g, let p, let scale):
                if let clip, abs(p.y - clip.midY) > clip.height / 2 + 12 * space * max(1, scale) { continue }
                let f = font(scale)
                guard var glyph = glyph(g, f) else { continue }
                ctx.setFillColor(color)
                // A página cresce para baixo e a fonte para cima.
                ctx.saveGState()
                ctx.translateBy(x: p.x, y: p.y)
                ctx.scaleBy(x: 1, y: -1)
                // Desenhar texto deixa a sua posição na matriz, e ela deslocaria este símbolo.
                ctx.textMatrix = .identity
                var origin = CGPoint.zero
                CTFontDrawGlyphs(f, &glyph, &origin, 1, ctx)
                ctx.restoreGState()
            case .line(let a, let b, let width):
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width)
                ctx.move(to: a)
                ctx.addLine(to: b)
                ctx.strokePath()
            case .polygon(let points):
                ctx.setFillColor(color)
                ctx.addLines(between: points)
                ctx.closePath()
                ctx.fillPath()
            case .curve(let a, let b, let c, let d, let thickness):
                // Duas curvas afastadas no meio formam o traço que engrossa.
                ctx.setFillColor(color)
                let t = thickness * 0.67
                let sign: CGFloat = b.y > a.y ? 1 : -1
                ctx.move(to: a)
                ctx.addCurve(to: d, control1: CGPoint(x: b.x, y: b.y + t * sign), control2: CGPoint(x: c.x, y: c.y + t * sign))
                ctx.addCurve(to: a, control1: CGPoint(x: c.x, y: c.y - t * sign), control2: CGPoint(x: b.x, y: b.y - t * sign))
                ctx.fillPath()
                ctx.setStrokeColor(color)
                ctx.setLineWidth(thickness * 0.35)
                ctx.move(to: a)
                ctx.addCurve(to: d, control1: b, control2: c)
                ctx.strokePath()
            case .text(let string, let p, let style, let size, let align):
                let f = textFont(style, size)
                let text = NSAttributedString(string: string, attributes: [.font: f, .foregroundColor: selected ? highlight.color : UIColor.black])
                let width = text.size().width
                let x = align == .left ? p.x : align == .center ? p.x - width / 2 : p.x - width
                UIGraphicsPushContext(ctx)
                text.draw(at: CGPoint(x: x, y: p.y - f.ascender))
                UIGraphicsPopContext()
            }
        }
        ctx.restoreGState()
    }

    private static func glyph(_ g: Glyph, _ font: CTFont) -> CGGlyph? {
        var chars = Array(g.string.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        return CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count) ? glyphs[0] : nil
    }

    private static func textFont(_ style: TextStyle, _ size: CGFloat) -> UIFont {
        // Serifada do sistema, para combinar com a gravura.
        let base = UIFont.systemFont(ofSize: size, weight: style == .bold ? .bold : style == .title ? .medium : .regular)
        var d = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        if style == .italic { d = d.withSymbolicTraits(.traitItalic) ?? d }
        return UIFont(descriptor: d, size: size)
    }

    static func pdf(_ score: Score, parts: [Int]? = nil) -> Data {
        let layout = ScoreLayout(score, parts: parts)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: score.title, kCGPDFContextAuthor as String: score.composer, kCGPDFContextCreator as String: "Pautas"]
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: layout.pageSize), format: format).pdfData { ctx in
            for page in layout.pages {
                ctx.beginPage()
                draw(page, space: layout.space, in: ctx.cgContext)
            }
        }
    }
}
