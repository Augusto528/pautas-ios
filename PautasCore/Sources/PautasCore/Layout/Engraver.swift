import Foundation

/// Gravura: transforma a partitura em desenhos posicionados. Medidas internas em pontos, com y para baixo.
struct Engraver {
    let score: Score
    let visible: [Int]
    let size: CGSize
    let sp: CGFloat
    var pages: [PageLayout] = []
    /// Maior fração da página ocupada por um sistema. Acima de 1, não coube.
    var crowding: CGFloat = 0

    private let margin: CGFloat = 36
    private let headWidth: CGFloat = 1.18
    /// A cabeça da semibreve é bem mais larga que as outras.
    private func headWidth(_ e: Event) -> CGFloat { e.duration.value == .whole ? CGFloat(Glyph.noteheadWhole.metrics.width) : headWidth }
    private let lanes: [(part: Int, staff: Int)]
    private var measures: [MeasureSpec] = []
    /// Onde cada evento termina uma ligadura ou regulador, para achar o alvo pelo id.
    private var order: [UUID: (measure: Int, tick: Int)] = [:]

    init(score: Score, visible: [Int], size: CGSize, space: CGFloat) {
        self.score = score
        self.visible = visible
        self.size = size
        sp = space
        lanes = visible.flatMap { p in score.parts[p].staves.indices.map { (p, $0) } }
    }

    // MARK: Espaçamento

    private struct MeasureSpec {
        var columns: [Int] = []  // instantes
        var offsets: [CGFloat] = []  // x de cada instante, a partir do início da música
        var width: CGFloat = 0  // largura da música
        var header = Header()  // no meio do sistema
        var systemHeader = Header()  // no começo do sistema
        var ticks = 0
        var clefs: [Clef] = []
        /// Por pauta e instante: quanto a clave do meio do compasso fica à esquerda da coluna.
        var clefLeft: [[Int: CGFloat]] = []
        var keys: [KeySignature] = []
        var accidentals: [(notes: [UUID: [Int?]], graces: [UUID: [Int?]])] = []
        var trailing: CGFloat = 0
    }

    private struct Header {
        var clefX: CGFloat?
        var keyX: CGFloat?
        var timeX: CGFloat?
        var repeatX: CGFloat?
        var width: CGFloat = 0
    }

    private func natural(_ ticks: Int) -> CGFloat { 3.6 * sp * pow(CGFloat(ticks) / CGFloat(ticksPerQuarter), 0.6) }

    private func twoVoices(_ lane: (part: Int, staff: Int), _ m: Int) -> Bool {
        let v = score.parts[lane.part].staves[lane.staff][m].voices
        return !v[0].isEmpty && !v[1].isEmpty
    }

    private mutating func measure() {
        var clefs = lanes.map { score.clef(part: $0.part, staff: $0.staff, measure: 0) }
        var keys = visible.map { score.writtenKey(part: $0, measure: 0) }
        for m in score.measures.indices {
            var spec = MeasureSpec()
            let info = score.measures[m]
            let oldKeys = keys
            for (k, lane) in lanes.enumerated() {
                if let c = score.parts[lane.part].staves[lane.staff][m].clef { clefs[k] = c }
            }
            if info.key != nil { keys = visible.map { score.writtenKey(part: $0, measure: m) } }
            spec.clefs = clefs
            spec.keys = lanes.map { l in keys[visible.firstIndex(of: l.part)!] }

            var extents: [Int: (left: CGFloat, right: CGFloat)] = [:]
            var ticks = score.capacity(at: m)
            let capacity = ticks
            /// Pautas começadas e ainda incompletas: onde começa e termina a última figura, e quanto falta.
            var unfinished: [(tick: Int, right: CGFloat, missing: Int)] = []
            for (k, lane) in lanes.enumerated() {
                let shown = score.shownAccidentals(part: lane.part, staff: lane.staff, measure: m)
                spec.accidentals.append(shown)
                let staff = score.parts[lane.part].staves[lane.staff][m]
                var lefts: [Int: CGFloat] = [:]
                for v in staff.voices.indices {
                    var t = 0
                    for e in staff.voices[v] {
                        order[e.id] = (m, t)
                        let x = extent(e, clef: clefs[k], accidentals: shown.notes[e.id] ?? [], graces: shown.graces[e.id] ?? [], second: v == 1 && twoVoices(lane, m))
                        let old = extents[t] ?? (0, 0)
                        let text = textExtent(e)
                        extents[t] = (max(old.left, x.left, text.left), max(old.right, x.right, text.right))
                        lefts[t] = max(lefts[t] ?? 0, x.left)
                        t += e.ticks
                    }
                    ticks = max(ticks, t)
                }
                let written = staff.voices.map { $0.reduce(0) { $0 + $1.ticks } }.max() ?? 0
                if written > 0, written < capacity, let voice = staff.voices.first(where: { $0.reduce(0) { $0 + $1.ticks } == written }), let e = voice.last {
                    let x = extent(e, clef: clefs[k], accidentals: shown.notes[e.id] ?? [], graces: shown.graces[e.id] ?? [], second: false)
                    unfinished.append((written - e.ticks, x.right, capacity - written))
                }
                var clefLeft: [Int: CGFloat] = [:]
                for c in staff.clefs ?? [] {
                    let width = CGFloat(clefGlyph(c.clef).0.metrics.width)
                    let left: CGFloat = (lefts[c.tick] ?? 0) + (width * Self.smallClef + 0.4) * sp
                    let old = extents[c.tick] ?? (0, 0)
                    extents[c.tick] = (left: max(old.left, left), right: old.right)
                    clefLeft[c.tick] = left
                }
                spec.clefLeft.append(clefLeft)
                for c in staff.chords ?? [] {
                    let old = extents[c.tick] ?? (0, 0)
                    extents[c.tick] = (left: old.left, right: max(old.right, textWidth(c.text, Self.chordSize)))
                }
                if let c = staff.clefs?.last { clefs[k] = c.clef }
            }
            spec.ticks = ticks
            spec.columns = extents.keys.sorted()
            var x: CGFloat = 0.8 * sp
            for (i, t) in spec.columns.enumerated() {
                let e = extents[t]!
                if i == 0 {
                    x += e.left + natural(t) * (t > 0 ? 1 : 0)
                } else {
                    let previous = spec.columns[i - 1]
                    x += max(natural(t - previous), extents[previous]!.right + 0.5 * sp + e.left)
                }
                spec.offsets.append(x)
            }
            if let last = spec.columns.last {
                x += max(natural(max(1, ticks - last)), extents[last]!.right + 0.8 * sp)
                spec.trailing = extents[last]!.right
            }
            // Enquanto faltar tempo, fica livre depois da última figura o espaço de escrever o resto, mesmo em semicolcheias.
            for u in unfinished {
                let sixteenths = CGFloat(u.missing) / CGFloat(NoteValue.sixteenth.ticks)
                let room = min(18, max(8, 2.6 * sixteenths)) * sp
                x = max(x, spec.offsets[spec.columns.firstIndex(of: u.tick)!] + u.right + room)
            }
            spec.width = max(x, CGFloat(ticks) / CGFloat(ticksPerQuarter) * 3.8 * sp, 9 * sp) + CGFloat(info.extraSpace ?? 0) * sp
            spec.header = header(m, spec, atSystemStart: false, oldKeys: oldKeys)
            spec.systemHeader = header(m, spec, atSystemStart: true, oldKeys: oldKeys)
            measures.append(spec)
        }
    }

    private static let smallClef: CGFloat = 0.8

    private func clefGlyph(_ c: Clef) -> (Glyph, Int) {
        let position = 2 * (c.line - 1)
        switch c.sign {
        case .g: return (c.octave < 0 ? .gClef8vb : .gClef, position)
        case .f: return (.fClef, position)
        case .c: return (.cClef, position)
        case .percussion: return (.percussionClef, position)
        }
    }

    private func drawClef(_ pen: inout StaffPen, _ c: Clef, k: Int, m: Int, tick: Int, x: CGFloat, scale: CGFloat) {
        let (g, position) = clefGlyph(c)
        let top = y(position) - CGFloat(g.metrics.top) * sp * scale
        let bottom = y(position) - CGFloat(g.metrics.bottom) * sp * scale
        let symbol = ScoreSymbol.clef(part: lanes[k].part, staff: lanes[k].staff, measure: m, tick: tick)
        pen.items.append(DrawItem(op: .glyph(g, CGPoint(x: x, y: y(position)), scale: scale), symbol: symbol))
        pen.cover(top)
        pen.cover(bottom)
        if c.octave != 0, g != .gClef8vb {
            // Oito pequeno, acima ou abaixo da clave.
            let at = c.octave > 0 ? top - 0.15 * sp : bottom + 1.1 * sp
            pen.items.append(DrawItem(op: .glyph(.tuplet8, CGPoint(x: x + 0.9 * sp * scale, y: at), scale: 0.65), symbol: symbol))
            pen.cover(at - sp)
            pen.cover(at)
        }
        pen.clefs.append(
            ClefBox(
                part: lanes[k].part, staff: lanes[k].staff, measure: m, tick: tick, clef: c,
                rect: CGRect(x: x, y: top, width: CGFloat(g.metrics.width) * sp * scale, height: bottom - top)))
    }

