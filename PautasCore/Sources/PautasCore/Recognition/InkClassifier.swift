import Foundation

/// Uma peça reconhecida: um símbolo e os traços que o formam.
struct InkUnit: Sendable {
    var symbol: InkSymbol
    var strokes: [InkStroke]
    /// Índices dos traços originais, para devolver o que não for aproveitado.
    var sources: [Int]
    var bounds: CGRect

    init(_ symbol: InkSymbol, _ strokes: [InkStroke], sources: [Int]) {
        self.symbol = symbol
        self.strokes = strokes
        self.sources = sources
        bounds = strokes.bounds
    }

    var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
}

/// Divide a sequência de traços em símbolos. Combina regras geométricas (cabeças, hastes, barras) com
/// comparação de formas (claves, acidentes, pausas), e escolhe por programação dinâmica a divisão mais barata.
struct InkClassifier: Sendable {
    private let templates: [(symbol: InkSymbol, cloud: PointCloud, user: Bool)]

    init(user: [InkTemplate] = []) {
        templates = InkTemplates.builtIn.map { ($0.symbol, PointCloud($0.strokes), false) } + user.map { ($0.symbol, PointCloud($0.strokes), true) }
    }

    private struct Candidate {
        var cost: CGFloat
        var units: [InkUnit]
    }

    /// Custo de deixar um traço sem significado. Limita o quanto uma forma pode diferir do modelo.
    private static let unknownCost: CGFloat = 1
    /// Muita gente escreve cabeças com quase o dobro do espaço entre as linhas.
    private static let largestHead = CGSize(width: 2.9, height: 2.3)

    func classify(_ strokes: [InkStroke], allowDigitsOnStaff: Bool = true) -> (units: [InkUnit], unknown: [Int]) {
        let n = strokes.count
        guard n > 0 else { return ([], []) }
        var best = Array(repeating: CGFloat.infinity, count: n + 1)
        var choice = Array(repeating: (start: 0, units: [InkUnit]?.none), count: n + 1)
        best[0] = 0
        for end in 1...n {
            for start in max(0, end - 5)..<end {
                let slice = Array(strokes[start..<end])
                if slice.count > 1, !isCompact(slice) { continue }
                let c = candidate(slice, first: start, digits: allowDigitsOnStaff)
                var cost = best[start] + (c?.cost ?? Self.unknownCost * CGFloat(end - start)) + 0.12
                if slice.count > 1, takesStem(slice, beside: [start - 1, end].filter(strokes.indices.contains).map { strokes[$0] }) { cost += 0.5 }
                if cost < best[end] {
                    best[end] = cost
                    choice[end] = (start, c?.units)
                }
            }
        }
        var units: [InkUnit] = []
        var unknown: [Int] = []
        var end = n
        while end > 0 {
            let c = choice[end]
            if let u = c.units { units.insert(contentsOf: u, at: 0) } else { unknown.append(contentsOf: c.start..<end) }
            end = c.start
        }
        return (units, unknown)
    }

    /// Traços de um mesmo símbolo ficam próximos.
    private func isCompact(_ s: [InkStroke]) -> Bool {
        let b = s.bounds
        guard b.width < 3.2, b.height < 7.5 else { return false }
        for i in s.indices {
            let near = s[i].bounds.insetBy(dx: -0.75, dy: -0.75)
            if !s.indices.contains(where: { $0 != i && near.intersects(s[$0].bounds.insetBy(dx: -0.01, dy: -0.01)) }) { return false }
        }
        return true
    }

    /// Passadas sobre a mesma cabeça têm quase o mesmo centro. Cabeças vizinhas de um acorde, não.
    private func isOneHead(_ s: [InkStroke], _ b: CGRect) -> Bool {
        if b.width < 2, b.height < 1.4 { return true }
        return b.width < Self.largestHead.width && b.height < Self.largestHead.height && s.allSatisfy { abs($0.bounds.midY - b.midY) < 0.2 * b.height }
    }

