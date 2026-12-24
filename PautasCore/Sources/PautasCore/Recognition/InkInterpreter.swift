import Foundation

/// Resultado de interpretar um lote de traços sobre uma página.
public struct InkResult: Sendable {
    public var score: Score
    /// Traços sem interpretação, em coordenadas da página.
    public var leftover: [InkStroke]
    public var symbols: [InkSymbol]
    /// Notas e pausas criadas ou modificadas.
    public var touched: Set<UUID>
}

/// Junta as peças reconhecidas em música: cabeça + haste + bandeirola vira colcheia, e a posição decide altura e tempo.
public struct InkInterpreter: Sendable {
    let classifier: InkClassifier

    let chords: ChordReader

    public init(_ profile: InkProfile = InkProfile()) {
        classifier = InkClassifier(profile)
        chords = ChordReader(profile)
    }

    /// Os traços de `answers`, que devem estar em `strokes`, valem o que a pessoa disse.
    public func interpret(_ strokes: [InkStroke], score: Score, layout: ScoreLayout, page: Int, voice: Int, answers: [InkAnswer] = []) -> InkResult {
        var result = InkResult(score: score, leftover: [], symbols: [], touched: [])
        // Mudanças que renumeram compassos ficam para o fim, da direita para a esquerda.
        var structural: [(measure: Int, tick: Int, apply: (inout Score) -> Void)] = []
        var groups: [(key: [Int], hit: ScoreLayout.Hit, strokes: [InkStroke], answers: [InkAnswer])] = []
        for s in strokes where !s.points.isEmpty {
            // Os traços de uma resposta ficam juntos.
            let answer = answers.first { $0.strokes.contains(s) }
            let b = answer?.strokes.bounds ?? s.bounds
            guard let h = layout.hit(page: page, CGPoint(x: b.midX, y: b.midY)) else {
                result.leftover.append(s)
                continue
            }
            let key = [h.system, h.part, h.staff]
            let i = groups.firstIndex { $0.key == key } ?? groups.count
            if i == groups.count { groups.append((key, h, [], [])) }
            if let answer { if !groups[i].answers.contains(answer) { groups[i].answers.append(answer) } } else { groups[i].strokes.append(s) }
        }
        for g in groups {
            var job = StaffJob(
                result: result, layout: layout, page: page, system: layout.pages[page].systems[g.hit.system], hit: g.hit, voice: voice, classifier: classifier, chordReader: chords)
            job.run(g.strokes, g.answers)
            result = job.result
            structural += job.structural
        }
        for s in structural.sorted(by: { ($0.measure, $0.tick) > ($1.measure, $1.tick) }) { s.apply(&result.score) }
        result.score.dropBrokenTies()
        return result
    }
}

private struct StaffJob {
    var result: InkResult
    var structural: [(measure: Int, tick: Int, apply: (inout Score) -> Void)] = []

    private let layout: ScoreLayout
    private let page: Int
    private let part: Int
    private let staff: Int
    private let voice: Int
    private let sp: CGFloat
    private let top: CGFloat
    private let boxes: [MeasureBox]
    private let classifier: InkClassifier
    private let chordReader: ChordReader

    private struct WrittenClef {
        var x: CGFloat
        var clef: Clef
        var new: Bool
        var left: CGFloat = 0
        var measure: Int?
        var tick: Int?
    }
    /// Claves da pauta neste sistema, da esquerda para a direita, com as que acabaram de ser escritas.
    private var clefs: [WrittenClef]

    private struct Head {
        var step: Int
        var x: CGFloat
        var y: CGFloat
        var bounds: CGRect
        var alter: Int?
        var open = false
        /// Feita com um único risco reto.
        var slash = false
    }

    /// Evento na pauta, escrito agora ou já existente, em espaços de pauta.
    private struct Item {
        var id: UUID
        var isNew: Bool
        var measure: Int
        var voice: Int
        var x: CGFloat
        var heads: [Head]
        var event: Event
        var stem: CGRect?
        var tip: CGPoint?
        var flags = 0
        var dots = 0
        var isRest: Bool { heads.isEmpty }
        /// Só figuras de cabeça cheia recebem bandeirola. Numa nota nova, a bandeirola prova que a cabeça era cheia.
        var canBeam: Bool { tip != nil && (isNew || event.duration.value.rawValue >= 2) }
    }
    private var items: [Item] = []
    private var strokes: [InkStroke] = []
    private var original: [InkStroke] = []

    init(result: InkResult, layout: ScoreLayout, page: Int, system: SystemBox, hit: ScoreLayout.Hit, voice: Int, classifier: InkClassifier, chordReader: ChordReader) {
        self.chordReader = chordReader
        self.result = result
        self.layout = layout
        self.page = page
        self.voice = voice
        self.classifier = classifier
        part = hit.part
        staff = hit.staff
        sp = layout.space
        top = hit.staffTop
        let sp = layout.space
        let top = hit.staffTop
        boxes = system.measures.map { b in
            MeasureBox(
                index: b.index, x0: b.x0 / sp, x1: b.x1 / sp, contentX: b.contentX / sp, columns: b.columns.map { ($0.tick, $0.x / sp) },
                ticks: b.ticks)
        }
        func local(_ r: CGRect) -> CGRect { CGRect(x: r.minX / sp, y: (r.minY - top) / sp, width: r.width / sp, height: r.height / sp) }
        clefs = system.clefs.filter { $0.part == hit.part && $0.staff == hit.staff }.map {
            WrittenClef(x: $0.rect.midX / sp, clef: $0.clef, new: false, measure: $0.measure, tick: $0.tick)
        }
        items = system.events.filter { $0.location.part == hit.part && $0.location.staff == hit.staff }.map { e in
            let r = local(e.rect)
            let event = result.score[e.location]
            let heads = e.heads.map { h -> Head in
                let b = local(h.rect)
                return Head(step: h.step, x: b.midX, y: b.midY, bounds: b, open: event.duration.value.rawValue < 2)
            }
            return Item(
                id: e.id, isNew: false, measure: e.location.measure, voice: e.location.voice, x: heads.first?.x ?? r.midX, heads: heads, event: event,
                stem: e.stemTip == nil ? nil : r, tip: e.stemTip.map { CGPoint(x: $0.x / sp, y: ($0.y - top) / sp) })
        }
    }

