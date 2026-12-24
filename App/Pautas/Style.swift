import PautasCore
import SwiftUI

extension View {
    /// Fundo dos formulários: a mesma mesa em que as partituras ficam.
    func onDesk() -> some View { scrollContentBackground(.hidden).background(Color("Mesa")) }

    /// Barra flutuante sobre a partitura.
    func floatingBar() -> some View {
        background(.regularMaterial, in: .rect(cornerRadius: 18)).shadow(color: .black.opacity(0.16), radius: 14, y: 5)
    }
}

enum Style {
    /// Títulos na serifada do sistema, a mesma da partitura.
    @MainActor static func apply() {
        func serif(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.preferredFont(forTextStyle: style)
            let d = UIFont.systemFont(ofSize: base.pointSize, weight: weight).fontDescriptor
            return UIFont(descriptor: d.withDesign(.serif) ?? d, size: base.pointSize)
        }
        UIWindow.appearance().tintColor = UIColor(named: "AccentColor")
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif(.largeTitle, .semibold)]
        UINavigationBar.appearance().titleTextAttributes = [.font: serif(.headline, .semibold)]
    }
}

/// Começo da música em uma linha só, em qualquer cor.
enum Incipit {
    /// A primeira parte que tem notas, desde o primeiro compasso escrito.
    static func image(_ score: Score, space: CGFloat, width: CGFloat, height: CGFloat) -> UIImage? {
        let part = score.parts.firstIndex { p in p.staves.joined().contains { $0.voices.contains { $0.contains { !$0.isRest } } } } ?? 0
        guard score.parts.indices.contains(part) else { return nil }
        var s = score
        s.title = ""
        s.composer = ""
        s.subtitle = nil
        s.parts = [score.parts[part]]
        s.landscape = true
        s.staffSpace = 5.2
        let layout = ScoreLayout(s)
        guard let page = layout.pages.first, let system = page.systems.first, let first = system.measures.first, let last = system.measures.last else { return nil }
        // Folga para ligaduras, linhas suplementares e andamento, sem invadir o sistema seguinte.
        let top = system.top - 7 * layout.space
        let next = page.systems.dropFirst().first?.top ?? .infinity
        let bottom = min(system.bottom + 6 * layout.space, next - 4 * layout.space)
        // Um piano ocupa duas pautas: diminui até caber.
        let k = min(space / layout.space, height / (bottom - top))
        let area = CGRect(x: first.x0, y: top, width: min(last.x1 - first.x0, width / k), height: bottom - top)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: area.width * k, height: area.height * k), format: format).image { ctx in
            ctx.cgContext.scaleBy(x: k, y: k)
            ctx.cgContext.translateBy(x: -area.minX, y: -area.minY)
            ctx.cgContext.clip(to: area)
            ScoreRenderer.draw(page, space: layout.space, in: ctx.cgContext)
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// Trecho de um compasso, para as telas que mostram o que vai mudar.
struct Excerpt: View {
    let score: Score
    let label: String
    var size = CGSize(width: 16, height: 12)
    private let unit: CGFloat = 13

    var body: some View {
        let layout = ScoreLayout(score)
        let system = layout.pages[0].systems[0]
        let scale = unit / layout.space
        Canvas { context, _ in
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                cg.translateBy(x: -system.measures[0].x0, y: -(system.staves[0].top - 4 * layout.space))
                ScoreRenderer.draw(layout.pages[0], space: layout.space, in: cg)
            }
        }
        .frame(width: size.width * unit, height: size.height * unit)
        .clipped()
        .background(.white, in: .rect(cornerRadius: 10))
        .accessibilityElement()
        .accessibilityLabel(label)
    }
}
