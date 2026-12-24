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

    private let net: SymbolNet
    private let hollowBias: CGFloat
    /// Quanto os traços foram ampliados antes de classificar.
    private var zoom: CGFloat = 1

    init(_ profile: InkProfile = InkProfile()) {
        templates = InkTemplates.builtIn.map { ($0.symbol, PointCloud($0.strokes), false) } + profile.templates.map { ($0.symbol, PointCloud($0.strokes), true) }
        net = profile.head.map(SymbolNet.shared.with) ?? .shared
        hollowBias = profile.hollow
    }

    private func hollowness(_ s: [InkStroke], _ b: CGRect) -> CGFloat { PautasCore.hollowness(s, b) - hollowBias }

    private struct Candidate {
        var cost: CGFloat
        var units: [InkUnit]
    }

    /// Custo de deixar um traço sem significado. Limita o quanto uma forma pode diferir do modelo.
    private static let unknownCost: CGFloat = 1
    /// Muita gente escreve cabeças com quase o dobro do espaço entre as linhas.
    private static let largestHead = CGSize(width: 2.9, height: 2.3)

    func classify(_ strokes: [InkStroke], allowDigitsOnStaff: Bool = true) -> (units: [InkUnit], unknown: [Int]) {
        let normal = divide(strokes, allowDigitsOnStaff: allowDigitsOnStaff)
        guard let (k, sure) = enlargement(strokes) else { return (normal.units, normal.unknown) }
        // As medidas da leitura supõem figuras do tamanho da pauta: quem escreve miúdo é lido ampliado.
        var near = self
        near.zoom = k
        let large = near.divide(strokes.map { $0.mapped { CGPoint(x: $0.x * k, y: $0.y * k) } }, allowDigitsOnStaff: allowDigitsOnStaff)
        guard large.cost < normal.cost + (sure ? 0.1 * CGFloat(strokes.count) : -0.4) else { return (normal.units, normal.unknown) }
        return (large.units.map { u in InkUnit(u.symbol, u.strokes.map { $0.mapped { CGPoint(x: $0.x / k, y: $0.y / k) } }, sources: u.sources) }, large.unknown)
    }

    /// Quanto ampliar, julgando pelas notas: uma volta pequena na ponta de um risco em pé e curto.
    private func enlargement(_ strokes: [InkStroke]) -> (scale: CGFloat, sure: Bool)? {
        var sizes: [CGFloat] = []
        for s in strokes {
            let b = s.bounds
            guard b.height > 0.8, b.height < 2.8, b.width < 0.4 * b.height, s.straightness > 0.93 else { continue }
            for h in strokes {
                let c = h.bounds
                guard c.width > 0.25, c.width < 1, c.height < 0.9, h.length / (c.width + c.height) > 1.15, b.midX > c.minX - 0.3, b.midX < c.maxX + 0.3,
                    min(abs(c.midY - b.minY), abs(c.midY - b.maxY)) < 0.3 * b.height
                else { continue }
                sizes.append((b.height / 3.4 + c.width / 1.2) / 2)
            }
        }
        let sure = !sizes.isEmpty
        if !sure {
            // Nota de um traço só: ampliado vira nota. Uma pausa também pode parecer uma, então a vantagem precisa ser clara.
            for s in strokes where s.bounds.height > 0.8 && s.bounds.height < 2.8 && composite(s, []) == nil {
                let k = 3.8 / s.bounds.height
                if composite(s.mapped { CGPoint(x: $0.x * k, y: $0.y * k) }, []) != nil { sizes.append(1 / k) }
            }
        }
        guard !sizes.isEmpty else { return nil }
        let size = sizes.sorted()[sizes.count / 2]
        return size < 0.8 ? (min(3.5, 1 / size), sure) : nil
    }

    private func divide(_ strokes: [InkStroke], allowDigitsOnStaff: Bool) -> (units: [InkUnit], unknown: [Int], cost: CGFloat) {
        let n = strokes.count
        guard n > 0 else { return ([], [], 0) }
        var best = Array(repeating: CGFloat.infinity, count: n + 1)
        var choice = Array(repeating: (start: 0, units: [InkUnit]?.none), count: n + 1)
        best[0] = 0
        let role = roles(strokes)
        // Nota inteira num traço só também não se junta com as vizinhas.
        let whole = strokes.indices.map { frame(strokes[$0], []) != nil || composite(strokes[$0], [])?.contains { $0.symbol == .filledHead } == true }
        for end in 1...n {
            for start in max(0, end - 5)..<end {
                let slice = Array(strokes[start..<end])
                if slice.count > 1, !isCompact(slice) { continue }
                // Haste e barra que já servem a uma nota não são pedaço de acidente, clave ou pausa.
                let fixed = slice.count == 1 ? role[start] : nil
                if slice.count > 1, (start..<end).contains(where: { role[$0] != nil || whole[$0] }) { continue }
                let c = fixed.map { Candidate(cost: 0.1, units: [InkUnit($0, slice, sources: [start])]) } ?? candidate(slice, first: start, digits: allowDigitsOnStaff)
                let cost = best[start] + (c?.cost ?? Self.unknownCost * CGFloat(end - start)) + 0.12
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
        return (units, unknown, best[n])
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
        let small = b.width < 2 && b.height < 1.4
        guard small || (b.width < Self.largestHead.width && b.height < Self.largestHead.height) else { return false }
        return s.allSatisfy { abs($0.bounds.midX - b.midX) < (small ? 0.3 : 0.2) * b.width && abs($0.bounds.midY - b.midY) < (small ? 0.35 : 0.2) * b.height }
    }

    /// Acha hastes ligadas a cabeças e barras ligadas a essas hastes, olhando todos os traços de uma vez.
    private func roles(_ strokes: [InkStroke]) -> [InkSymbol?] {
        var role = [InkSymbol?](repeating: nil, count: strokes.count)
        guard strokes.count > 1 else { return role }
        let heads = strokes.filter { k in geometric(k).contains { $0.0 == .filledHead || $0.0 == .openHead } && k.straightness < 0.85 }.map(\.bounds)
        for (i, k) in strokes.enumerated() where k.bounds.height > 2.3 && k.straightness > 0.96 && k.bounds.width < 0.35 * k.bounds.height {
            let b = k.bounds
            // A cabeça fica em uma das pontas: à esquerda da ponta de baixo ou à direita da de cima.
            if heads.contains(where: { h in
                b.midX > h.minX - 0.45 && b.midX < h.maxX + 0.45 && min(abs(b.maxY - h.midY), abs(b.minY - h.midY)) < 0.9
            }) { role[i] = .stem }
        }
        // Ponta livre de cada haste, e até onde uma barra pode cruzá-la.
        var tips = strokes.indices.filter { role[$0] == .stem }.map { i -> (x: CGFloat, y: ClosedRange<CGFloat>) in
            let s = strokes[i].bounds
            let up = heads.contains { h in s.midX > h.minX - 0.45 && s.midX < h.maxX + 0.45 && abs(s.maxY - h.midY) < 0.9 }
            return range(s, up: up)
        }
        func range(_ s: CGRect, up: Bool) -> (x: CGFloat, y: ClosedRange<CGFloat>) {
            (s.midX, up ? s.minY - 1.3...s.minY + 0.6 * s.height : s.maxY - 0.6 * s.height...s.maxY + 1.3)
        }
        for units in strokes.compactMap({ composite($0, []) }) {
            guard let stem = units.first(where: { $0.symbol == .stem }), let head = units.first(where: { $0.symbol == .filledHead }) else { continue }
            tips.append(range(stem.bounds, up: head.center.y > stem.center.y))
        }
        for (i, k) in strokes.enumerated() where role[i] == nil && k.bounds.width > 1 && k.straightness > 0.9 && k.bounds.height < 0.7 * k.bounds.width {
            let b = k.bounds
            if tips.count(where: { $0.x > b.minX - 0.7 && $0.x < b.maxX + 0.7 && $0.y.contains(b.midY) }) > 1 { role[i] = .beam }
        }
        return role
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
            if let units = frame(s[0], sources) { offer(0.1, units) } else if let units = composite(s[0], sources) { offer(0.16 + 0.04 * CGFloat(units.count), units) }
        }
        if s.count == 2, let wedge = twoLineWedge(s) { offer(0.3, [InkUnit(wedge, s, sources: sources)]) }
        // Duas passadas para encher a mesma cabeça.
        if s.count <= 4, s.count > 1, b.width > 0.5, isOneHead(s, b), s.reduce(0, { $0 + $1.length }) / (b.width + b.height) > 2 {
            offer(0.3, [InkUnit(isFlat(b) ? .barRest : hollowness(s, b) > 0.68 ? .openHead : .filledHead, s, sources: sources)])
        }

        guard max(b.width, b.height) > 0.55 else { return best }
        // Uma cabeça preenchida nunca é pedaço de clave, pausa ou número.
        let hasHead = s.count > 1 && s.contains { k in
            let b = k.bounds
            return b.width > 0.7 && b.height > 0.5 && b.height < Self.largestHead.height && b.width < Self.largestHead.width && k.length / (b.width + b.height) > 1.7 && hollowness([k], b) < 0.6
        }
        guard !hasHead else { return best }
        let cloud = PointCloud(s)
        let network = net.probabilities(s)
        var support: [InkSymbol: CGFloat] = [:]
        for (p, symbol) in zip(network, SymbolNet.symbols) { if let symbol { support[symbol] = CGFloat(p) } }

        // Se a cabeça é cheia ou vazia, quem sabe é a geometria: a rede confunde as duas quando sobra um furinho.
        let filled = s.count == 1 && geometric(s[0]).contains { $0.0 == .filledHead } || s.count > 1 && hollowness(s, b) < 0.6
        for (symbol, p) in support where p > 0.5 && !(symbol == .openHead && filled) && fits(symbol, b, s.count, digits: digits) { offer(0.06 + 0.9 * (1 - p), [InkUnit(symbol, s, sources: sources)]) }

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
        let y = b.midY / zoom
        let offStaff = y > 4.4 || y < -0.6
        if symbol.chordOnly { return false }
        if symbol.letter != nil { return offStaff }
        if symbol == .digit1 { return !offStaff && digits }
        if symbol.digit != nil { return offStaff || digits }
        switch symbol {
        case .gClef, .fClef, .cClef: return !offStaff && b.height > 2
        case .barRest: return !offStaff && b.height < 0.95
        case .commonTime, .cutTime: return !offStaff
        case .time22, .time24, .time34, .time44, .time38, .time68, .time98, .time128: return !offStaff && b.height > 2.5
        case .accent: return b.width < 2.4 && (y <= 0.8 || y >= 3.2)
        case .marcato, .upBow, .downBow, .fermata, .trill: return y <= 0.8 || y >= 3.2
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
            // Uma volta e meia já é encher a cabeça, mesmo sobrando um furinho no meio.
            // A primeira volta já tem a largura toda, ao contrário das curvas de uma letra.
            let spiral = abs(s.turns) > 1.42 && InkStroke(Array(s.resampled(40)[..<28])).bounds.width > 0.85 * w
            let hollow = spiral ? 0 : hollowness([s], b)
            if density > 1.45, h >= 0.25, hollow < 0.68 {
                out.append((isFlat(b) ? .barRest : .filledHead, density > 2.6 || spiral ? 0.1 : 0.25))
            } else if density > 1.15, hollow > 0.5, gap < 0.6 * size, h >= 0.4, h / w > 0.35 {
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

    /// Haste e barra sem levantar a caneta: ⊓, ⊔ ou só um canto.
    private func frame(_ s: InkStroke, _ sources: [Int]) -> [InkUnit]? {
        guard s.bounds.width > 1, s.bounds.height > 2.2 else { return nil }
        let p = s.resampled(64)
        // A barra vai do primeiro ao último trecho deitado.
        let flat = (0..<61).filter { abs(p[$0 + 3].x - p[$0].x) > abs(p[$0 + 3].y - p[$0].y) }
        guard let first = flat.first, let last = flat.last.map({ $0 + 3 }) else { return nil }
        let corners = (first > 3 ? [0] : []) + [first > 3 ? first + 1 : 0, last < 60 ? last - 1 : 63] + (last < 60 ? [63] : [])
        guard corners.count > 2 else { return nil }
        let pieces = zip(corners, corners.dropFirst()).map { InkStroke(Array(p[$0...$1])) }
        var units: [InkUnit] = []
        for k in pieces {
            guard k.straightness > 0.93 else { return nil }
            let b = k.bounds
            if b.height > 1.8, b.width < 0.35 * b.height {
                units.append(InkUnit(.stem, [k], sources: sources))
            } else if b.width > 1, b.height < 0.6 * b.width {
                units.append(InkUnit(.beam, [k], sources: sources))
            } else {
                return nil
            }
        }
        let shape = units.map(\.symbol)
        guard shape == [.stem, .beam, .stem] || shape == [.stem, .beam] || shape == [.beam, .stem] else { return nil }
        // A barra sai de uma ponta das hastes: as duas ficam do mesmo lado dela.
        let beam = units.first { $0.symbol == .beam }!
        let sides = units.filter { $0.symbol == .stem }.map { $0.center.y > beam.center.y }
        return Set(sides).count == 1 ? units : nil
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