    private static let lyricSize: CGFloat = 2.3
    private static let chordSize: CGFloat = 2.6
    private func textWidth(_ s: String, _ size: CGFloat) -> CGFloat { CGFloat(s.count) * size * 0.52 * sp }

    /// Espaço que a letra pede, para as sílabas não se encostarem.
    private func textExtent(_ e: Event) -> (left: CGFloat, right: CGFloat) {
        let widest = (e.lyrics ?? []).map { textWidth($0, Self.lyricSize) + ($0.hasSuffix("-") ? 0.6 * sp : 0) }.max() ?? 0
        let half = headWidth / 2 * sp
        return (max(0, widest / 2 - half), widest == 0 ? 0 : widest / 2 + half)
    }

    private static let graceScale: CGFloat = 0.62

    /// x de cada apojatura a partir do começo do grupo, e a largura do grupo.
    private func graceOffsets(_ accidentals: [Int?]) -> (x: [CGFloat], width: CGFloat) {
        var x: CGFloat = 0
        var out: [CGFloat] = []
        for a in accidentals {
            if let a { x += (abs(a) == 2 ? 1.1 : 0.8) * sp }
            out.append(x)
            x += 1.35 * sp
        }
        return (out, accidentals.isEmpty ? 0 : x + 0.25 * sp)
    }

    private func accidentalWidth(_ e: Event, _ accidentals: [Int?]) -> CGFloat {
        let columns = accidentalColumns(e, accidentals)
        return columns.isEmpty ? 0 : (columns.map { $0.x + 1.2 }.max()! - 0.9) * sp + 0.3 * sp
    }

    private func extent(_ e: Event, clef: Clef, accidentals: [Int?], graces: [Int?], second: Bool) -> (left: CGFloat, right: CGFloat) {
        if e.isRest {
            return (0, CGFloat(restGlyph(e.duration.value).metrics.width) * sp + CGFloat(e.duration.dots) * 0.6 * sp)
        }
        let left = accidentalWidth(e, accidentals) + graceOffsets(graces).width
        var right = headWidth(e) * sp
        if hasSeconds(e) { right += headWidth(e) * sp }
        if second { right += 0.4 * sp }
        if e.duration.dots > 0 { right += (0.4 + 0.55 * CGFloat(e.duration.dots)) * sp }
        if e.duration.value.flags > 0 { right += 0.5 * sp }
        return (left, right)
    }

    private func hasSeconds(_ e: Event) -> Bool { zip(e.notes, e.notes.dropFirst()).contains { $1.pitch.step - $0.pitch.step == 1 } }

    /// Empilha acidentes em colunas para a esquerda quando as notas estão a menos de uma sexta.
    private func accidentalColumns(_ e: Event, _ accidentals: [Int?]) -> [(note: Int, alter: Int, x: CGFloat)] {
        var last: [Int] = []
        var out: [(Int, Int, CGFloat)] = []
        for i in e.notes.indices.reversed() {
            guard i < accidentals.count, let a = accidentals[i] else { continue }
            let step = e.notes[i].pitch.step
            let column = last.firstIndex { $0 - step >= 6 } ?? last.count
            if column == last.count { last.append(step) } else { last[column] = step }
            out.append((i, a, 1.25 + 1.15 * CGFloat(column) + (a == -2 ? 0.7 : 0)))
        }
        return out
    }

    private func header(_ m: Int, _ spec: MeasureSpec, atSystemStart: Bool, oldKeys: [KeySignature]) -> Header {
        var h = Header()
        var x: CGFloat = atSystemStart ? 0.6 * sp : 0
        let changesClef = lanes.contains { score.parts[$0.part].staves[$0.staff][m].clef != nil }
        if atSystemStart || changesClef {
            if !atSystemStart { x += 0.6 * sp }
            h.clefX = x
            x += 3.2 * sp
        }
        let keyChanged = m > 0 && score.measures[m].key != nil && oldKeys != visible.map { score.writtenKey(part: $0, measure: m) }
        if atSystemStart || keyChanged {
            let widest = spec.keys.indices.map { k in
                keyGlyphs(spec.keys[k], old: keyChanged && !atSystemStart ? oldKeys[visible.firstIndex(of: lanes[k].part)!] : nil, .treble).count
            }.max() ?? 0
            if widest > 0 {
                if h.clefX == nil { x += 0.8 * sp }
                h.keyX = x
                x += (CGFloat(widest) * 0.95 + 0.6) * sp
            }
        }
        if score.measures[m].time != nil {
            if h.clefX == nil, h.keyX == nil { x += 0.8 * sp }
            h.timeX = x
            let t = score.measures[m].time!
            x += (max(t.beats, t.unit) > 9 ? 3.8 : 2.3) * sp
        }
        if score.measures[m].repeatStart == true {
            h.repeatX = x
            x += 1.6 * sp
        }
        h.width = x
        return h
    }

    private func keyGlyphs(_ key: KeySignature, old: KeySignature?, _ clef: Clef) -> [(Glyph, Int)] {
        var out: [(Glyph, Int)] = []
        // Bequadros quando a armadura nova apaga acidentes da anterior.
        if let old, old != key {
            let sharps = old.fifths > 0
            let kept = (old.fifths > 0) == (key.fifths > 0) ? abs(key.fifths) : 0
            if abs(old.fifths) > kept {
                out += clef.keyPositions(sharps: sharps)[..<abs(old.fifths)].dropFirst(kept).map { (.natural, $0) }
            }
        }
        out += clef.keyPositions(sharps: key.fifths > 0).prefix(abs(key.fifths)).map { (key.fifths > 0 ? .sharp : .flat, $0) }
        return out
    }

    // MARK: Paginação

    private struct Group {
        var lanes: ClosedRange<Int>
        var brace: Bool
        var bracket: Bool
    }

    mutating func run() {
        guard !lanes.isEmpty else {
            pages = [PageLayout()]
            return
        }
        measure()
        let left = margin
        let right = size.width - margin
        let fontSize = max(7, 2 * sp)
        func nameWidth(_ s: String) -> CGFloat { CGFloat(s.count) * fontSize * 0.54 }
        let showNames = visible.count > 1
        let longIndent = showNames ? visible.map { nameWidth(score.parts[$0].name) }.max()! + 2 * sp + 8 : 2 * sp
        let shortIndent = showNames ? visible.map { nameWidth(score.parts[$0].abbreviation) }.max()! + 2 * sp + 8 : 2 * sp

        var page = PageLayout()
        var y = margin
        let titleSize: CGFloat = 22
        if !score.title.isEmpty {
            y += titleSize
            page.items.append(DrawItem(op: .text(score.title, CGPoint(x: size.width / 2, y: y), .title, size: titleSize, .center)))
        }
        if let s = score.subtitle, !s.isEmpty {
            y += 18
            page.items.append(DrawItem(op: .text(s, CGPoint(x: size.width / 2, y: y), .subtitle, size: 13, .center)))
        }
        if visible.count == 1, score.parts.count > 1 {
            page.items.append(DrawItem(op: .text(score.parts[visible[0]].name, CGPoint(x: left, y: y), .roman, size: 12, .left)))
        }
        if !score.composer.isEmpty {
            y += 14
            page.items.append(DrawItem(op: .text(score.composer, CGPoint(x: right, y: y), .roman, size: 11, .right)))
        }
        y += 16

        let bottom = size.height - margin
        var m = 0
        while m < measures.count {
            let indent = m == 0 ? longIndent : shortIndent
            let available = right - left - indent
            var end = m
            var width: CGFloat = 0
            while end < measures.count {
                let w = (end == m ? measures[end].systemHeader.width : measures[end].header.width) + measures[end].width
                if end > m, width + w > available { break }
                width += w
                end += 1
            }
            // Último sistema curto não é esticado até a margem.
            let ragged = end == measures.count && width < available * 0.65
            let system = engrave(m..<end, x0: left + indent, width: ragged ? width : available, natural: width, showNames: showNames)
            if y + system.height > bottom, !page.systems.isEmpty {
                pages.append(page)
                page = PageLayout()
                y = margin
            }
            crowding = max(crowding, system.height / (bottom - y))
            place(system, at: y, in: &page)
            y += system.height + 3.5 * sp
            m = end
        }
        pages.append(page)
        if pages.count > 1 {
            for i in pages.indices {
                pages[i].items.append(
                    DrawItem(op: .text("\(i + 1)", CGPoint(x: size.width / 2, y: size.height - 16), .roman, size: 9, .center)))
            }
        }
    }

    private struct System {
        var items: [DrawItem] = []
        var box: SystemBox
        var height: CGFloat = 0
    }