    /// Haste encostada em uma cabeça vizinha pertence à nota, não a um acidente ou clave.
    private func takesStem(_ s: [InkStroke], beside neighbours: [InkStroke]) -> Bool {
        neighbours.contains { n in
            guard geometric(n).contains(where: { $0.0 == .filledHead || $0.0 == .openHead }) else { return false }
            let near = n.bounds.insetBy(dx: -0.25, dy: -0.25)
            return s.contains { $0.bounds.height > 2.6 && $0.straightness > 0.93 && near.intersects($0.bounds.insetBy(dx: -0.01, dy: 0)) }
        }
    }

    private func candidate(_ s: [InkStroke], first: Int, digits: Bool) -> Candidate? {
        let sources = Array(first..<first + s.count)
        var best: Candidate?
        func offer(_ cost: CGFloat, _ units: [InkUnit]) {
            if cost < best?.cost ?? Self.unknownCost * CGFloat(s.count) { best = Candidate(cost: cost, units: units) }
        }
        let b = s.bounds
        if s.count == 1 {
            for (symbol, cost) in geometric(s[0]) { offer(cost, [InkUnit(symbol, s, sources: sources)]) }
            if let units = composite(s[0], sources) { offer(0.16 + 0.04 * CGFloat(units.count), units) }
        }
        if s.count == 2, let wedge = twoLineWedge(s) { offer(0.3, [InkUnit(wedge, s, sources: sources)]) }
        // Duas passadas para encher a mesma cabeça.
        if s.count <= 4, s.count > 1, b.width > 0.5, isOneHead(s, b), s.reduce(0, { $0 + $1.length }) / (b.width + b.height) > 2 {
            offer(0.3, [InkUnit(isFlat(b) ? .barRest : .filledHead, s, sources: sources)])
        }

        guard max(b.width, b.height) > 0.55 else { return best }
        // Uma cabeça preenchida nunca é pedaço de clave, pausa ou número.
        let hasHead = s.count > 1 && s.contains { k in
            let b = k.bounds
            return b.width > 0.7 && b.height > 0.5 && b.height < Self.largestHead.height && b.width < Self.largestHead.width && k.length / (b.width + b.height) > 2.6
        }
        guard !hasHead else { return best }
        let cloud = PointCloud(s)
        let network = SymbolNet.shared.probabilities(s)
        var support: [InkSymbol: CGFloat] = [:]
        for (p, symbol) in zip(network, SymbolNet.symbols) { if let symbol { support[symbol] = CGFloat(p) } }

        for (symbol, p) in support where p > 0.5 && fits(symbol, b, s.count, digits: digits) { offer(0.06 + 0.9 * (1 - p), [InkUnit(symbol, s, sources: sources)]) }

        for t in templates where fits(t.symbol, b, s.count, digits: digits) {
            let symbol = t.symbol
            let large = max(cloud.width, cloud.height) / max(t.cloud.width, t.cloud.height)
            guard large > 0.45, large < 2.1 else { continue }
            // Formas certas ficam abaixo de 0,06 e as erradas acima de 0,08: o quadrado separa as duas.
            var cost = 0.4 * pow(cloud.distance(to: t.cloud) / 0.07, 2)
            cost += 0.35 * abs(log2(large))
            // Uma forma com duas dimensões não pode virar uma linha.
            cost += 0.5 * abs(cloud.width / max(cloud.width, cloud.height) - t.cloud.width / max(t.cloud.width, t.cloud.height))
            // A caligrafia ensinada pelo usuário vale mais que a rede, que nunca a viu.
            if t.user { cost -= 0.08 } else if let p = support[symbol] { cost += 0.25 * (1 - p) }
            if symbol.letter != nil { cost -= 0.15 }
            offer(max(0.02, cost), [InkUnit(symbol, s, sources: sources)])
        }
        return best
    }

