import Foundation

/// Anotação à mão sobre a partitura, que não vira nota. Mora no compasso e o acompanha quando ele muda de lugar.
public struct Scribble: Codable, Hashable, Identifiable, Sendable {
    public enum Ink: String, Codable, CaseIterable, Sendable { case black, red, blue, marker }

    public var id = UUID()
    /// Só aparece quando esta parte está à vista.
    public var part: UUID
    public var staff: Int
    public var ink: Ink
    /// Onde o traço começa, em fração da largura do compasso.
    public var at: Double
    /// Pares x, y em espaços da pauta: x a partir do começo do traço, y a partir da linha de cima.
    public var points: [Double]
}

extension ScoreLayout {
    /// Prende um traço ao compasso mais próximo de onde ele começou.
    public func scribble(_ stroke: [CGPoint], ink: Scribble.Ink, page: Int, score: Score) -> (measure: Int, mark: Scribble)? {
        guard let p = stroke.first, let h = hit(page: page, p, reach: .infinity) else { return nil }
        // Um centésimo de espaço não se vê e encurta muito o arquivo.
        func short(_ v: CGFloat) -> Double { (Double(v / space) * 100).rounded() / 100 }
        var points: [Double] = []
        for q in stroke { points += [short(q.x - p.x), short(q.y - h.staffTop)] }
        let at = Double((p.x - h.measure.x0) / (h.measure.x1 - h.measure.x0))
        return (h.measure.index, Scribble(part: score.parts[h.part].id, staff: h.staff, ink: ink, at: at, points: points))
    }

    /// Anotações de uma página, nos lugares que têm nesta diagramação.
    public func scribbles(page: Int, score: Score) -> [(measure: Int, mark: Scribble, points: [CGPoint])] {
        guard pages.indices.contains(page) else { return [] }
        var out: [(measure: Int, mark: Scribble, points: [CGPoint])] = []
        for system in pages[page].systems {
            for box in system.measures where score.measures.indices.contains(box.index) {
                for mark in score.measures[box.index].scribbles ?? [] {
                    guard let staff = system.staves.first(where: { score.parts.indices.contains($0.part) && score.parts[$0.part].id == mark.part && $0.staff == mark.staff }) else { continue }
                    let x = box.x0 + (box.x1 - box.x0) * CGFloat(mark.at)
                    var points: [CGPoint] = []
                    for i in stride(from: 0, to: mark.points.count - 1, by: 2) { points.append(CGPoint(x: x + CGFloat(mark.points[i]) * space, y: staff.top + CGFloat(mark.points[i + 1]) * space)) }
                    out.append((box.index, mark, points))
                }
            }
        }
        return out
    }
}

extension Score {
    public mutating func add(_ mark: Scribble, measure: Int) { measures[measure].scribbles = (measures[measure].scribbles ?? []) + [mark] }

    public mutating func removeScribbles(_ ids: Set<UUID>) {
        for m in measures.indices where measures[m].scribbles?.contains(where: { ids.contains($0.id) }) == true {
            let left = measures[m].scribbles!.filter { !ids.contains($0.id) }
            measures[m].scribbles = left.isEmpty ? nil : left
        }
    }
}