    private func place(_ system: System, at y: CGFloat, in page: inout PageLayout) {
        page.items += system.items.map { i in
            var i = i
            i.op = i.op.offset(0, y)
            return i
        }
        var b = system.box
        b.top += y
        b.bottom += y
        for i in b.staves.indices { b.staves[i].top += y }
        for i in b.events.indices { b.events[i].shift(y) }
        for i in b.clefs.indices { b.clefs[i].rect.origin.y += y }
        for i in b.signatures.indices { b.signatures[i].rect.origin.y += y }
        for i in b.imbalances.indices { b.imbalances[i].rect.origin.y += y }
        page.systems.append(b)
    }

    // MARK: Sistema

    private func engrave(_ range: Range<Int>, x0: CGFloat, width: CGFloat, natural: CGFloat, showNames: Bool) -> System {
        // Só a música estica; cabeçalhos mantêm o tamanho.
        let headers = range.map { $0 == range.lowerBound ? measures[$0].systemHeader : measures[$0].header }
        let fixed = headers.reduce(0) { $0 + $1.width }
        let stretch = (width - fixed) / max(1, natural - fixed)
        var boxes: [MeasureBox] = []
        var x = x0
        for (i, m) in range.enumerated() {
            let spec = measures[m]
            let content = x + headers[i].width
            let end = content + spec.width * stretch
            let columns = zip(spec.columns, spec.offsets).map { (tick: $0, x: content + $1 * stretch) }
            boxes.append(MeasureBox(index: m, x0: x, x1: end, contentX: content, columns: columns, ticks: spec.ticks))
            x = end
        }
        let endX = x

        // Cada pauta é desenhada com y = 0 na linha superior e depois empilhada conforme o que ocupa.
        var staves: [StaffPen] = []
        for k in lanes.indices { staves.append(draw(lane: k, range: range, boxes: boxes, headers: headers, endX: endX)) }
        drawAbove(&staves[0], range: range, boxes: boxes)

        var system = System(box: SystemBox(staves: [], measures: boxes, events: [], top: 0, bottom: 0, imbalances: []))
        var y: CGFloat = 0
        var tops: [CGFloat] = []
        for (k, pen) in staves.enumerated() {
            if k == 0 {
                y = max(0, -pen.minY)
            } else {
                let samePart = lanes[k].part == lanes[k - 1].part
                let gap = max(samePart ? 6 * sp : 5 * sp, staves[k - 1].maxY - 4 * sp - pen.minY + 0.8 * sp)
                y = tops[k - 1] + 4 * sp + gap
            }
            tops.append(y)
            system.items += pen.items.map { i in
                var i = i
                i.op = i.op.offset(0, y)
                return i
            }
            system.box.staves.append(StaffBox(part: lanes[k].part, staff: lanes[k].staff, top: y))
            system.box.clefs += pen.clefs.map { c in
                var c = c
                c.rect.origin.y += y
                return c
            }
            system.box.signatures += pen.signatures.map { ($0.measure, $0.rect.offsetBy(dx: 0, dy: y)) }
            system.box.events += pen.events.map { e in
                var e = e
                e.shift(y)
                return e
            }
            for b in boxes {
                let excess = score.imbalance(part: lanes[k].part, staff: lanes[k].staff, measure: b.index)
                if excess != 0 {
                    system.box.imbalances.append((CGRect(x: b.x0, y: y - sp, width: b.x1 - b.x0, height: 6 * sp), excess))
                }
            }
        }
        let bottom = tops.last! + 4 * sp
        system.height = bottom - 4 * sp + max(4 * sp, staves.last!.maxY)
        system.box.top = tops[0]
        system.box.bottom = bottom

        drawFrame(&system, tops: tops, boxes: boxes, x0: x0, showNames: showNames)
        return system
    }

    private var groups: [Group] {
        var out: [Group] = []
        var k = 0
        while k < lanes.count {
            let part = score.parts[lanes[k].part]
            if part.staves.count > 1 {
                out.append(Group(lanes: k...(k + part.staves.count - 1), brace: true, bracket: false))
                k += part.staves.count
                continue
            }
            var end = k
            while end + 1 < lanes.count, score.parts[lanes[end + 1].part].staves.count == 1,
                score.parts[lanes[end + 1].part].instrument.family == part.instrument.family
            { end += 1 }
            out.append(Group(lanes: k...end, brace: false, bracket: end > k))
            k = end + 1
        }
        return out
    }

