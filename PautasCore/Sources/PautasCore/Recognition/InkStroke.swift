import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Um traço da caneta. No reconhecimento, em espaços de pauta com y = 0 na linha superior.
public struct InkStroke: Codable, Equatable, Sendable {
    public var points: [CGPoint]

    public init(_ points: [CGPoint]) { self.points = points }

    init(_ xy: [(Double, Double)]) { points = xy.map { CGPoint(x: $0.0, y: $0.1) } }

    var bounds: CGRect {
        guard let f = points.first else { return .zero }
        var r = CGRect(origin: f, size: .zero)
        for p in points {
            let x0 = min(r.minX, p.x), y0 = min(r.minY, p.y)
            r = CGRect(x: x0, y: y0, width: max(r.maxX, p.x) - x0, height: max(r.maxY, p.y) - y0)
        }
        return r
    }

    var length: CGFloat { zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }

    /// Distância entre as pontas dividida pelo comprimento: 1 = reta.
    var straightness: CGFloat {
        guard let a = points.first, let b = points.last, length > 0 else { return 1 }
        return hypot(b.x - a.x, b.y - a.y) / length
    }

    func mapped(_ f: (CGPoint) -> CGPoint) -> InkStroke { InkStroke(points.map(f)) }

    /// Pontos igualmente espaçados ao longo do traço.
    func resampled(_ n: Int) -> [CGPoint] {
        guard let first = points.first, n > 1, length > 0 else { return Array(repeating: points.first ?? .zero, count: n) }
        let step = length / CGFloat(n - 1)
        var out = [first]
        var carried: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let d = hypot(b.x - a.x, b.y - a.y)
            guard d > 0 else { continue }
            var at = step - carried
            while at <= d, out.count < n {
                out.append(CGPoint(x: a.x + (b.x - a.x) * at / d, y: a.y + (b.y - a.y) * at / d))
                at += step
            }
            carried = d - (at - step)
        }
        while out.count < n { out.append(points.last!) }
        return out
    }

    /// Maior afastamento da corda, com sinal (positivo = para baixo), e se todo o traço fica do mesmo lado.
    var bow: (depth: CGFloat, oneSided: Bool) {
        guard let a = points.first, let b = points.last else { return (0, false) }
        let d = max(0.001, hypot(b.x - a.x, b.y - a.y))
        let sign: CGFloat = b.x >= a.x ? 1 : -1
        let offsets = points.map { p in sign * ((b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)) / d }
        let low = offsets.min()!
        let high = offsets.max()!
        return abs(low) > high ? (low, high < 0.15 * -low) : (high, -low < 0.15 * high)
    }

    /// Pernas quase retas com viradas bruscas. Uma espiral curva o tempo todo.
    var isZigzag: Bool {
        let p = resampled(64)
        let bent = (2..<p.count).count { i in
            let a = CGPoint(x: p[i - 1].x - p[i - 2].x, y: p[i - 1].y - p[i - 2].y)
            let b = CGPoint(x: p[i].x - p[i - 1].x, y: p[i].y - p[i - 1].y)
            return abs(atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)) > 0.2
        }
        return bent < 31
    }

    /// Mudanças bruscas de sentido horizontal ou vertical, usadas para achar rabiscos.
    var reversals: Int {
        let p = resampled(48)
        func count(_ v: [CGFloat]) -> Int {
            let threshold = max(bounds.width, bounds.height) * 0.12
            var extreme = v[0]
            var direction = 0
            var n = 0
            for x in v {
                if direction > 0, x > extreme { extreme = x }
                if direction < 0, x < extreme { extreme = x }
                if direction >= 0, extreme - x > threshold {
                    if direction > 0 { n += 1 }
                    direction = -1
                    extreme = x
                } else if direction <= 0, x - extreme > threshold {
                    if direction < 0 { n += 1 }
                    direction = 1
                    extreme = x
                }
            }
            return n
        }
        return max(count(p.map(\.x)), count(p.map(\.y)))
    }
}

extension Array where Element == InkStroke {
    var bounds: CGRect { dropFirst().reduce(first?.bounds ?? .zero) { $0.union($1.bounds) } }
}