    /// Onde cada símbolo pode aparecer em relação à pauta.
    private func fits(_ symbol: InkSymbol, _ b: CGRect, _ count: Int, digits: Bool) -> Bool {
        let offStaff = b.midY > 4.4 || b.midY < -0.6
        if symbol.letter != nil { return offStaff }
        if symbol == .digit1 { return !offStaff && digits }
        if symbol.digit != nil { return offStaff || digits }
        switch symbol {
        case .gClef, .fClef, .cClef: return !offStaff && b.height > 2
        case .barRest: return !offStaff && b.height < 0.95
        case .commonTime, .cutTime: return !offStaff
        case .time22, .time24, .time34, .time44, .time38, .time68, .time98, .time128: return !offStaff && b.height > 2.5
        case .accent: return b.width < 2.4 && (b.midY <= 0.8 || b.midY >= 3.2)
        case .marcato, .upBow, .downBow, .fermata, .trill: return b.midY <= 0.8 || b.midY >= 3.2
        case .filledHead, .openHead: return b.width < Self.largestHead.width && b.height < Self.largestHead.height
        case .flag: return count == 1
        case .flat: return count < 3 && b.height < 3.4
        case .dot: return max(b.width, b.height) < 0.7
        case .stem: return b.height > 1.5
        default: return true
        }
    }

    private func isFlat(_ b: CGRect) -> Bool { b.width >= 1.0 && b.height <= 0.62 && b.width / max(0.05, b.height) >= 2 }

    // MARK: Regras geométricas

    private func geometric(_ s: InkStroke) -> [(InkSymbol, CGFloat)] {
        let b = s.bounds
        let w = b.width
        let h = b.height
        let length = s.length
        let size = max(w, h)
        let straight = s.straightness
        // Toque, bolinha ou rabisco miúdo. Quem monta a música decide se é ponto ou cabeça de quem escreve pequeno.
        if size < 0.65, length < 5 { return [(.dot, 0.1)] }

        var out: [(InkSymbol, CGFloat)] = []
        let density = length / max(0.1, w + h)
        let gap = hypot(s.points.last!.x - s.points[0].x, s.points.last!.y - s.points[0].y)

        if w > 1.9 || h > 1.9, s.reversals >= 5, density > 1.8, s.isZigzag { return [(.scribble, 0.02)] }

        if w >= 0.5, w <= Self.largestHead.width, h <= Self.largestHead.height {
            if density > 2.05, h >= 0.25 {
                out.append((isFlat(b) ? .barRest : .filledHead, density > 2.6 ? 0.1 : 0.25))
            } else if density > 1.15, gap < 0.5 * size, h >= 0.45, h / w > 0.35 {
                out.append((.openHead, 0.12 + 0.2 * gap / size))
            }
            // Cabeça como um risco curto e grosso.
            if straight > 0.85, length < 1.7, h >= 0.25, h / w > 0.3 { out.append((.filledHead, 0.24)) }
        }
        // Risco curto e aberto: vira bandeirola se estiver na ponta de uma haste.
        if straight > 0.6, straight < 0.999, size > 0.6, size < 2.7, h > 0.4 * w, w > 0.25 { out.append((.flag, 0.26)) }
        if straight > 0.93 {
            if h > 1.5, w < 0.4 * h { out.append((.stem, 0.12 + 0.4 * w / h)) }
            if w > 0.6, h < 0.65 * w, abs(s.bow.depth) < 0.07 * w { out.append((.beam, w > 1.7 ? 0.14 : 0.28)) }
        }
        if w > 1.3, straight > 0.5, straight < 0.985 {
            let bow = s.bow
            if bow.oneSided, abs(bow.depth) > 0.12, abs(bow.depth) < 0.75 * w, h < 0.8 * w + 0.5 { out.append((.arc, 0.18)) }
        }
        if w > 2, let wedge = oneStrokeWedge(s) { out.append((wedge, 0.12)) }
        return out
    }