    private func box(at x: CGFloat) -> MeasureBox { boxes.last { $0.x0 <= x } ?? boxes[0] }

    /// Fórmula e armadura valem da barra em diante: escritas no fim do compasso, são do seguinte.
    private func target(_ x: CGFloat, late: CGFloat) -> Int {
        let b = box(at: x)
        return b.index + (x > b.x0 + late * (b.x1 - b.x0) && b.index + 1 < result.score.measures.count ? 1 : 0)
    }

    private func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, p.x - r.maxX, 0), max(r.minY - p.y, p.y - r.maxY, 0))
    }

    mutating func run(_ all: [InkStroke], _ answers: [InkAnswer]) {
        var (chords, input) = readChords(all)
        let unanswered = input.map(local)
        original = input
        var known: [InkUnit] = []
        var figures: [(value: NoteValue, dots: Int, rest: Bool, sources: [Int])] = []
        for a in answers {
            let ink = a.strokes.map(local)
            if case .chord(let text) = a.meaning {
                chords.append(WrittenChord(x: ink.bounds.minX + min(0.6, ink.bounds.width / 2), text: text))
                continue
            }
            let sources = Array(original.count..<original.count + ink.count)
            original += a.strokes
            switch a.meaning {
            case .symbol(let s): known.append(InkUnit(s, ink, sources: sources))
            case .figure(let value, let dots, let rest): figures.append((value, dots, rest, sources))
            case .chord: break
            }
        }
        strokes = original.map(local)
        var units = classifier.classify(unanswered).units
        if units.contains(where: { $0.symbol.digit != nil && onStaff($0) }), timeSignature(units) == nil {
            units = classifier.classify(unanswered, allowDigitsOnStaff: false).units
        }
        separateDots(&units)
        units += known
        var used = Set<Int>()  // traços aproveitados
        func use(_ u: InkUnit) { used.formUnion(u.sources) }
        func of(_ s: InkSymbol...) -> [InkUnit] { units.filter { s.contains($0.symbol) } }

        // 1. Claves primeiro: mudam a leitura das alturas.
        for u in of(.gClef, .fClef, .cClef) {
            let clef: Clef =
                switch u.symbol {
                case .gClef: result.score.parts[part].instrument.clefs.contains(.treble8vb) ? .treble8vb : .treble
                case .fClef: .bass
                // O meio da clave de dó diz em que linha ela está.
                default: Clef(.c, line: 5 - Int(u.center.y.rounded()))
                }
            // Escrita sobre outra clave, toma o lugar dela.
            if let i = clefs.firstIndex(where: { !$0.new && abs($0.x - u.center.x) < 1.8 }) {
                clefs[i].clef = clef
                clefs[i].new = true
            } else {
                clefs.append(WrittenClef(x: u.center.x, clef: clef, new: true, left: u.bounds.minX))
                clefs.sort { $0.x < $1.x }
            }
            use(u)
        }

        // 2. Rabisco apaga o que cobre.
        for k in units.indices where units[k].symbol == .scribble {
            let u = units[k]
            let area = u.bounds.insetBy(dx: 0.1, dy: 0.1)
            let hit = items.filter { i in i.isRest ? area.intersects(restBounds(i)) : i.heads.contains { area.intersects($0.bounds.insetBy(dx: 0.25, dy: 0.15)) } }
            let small = u.bounds.width < 2.9 && u.bounds.height < 2.3
            // Sobre um sinal e sem alcançar o centro de uma nota, só o sinal some.
            if !hit.contains(where: { i in i.isRest || i.heads.contains { area.contains(CGPoint(x: $0.x, y: $0.y)) } }) {
                let covered = CGRect(x: area.minX * sp, y: area.minY * sp + top, width: area.width * sp, height: area.height * sp)
                let symbols = layout.symbols(page: page, in: covered, lines: !small)
                if !symbols.isEmpty {
                    for s in symbols {
                        switch s {
                        case .time(let m): structural.append((m, -1, { $0.erase(s) }))
                        case .barline(let m): structural.append((m, Int.max, { $0.erase(s) }))
                        default: result.score.erase(s)
                        }
                    }
                    refreshItems()
                    use(u)
                    continue
                }
            }
            guard !hit.isEmpty else {
                // Sem nada embaixo e do tamanho de uma cabeça, é uma cabeça preenchida em ziguezague.
                if small { units[k].symbol = .filledHead }
                continue
            }
            result.score.delete(Set(hit.map(\.id)))
            refreshItems()
            use(u)
        }

        // 3. Cabeças e hastes viram notas.
        var notes: [Item] = []
        let stems = of(.stem)
        let heads = units.filter { u in
            if u.symbol == .filledHead || u.symbol == .openHead { return true }
            guard u.symbol == .barRest || (u.symbol == .beam && u.bounds.width < 1.8) else { return false }
            // Bloco achatado ou risco curto só é cabeça se tocar a base de uma haste.
            let isBeam = u.symbol == .beam
            return stems.contains { s in
                touches(s, u.bounds) && (!isBeam || !units.contains { ($0.symbol == .filledHead || $0.symbol == .openHead) && touches(s, $0.bounds) })
            } || (u.symbol == .barRest && !(u.center.y > 0.4 && u.center.y < 2.8))
        }
        let headSources = Set(heads.flatMap(\.sources))
        var free = heads.map(head)
        var bars: [CGFloat] = []
        let owned = claim(stems, free)
        var taken = Set<Int>()
        for (k, s) in stems.enumerated() {
            var attached = owned[k]
            // Risco na ponta oposta à cabeça é bandeirola, não outra cabeça.
            var strayFlags: [Int] = []
            if let anchor = attached.first(where: { !free[$0].slash }) {
                strayFlags = attached.filter { free[$0].slash && abs(free[$0].y - free[anchor].y) > 0.6 * s.bounds.height }
                attached.removeAll { strayFlags.contains($0) }
            }
            if !attached.isEmpty {
                var item = newItem(attached.map { free[$0] })
                item.stem = s.bounds
                let up = item.heads.reduce(0) { $0 + $1.y } / CGFloat(item.heads.count) > s.center.y
                item.tip = CGPoint(x: s.center.x, y: up ? s.bounds.minY : s.bounds.maxY)
                item.flags = strayFlags.count
                notes.append(item)
                taken.formUnion(attached + strayFlags)
                use(s)
            } else if let i = items.firstIndex(where: { $0.heads.contains { touches(s, $0.bounds) } }) {
                // Haste acrescentada a uma nota já convertida: semibreve vira mínima.
                if items[i].event.duration.value == .whole { change(items[i].id) { $0.duration.value = .half } }
                use(s)
            } else if s.bounds.minY < 1, s.bounds.maxY > 3, s.bounds.height < 7 {
                bars.append(s.center.x)
                use(s)
            }
        }
        free = free.indices.filter { !taken.contains($0) }.map { free[$0] }
        for h in free {
            if let i = notes.firstIndex(where: { n in abs(n.x - h.x) < 0.8 }) { notes[i].heads.append(h) } else { notes.append(newItem([h])) }
        }
        used.formUnion(headSources)

        // 4. Pausas.
        for u in of(.quarterRest, .eighthRest, .sixteenthRest, .thirtySecondRest, .barRest) where !used.isSuperset(of: u.sources) {
            let value: NoteValue =
                switch u.symbol {
                case .quarterRest: .quarter
                case .eighthRest: .eighth
                case .sixteenthRest: .sixteenth
                case .thirtySecondRest: .thirtySecond
                default: u.center.y < 1.55 ? .whole : .half
                }
            use(u)
            let measure = box(at: u.center.x).index
            // Pausa de compasso em compasso vazio já é o que está escrito.
            if value == .whole, result.score.parts[part].staves[staff][measure].voices[voice].isEmpty { continue }
            var item = newItem([])
            item.x = u.center.x
            item.measure = measure
            item.event.duration.value = value
            notes.append(item)
        }

        for f in figures {
            let ink = f.sources.map { strokes[$0] }
            used.formUnion(f.sources)
            let center = CGPoint(x: ink.bounds.midX, y: ink.bounds.midY)
            if f.rest, f.value == .whole, f.dots == 0, result.score.parts[part].staves[staff][box(at: center.x).index].voices[voice].isEmpty { continue }
            var item = newItem([])
            if f.rest {
                item.x = center.x
                item.measure = box(at: center.x).index
                item.event.duration.value = f.value
            } else {
                item = newItem(classifier.heads(ink, f.value).map { r in
                    head(InkUnit(f.value.rawValue < 2 ? .openHead : .filledHead, [InkStroke([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)])], sources: []))
                })
                item.stem = f.value == .whole ? nil : ink.bounds
                item.flags = max(0, f.value.rawValue - 2)
            }
            item.dots = f.dots
            notes.append(item)
        }

        items += notes

        // 5. Bandeirolas e barras de ligação.
        for u in of(.flag) {
            guard let i = nearestTip(u) else { continue }
            items[i].flags += 1
            use(u)
        }
        // Duas barras quase paralelas sobre as mesmas hastes não são um regulador.
        for k in units.indices.reversed() where units[k].strokes.count == 2 && [.crescendo, .diminuendo].contains(units[k].symbol) {
            let lines = zip(units[k].strokes, units[k].sources).map { InkUnit(.beam, [$0], sources: [$1]) }
            guard lines.allSatisfy({ l in items.filter { $0.canBeam && beam(l, covers: $0) }.count > 1 }) else { continue }
            units.replaceSubrange(k...k, with: lines)
        }
        for u in of(.beam) where !heads.contains(where: { $0.bounds == u.bounds }) {
            let covered = items.indices.filter { i in items[i].canBeam && beam(u, covers: items[i]) }
            if covered.count > 1 || (covered.count == 1 && u.bounds.width < 3.5) {
                for i in covered { items[i].flags += 1 }
                use(u)
            } else if u.bounds.width < 2, let i = items.firstIndex(where: { i in i.heads.contains { isBeside(u.center, $0) } }) {
                items[i].event.toggle(.tenuto)
                use(u)
            }
        }

        // 6. Armadura e acidentes.
        if let key = keySignature(of(.sharp, .flat)) {
            let m = target(key.x, late: 0.7)
            let transposition = result.score.transposition(part: part).semitones
            result.score.setKey(KeySignature(key.fifths).written(forTransposition: -transposition), at: m)
            key.units.forEach(use)
        }
        for u in of(.sharp, .flat, .natural, .doubleSharp) where !used.isSuperset(of: u.sources) {
            let y = u.symbol == .flat ? u.bounds.maxY - 0.55 : u.center.y
            var best: (d: CGFloat, item: Int, head: Int)?
            for (i, item) in items.enumerated() {
                for (h, head) in item.heads.enumerated() {
                    let dx = head.x - u.center.x
                    let dy = abs(head.y - y)
                    guard dx > 0.3, dx < 3.8, dy < 1.1 else { continue }
                    let d = dx + 2.5 * dy
                    if d < best?.d ?? .infinity { best = (d, i, h) }
                }
            }
            guard let best else { continue }
            let old = items[best.item].heads[best.head].alter
            items[best.item].heads[best.head].alter =
                switch u.symbol {
                case .sharp: 1
                case .flat: old == -1 ? -2 : -1
                case .doubleSharp: 2
                default: 0
                }
            use(u)
        }

        // 7. Pontos: de repetição, de aumento ou staccato.
        var repeats: [(x: CGFloat, left: Bool)] = []
        for u in of(.dot) {
            let c = u.center
            var best: (d: CGFloat, item: Int, augmentation: Bool)?
            for (i, item) in items.enumerated() {
                if item.isRest {
                    let dx = c.x - item.x
                    if dx > 0.4, dx < 2, c.y > 0.5, c.y < 3, dx < best?.d ?? .infinity { best = (dx, i, true) }
                }
                for h in item.heads {
                    let dx = c.x - h.bounds.maxX
                    if dx > -0.15, dx < 1.6, abs(c.y - h.y) < 0.85 {
                        let d = max(0, dx) + abs(c.y - h.y)
                        if d < best?.d ?? .infinity { best = (d, i, true) }
                    } else if isBeside(c, h) {
                        let d = abs(c.y - h.y)
                        if d < best?.d ?? .infinity { best = (d, i, false) }
                    }
                }
            }
            let edges = bars + boxes.map(\.x1) + [boxes[0].x0]
            if let bar = edges.min(by: { abs($0 - c.x) < abs($1 - c.x) }), abs(bar - c.x) < 1.6, c.y > 0.9, c.y < 3.1, best.map({ $0.d > 0.8 }) ?? true {
                repeats.append((bar, c.x < bar))
                use(u)
            } else if let best {
                if best.augmentation { items[best.item].dots += 1 } else { items[best.item].event.toggle(.staccato) }
                use(u)
            }
        }

        // 8. Marcas junto às notas.
        let marks: [InkSymbol: Mark] = [
            .accent: .accent, .marcato: .marcato, .fermata: .fermata, .trill: .trill, .upBow: .upBow, .downBow: .downBow,
        ]
        for u in units {
            guard let mark = marks[u.symbol], let i = nearest(u.center.x, within: 1.8) else { continue }
            items[i].event.toggle(mark)
            use(u)
        }

        // 9. Dinâmicas por extenso: p, mf, sfz...
        let letters = units.filter { $0.symbol.letter != nil }.sorted { $0.bounds.minX < $1.bounds.minX }
        var word: [InkUnit] = []
        for u in letters + [nil] as [InkUnit?] {
            if let u, let last = word.last, u.bounds.minX - last.bounds.maxX < 1.4 {
                word.append(u)
                continue
            }
            let text = String(word.compactMap(\.symbol.letter))
            if let d = Dynamic(rawValue: text), let i = nearest(word.map(\.center.x).reduce(0, +) / CGFloat(word.count), within: 6) {
                items[i].event.dynamic = d
                word.forEach(use)
            }
            word = u.map { [$0] } ?? []
        }

        // 10. Ligaduras e reguladores entre eventos.
        var spans: [(from: UUID, to: UUID, symbol: InkSymbol)] = []
        for u in of(.arc, .crescendo, .diminuendo) {
            let isArc = u.symbol == .arc
            guard let a = nearest(u.bounds.minX, within: isArc ? 2.2 : 5, notes: isArc), var b = nearest(u.bounds.maxX, within: isArc ? 2.2 : 5, notes: isArc)
            else { continue }
            if a == b, !isArc { b = items.indices.filter { items[$0].x > items[a].x }.min { items[$0].x < items[$1].x } ?? a }
            guard items[a].x < items[b].x else { continue }
            spans.append((items[a].id, items[b].id, u.symbol))
            use(u)
        }

        let ids = commit()
        placeClefs(ids)
        placeChords(chords, ids)
        for s in spans {
            guard let from = ids[s.from], let to = ids[s.to], let a = result.score.location(of: from), let b = result.score.location(of: to) else { continue }
            if s.symbol != .arc {
                result.score[a].hairpin = Hairpin(crescendo: s.symbol == .crescendo, to: to)
            } else if result.score.next(after: a) == b, !Set(result.score[a].notes.map(\.pitch)).isDisjoint(with: result.score[b].notes.map(\.pitch)) {
                let shared = result.score[b].notes.map(\.pitch)
                for i in result.score[a].notes.indices where shared.contains(result.score[a].notes[i].pitch) { result.score[a].notes[i].tied = true }
            } else {
                result.score[a].slurTo = to
            }
            result.touched.insert(from)
        }

        // 11. Número fora da pauta: quiáltera sobre as notas centradas nele.
        for u in units where u.symbol.digit != nil && !onStaff(u) {
            if tuplet(u, ids) { use(u) }
        }

        // 12. Fórmula de compasso e barras.
        if let (time, parts) = timeSignature(units) {
            let m = target(parts[0].center.x, late: 0.7)
            structural.append((m, -1, { $0.setTime(time, at: m) }))
            parts.forEach(use)
        }
        addBars(bars, repeats)

        result.symbols += units.filter { used.isSuperset(of: $0.sources) }.map(\.symbol)
        // Traço que só foi aproveitado em parte também conta como usado.
        result.leftover += original.indices.filter { !used.contains($0) }.map { original[$0] }
    }

    private func local(_ s: InkStroke) -> InkStroke { s.mapped { CGPoint(x: $0.x / sp, y: ($0.y - top) / sp) } }

    // MARK: Cifras

    private struct WrittenChord {
        var x: CGFloat
        var text: String
        /// Já existia e ganhou uma continuação.
        var place: (measure: Int, tick: Int)?
    }

    /// Separa os traços que formam cifras acima da pauta. O resto segue como música.
    private func readChords(_ all: [InkStroke]) -> (chords: [WrittenChord], rest: [InkStroke]) {
        let ink = all.map(local)
        let above = ink.indices.filter { i in
            let b = ink[i].bounds
            return b.maxY < 0.5 && b.midY < -0.7
        }
        // Peças de uma cifra ficam mais juntas que duas cifras.
        var groups: [[Int]] = []
        for i in above.sorted(by: { ink[$0].bounds.minX < ink[$1].bounds.minX }) {
            let b = ink[i].bounds
            if let last = groups.last {
                let box = last.map { ink[$0] }.bounds
                if b.minX - box.maxX < max(0.9, 0.55 * box.height), b.minY < box.maxY + 0.5, b.maxY > box.minY - 0.5 {
                    groups[groups.count - 1].append(i)
                    continue
                }
            }
            groups.append([i])
        }
        var chords: [WrittenChord] = []
        var used = Set<Int>()
        func read(_ g: [Int]) {
            let s = g.sorted().map { ink[$0] }
            if s.contains(where: { k in classifier.classify([k]).units.first?.symbol == .scribble }) { return }
            if let r = chordReader.read(s), r.confidence > 0.3 {
                chords.append(WrittenChord(x: s.bounds.minX + min(0.6, s.bounds.width / 2), text: r.text))
                used.formUnion(g)
            } else if let longer = continuation(s) {
                chords.append(longer)
                used.formUnion(g)
            } else if let cut = g.indices.dropFirst().max(by: { gap(g, $0) < gap(g, $1) }), gap(g, cut) > 0.3 {
                // Duas cifras próximas.
                read(Array(g[..<cut]))
                read(Array(g[cut...]))
            }
        }
        func gap(_ g: [Int], _ i: Int) -> CGFloat { ink[g[i]].bounds.minX - g[..<i].map { ink[$0] }.bounds.maxX }
        groups.forEach(read)
        return (chords, all.indices.filter { !used.contains($0) }.map { all[$0] })
    }

    /// "Am" já escrito e, depois de uma pausa, um "7" ao lado.
    private func continuation(_ s: [InkStroke]) -> WrittenChord? {
        let b = s.bounds
        for item in layout.pages[page].items {
            guard case .chord(part, staff, let measure, let tick) = item.symbol else { continue }
            let r = item.op.bounds(layout.space)
            let box = CGRect(x: r.minX / sp, y: (r.minY - top) / sp, width: r.width / sp, height: r.height / sp)
            guard b.midX > box.maxX, b.minX - box.maxX < 1.6, b.minY < box.maxY + 0.5, b.maxY > box.minY - 0.5,
                let old = result.score.parts[part].staves[staff][measure].chords?.first(where: { $0.tick == tick })?.text
            else { continue }
            // Não se sabe mais o tamanho da letra que veio antes.
            let options = [1.6, 2.5, b.height / 0.8].compactMap { chordReader.read(s, after: old, height: $0) }
            if let best = options.max(by: { $0.confidence < $1.confidence }), best.confidence > 0.4 {
                return WrittenChord(x: b.minX, text: best.text, place: (measure, tick))
            }
        }
        return nil
    }

    /// Cada cifra vale a partir da nota embaixo dela, ou do tempo mais próximo onde não há nota.
    private mutating func placeChords(_ chords: [WrittenChord], _ ids: [UUID: UUID]) {
        var taken: [Int: [Int: CGFloat]] = [:]
        for c in chords.sorted(by: { $0.x < $1.x }) {
            if let (m, tick) = c.place {
                result.score.setChord(c.text, part: part, staff: staff, measure: m, tick: tick)
                continue
            }
            let b = box(at: c.x)
            let measure = result.score.parts[part].staves[staff][b.index]
            let capacity = result.score.capacity(at: b.index)
            let beat = result.score.time(at: b.index).beatTicks
            var known: [Int: CGFloat] = [:]
            for voice in measure.voices {
                var t = 0
                for e in voice {
                    if let x = items.first(where: { $0.id == e.id || ids[$0.id] == e.id })?.x { known[t] = x }
                    t += e.ticks
                }
            }
            let onsets = Set(known.keys)
            // As colunas só valem se nada mudou neste compasso.
            if !items.contains(where: { $0.isNew && $0.measure == b.index }) { for k in b.columns where known[k.tick] == nil { known[k.tick] = k.x + 0.6 } }
            if known[0] == nil { known[0] = min(b.contentX + 1.4, known.values.min() ?? .infinity) }
            known[max(capacity, (known.keys.max() ?? 0) + 1)] = b.x1
            let marks = known.sorted { $0.key < $1.key }
            func x(_ t: Int) -> CGFloat {
                let i = max(1, marks.firstIndex { $0.key >= t } ?? marks.count - 1)
                let (a, z) = (marks[i - 1], marks[i])
                return a.value + (z.value - a.value) * CGFloat(t - a.key) / CGFloat(z.key - a.key)
            }
            // As cifras do compasso seguem a ordem em que aparecem no papel, sem limite de quantas cabem.
            let written = taken[b.index] ?? [:]
            var others = written
            for old in measure.chords ?? [] where others[old.tick] == nil { others[old.tick] = x(old.tick) }
            // Por cima de uma que já existia, toma o lugar dela.
            var tick = others.filter { written[$0.key] == nil && abs($0.value - c.x) < 1.2 }.min { abs($0.value - c.x) < abs($1.value - c.x) }?.key
            if tick == nil {
                let after = others.filter { $0.value <= c.x }.keys.max() ?? -1
                let before = others.filter { $0.value > c.x }.keys.min() ?? capacity
                var options = onsets.union(stride(from: 0, to: capacity, by: beat)).filter { $0 > after && $0 < before }
                var step = beat
                while options.isEmpty, step > 1 {
                    step /= 2
                    options = Set(stride(from: 0, to: capacity, by: step)).filter { $0 > after && $0 < before }
                }
                tick = options.min(by: { p, q in
                    // Na dúvida, em cima da nota.
                    let (dp, dq) = (abs(x(p) - c.x) + (onsets.contains(p) ? 0 : 0.6), abs(x(q) - c.x) + (onsets.contains(q) ? 0 : 0.6))
                    return (dp, p) < (dq, q)
                })
            }
            guard let tick else { continue }
            taken[b.index, default: [:]][tick] = c.x
            result.score.setChord(c.text, part: part, staff: staff, measure: b.index, tick: tick)
        }
    }

    /// Relê os eventos depois de apagar, para não gravar de volta o que saiu.
    private mutating func refreshItems() {
        items = items.compactMap { i in
            guard let l = result.score.location(of: i.id) else { return nil }
            var i = i
            i.event = result.score[l]
            return i
        }
    }

    /// Grava as claves novas no instante em que foram escritas, contando as notas que entraram junto.
    private mutating func placeClefs(_ ids: [UUID: UUID]) {
        for c in clefs where c.new {
            if let tick = c.tick, let measure = c.measure {
                result.score.setClef(c.clef, part: part, staff: staff, measure: measure, tick: tick)
                continue
            }
            let b = box(at: c.x)
            let capacity = result.score.capacity(at: b.index)
            let voices = result.score.parts[part].staves[staff][b.index].voices.filter { !$0.isEmpty }
            // Primeiro evento à direita da clave, em qualquer voz.
            var after: [Int] = []
            var ends: [Int] = []
            for voice in voices {
                var t = 0
                for e in voice {
                    if let x = items.first(where: { $0.id == e.id || ids[$0.id] == e.id })?.x, x > c.x {
                        after.append(t)
                        break
                    }
                    t += e.ticks
                }
                ends.append(t)
            }
            var tick = after.min() ?? ends.max() ?? 0
            if voices.isEmpty, c.left > b.contentX + 2.5 {
                // Compasso vazio: vale o tempo mais próximo. Encostada na barra, é do começo.
                let beat = result.score.time(at: b.index).beatTicks
                tick = Int((Double((c.left - b.contentX) / max(0.1, b.x1 - b.contentX)) * Double(capacity) / Double(beat)).rounded()) * beat
            }
            if tick < capacity {
                result.score.setClef(c.clef, part: part, staff: staff, measure: b.index, tick: tick)
            } else if b.index + 1 < result.score.measures.count {
                result.score.setClef(c.clef, part: part, staff: staff, measure: b.index + 1)
            }
        }
    }

    /// Dois ou mais acidentes na ordem de uma armadura, escritos lado a lado.
    private func keySignature(_ units: [InkUnit]) -> (fifths: Int, x: CGFloat, units: [InkUnit])? {
        for symbol in [InkSymbol.sharp, .flat] {
            let row = units.filter { $0.symbol == symbol }.sorted { $0.center.x < $1.center.x }
            guard (2...7).contains(row.count), zip(row, row.dropFirst()).allSatisfy({ (0.45...2.2).contains($1.center.x - $0.center.x) }) else { continue }
            let clef = clefs.last { $0.x < row[0].center.x }?.clef ?? .treble
            let fits = zip(row, clef.keyPositions(sharps: symbol == .sharp)).allSatisfy { u, position in
                let y = symbol == .flat ? u.bounds.maxY - 0.55 : u.center.y
                return abs(y - CGFloat(8 - position) / 2) < 0.85
            }
            guard fits else { continue }
            // Dois acidentes podem ser de um acorde: aí cada um tem a sua nota ao lado.
            let end = row.last!.center.x
            let own = row.count { u in items.contains { $0.x > end && $0.x < end + 3.8 && $0.heads.contains { abs($0.y - u.center.y) < 0.9 } } }
            if own == row.count { continue }
            return (symbol == .sharp ? row.count : -row.count, row[0].center.x, row)
        }
        return nil
    }

    /// Decide de qual haste é cada cabeça. Com notas juntas, uma haste encosta em duas cabeças, e a certa é a que fica
    /// na ponta dela: à esquerda da ponta de baixo ou à direita da de cima.
    private func claim(_ stems: [InkUnit], _ heads: [Head]) -> [[Int]] {
        var owned = [[Int]](repeating: [], count: stems.count)
        var pairs: [(cost: CGFloat, stem: Int, head: Int)] = []
        for (k, s) in stems.enumerated() {
            for (i, h) in heads.enumerated() where touches(s, h.bounds) {
                let x = s.center.x
                let up = abs(s.bounds.maxY - h.y)
                let down = abs(s.bounds.minY - h.y)
                let costs = [abs(x - h.bounds.maxX) + 0.6 * up, abs(x - h.bounds.minX) + 0.6 * down, abs(x - h.x) + 0.6 * min(up, down) + 0.3]
                pairs.append((costs.min()! + (h.slash ? 0.6 : 0), k, i))
            }
        }
        var free = Set(heads.indices)
        for p in pairs.sorted(by: { $0.cost < $1.cost }) where owned[p.stem].isEmpty && free.contains(p.head) {
            owned[p.stem] = [p.head]
            free.remove(p.head)
        }
        // As outras cabeças de um acorde ficam alinhadas com a primeira. Uma segunda fica ao lado dela.
        let first = owned
        for i in free.sorted() {
            let h = heads[i]
            let options = stems.indices.filter { k in
                guard let a = first[k].first.map({ heads[$0] }), touches(stems[k], h.bounds) else { return false }
                return abs(h.x - a.x) < 0.8 || (abs(h.x - a.x) < 1.4 && abs(h.y - a.y) < 0.75) || h.slash
            }
            if let k = options.min(by: { abs(heads[first[$0][0]].x - h.x) < abs(heads[first[$1][0]].x - h.x) }) { owned[k].append(i) }
        }
        return owned
    }

    /// Um borrão pequeno é ponto quando acompanha uma cabeça maior, e cabeça quando é o que a haste tem.
    private func separateDots(_ units: inout [InkUnit]) {
        func size(_ r: CGRect) -> CGFloat { max(r.width, r.height) }
        let blobs = units.indices.filter { [.filledHead, .openHead, .dot].contains(units[$0].symbol) }
        let heads = blobs.map { units[$0].bounds } + items.flatMap { $0.heads.map(\.bounds) }
        let stems = units.filter { $0.symbol == .stem }
        // Quem é a cabeça principal de alguma haste não é ponto, por menor que seja.
        let main = Set(claim(stems, blobs.map { head(units[$0]) }).compactMap(\.first).map { blobs[$0] })
        for i in blobs where size(units[i].bounds) < 0.85 {
            let b = units[i].bounds
            let larger = heads.filter { size($0) > 1.35 * size(b) }
            let follows = larger.contains { h in b.midX - h.maxX > -0.15 && b.midX - h.maxX < 1.6 && abs(b.midY - h.midY) < 0.85 }
            if units[i].symbol == .dot {
                let owned = stems.contains { s in touches(s, b) && !larger.contains { touches(s, $0) } }
                if size(b) > 0.4, !follows, owned { units[i].symbol = .filledHead }
            } else if follows, !main.contains(i) {
                units[i].symbol = .dot
            }
        }
    }

    // MARK: Relações espaciais

    private func onStaff(_ u: InkUnit) -> Bool { u.center.y > -0.6 && u.center.y < 4.4 }

    private func restBounds(_ i: Item) -> CGRect { CGRect(x: i.x - 0.6, y: 1, width: 1.2, height: 2) }

    private func touches(_ stem: InkUnit, _ head: CGRect) -> Bool {
        let x = stem.center.x
        return x > head.minX - 0.55 && x < head.maxX + 0.55 && head.midY > stem.bounds.minY - 0.8 && head.midY < stem.bounds.maxY + 0.8
    }

    private func isBeside(_ p: CGPoint, _ h: Head) -> Bool { abs(p.x - h.x) < 0.95 && abs(p.y - h.y) >= 0.7 && abs(p.y - h.y) < 3 }

    private func nearest(_ x: CGFloat, within limit: CGFloat, notes: Bool = false) -> Int? {
        items.indices.filter { abs(items[$0].x - x) < limit && !(notes && items[$0].isRest) }
            .min { abs(items[$0].x - x) + (items[$0].voice == voice ? 0 : 0.3) < abs(items[$1].x - x) + (items[$1].voice == voice ? 0 : 0.3) }
    }

    private func nearestTip(_ u: InkUnit) -> Int? {
        var best: (d: CGFloat, i: Int)?
        for (i, item) in items.enumerated() where item.canBeam {
            let tip = item.tip!
            let headY = item.heads[0].y
            // A segunda bandeirola sai um pouco abaixo da ponta.
            let toward: CGFloat = headY > tip.y ? 1 : -1
            let d = [0, 0.8, 1.6].map { distance(CGPoint(x: tip.x, y: tip.y + toward * $0), u.bounds) + 0.1 * $0 }.min()!
            if d < best?.d ?? 0.9 { best = (d, i) }
        }
        return best?.i
    }

    private func beam(_ u: InkUnit, covers item: Item) -> Bool {
        let tip = item.tip!
        guard tip.x > u.bounds.minX - 0.8, tip.x < u.bounds.maxX + 0.8, let a = u.strokes[0].points.first, let b = u.strokes[0].points.last else { return false }
        let t = max(0, min(1, (tip.x - a.x) / (abs(b.x - a.x) < 0.01 ? 0.01 : b.x - a.x)))
        let y = a.y + (b.y - a.y) * t
        let inward = item.heads[0].y > tip.y ? y - tip.y : tip.y - y
        // Até a metade da haste, para aceitar segunda e terceira barras.
        let reach = max(1.2, abs(item.heads[0].y - tip.y) * 0.6)
        return inward > -1.8 && inward < reach
    }

    // MARK: Montagem

    private func head(_ u: InkUnit) -> Head {
        let clef = clefs.last { $0.x < u.center.x }?.clef ?? result.score.clef(part: part, staff: staff, measure: box(at: u.center.x).index)
        let position = Int((8 - 2 * u.center.y).rounded())
        return Head(step: clef.bottomLineStep + position, x: u.center.x, y: u.center.y, bounds: u.bounds, open: u.symbol == .openHead,
            slash: u.strokes.count == 1 && u.strokes[0].straightness > 0.85)
    }

    private func newItem(_ heads: [Head]) -> Item {
        let event = Event(Duration(.quarter))
        let x = heads.first?.x ?? 0
        return Item(id: event.id, isNew: true, measure: box(at: x).index, voice: voice, x: x, heads: heads, event: event)
    }

    private mutating func change(_ id: UUID, _ f: (inout Event) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        f(&items[i].event)
    }

    /// Figura que passou um pouco da barra por falta de espaço: volta para o compasso anterior, se ainda couber nele.
    private func overflowed(_ item: Item, ticks: Int) -> Int? {
        guard let i = boxes.firstIndex(where: { $0.index == item.measure }), i > 0 else { return nil }
        let past = item.x - boxes[i].x0
        let m = boxes[i - 1].index
        let used = result.score.parts[part].staves[staff][m].voices[voice].reduce(0) { $0 + $1.ticks }
        guard past < 3, used > 0, used + ticks <= result.score.capacity(at: m) else { return nil }
        // Quase em cima da barra, ou logo depois de outra figura escrita agora do lado de lá.
        let previous = items.filter { $0.isNew && $0.x < item.x }.max { $0.x < $1.x }
        return past < 0.9 || (previous?.measure == m && item.x - previous!.x < 3.4) ? m : nil
    }

    /// Grava tudo na partitura. Devolve o id final de cada item, já que uma nota nova pode ter entrado em um acorde.
    private mutating func commit() -> [UUID: UUID] {
        var ids: [UUID: UUID] = [:]
        for i in items where !i.isNew {
            ids[i.id] = i.id
            guard let l = result.score.location(of: i.id) else { continue }
            var e = i.event
            let value = e.duration.value.rawValue + i.flags
            e.duration.value = NoteValue(rawValue: min(6, value))!
            e.duration.dots = min(2, e.duration.dots + i.dots)
            for h in i.heads {
                if let a = h.alter, let n = e.notes.firstIndex(where: { $0.pitch.step == h.step }) { e.notes[n].pitch.alter = a }
            }
            if e != result.score[l] {
                result.score[l] = e
                result.touched.insert(e.id)
            }
        }

        var pending: [(id: UUID, step: Int)] = []  // notas sem acidente escrito
        for item in items.filter(\.isNew).sorted(by: { $0.x < $1.x }) {
            var e = item.event
            if !item.isRest {
                // Cabeças do mesmo acorde têm o mesmo preenchimento: vale a maioria.
                let open = item.flags == 0 && item.heads.count(where: \.open) * 2 > item.heads.count
                let base = open ? (item.stem == nil ? 0 : 1) : 2 + item.flags
                e.duration.value = NoteValue(rawValue: min(6, base))!
                e.notes = Event(e.duration, item.heads.map { Note(Pitch(step: $0.step, alter: $0.alter ?? 0)) }).notes
            }
            e.duration.dots = min(2, item.dots)

            var item = item
            if let m = overflowed(item, ticks: e.ticks) {
                item.measure = m
                if let k = items.firstIndex(where: { $0.id == item.id }) { items[k].measure = m }
            }
            var list = result.score.parts[part].staves[staff][item.measure].voices[voice]
            // Posição na página de cada evento já no compasso.
            func x(_ id: UUID) -> CGFloat { items.first { $0.id == id || ids[$0.id] == id }?.x ?? 0 }
            var target = e.id
            // Duas hastes escritas agora, mesmo bem juntas, são duas notas.
            func near(_ id: UUID) -> Bool {
                let other = items.first { $0.id == id || ids[$0.id] == id }
                let apart = item.stem != nil && other?.isNew == true && other?.stem != nil
                return abs(x(id) - item.x) < (apart ? 0.5 : 1)
            }
            if let k = list.firstIndex(where: { near($0.id) }) {
                if list[k].isRest {
                    // Nota sobre pausa ocupa o lugar dela.
                    var room = list[k].ticks
                    list.remove(at: k)
                    while room < e.ticks, k < list.count, list[k].isRest { room += list.remove(at: k).ticks }
                    list.insert(contentsOf: [e] + (e.isRest ? [] : Event.rests(max(0, room - e.ticks))), at: k)
                } else if !e.isRest {
                    for n in e.notes { list[k].add(n) }
                    target = list[k].id
                } else {
                    list.insert(e, at: k + 1)
                }
            } else {
                list.insert(e, at: list.firstIndex { x($0.id) > item.x } ?? list.count)
            }
            result.score.parts[part].staves[staff][item.measure].voices[voice] = list
            ids[item.id] = target
            result.touched.insert(target)
            pending += item.heads.filter { $0.alter == nil }.map { (target, $0.step) }
        }
        for p in pending {
            guard let l = result.score.location(of: p.id) else { continue }
            let voice = result.score.parts[part].staves[staff][l.measure].voices[l.voice]
            let tick = voice[..<l.index].reduce(0) { $0 + $1.ticks }
            let alter = result.score.impliedAlter(part: part, staff: staff, measure: l.measure, tick: tick, step: p.step)
            if let n = result.score[l].notes.firstIndex(where: { $0.pitch.step == p.step }) { result.score[l].notes[n].pitch.alter = alter }
        }
        return ids
    }

    private func timeSignature(_ units: [InkUnit]) -> (TimeSignature, [InkUnit])? {
        if let u = units.first(where: { ($0.symbol == .commonTime || $0.symbol == .cutTime) && onStaff($0) }) {
            return (u.symbol == .commonTime ? TimeSignature(4, 4, symbol: .common) : TimeSignature(2, 2, symbol: .cut), [u])
        }
        if let u = units.first(where: { $0.symbol.time != nil }) { return (u.symbol.time!, [u]) }
        let digits = units.filter { $0.symbol.digit != nil && onStaff($0) }.sorted { $0.center.x < $1.center.x }
        let above = digits.filter { $0.center.y < 2 }
        let below = digits.filter { $0.center.y >= 2 }
        func number(_ d: [InkUnit]) -> Int { d.reduce(0) { $0 * 10 + $1.symbol.digit! } }
        guard let a = above.first, let b = below.first, abs(a.center.x - b.center.x) < 2.5 else { return nil }
        let beats = number(above)
        let unit = number(below)
        guard (1...32).contains(beats), [1, 2, 4, 8, 16].contains(unit) else { return nil }
        return (TimeSignature(beats, unit), digits)
    }

    private mutating func tuplet(_ u: InkUnit, _ ids: [UUID: UUID]) -> Bool {
        let n = u.symbol.digit!
        guard n > 1 else { return false }
        let staffMeasure = result.score.parts[part].staves[staff][box(at: u.center.x).index]
        var best: (d: CGFloat, ids: Set<UUID>)?
        for voice in staffMeasure.voices where voice.count >= 2 {
            for start in voice.indices {
                // Notas iguais, ou qualquer combinação que preencha o grupo.
                for end in (start + 1)..<max(start + 2, min(voice.count, start + n)) where end < voice.count {
                    let group = voice[start...end]
                    let total = group.reduce(0) { $0 + $1.ticks }
                    guard group.allSatisfy({ $0.duration.tuplet == nil }), total % n == 0, NoteValue.allCases.contains(where: { $0.ticks == total / n }),
                        let a = items.first(where: { ids[$0.id] == group.first!.id })?.x, let b = items.first(where: { ids[$0.id] == group.last!.id })?.x
                    else { continue }
                    let d = abs((a + b) / 2 - u.center.x)
                    if d < best?.d ?? 2 { best = (d, Set(group.map(\.id))) }
                }
            }
        }
        return best.map { result.score.makeTuplet($0.ids, actual: n) } ?? false
    }

    private mutating func addBars(_ bars: [CGFloat], _ repeats: [(x: CGFloat, left: Bool)]) {
        var groups: [[CGFloat]] = []
        for x in bars.sorted() {
            if let last = groups.last?.last, x - last < 1.5 { groups[groups.count - 1].append(x) } else { groups.append([x]) }
        }
        // Dois pontos junto a uma barra existente bastam para repetir.
        for r in repeats where !groups.contains(where: { $0.contains { abs($0 - r.x) < 1.6 } }) { groups.append([r.x]) }

        for g in groups {
            let x = g.reduce(0, +) / CGFloat(g.count)
            let dots = repeats.filter { r in g.contains { abs($0 - r.x) < 1.6 } }
            let closes = dots.filter(\.left).count >= 2
            let opens = dots.filter { !$0.left }.count >= 2
            let double = g.count > 1
            let edge = boxes.first { abs($0.x1 - x) < 1.8 }
            let atStart = abs(boxes[0].x0 - x) < 1.8 || abs(boxes[0].contentX - x) < 1.2
            func mark(_ score: inout Score, after m: Int) {
                if closes { score.measures[m].repeatEnd = 2 }
                if opens, m + 1 < score.measures.count { score.measures[m + 1].repeatStart = true }
                if double, !closes, !opens { score.measures[m].barline = m == score.measures.count - 1 ? .final : .double }
            }
            if let edge {
                let m = edge.index
                structural.append((m, Int.max, { score in
                    // Barra simples no fim da partitura pede mais um compasso.
                    if m == score.measures.count - 1, !double, !closes { score.appendMeasures(1) }
                    mark(&score, after: m)
                }))
            } else if atStart, opens {
                let m = boxes[0].index
                structural.append((m, 0, { $0.measures[m].repeatStart = true }))
            } else {
                let m = box(at: x).index
                let voice = result.score.parts[part].staves[staff][m].voices[self.voice]
                var tick = 0
                for e in voice {
                    if let item = items.first(where: { $0.id == e.id }), item.x > x { break }
                    tick += e.ticks
                }
                guard tick > 0 else { continue }
                structural.append((m, tick, { score in
                    let content = score.parts.flatMap(\.staves).flatMap { [$0[m].ticks(voice: 0), $0[m].ticks(voice: 1)] }.max() ?? 0
                    if tick >= content {
                        // Nada à direita: o compasso termina aqui (anacruse), sem criar outro.
                        if tick < score.capacity(at: m) { score.measures[m].length = tick }
                    } else {
                        score.splitMeasure(m, atTick: tick)
                    }
                    mark(&score, after: m)
                }))
            }
        }
    }
}