    private func drawFrame(_ system: inout System, tops: [CGFloat], boxes: [MeasureBox], x0: CGFloat, showNames: Bool) {
        func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat) { system.items.append(DrawItem(op: .line(a, b, width: w * sp))) }
        let bottom = tops.last! + 4 * sp
        if tops.count > 1 { line(CGPoint(x: x0, y: tops[0]), CGPoint(x: x0, y: bottom), 0.16) }
        for g in groups {
            let a = tops[g.lanes.lowerBound]
            let b = tops[g.lanes.upperBound] + 4 * sp
            if g.brace {
                // A chave da fonte tem 4 espaços de altura; escala até cobrir as pautas.
                let scale = (b - a) / (4 * sp)
                system.items.append(
                    DrawItem(op: .glyph(.brace, CGPoint(x: x0 - (0.4 + 0.34 * min(scale, 3)) * sp, y: b), scale: scale)))
            }
            if g.bracket {
                let x = x0 - 0.8 * sp
                line(CGPoint(x: x, y: a - 0.3 * sp), CGPoint(x: x, y: b + 0.3 * sp), 0.45)
                line(CGPoint(x: x - 0.2 * sp, y: a - 0.35 * sp), CGPoint(x: x + 0.8 * sp, y: a - 0.7 * sp), 0.16)
                line(CGPoint(x: x - 0.2 * sp, y: b + 0.35 * sp), CGPoint(x: x + 0.8 * sp, y: b + 0.7 * sp), 0.16)
            }
            for box in boxes {
                barlines(&system, box, a, b, staffTops: g.lanes.map { tops[$0] })
            }
        }
        let fontSize = max(7, 2 * sp)
        if showNames {
            for p in visible {
                let own = lanes.indices.filter { lanes[$0].part == p }
                let middle = (tops[own.first!] + tops[own.last!] + 4 * sp) / 2 + fontSize * 0.35
                let name = boxes[0].index == 0 ? score.parts[p].name : score.parts[p].abbreviation
                system.items.append(DrawItem(op: .text(name, CGPoint(x: x0 - 2 * sp, y: middle), .roman, size: fontSize, .right)))
            }
        }
        if boxes[0].index > 0 {
            system.items.append(
                DrawItem(op: .text("\(boxes[0].index + 1)", CGPoint(x: x0, y: tops[0] - 1.6 * sp), .roman, size: max(6, 1.5 * sp), .left)))
        }
    }

    private func barlines(_ system: inout System, _ box: MeasureBox, _ a: CGFloat, _ b: CGFloat, staffTops: [CGFloat]) {
        let info = score.measures[box.index]
        var symbol = ScoreSymbol.barline(measure: box.index)
        func bar(_ x: CGFloat, _ w: CGFloat) {
            system.items.append(DrawItem(op: .line(CGPoint(x: x, y: a), CGPoint(x: x, y: b), width: w * sp), symbol: symbol))
        }
        func dots(_ x: CGFloat) {
            for t in staffTops {
                for y in [1.5, 2.5] {
                    system.items.append(DrawItem(op: .glyph(.repeatDot, CGPoint(x: x, y: t + (y + 0) * sp), scale: 1), symbol: symbol))
                }
            }
        }
        let x = box.x1
        if info.repeatEnd != nil {
            bar(x - 0.25 * sp, 0.5)
            bar(x - 0.95 * sp, 0.16)
            dots(x - 1.75 * sp)
        } else if info.barline == .final {
            bar(x - 0.25 * sp, 0.5)
            bar(x - 0.95 * sp, 0.16)
        } else if info.barline == .double {
            bar(x - 0.08 * sp, 0.16)
            bar(x - 0.6 * sp, 0.16)
        } else {
            bar(x - 0.08 * sp, 0.16)
        }
        if info.repeatStart == true {
            symbol = .repeatStart(measure: box.index)
            let header = box.contentX - 1.6 * sp
            bar(header + 0.25 * sp, 0.5)
            bar(header + 0.95 * sp, 0.16)
            dots(header + 1.25 * sp)
        }
    }

    // MARK: Pauta

    private struct StaffPen {
        var items: [DrawItem] = []
        var events: [EventBox] = []
        var clefs: [ClefBox] = []
        var signatures: [(measure: Int, rect: CGRect)] = []
        var minY: CGFloat = 0
        var maxY: CGFloat = 0

        mutating func cover(_ y: CGFloat) {
            minY = min(minY, y)
            maxY = max(maxY, y)
        }
    }

    /// Geometria de um evento já posicionado, usada por barras de ligação, ligaduras e marcas.
    private struct Placed {
        var event: Event
        var location: Location
        var tick: Int
        var x: CGFloat  // borda esquerda da cabeça
        var positions: [Int]
        var graces: [Int]
        var up: Bool
        var tip: CGFloat?
        var beamed = false
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var measure: Int { location.measure }
    }

    private func y(_ position: Int) -> CGFloat { CGFloat(8 - position) / 2 * sp }

    private func restGlyph(_ v: NoteValue) -> Glyph {
        [.restWhole, .restHalf, .restQuarter, .rest8th, .rest16th, .rest32nd, .rest64th][v.rawValue]
    }

    private func draw(lane k: Int, range: Range<Int>, boxes: [MeasureBox], headers: [Header], endX: CGFloat) -> StaffPen {
        let lane = lanes[k]
        let staff = score.parts[lane.part].staves[lane.staff]
        let instrument = score.parts[lane.part].instrument
        var pen = StaffPen()
        pen.cover(4 * sp)
        for i in 0..<5 {
            let y = CGFloat(i) * sp
            pen.items.append(DrawItem(op: .line(CGPoint(x: boxes[0].x0, y: y), CGPoint(x: endX, y: y), width: 0.13 * sp)))
        }

        var placedByVoice: [[Placed]] = [[], []]
        for (i, m) in range.enumerated() {
            let spec = measures[m]
            let box = boxes[i]
            drawHeader(&pen, k: k, m: m, header: headers[i], x: box.x0, first: i == 0)

            for c in staff[m].clefs ?? [] {
                guard let column = box.columns.first(where: { $0.tick == c.tick }) else { continue }
                drawClef(&pen, c.clef, k: k, m: m, tick: c.tick, x: column.x - (spec.clefLeft[k][c.tick] ?? 0), scale: Self.smallClef)
            }

            let two = twoVoices(lane, m)
            for v in staff[m].voices.indices {
                let voice = staff[m].voices[v]
                if voice.isEmpty {
                    if v == 0, staff[m].voices[1].isEmpty {
                        let w = CGFloat(Glyph.restWhole.metrics.width) * sp
                        pen.items.append(
                            DrawItem(op: .glyph(.restWhole, CGPoint(x: (box.contentX + box.x1 - w) / 2, y: sp), scale: 1)))
                    }
                    continue
                }
                var placed = place(voice, lane, m, v, spec: spec, box: box, start: spec.clefs[k], two: two)
                let beams = beamGroups(placed, m)
                for g in beams { layoutBeam(&placed, g) }
                for g in beams { drawBeam(&pen, placed, g) }
                for p in placed.indices {
                    drawEvent(&pen, &placed[p], spec.accidentals[k].notes[placed[p].event.id] ?? [], spec.accidentals[k].graces[placed[p].event.id] ?? [], instrument, two: two)
                }
                drawTuplets(&pen, &placed, beams)
                for p in placed.indices { drawMarks(&pen, &placed[p], two: two) }
                placedByVoice[v] += placed
            }
        }

        for v in placedByVoice.indices {
            drawTies(&pen, placedByVoice[v], staff: staff, voice: v, range: range, boxes: boxes, endX: endX)
            drawSlurs(&pen, placedByVoice[v], lane, voice: v, range: range, boxes: boxes, endX: endX)
        }
        drawDynamics(&pen, placedByVoice.flatMap { $0 }, lane, range: range, boxes: boxes, endX: endX)
        drawChords(&pen, lane, range: range, boxes: boxes)
        drawLyrics(&pen, placedByVoice, endX: endX)
        for p in placedByVoice.joined() { pen.events.append(eventBox(p)) }
        return pen
    }

    private func drawHeader(_ pen: inout StaffPen, k: Int, m: Int, header h: Header, x: CGFloat, first: Bool) {
        let lane = lanes[k]
        let clef = measures[m].clefs[k]
        if let cx = h.clefX, first || score.parts[lane.part].staves[lane.staff][m].clef != nil {
            drawClef(&pen, clef, k: k, m: m, tick: 0, x: x + cx, scale: first ? 1 : Self.smallClef)
        }
        if let from = h.keyX ?? h.timeX { pen.signatures.append((m, CGRect(x: x + from, y: 0, width: (h.repeatX ?? h.width) - from, height: 4 * sp))) }
        if let kx = h.keyX, clef != .percussion {
            let old = m > 0 && !first ? score.writtenKey(part: lane.part, measure: m - 1) : nil
            for (i, (g, position)) in keyGlyphs(measures[m].keys[k], old: old, clef).enumerated() {
                pen.items.append(DrawItem(op: .glyph(g, CGPoint(x: x + kx + CGFloat(i) * 0.95 * sp, y: y(position)), scale: 1), symbol: .key(measure: m)))
            }
        }
        if let tx = h.timeX, let t = score.measures[m].time {
            if let symbol = t.symbol {
                pen.items.append(DrawItem(op: .glyph(symbol == .cut ? .timeCut : .timeCommon, CGPoint(x: x + tx, y: 2 * sp), scale: 1), symbol: .time(measure: m)))
            } else {
                let width = CGFloat(max("\(t.beats)".count, "\(t.unit)".count)) * 1.75
                for (n, line) in [(t.beats, 1.0), (t.unit, 3.0)] {
                    let digits = "\(n)".compactMap(\.wholeNumberValue).map { Glyph(rawValue: 0xE080 + UInt32($0))! }
                    var dx = (width - digits.reduce(0) { $0 + CGFloat($1.metrics.width) }) / 2
                    for d in digits {
                        pen.items.append(DrawItem(op: .glyph(d, CGPoint(x: x + tx + dx * sp, y: line * sp), scale: 1), symbol: .time(measure: m)))
                        dx += CGFloat(d.metrics.width)
                    }
                }
            }
        }
    }

    private func place(
        _ voice: [Event], _ lane: (part: Int, staff: Int), _ m: Int, _ v: Int, spec: MeasureSpec, box: MeasureBox, start: Clef, two: Bool
    ) -> [Placed] {
        var t = 0
        let other = two ? score.parts[lane.part].staves[lane.staff][m].voices[1 - v] : []
        var otherOnsets: [Int: Event] = [:]
        var u = 0
        for e in other {
            otherOnsets[u] = e
            u += e.ticks
        }
        let clefs = score.parts[lane.part].staves[lane.staff][m].clefs ?? []
        return voice.enumerated().map { i, e in
            let clef = clefs.last { $0.tick <= t }?.clef ?? start
            let positions = e.notes.map { $0.pitch.step - clef.bottomLineStep }
            let extremes = (positions.first ?? 4) + (positions.last ?? 4)
            var x = box.columns.first { $0.tick == t }?.x ?? box.contentX
            // Vozes que se tocam (uníssono de figuras diferentes ou segunda) são afastadas.
            if v == 1, let o = otherOnsets[t], !o.isRest, !e.isRest {
                let clash = e.notes.contains { a in
                    o.notes.contains { b in
                        let d = abs(a.pitch.step - b.pitch.step)
                        return d == 1 || (d == 0 && o.duration.value != e.duration.value && min(o.duration.value.rawValue, e.duration.value.rawValue) < 2)
                    }
                }
                if clash { x += (headWidth + 0.1) * sp }
            }
            defer { t += e.ticks }
            return Placed(
                event: e, location: Location(part: lane.part, staff: lane.staff, measure: m, voice: v, index: i), tick: t, x: x,
                positions: positions, graces: e.grace?.notes.map { $0.pitch.step - clef.bottomLineStep } ?? [], up: two ? v == 0 : extremes < 8, tip: nil)
        }
    }

    // MARK: Barras de ligação

    private func beamGroups(_ placed: [Placed], _ m: Int) -> [Range<Int>] {
        let unit = score.time(at: m).beamTicks
        var out: [Range<Int>] = []
        var start: Int?
        func close(_ end: Int) {
            if let s = start, end - s > 1 { out.append(s..<end) }
            start = nil
        }
        for i in placed.indices {
            let p = placed[i]
            guard !p.event.isRest, p.event.duration.value.flags > 0 else {
                close(i)
                continue
            }
            if let s = start, placed[s].tick / unit != p.tick / unit { close(i) }
            if start == nil { start = i }
        }
        close(placed.count)
        return out
    }

    private func stemX(_ p: Placed) -> CGFloat { p.up ? p.x + (headWidth - 0.06) * sp : p.x + 0.06 * sp }

    private func naturalTip(_ p: Placed) -> CGFloat {
        let extra = CGFloat(max(0, p.event.duration.value.flags - 2)) * 0.75 * sp
        // Notas em linhas suplementares alcançam a linha central.
        if p.up { return min(y(p.positions.last!) - 3.5 * sp, 2 * sp) - extra }
        return max(y(p.positions.first!) + 3.5 * sp, 2 * sp) + extra
    }

    private func layoutBeam(_ placed: inout [Placed], _ g: Range<Int>) {
        let voices = placed[g.lowerBound].location
        let two = twoVoices((voices.part, voices.staff), voices.measure)
        if !two {
            let low = g.map { placed[$0].positions.first! }.min()!
            let high = g.map { placed[$0].positions.last! }.max()!
            for i in g { placed[i].up = low + high < 8 }
        }
        let up = placed[g.lowerBound].up
        for i in g { placed[i].beamed = true }
        let a = placed[g.lowerBound]
        let b = placed[g.upperBound - 1]
        let ya = naturalTip(a)
        let yb = naturalTip(b)
        let rise = max(-sp, min(sp, (yb - ya) / 2))
        let xa = stemX(a)
        let slope = rise / max(1, stemX(b) - xa)
        // Desloca a reta até toda haste ter o comprimento mínimo.
        let level = g.map { i -> CGFloat in naturalTip(placed[i]) - slope * (stemX(placed[i]) - xa) }
        let base = up ? level.min()! : level.max()!
        let relaxed = base + (up ? 0.6 : -0.6) * sp
        for i in g { placed[i].tip = relaxed + slope * (stemX(placed[i]) - xa) }
    }

    private func drawBeam(_ pen: inout StaffPen, _ placed: [Placed], _ g: Range<Int>) {
        let up = placed[g.lowerBound].up
        let direction: CGFloat = up ? 1 : -1
        func beam(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ level: Int, _ id: UUID) {
            let d = CGFloat(level) * 0.75 * sp * direction
            let t = 0.5 * sp * direction
            pen.items.append(
                DrawItem(
                    op: .polygon([
                        CGPoint(x: x1, y: y1 + d), CGPoint(x: x2, y: y2 + d), CGPoint(x: x2, y: y2 + d + t), CGPoint(x: x1, y: y1 + d + t),
                    ])))
        }
        let first = placed[g.lowerBound]
        let last = placed[g.upperBound - 1]
        let slope = (last.tip! - first.tip!) / max(1, stemX(last) - stemX(first))
        let half = 0.06 * sp
        for level in 0..<(g.map { placed[$0].event.duration.value.flags }.max() ?? 1) {
            var i = g.lowerBound
            while i < g.upperBound {
                guard placed[i].event.duration.value.flags > level else {
                    i += 1
                    continue
                }
                var j = i
                while j + 1 < g.upperBound, placed[j + 1].event.duration.value.flags > level { j += 1 }
                let a = placed[i]
                if i == j {
                    // Barra parcial aponta para dentro do grupo.
                    let toLeft = i > g.lowerBound && (i == g.upperBound - 1 || a.tick % ticksPerQuarter != 0)
                    let dx = (toLeft ? -1.1 : 1.1) * sp
                    beam(stemX(a), a.tip!, stemX(a) + dx, a.tip! + slope * dx, level, a.event.id)
                } else {
                    let b = placed[j]
                    beam(stemX(a) - half, a.tip!, stemX(b) + half, b.tip!, level, a.event.id)
                }
                i = j + 1
            }
        }
    }

    // MARK: Notas

    private func drawEvent(_ pen: inout StaffPen, _ p: inout Placed, _ accidentals: [Int?], _ graces: [Int?], _ instrument: Instrument, two: Bool) {
        let e = p.event
        let id = e.id
        func add(_ op: DrawOp, step: Int? = nil, _ symbol: ScoreSymbol? = nil) { pen.items.append(DrawItem(op: op, event: id, step: step, symbol: symbol)) }

        if e.isRest {
            let g = restGlyph(e.duration.value)
            var line: CGFloat = e.duration.value == .whole ? 1 : 2
            if two { line += p.location.voice == 0 ? -2 : 2 }
            add(.glyph(g, CGPoint(x: p.x, y: line * sp), scale: 1))
            for d in 0..<e.duration.dots {
                let dx = CGFloat(g.metrics.width) + 0.3 + CGFloat(d) * 0.55
                add(.glyph(.augmentationDot, CGPoint(x: p.x + dx * sp, y: (line - 0.5) * sp), scale: 1), .dot(id))
            }
            p.top = (line - CGFloat(g.metrics.top)) * sp
            p.bottom = (line - CGFloat(g.metrics.bottom)) * sp
            pen.cover(p.top)
            pen.cover(p.bottom)
            return
        }

        let value = e.duration.value
        let hasStem = value.hasStem
        if hasStem, p.tip == nil { p.tip = naturalTip(p) }
        let displaced = displacedHeads(p)
        let wide = headWidth(e)
        var headRight = p.x + wide * sp
        for (i, position) in p.positions.enumerated() {
            let x = p.x + displaced[i] * (wide - 0.08) * sp
            headRight = max(headRight, x + wide * sp)
            let step = e.notes[i].pitch.step
            let glyph: Glyph =
                instrument.usesCross(e.notes[i].pitch) ? .noteheadX : value == .whole ? .noteheadWhole : value == .half ? .noteheadHalf : .noteheadBlack
            // Linhas suplementares antes da cabeça.
            for l in stride(from: -2, through: position, by: -2) { ledger(&pen, x, l, id, wide) }
            for l in stride(from: 10, through: position, by: 2) { ledger(&pen, x, l, id, wide) }
            add(.glyph(glyph, CGPoint(x: x, y: y(position)), scale: 1), step: step)
        }
        for a in accidentalColumns(e, accidentals) {
            let g: Glyph = [-2: .doubleFlat, -1: .flat, 0: .natural, 1: .sharp, 2: .doubleSharp][a.alter]!
            let extra = displaced.contains(-1) ? wide : 0
            add(.glyph(g, CGPoint(x: p.x - (a.x + extra) * sp, y: y(p.positions[a.note])), scale: 1), step: e.notes[a.note].pitch.step,
                .accidental(id, step: e.notes[a.note].pitch.step))
        }
        var dotted = Set<Int>()
        for position in p.positions.reversed() where e.duration.dots > 0 {
            // O ponto fica no espaço: nota em linha sobe meio espaço.
            var spot = position % 2 == 0 ? position + 1 : position
            if dotted.contains(spot) { spot -= 2 }
            guard dotted.insert(spot).inserted else { continue }
            for d in 0..<e.duration.dots {
                add(.glyph(.augmentationDot, CGPoint(x: headRight + (0.35 + 0.55 * CGFloat(d)) * sp, y: y(spot)), scale: 1), .dot(id))
            }
        }
        p.top = y(p.positions.last!) - 0.5 * sp
        p.bottom = y(p.positions.first!) + 0.5 * sp
        if hasStem, let tip = p.tip {
            let x = stemX(p)
            let from = p.up ? y(p.positions.first!) - 0.168 * sp : y(p.positions.last!) + 0.168 * sp
            add(.line(CGPoint(x: x, y: from), CGPoint(x: x, y: tip), width: 0.12 * sp))
            if !p.beamed, value.flags > 0 {
                let flags: [(Glyph, Glyph)] = [(.flag8Up, .flag8Down), (.flag16Up, .flag16Down), (.flag32Up, .flag32Down), (.flag64Up, .flag64Down)]
                let g = flags[value.flags - 1]
                add(.glyph(p.up ? g.0 : g.1, CGPoint(x: x - 0.06 * sp, y: tip), scale: 1))
            }
            p.top = min(p.top, tip)
            p.bottom = max(p.bottom, tip)
        }
        drawGraces(&pen, &p, right: p.x - accidentalWidth(e, accidentals) - (displaced.contains(-1) ? wide * sp : 0), graces)
        pen.cover(p.top)
        pen.cover(p.bottom)
    }

    /// Notas pequenas à esquerda da principal, com haste para cima.
    private func drawGraces(_ pen: inout StaffPen, _ p: inout Placed, right: CGFloat, _ accidentals: [Int?]) {
        guard let grace = p.event.grace, !p.graces.isEmpty, accidentals.count == p.graces.count else { return }
        let id = p.event.id
        let k = Self.graceScale
        func add(_ op: DrawOp) { pen.items.append(DrawItem(op: op, event: id, symbol: .grace(id))) }
        let (offsets, width) = graceOffsets(accidentals)
        let tip = min(y(p.graces.max()!) - 2.3 * sp, 1.5 * sp)
        var stems: [CGFloat] = []
        for (i, position) in p.graces.enumerated() {
            let x = right - width + offsets[i]
            for l in stride(from: -2, through: position, by: -2) { ledger(&pen, x, l, id, headWidth * k, .grace(id)) }
            for l in stride(from: 10, through: position, by: 2) { ledger(&pen, x, l, id, headWidth * k, .grace(id)) }
            add(.glyph(.noteheadBlack, CGPoint(x: x, y: y(position)), scale: k))
            if let a = accidentals[i] {
                let g: Glyph = [-2: .doubleFlat, -1: .flat, 0: .natural, 1: .sharp, 2: .doubleSharp][a]!
                add(.glyph(g, CGPoint(x: x - (CGFloat(g.metrics.width) * k + 0.12) * sp, y: y(position)), scale: k))
            }
            let stem = x + (headWidth * k - 0.05) * sp
            stems.append(stem)
            add(.line(CGPoint(x: stem, y: y(position) - 0.1 * sp), CGPoint(x: stem, y: tip), width: 0.1 * sp))
            p.bottom = max(p.bottom, y(position) + 0.4 * sp)
        }
        if stems.count == 1 {
            add(.glyph(.flag8Up, CGPoint(x: stems[0] - 0.05 * sp, y: tip), scale: k))
        } else {
            for level in 0..<2 {
                let top = tip + CGFloat(level) * 0.5 * sp
                let a = stems[0] - 0.05 * sp
                let b = stems.last! + 0.05 * sp
                add(.polygon([CGPoint(x: a, y: top), CGPoint(x: b, y: top), CGPoint(x: b, y: top + 0.3 * sp), CGPoint(x: a, y: top + 0.3 * sp)]))
            }
        }
        if grace.slash { add(.line(CGPoint(x: stems[0] - 0.55 * sp, y: tip + 1.35 * sp), CGPoint(x: stems[0] + 0.75 * sp, y: tip + 0.3 * sp), width: 0.12 * sp)) }
        p.top = min(p.top, tip)
    }

    private func ledger(_ pen: inout StaffPen, _ x: CGFloat, _ position: Int, _ id: UUID, _ width: CGFloat, _ symbol: ScoreSymbol? = nil) {
        pen.items.append(
            DrawItem(
                op: .line(CGPoint(x: x - 0.35 * sp, y: y(position)), CGPoint(x: x + (width + 0.35) * sp, y: y(position)), width: 0.16 * sp),
                event: id, symbol: symbol))
    }

    /// Em segundas, uma das cabeças passa para o outro lado da haste.
    private func displacedHeads(_ p: Placed) -> [CGFloat] {
        var out = Array(repeating: CGFloat(0), count: p.positions.count)
        let order = p.up || !p.event.duration.value.hasStem ? Array(p.positions.indices) : p.positions.indices.reversed()
        for (a, b) in zip(order, order.dropFirst()) where abs(p.positions[a] - p.positions[b]) == 1 && out[a] == 0 {
            out[b] = p.up || !p.event.duration.value.hasStem ? 1 : -1
        }
        return out
    }

    private func eventBox(_ p: Placed) -> EventBox {
        let displaced = displacedHeads(p)
        let heads = zip(p.positions, displaced).enumerated().map { i, h in
            EventBox.Head(
                step: p.event.notes[i].pitch.step,
                rect: CGRect(x: p.x + h.1 * headWidth(p.event) * sp, y: y(h.0) - 0.5 * sp, width: headWidth(p.event) * sp, height: sp))
        }
        let width = p.event.isRest ? CGFloat(restGlyph(p.event.duration.value).metrics.width) : headWidth(p.event)
        return EventBox(
            id: p.event.id, location: p.location, tick: p.tick, ticks: p.event.ticks,
            rect: CGRect(x: p.x, y: p.top, width: width * sp, height: max(sp, p.bottom - p.top)), heads: heads, stemUp: p.up,
            stemTip: p.tip.map { CGPoint(x: stemX(p), y: $0) })
    }

    // MARK: Quiálteras e marcas

    private func drawTuplets(_ pen: inout StaffPen, _ placed: inout [Placed], _ beams: [Range<Int>]) {
        var i = 0
        while i < placed.count {
            guard let t = placed[i].event.duration.tuplet else {
                i += 1
                continue
            }
            var j = i
            while j + 1 < placed.count, placed[j + 1].event.duration.tuplet?.id == t.id { j += 1 }
            let group = placed[i...j]
            let up = group.filter(\.up).count * 2 >= group.count
            let edge = up ? min(group.map(\.top).min()!, 0) - 0.9 * sp : max(group.map(\.bottom).max()!, 4 * sp) + 0.9 * sp
            let x1 = group.first!.x
            let x2 = group.last!.x + headWidth * sp
            let digits = "\(t.actual)".compactMap(\.wholeNumberValue).map { Glyph(rawValue: 0xE880 + UInt32($0))! }
            let width = digits.reduce(0) { $0 + CGFloat($1.metrics.width) } * sp
            var x = (x1 + x2 - width) / 2
            let baseline = edge + 0.7 * sp - (up ? 0.4 : 0) * sp
            for d in digits {
                pen.items.append(DrawItem(op: .glyph(d, CGPoint(x: x, y: baseline), scale: 1), symbol: .tuplet(t.id)))
                x += CGFloat(d.metrics.width) * sp
            }
            if !beams.contains(i..<(j + 1)) {
                let hook = (up ? 0.7 : -0.7) * sp
                let mid = baseline - 0.7 * sp
                for (a, b, h) in [(x1, (x1 + x2 - width) / 2 - 0.4 * sp, x1), ((x1 + x2 + width) / 2 + 0.4 * sp, x2, x2)] where b > a {
                    pen.items.append(DrawItem(op: .line(CGPoint(x: a, y: mid), CGPoint(x: b, y: mid), width: 0.16 * sp), symbol: .tuplet(t.id)))
                    pen.items.append(DrawItem(op: .line(CGPoint(x: h, y: mid), CGPoint(x: h, y: mid + hook), width: 0.16 * sp), symbol: .tuplet(t.id)))
                }
            }
            pen.cover(baseline - 1.6 * sp)
            pen.cover(baseline + 0.2 * sp)
            // Marcas e dinâmicas desviam do número.
            for n in i...j {
                if up { placed[n].top = min(placed[n].top, baseline - 1.6 * sp) } else { placed[n].bottom = max(placed[n].bottom, baseline) }
            }
            i = j + 1
        }
    }

    private func drawMarks(_ pen: inout StaffPen, _ p: inout Placed, two: Bool) {
        let marks = p.event.marks ?? []
        let id = p.event.id
        let centre = p.x + headWidth / 2 * sp
        func add(_ mark: Mark, _ g: Glyph, _ y: CGFloat) {
            pen.items.append(
                DrawItem(op: .glyph(g, CGPoint(x: centre - CGFloat(g.metrics.left + g.metrics.right) / 2 * sp, y: y), scale: 1), event: id, symbol: .mark(id, mark)))
        }
        // Junto à cabeça, do lado oposto à haste.
        let above = two ? p.location.voice == 0 : !p.up
        let near: [(Mark, Glyph, Glyph)] = [
            (.staccato, .staccato, .staccato), (.staccatissimo, .staccatissimoAbove, .staccatissimoBelow), (.tenuto, .tenuto, .tenuto),
            (.accent, .accentAbove, .accentBelow),
        ]
        var edge = above ? p.top - 0.5 * sp : p.bottom + 0.5 * sp
        if !p.event.isRest {
            for (mark, up, down) in near where marks.contains(mark) {
                let g = above ? up : down
                let height = CGFloat(g.metrics.top - g.metrics.bottom) * sp
                // Dentro da pauta, centraliza no espaço para não cobrir linhas.
                if edge > 0, edge < 4 * sp { edge = ((edge / sp - 0.5).rounded(above ? .down : .up) + 0.5) * sp }
                let middle = above ? edge - height / 2 : edge + height / 2
                add(mark, g, middle + CGFloat(g.metrics.top + g.metrics.bottom) / 2 * sp)
                edge += (above ? -1 : 1) * (height + 0.35 * sp)
                if above { p.top = min(p.top, edge) } else { p.bottom = max(p.bottom, edge) }
            }
        }
        // Sempre acima da pauta.
        var y = min(p.top, 0) - 0.6 * sp
        let high: [(Mark, Glyph)] = [
            (.marcato, .marcatoAbove), (.downBow, .downBow), (.upBow, .upBow), (.mordent, .mordent), (.turn, .turn), (.trill, .trill),
            (.fermata, .fermataAbove),
        ]
        for (mark, g) in high where marks.contains(mark) {
            add(mark, g, y + CGFloat(g.metrics.bottom) * sp)
            y -= (CGFloat(g.metrics.top - g.metrics.bottom) + 0.4) * sp
            p.top = min(p.top, y)
        }
        if let t = p.event.text, !t.isEmpty {
            pen.items.append(DrawItem(op: .text(t, CGPoint(x: p.x, y: y - 0.2 * sp), .italic, size: 2.1 * sp, .left), event: id, symbol: .text(id)))
            y -= 2.4 * sp
            p.top = min(p.top, y)
        }
        pen.cover(p.top)
        pen.cover(p.bottom)
    }

    // MARK: Ligaduras

    private func curve(_ pen: inout StaffPen, _ a: CGPoint, _ b: CGPoint, height: CGFloat, id: UUID, _ symbol: ScoreSymbol) {
        let dx = b.x - a.x
        pen.items.append(
            DrawItem(
                op: .curve(
                    a, CGPoint(x: a.x + dx * 0.25, y: a.y + height * 1.33), CGPoint(x: b.x - dx * 0.25, y: b.y + height * 1.33), b,
                    thickness: 0.22 * sp), event: id, symbol: symbol))
        pen.cover(min(a.y, b.y) + min(0, height))
        pen.cover(max(a.y, b.y) + max(0, height))
    }

    private func tieAbove(_ p: Placed, _ n: Int) -> Bool {
        if twoVoices((p.location.part, p.location.staff), p.measure) { return p.location.voice == 0 }
        return p.event.notes.count == 1 ? !p.up : n * 2 >= p.event.notes.count
    }

    private func drawTies(
        _ pen: inout StaffPen, _ placed: [Placed], staff: [StaffMeasure], voice: Int, range: Range<Int>, boxes: [MeasureBox], endX: CGFloat
    ) {
        for (i, p) in placed.enumerated() {
            for (n, note) in p.event.notes.enumerated() where note.tied == true {
                let above = tieAbove(p, n)
                let y = y(p.positions[n]) + (above ? -0.55 : 0.55) * sp
                let from = CGPoint(x: p.x + (headWidth * 0.8) * sp, y: y)
                var to = CGPoint(x: endX, y: y)
                if i + 1 < placed.count { to.x = placed[i + 1].x + headWidth * 0.2 * sp }
                let h = min(1.2 * sp, 0.35 * sp + (to.x - from.x) * 0.06)
                curve(&pen, from, to, height: above ? -h : h, id: p.event.id, .tie(p.event.id, step: note.pitch.step))
            }
        }
        // Continuação no começo do sistema.
        if range.lowerBound > 0, let first = placed.first, first.measure == range.lowerBound,
            let last = staff[range.lowerBound - 1].voices[voice].last
        {
            for n in last.notes where n.tied == true {
                guard let i = first.event.notes.firstIndex(where: { $0.pitch == n.pitch }) else { continue }
                let above = tieAbove(first, i)
                let y = y(first.positions[i]) + (above ? -0.55 : 0.55) * sp
                curve(
                    &pen, CGPoint(x: max(boxes[0].x0, first.x - 2.5 * sp), y: y), CGPoint(x: first.x + headWidth * 0.2 * sp, y: y),
                    height: (above ? -0.5 : 0.5) * sp, id: first.event.id, .tie(last.id, step: n.pitch.step))
            }
        }
    }

    private func drawSlurs(
        _ pen: inout StaffPen, _ placed: [Placed], _ lane: (part: Int, staff: Int), voice: Int, range: Range<Int>, boxes: [MeasureBox],
        endX: CGFloat
    ) {
        func side(_ p: Placed) -> Bool { twoVoices(lane, p.measure) ? voice == 0 : !p.up }
        func point(_ p: Placed, above: Bool) -> CGPoint {
            // Do lado da haste a curva sai da ponta; do outro, da cabeça.
            let y = above ? p.top - 0.4 * sp : p.bottom + 0.4 * sp
            return CGPoint(x: p.x + headWidth / 2 * sp, y: y)
        }
        func arc(_ a: CGPoint, _ b: CGPoint, above: Bool, between: ArraySlice<Placed>, id: UUID) {
            var h = min(3.2 * sp, 0.8 * sp + (b.x - a.x) * 0.07)
            // Levanta o arco para passar por cima das notas do meio.
            for p in between {
                let t = (p.x - a.x) / max(1, b.x - a.x)
                let chord = a.y + (b.y - a.y) * t
                let need = above ? chord - p.top + 0.6 * sp : p.bottom - chord + 0.6 * sp
                h = max(h, need / max(0.5, 4 * t * (1 - t)))
            }
            curve(&pen, a, b, height: above ? -h : h, id: id, .slur(id))
        }
        let index = Dictionary(uniqueKeysWithValues: placed.enumerated().map { ($1.event.id, $0) })
        for (i, p) in placed.enumerated() {
            guard let to = p.event.slurTo else { continue }
            if let j = index[to], j > i {
                let above = placed[i...j].contains(where: side)
                arc(point(p, above: above), point(placed[j], above: above), above: above, between: placed[(i + 1)..<j], id: p.event.id)
            } else if let target = order[to], target.measure >= range.upperBound {
                let above = side(p)
                var end = point(p, above: above)
                end.x = endX
                arc(point(p, above: above), end, above: above, between: placed[(i + 1)...], id: p.event.id)
            }
        }
        // Ligaduras que começaram em um sistema anterior.
        let voices = score.parts[lane.part].staves[lane.staff]
        for e in voices[..<range.lowerBound].lazy.flatMap({ $0.voices[voice] }) {
            guard let to = e.slurTo, let target = order[to], target.measure >= range.lowerBound else { continue }
            let start = boxes[0].contentX - 0.5 * sp
            if let j = index[to] {
                let above = side(placed[j])
                let b = point(placed[j], above: above)
                arc(CGPoint(x: min(start, b.x - 2 * sp), y: b.y), b, above: above, between: placed[..<j], id: e.id)
            } else if target.measure >= range.upperBound, let first = placed.first {
                let above = side(first)
                let a = point(first, above: above)
                arc(CGPoint(x: start, y: a.y), CGPoint(x: endX, y: a.y), above: above, between: placed[...], id: e.id)
            }
        }
    }

    // MARK: Dinâmicas e textos

    private func drawDynamics(
        _ pen: inout StaffPen, _ placed: [Placed], _ lane: (part: Int, staff: Int), range: Range<Int>, boxes: [MeasureBox], endX: CGFloat
    ) {
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.event.id, $0) })
        func bottom(_ x1: CGFloat, _ x2: CGFloat) -> CGFloat {
            placed.filter { $0.x > x1 - 2 * sp && $0.x < x2 + 2 * sp }.map(\.bottom).max() ?? 4 * sp
        }
        func width(_ d: Dynamic) -> CGFloat { glyphs(d).reduce(0) { $0 + CGFloat($1.metrics.width) } * sp }

        func hairpin(_ x1: CGFloat, _ x2: CGFloat, _ from: CGFloat, _ to: CGFloat, _ y: CGFloat, _ id: UUID) {
            guard x2 > x1 else { return }
            for s in [-1.0, 1.0] {
                pen.items.append(
                    DrawItem(
                        op: .line(CGPoint(x: x1, y: y + s * from * sp), CGPoint(x: x2, y: y + s * to * sp), width: 0.16 * sp), event: id, symbol: .hairpin(id)))
            }
            pen.cover(y + sp)
        }
        var wedges: [(CGFloat, CGFloat)] = []
        for p in placed {
            var x = p.x
            var line = max(6.8 * sp, bottom(p.x, p.x + 3 * sp) + 1.9 * sp)
            // O regulador e as dinâmicas das pontas ficam na mesma altura.
            if let h = p.event.hairpin {
                let end = byID[h.to]?.x ?? endX
                line = max(line, bottom(p.x, end) + 1.9 * sp)
                wedges.append((p.x, end))
            }
            if let d = p.event.dynamic {
                let start = p.x + headWidth / 2 * sp - width(d) / 2
                x = start
                for g in glyphs(d) {
                    pen.items.append(DrawItem(op: .glyph(g, CGPoint(x: x, y: line), scale: 1), event: p.event.id, symbol: .dynamic(p.event.id)))
                    x += CGFloat(g.metrics.width) * sp
                }
                x += 0.5 * sp
                pen.cover(line + 0.6 * sp)
            }
            if let h = p.event.hairpin, let target = order[h.to] {
                let open: CGFloat = 0.65
                let y = line - 0.45 * sp
                if let to = byID[h.to], to.x > p.x {
                    let end = to.event.dynamic.map { to.x + headWidth / 2 * sp - width($0) / 2 - 0.4 * sp } ?? to.x + headWidth * sp
                    hairpin(x, end, h.crescendo ? 0 : open, h.crescendo ? open : 0, y, p.event.id)
                } else if target.measure >= range.upperBound {
                    hairpin(x, endX, h.crescendo ? 0 : open, h.crescendo ? open * 0.6 : open * 0.4, y, p.event.id)
                }
            }
            if let t = p.event.expression, !t.isEmpty {
                let hasSymbol = p.event.dynamic != nil || wedges.contains { $0.0 <= p.x && p.x < $0.1 }
                let y = line + (hasSymbol ? 2 : 0) * sp
                pen.items.append(DrawItem(op: .text(t, CGPoint(x: p.x, y: y), .italic, size: 2.1 * sp, .left), event: p.event.id, symbol: .expression(p.event.id)))
                pen.cover(y + 0.6 * sp)
            }
        }
        // Continuação de reguladores do sistema anterior.
        for e in score.parts[lane.part].staves[lane.staff][..<range.lowerBound].lazy.flatMap({ $0.voices.joined() }) {
            guard let h = e.hairpin, let target = order[h.to], target.measure >= range.lowerBound else { continue }
            let end = byID[h.to].map { $0.x - 0.5 * sp } ?? endX
            let start = min(boxes[0].contentX, end - 2 * sp)
            hairpin(start, end, h.crescendo ? 0.3 : 0.4, h.crescendo ? 0.65 : 0, max(6.35 * sp, bottom(start, end) + 1.5 * sp), e.id)
        }
    }

    /// Cifras em uma linha acima de tudo.
    private func drawChords(_ pen: inout StaffPen, _ lane: (part: Int, staff: Int), range: Range<Int>, boxes: [MeasureBox]) {
        let staff = score.parts[lane.part].staves[lane.staff]
        guard range.contains(where: { staff[$0].chords != nil }) else { return }
        let line = min(pen.minY, -0.6 * sp) - 0.9 * sp
        for (m, box) in zip(range, boxes) {
            for c in staff[m].chords ?? [] {
                guard let x = box.columns.first(where: { $0.tick == c.tick })?.x else { continue }
                pen.items.append(
                    DrawItem(
                        op: .text(c.text, CGPoint(x: x, y: line), .roman, size: Self.chordSize * sp, .left),
                        symbol: .chord(part: lane.part, staff: lane.staff, measure: m, tick: c.tick)))
            }
        }
        pen.cover(line - 2.2 * sp)
    }

    /// Estrofes em linhas abaixo de tudo.
    private func drawLyrics(_ pen: inout StaffPen, _ voices: [[Placed]], endX: CGFloat) {
        let verses = voices.joined().map { $0.event.lyrics?.count ?? 0 }.max() ?? 0
        guard verses > 0 else { return }
        let first = max(pen.maxY, 4.6 * sp) + 2.4 * sp
        for verse in 0..<verses {
            let line = first + CGFloat(verse) * 2.7 * sp
            for placed in voices {
                /// Fim da última sílaba, e se ela continua na próxima.
                var end: (x: CGFloat, hyphen: Bool, id: UUID)?
                func hyphen(until x: CGFloat) {
                    guard let e = end, e.hyphen else { return }
                    let middle = (e.x + x) / 2
                    let half = min(0.45 * sp, max(0.15 * sp, (x - e.x) / 2 - 0.1 * sp))
                    pen.items.append(
                        DrawItem(op: .line(CGPoint(x: middle - half, y: line - 0.7 * sp), CGPoint(x: middle + half, y: line - 0.7 * sp), width: 0.16 * sp), event: e.id))
                }
                for p in placed {
                    guard let text = p.event.lyric(verse) else { continue }
                    if text == "_" {
                        guard let e = end, !e.hyphen else { continue }
                        let to = p.x + headWidth * sp
                        pen.items.append(
                            DrawItem(op: .line(CGPoint(x: e.x + 0.2 * sp, y: line), CGPoint(x: to, y: line), width: 0.13 * sp), event: p.event.id, symbol: .lyric(p.event.id, verse: verse)))
                        end?.x = to - 0.2 * sp
                        continue
                    }
                    let continues = text.hasSuffix("-")
                    // Elisão: duas vogais na mesma nota.
                    let shown = (continues ? String(text.dropLast()) : text).replacingOccurrences(of: "_", with: "‿")
                    let centre = p.x + headWidth / 2 * sp
                    let half = textWidth(shown, Self.lyricSize) / 2
                    hyphen(until: centre - half)
                    pen.items.append(
                        DrawItem(
                            op: .text(shown, CGPoint(x: centre, y: line), .roman, size: Self.lyricSize * sp, .center), event: p.event.id,
                            symbol: .lyric(p.event.id, verse: verse)))
                    end = (centre + half, continues, p.event.id)
                }
                // A palavra continua no próximo sistema.
                if let e = end, e.hyphen { hyphen(until: min(endX, e.x + 2 * sp)) }
            }
            pen.cover(line + 0.7 * sp)
        }
    }

    private func glyphs(_ d: Dynamic) -> [Glyph] {
        d.rawValue.map { ["p": .dynP, "m": .dynM, "f": .dynF, "s": .dynS, "z": .dynZ][$0]! }
    }

    /// Andamento, ensaio e casas, acima da primeira pauta do sistema.
    private func drawAbove(_ pen: inout StaffPen, range: Range<Int>, boxes: [MeasureBox]) {
        let base = min(pen.minY, (range.lowerBound > 0 ? -3.3 : -1.5) * sp)
        var lowest = base
        for (i, m) in range.enumerated() {
            guard let ending = score.measures[m].ending else { continue }
            let y = base - 2.2 * sp
            let starts = m == 0 || score.measures[m - 1].ending != ending
            let ends = m + 1 == score.measures.count || score.measures[m + 1].ending != ending
            let x1 = boxes[i].x0 + 0.3 * sp
            let x2 = boxes[i].x1 - (ends ? 0.4 : -0.3) * sp
            pen.items.append(DrawItem(op: .line(CGPoint(x: x1, y: y), CGPoint(x: x2, y: y), width: 0.16 * sp)))
            if starts {
                pen.items.append(DrawItem(op: .line(CGPoint(x: x1, y: y), CGPoint(x: x1, y: y + 2 * sp), width: 0.16 * sp)))
                let label = ending.map { "\($0)." }.joined(separator: " ")
                pen.items.append(DrawItem(op: .text(label, CGPoint(x: x1 + 0.6 * sp, y: y + 1.8 * sp), .roman, size: 1.8 * sp, .left)))
            }
            if ends, score.measures[m].repeatEnd != nil {
                pen.items.append(DrawItem(op: .line(CGPoint(x: x2, y: y), CGPoint(x: x2, y: y + 2 * sp), width: 0.16 * sp)))
            }
            lowest = min(lowest, y - 0.4 * sp)
        }
        var top = lowest
        for (i, m) in range.enumerated() {
            var x = boxes[i].x0
            let info = score.measures[m]
            let y = lowest - 0.6 * sp
            if let r = info.rehearsal, !r.isEmpty {
                let w = (CGFloat(r.count) * 1.5 + 1.2) * sp
                let box = [CGPoint(x: x, y: y + 0.6 * sp), CGPoint(x: x + w, y: y + 0.6 * sp), CGPoint(x: x + w, y: y - 2 * sp), CGPoint(x: x, y: y - 2 * sp)]
                for (a, b) in zip(box, box.dropFirst() + box.prefix(1)) { pen.items.append(DrawItem(op: .line(a, b, width: 0.16 * sp))) }
                pen.items.append(DrawItem(op: .text(r, CGPoint(x: x + w / 2, y: y), .bold, size: 2.2 * sp, .center)))
                x += w + sp
                top = min(top, y - 2.4 * sp)
            }
            for l in info.landmarks ?? [] {
                let symbol = ScoreSymbol.landmark(measure: m, l)
                if l.atStart {
                    pen.items.append(DrawItem(op: .glyph(l == .segno ? .segno : .coda, CGPoint(x: x, y: y), scale: 0.9), symbol: symbol))
                    x += 3 * sp
                } else {
                    // Alinhado à barra em que a música salta. Dois no mesmo compasso ficam um sobre o outro.
                    let above = CGFloat((info.landmarks ?? []).filter { !$0.atStart }.firstIndex(of: l)!)
                    pen.items.append(
                        DrawItem(op: .text(l.name, CGPoint(x: boxes[i].x1 - 0.2 * sp, y: y - 2.6 * above * sp), .bold, size: 2.2 * sp, .right), symbol: symbol))
                    top = min(top, y - (2.6 * above + 2.2) * sp)
                }
                top = min(top, y - (l.atStart ? 3 : 0) * sp)
            }
            if let t = info.tempo {
                if let text = t.text, !text.isEmpty {
                    pen.items.append(DrawItem(op: .text(text, CGPoint(x: x, y: y), .bold, size: 2.4 * sp, .left)))
                    x += (CGFloat(text.count) * 1.35 + 0.8) * sp
                }
                let g: Glyph = [.whole: .metWhole, .half: .metHalf, .quarter: .metQuarter, .eighth: .met8th][t.beat.value] ?? .met16th
                pen.items.append(DrawItem(op: .glyph(g, CGPoint(x: x, y: y), scale: 0.62)))
                x += CGFloat(g.metrics.width) * 0.62 * sp
                for _ in 0..<t.beat.dots {
                    pen.items.append(DrawItem(op: .glyph(.metDot, CGPoint(x: x + 0.15 * sp, y: y), scale: 0.62)))
                    x += 0.45 * sp
                }
                let bpm = t.bpm == t.bpm.rounded() ? "\(Int(t.bpm))" : String(format: "%.1f", t.bpm)
                pen.items.append(DrawItem(op: .text("= \(bpm)", CGPoint(x: x + 0.5 * sp, y: y), .roman, size: 2.1 * sp, .left)))
                top = min(top, y - 2.6 * sp)
            }
        }
        pen.cover(top)
    }
}

extension EventBox {
    mutating func shift(_ dy: CGFloat) {
        rect.origin.y += dy
        for i in heads.indices { heads[i].rect.origin.y += dy }
        stemTip?.y += dy
    }
}