    private func oneStrokeWedge(_ s: InkStroke) -> InkSymbol? {
        let p = s.resampled(32)
        // O vértice é a ponta horizontal extrema, com as duas metades quase retas.
        guard let left = p.indices.min(by: { p[$0].x < p[$1].x }), let right = p.indices.max(by: { p[$0].x < p[$1].x }) else { return nil }
        for (corner, symbol) in [(left, InkSymbol.crescendo), (right, .diminuendo)] where corner > 6 && corner < 25 {
            let a = InkStroke(Array(p[...corner]))
            let b = InkStroke(Array(p[corner...]))
            guard a.straightness > 0.95, b.straightness > 0.95 else { continue }
            let open = abs(p[0].y - p[31].y)
            if open > 0.3, open < s.bounds.width * 0.8, abs(p[0].x - p[31].x) < 0.35 * s.bounds.width { return symbol }
        }
        return nil
    }

    private func twoLineWedge(_ s: [InkStroke]) -> InkSymbol? {
        guard s.allSatisfy({ $0.straightness > 0.95 && $0.bounds.width > 1.8 && $0.bounds.height < 0.5 * $0.bounds.width }) else { return nil }
        let ends = s.map { k in k.points.first!.x < k.points.last!.x ? (k.points.first!, k.points.last!) : (k.points.last!, k.points.first!) }
        let left = abs(ends[0].0.y - ends[1].0.y)
        let right = abs(ends[0].1.y - ends[1].1.y)
        guard abs(ends[0].0.x - ends[1].0.x) < 1.2, abs(ends[0].1.x - ends[1].1.x) < 1.2, max(left, right) > 0.4 else { return nil }
        if left < 0.45 * right { return .crescendo }
        if right < 0.45 * left { return .diminuendo }
        return nil
    }

    /// Nota escrita sem levantar a caneta: acha a haste dentro do traço e classifica o que sobra em cada ponta.
    private func composite(_ s: InkStroke, _ sources: [Int]) -> [InkUnit]? {
        guard s.bounds.height > 2.2, s.bounds.height < 9 else { return nil }
        let p = s.resampled(64)
        var run: Range<Int>?
        var start = 0
        // Maior trecho em que a caneta só sobe ou só desce, quase na vertical.
        for sign in [1.0, -1.0] {
            start = 0
            for i in 1..<p.count {
                let dy = (p[i].y - p[i - 1].y) * sign
                let dx = abs(p[i].x - p[i - 1].x)
                if dy <= 0 || dx > dy * 0.7 { start = i }
                if i - start > run?.count ?? 0 { run = start..<i }
            }
        }
        guard let run, run.count > 4 else { return nil }
        let stem = InkStroke(Array(p[run.lowerBound...run.upperBound]))
        guard stem.bounds.height > 1.7, stem.straightness > 0.96 else { return nil }
        var units = [InkUnit(.stem, [stem], sources: sources)]
        let stemX = stem.bounds.midX
        var heads = 0
        for (piece, atStart) in [(Array(p[...run.lowerBound]), true), (Array(p[run.upperBound...]), false)] {
            let k = InkStroke(piece)
            guard k.length > 0.5 else { continue }
            let joint = atStart ? stem.points.first! : stem.points.last!
            let goesUp = atStart ? stem.points.last!.y < joint.y : stem.points.first!.y < joint.y
            let options = geometric(k).filter { $0.0 == .filledHead || $0.0 == .openHead }
            if let head = options.min(by: { $0.1 < $1.1 })?.0, k.bounds.width < Self.largestHead.width, k.length > 1.1 || heads == 0 {
                // Haste para cima com a cabeça à direita é um bemol.
                if goesUp, k.bounds.midX > stemX + 0.25 { return nil }
                heads += 1
                units.append(InkUnit(head, [k], sources: sources))
            } else if k.straightness > 0.6, k.bounds.maxX > stemX + 0.4, k.length < 3 {
                units.append(InkUnit(.flag, [k], sources: sources))
            } else {
                return nil
            }
        }
        return heads == 1 || (heads == 0 && units.count == 2) ? units : nil
    }
}
