import Foundation

#if canImport(FoundationXML)
    import FoundationXML
#endif

extension MusicXML {
    public static func importScore(_ data: Data, fallbackTitle: String) throws -> Imported {
        let root = try Node.parse(data)
        guard root.name == "score-partwise" else {
            throw ImportError.invalid(
                root.name == "score-timewise"
                    ? "MusicXML do tipo \"timewise\" não é aceito. Exporte como \"partwise\"."
                    : "O arquivo não é uma partitura MusicXML.")
        }
        var warnings = Set<String>()
        let partNodes = root.all("part")
        guard let first = partNodes.first, !first.all("measure").isEmpty else {
            throw ImportError.invalid("A partitura não tem compassos.")
        }
        let listed = Dictionary(
            root.first("part-list")?.all("score-part").map { ($0.attributes["id"] ?? "", $0) } ?? [],
            uniquingKeysWith: { a, _ in a })

        let count = partNodes.map { $0.all("measure").count }.max() ?? 0
        var parts: [(Instrument, Node)] = []
        for node in partNodes { parts.append((instrument(node, listed[node.attributes["id"] ?? ""]), node)) }

        let title = [root.first("work")?.text("work-title"), root.text("movement-title"), fallbackTitle]
            .compactMap { $0 }.first { !$0.isEmpty } ?? fallbackTitle
        var score = Score(title: title, instruments: parts.map(\.0), measureCount: count)
        score.composer = root.first("identification")?.all("creator").first { $0.attributes["type"] == "composer" }?.text ?? ""
        if root.first("work")?.text("work-title") != nil { score.subtitle = root.text("movement-title") }
        score.measures = Array(repeating: MeasureInfo(), count: count)

        // Percussão não traz armadura.
        let keyed = parts.firstIndex { !$0.0.isPercussion }
        for (p, (instrument, node)) in parts.enumerated() {
            if let info = listed[node.attributes["id"] ?? ""] {
                if let name = info.text("part-name"), !name.isEmpty { score.parts[p].name = name }
                if let a = info.text("part-abbreviation"), !a.isEmpty { score.parts[p].abbreviation = a }
                if let v = info.first("midi-instrument")?.text("volume").flatMap(Double.init) {
                    score.parts[p].volume = max(0, min(1, v / 100))
                }
                if let v = info.first("midi-instrument")?.text("pan").flatMap(Double.init) {
                    score.parts[p].pan = max(-1, min(1, v / 90))
                }
            }
            var reader = PartReader(score: score, part: p, instrument: instrument, isFirst: p == 0, givesKey: p == keyed)
            try reader.read(node.all("measure"))
            score = reader.score
            warnings.formUnion(reader.warnings)
        }
        if score.measures[0].time == nil { score.measures[0].time = TimeSignature(4, 4) }
        if score.measures[0].key == nil { score.measures[0].key = KeySignature(0) }
        if score.measures[0].tempo == nil { score.measures[0].tempo = Tempo(bpm: 120) }
        // Compasso incompleto é o que nenhuma parte preenche.
        for m in score.measures.indices where score.measures[m].length ?? 0 >= score.time(at: m).ticks { score.measures[m].length = nil }
        score.dropBrokenTies()
        return Imported(score: score, warnings: warnings.sorted())
    }

    private static func instrument(_ part: Node, _ info: Node?) -> Instrument {
        let attributes = part.all("measure").first?.all("attributes") ?? []
        let sign = attributes.lazy.compactMap { $0.first("clef")?.text("sign") }.first
        let staves = attributes.lazy.compactMap { $0.text("staves").flatMap(Int.init) }.first ?? 1
        if sign == "percussion" { return .with(id: "drums") }
        let name = info?.text("part-name") ?? ""
        let transpose = attributes.lazy.compactMap { $0.first("transpose") }.first.map(transposition)?.semitones ?? 0
        let program = info?.first("midi-instrument")?.text("midi-program").flatMap(Int.init).map { $0 - 1 }
        func rank(_ i: Instrument) -> Int {
            var r = 0
            if let program, i.program == program { r += 4 }
            if name.localizedCaseInsensitiveContains(i.name) { r += 6 }
            if i.transposeSemitones == transpose { r += 3 }
            if i.clefs.count == staves { r += 3 }
            return i.isPercussion ? -1 : r
        }
        // Em empate vence o primeiro do catálogo.
        var best = Instrument.all[0]
        for i in Instrument.all where rank(i) > rank(best) { best = i }
        return best
    }

    static func transposition(_ n: Node) -> (steps: Int, semitones: Int) {
        let octave = n.text("octave-change").flatMap(Int.init) ?? 0
        let chromatic = n.text("chromatic").flatMap(Double.init).map { Int($0) } ?? 0
        let diatonic = n.text("diatonic").flatMap(Int.init) ?? Int((Double(chromatic) * 7 / 12).rounded())
        return (diatonic + octave * 7, chromatic + octave * 12)
    }

    private struct PartReader {
        var score: Score
        let part: Int
        let instrument: Instrument
        let isFirst: Bool
        let givesKey: Bool
        var warnings = Set<String>()

        private var divisions = 1.0
        private var transpose = (steps: 0, semitones: 0)
        private var openSlurs: [String: UUID] = [:]
        private var openWedges: [String: (crescendo: Bool, from: UUID)] = [:]
        private var ending: [Int]?

        init(score: Score, part: Int, instrument: Instrument, isFirst: Bool, givesKey: Bool) {
            self.score = score
            self.part = part
            self.instrument = instrument
            self.isFirst = isFirst
            self.givesKey = givesKey
        }

        private struct Pending {
            var dynamic: Dynamic?
            var text: String?
            var expression: String?
            var wedge: (number: String, crescendo: Bool)?
        }

        mutating func read(_ measures: [Node]) throws {
            let staffCount = measures.lazy.flatMap { $0.all("attributes") }.compactMap { $0.text("staves").flatMap(Int.init) }.max() ?? 1
            let empty = Array(repeating: StaffMeasure(), count: score.measures.count)
            let clefs = instrument.clefs
            score.parts[part].staves = (0..<max(1, min(4, staffCount))).map { s in
                var staff = empty
                staff[0].clef = clefs[min(s, clefs.count - 1)]
                return staff
            }
            for (m, node) in measures.enumerated() { try read(node, m) }
        }

        private mutating func read(_ node: Node, _ m: Int) throws {
            var cursor = 0
            var extent = 0
            var lanes: [String: (staff: Int, voice: Int)] = [:]
            var nextVoice = [Int: Int]()
            var filled: [Int: Int] = [:]
            var pending: [Int: Pending] = [:]
            var tuplets: [String: (value: Tuplet, unit: Int, used: Int)] = [:]
            var chordTarget: (staff: Int, voice: Int, first: Int)?
            var graces: [Int: Grace] = [:]
            let staves = score.parts[part].staves.count

            for child in node.children {
                defer { extent = max(extent, cursor) }
                switch child.name {
                case "attributes": attributes(child, m, cursor)
                case "backup": cursor = max(0, cursor - ticks(child))
                case "forward": cursor += ticks(child)
                case "barline": barline(child, m)
                case "direction": direction(child, m, &pending)
                case "harmony":
                    let staff = max(0, min(staves - 1, (child.text("staff").flatMap(Int.init) ?? 1) - 1))
                    let offset = (child.text("offset").flatMap(Double.init) ?? 0) / divisions
                    let tick = cursor + (abs(offset) < 1000 ? Int((offset * Double(ticksPerQuarter)).rounded()) : 0)
                    if let c = chord(child), (0..<ticksPerQuarter * 512).contains(tick) { score.setChord(c, part: part, staff: staff, measure: m, tick: tick) }
                case "sound":
                    landmark(child.attributes, "", signs: [], m)
                    if isFirst, let t = child.attributes["tempo"].flatMap(Double.init), t > 0, score.measures[m].tempo == nil {
                        score.measures[m].tempo = Tempo(importing: t)
                    }
                case "note":
                    if child.first("cue") != nil {
                        warnings.insert("Notas de deixa foram omitidas.")
                        continue
                    }
                    let staff = max(0, min(staves - 1, (child.text("staff").flatMap(Int.init) ?? 1) - 1))
                    let isChord = child.first("chord") != nil
                    if let g = child.first("grace") {
                        if isChord {
                            warnings.insert("Acordes em apojaturas foram reduzidos a uma nota.")
                        } else if var n = pitch(child) {
                            n.tied = nil
                            n.courtesy = nil
                            graces[staff, default: Grace([], slash: g.attributes["slash"] == "yes")].notes.append(n)
                        }
                        continue
                    }
                    if isChord {
                        // Sem alvo, a nota principal foi omitida e esta vai junto.
                        if let c = chordTarget, var note = pitch(child) {
                            let last = score.parts[part].staves[c.staff][m].voices[c.voice].count - 1
                            let tied = note.tied
                            for i in stride(from: c.first, through: last, by: 1) {
                                note.tied = i < last ? true : tied
                                score.parts[part].staves[c.staff][m].voices[c.voice][i].notes.append(note)
                                score.parts[part].staves[c.staff][m].voices[c.voice][i].separateHeads()
                            }
                        }
                        continue
                    }
                    let length = ticks(child)
                    let start = cursor
                    cursor += length
                    chordTarget = nil
                    let rest = child.first("rest")
                    if rest?.attributes["measure"] == "yes" || (rest != nil && length >= score.capacity(at: m) && start == 0) { continue }

                    let voiceName = "\(staff)/\(child.text("voice") ?? "1")"
                    if lanes[voiceName] == nil {
                        let v = nextVoice[staff, default: 0]
                        nextVoice[staff] = v + 1
                        lanes[voiceName] = (staff, v)
                    }
                    let lane = lanes[voiceName]!
                    guard lane.voice < 2 else {
                        warnings.insert("Só duas vozes por pauta são aceitas. As demais foram omitidas.")
                        continue
                    }
                    let key = lane.staff * 2 + lane.voice
                    if start > filled[key, default: 0] {
                        score.parts[part].staves[lane.staff][m].voices[lane.voice] += Event.rests(start - filled[key, default: 0])
                    }

                    var events = [Event(duration(child, length, voiceName, &tuplets), pitch(child).map { [$0] } ?? [])]
                    if abs(events[0].ticks - length) > 2 {
                        let split = Duration.decompose(length)
                        guard !split.isEmpty else {
                            warnings.insert("Alguns ritmos muito curtos foram omitidos.")
                            continue
                        }
                        events = Event.chain(events[0], split, tieLast: false)
                    }
                    if let q = pending.removeValue(forKey: staff) {
                        events[0].dynamic = q.dynamic
                        events[0].text = q.text
                        events[0].expression = q.expression
                        if let w = q.wedge { openWedges[w.number] = (w.crescendo, events[0].id) }
                    }
                    if rest == nil, let g = graces.removeValue(forKey: staff) { events[0].grace = Grace(Array(g.notes.prefix(8)), slash: g.slash) }
                    for l in child.all("lyric") { lyric(l, &events[0]) }
                    notations(child, &events[0], staff)
                    chordTarget = (lane.staff, lane.voice, score.parts[part].staves[lane.staff][m].voices[lane.voice].count)
                    score.parts[part].staves[lane.staff][m].voices[lane.voice] += events
                    filled[key] = start + events.reduce(0) { $0 + $1.ticks }
                default: break
                }
            }
            // Dinâmica depois da última nota: fica na última nota da pauta.
            for (s, q) in pending {
                if let v = score.parts[part].staves[s][m].voices.firstIndex(where: { !$0.isEmpty }) {
                    let i = score.parts[part].staves[s][m].voices[v].count - 1
                    if let d = q.dynamic, score.parts[part].staves[s][m].voices[v][i].dynamic == nil {
                        score.parts[part].staves[s][m].voices[v][i].dynamic = d
                    }
                    if let w = q.wedge { openWedges[w.number] = (w.crescendo, score.parts[part].staves[s][m].voices[v][i].id) }
                }
            }
            // Regulador que fecha depois da última nota da pauta termina nela.
            for w in closingWedges {
                guard let last = score.parts[part].staves[w.staff][m].voices.first(where: { !$0.isEmpty })?.last, last.id != w.from else { continue }
                close(w, at: last.id)
                closingWedges.removeAll { $0.from == w.from }
            }
            for s in 0..<staves {
                for v in 0..<2 where score.parts[part].staves[s][m].voices[v].allSatisfy({ $0.isRest && $0.dynamic == nil && $0.text == nil }) {
                    score.parts[part].staves[s][m].voices[v] = []
                }
            }
            if node.attributes["implicit"] == "yes" || m == 0 && node.attributes["number"] == "0", extent > 0 {
                score.measures[m].length = max(score.measures[m].length ?? 0, extent)
            }
            if isFirst { score.measures[m].ending = ending ?? score.measures[m].ending }
            if node.all("barline").contains(where: { $0.first("ending")?.attributes["type"] != "start" && $0.first("ending") != nil }) {
                ending = nil
            }
        }

        private mutating func lyric(_ n: Node, _ e: inout Event) {
            let verse = (n.attributes["number"].flatMap(Int.init) ?? 1) - 1
            guard (0..<Event.verses).contains(verse) else {
                warnings.insert("Só \(Event.verses) estrofes são aceitas. As demais foram omitidas.")
                return
            }
            // Várias sílabas na mesma nota vêm em vários <text>.
            let text = n.all("text").map(\.text).joined(separator: " ")
            if text.isEmpty {
                if n.first("extend") != nil { e.setLyric("_", verse: verse) }
            } else {
                e.setLyric(["begin", "middle"].contains(n.all("syllabic").last?.text) ? text + "-" : text, verse: verse)
            }
        }

        private func chord(_ n: Node) -> String? {
            guard let kind = n.first("kind") else { return nil }
            if kind.text == "none" { return kind.attributes["text"] ?? "N.C." }
            func note(_ tag: String) -> Pitch? {
                guard let g = n.first(tag), let l = g.text("\(tag)-step")?.first, Pitch.letters.contains(l) else { return nil }
                let alter = g.text("\(tag)-alter").flatMap(Double.init) ?? 0
                return Pitch(l, 4, alter: max(-2, min(2, Int(max(-9, min(9, alter)).rounded()))))
            }
            guard let root = note("root") else { return nil }
            let suffix = kind.attributes["text"] ?? ChordName.kinds.first { $0.0 == kind.text }?.1[0] ?? ""
            let text = ChordName.text(.init(root: root, kind: suffix, bass: note("bass")))
            guard transpose.semitones != instrument.transposeSemitones else { return text }
            return ChordName.map(text) {
                $0.transposed(steps: transpose.steps - instrument.transposeSteps, semitones: transpose.semitones - instrument.transposeSemitones)
            }
        }

        private func ticks(_ n: Node) -> Int {
            let d = n.text("duration").flatMap(Double.init) ?? 0
            guard d.isFinite, d > 0, d / divisions < 1000 else { return 0 }
            return Int((d / divisions * Double(ticksPerQuarter)).rounded())
        }

        private mutating func attributes(_ n: Node, _ m: Int, _ cursor: Int) {
            if let d = n.text("divisions").flatMap(Double.init), d > 0 { divisions = d }
            if let t = n.first("transpose") { transpose = MusicXML.transposition(t) }
            if givesKey, let k = n.first("key")?.text("fifths").flatMap(Int.init), !instrument.isPercussion {
                // A armadura é guardada em sons reais.
                let concert = KeySignature(k).written(forTransposition: -transpose.semitones)
                score.measures[m].key = m > 0 && score.key(at: m - 1) == concert ? nil : concert
            }
            if isFirst, let t = n.first("time"), let b = t.text("beats").flatMap(Int.init), let u = t.text("beat-type").flatMap(Int.init),
                (1...64).contains(b), [1, 2, 4, 8, 16, 32].contains(u)
            {
                score.measures[m].time = TimeSignature(b, u, symbol: t.attributes["symbol"].flatMap(TimeSignature.Symbol.init))
            } else if isFirst, n.first("time")?.text("beats")?.contains("+") == true {
                warnings.insert("Fórmulas de compasso compostas (como 3+2/8) não são aceitas.")
            }
            for c in n.all("clef") {
                let s = (c.attributes["number"].flatMap(Int.init) ?? 1) - 1
                guard s >= 0, s < score.parts[part].staves.count else { continue }
                guard let sign = c.text("sign").flatMap(Clef.Sign.init) else { continue }
                let clef = Clef(sign, line: c.text("line").flatMap(Int.init), octave: c.text("clef-octave-change").flatMap(Int.init) ?? 0)
                // Escrita depois da última nota, a clave já é do compasso seguinte.
                let late = cursor >= score.capacity(at: m)
                if !late {
                    score.setClef(clef, part: part, staff: s, measure: m, tick: cursor)
                } else if m + 1 < score.measures.count {
                    score.setClef(clef, part: part, staff: s, measure: m + 1)
                }
            }
        }

        private mutating func barline(_ n: Node, _ m: Int) {
            guard isFirst else { return }
            if n.first("repeat")?.attributes["direction"] == "forward" { score.measures[m].repeatStart = true }
            if let r = n.first("repeat"), r.attributes["direction"] == "backward" {
                score.measures[m].repeatEnd = max(2, min(16, r.attributes["times"].flatMap(Int.init) ?? 2))
            }
            if let e = n.first("ending"), e.attributes["type"] == "start" {
                let numbers = (e.attributes["number"] ?? "1").split { !$0.isNumber }.compactMap { Int($0) }
                ending = numbers.isEmpty ? [1] : numbers
            }
            if n.first("repeat") == nil {
                if n.text("bar-style") == "light-heavy" { score.measures[m].barline = .final }
                if n.text("bar-style") == "light-light" {
                    if n.attributes["location"] != "left" {
                        score.measures[m].barline = .double
                    } else if m > 0 {
                        score.measures[m - 1].barline = .double
                    }
                }
            }
        }

        private mutating func direction(_ n: Node, _ m: Int, _ pending: inout [Int: Pending]) {
            let staff = max(0, min(score.parts[part].staves.count - 1, (n.text("staff").flatMap(Int.init) ?? 1) - 1))
            var words: String?
            var metronome = false
            for type in n.all("direction-type") {
                for c in type.children {
                    switch c.name {
                    case "dynamics":
                        if let name = c.children.first?.name {
                            if let d = Dynamic(rawValue: name) {
                                pending[staff, default: Pending()].dynamic = d
                            } else {
                                warnings.insert("Dinâmica \"\(name)\" não é aceita e foi omitida.")
                            }
                        }
                    case "wedge":
                        let number = "\(staff)/\(c.attributes["number"] ?? "1")"
                        switch c.attributes["type"] {
                        case "crescendo": pending[staff, default: Pending()].wedge = (number, true)
                        case "diminuendo": pending[staff, default: Pending()].wedge = (number, false)
                        case "stop":
                            if let w = openWedges.removeValue(forKey: number) { closingWedges.append((w.crescendo, w.from, staff)) }
                        default: break
                        }
                    case "words": words = [words, c.text].compactMap { $0 }.joined(separator: " ")
                    case "rehearsal": if isFirst { score.measures[m].rehearsal = c.text }
                    case "metronome":
                        guard isFirst, let bpm = c.text("per-minute").flatMap(leadingNumber), bpm > 0,
                            let unit = c.text("beat-unit").flatMap(typeNames.firstIndex(of:)).flatMap(NoteValue.init)
                        else { continue }
                        score.measures[m].tempo = Tempo(importing: bpm, beat: Duration(unit, dots: c.all("beat-unit-dot").count))
                        metronome = true
                    default: break
                    }
                }
            }
            if let t = n.first("sound")?.attributes["tempo"].flatMap(Double.init), t > 0, isFirst, !metronome {
                score.measures[m].tempo = Tempo(importing: t)
                metronome = true
            }
            if landmark(n.first("sound")?.attributes ?? [:], words ?? "", signs: n.all("direction-type").flatMap(\.children).map(\.name), m) { return }
            guard let words, !words.isEmpty else { return }
            if metronome {
                score.measures[m].tempo?.text = words
            } else if n.attributes["placement"] == "below" {
                pending[staff, default: Pending()].expression = words
            } else {
                pending[staff, default: Pending()].text = words
            }
        }

        /// Saltos vêm no `sound`, no sinal desenhado ou só no texto.
        @discardableResult
        private mutating func landmark(_ a: [String: String], _ words: String = "", signs: [String] = [], _ m: Int) -> Bool {
            let t = words.lowercased().replacingOccurrences(of: " ", with: "")
            let tail = t.contains("alfine") ? "Fine" : t.contains("coda") ? "Coda" : ""
            var found: Landmark?
            if a["dacapo"] == "yes" || t.hasPrefix("d.c") || t.hasPrefix("dacapo") {
                found = Landmark(rawValue: "dc" + tail)
            } else if a["dalsegno"] != nil || t.hasPrefix("d.s") || t.hasPrefix("dalsegno") {
                found = Landmark(rawValue: "ds" + tail)
            } else if a["tocoda"] != nil || t == "tocoda" || t == "paraacoda" {
                found = .toCoda
            } else if a["fine"] != nil || t == "fine" {
                found = .fine
            } else if a["segno"] != nil || signs.contains("segno") {
                found = .segno
            } else if a["coda"] != nil || signs.contains("coda") {
                found = .coda
            }
            guard let found else { return false }
            if isFirst { score.measures[m].set(found, true) }
            return true
        }

        private var closingWedges: [(crescendo: Bool, from: UUID, staff: Int)] = []

        private func leadingNumber(_ s: String) -> Double? { Double(s.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }) }

        private func pitch(_ n: Node) -> Note? {
            let source = n.first("pitch") ?? n.first("unpitched")
            guard let source, let letter = (source.text("step") ?? source.text("display-step"))?.first, Pitch.letters.contains(letter),
                let octave = (source.text("octave") ?? source.text("display-octave")).flatMap(Int.init), (-1...10).contains(octave)
            else { return nil }
            let alter = source.text("alter").flatMap(Double.init) ?? 0
            var p = Pitch(letter, octave, alter: max(-2, min(2, Int(alter.rounded()))))
            // A parte pode vir com transposição diferente da do instrumento escolhido.
            if !instrument.isPercussion, transpose.semitones != instrument.transposeSemitones {
                p = p.transposed(
                    steps: transpose.steps - instrument.transposeSteps, semitones: transpose.semitones - instrument.transposeSemitones)
            }
            var note = Note(p)
            if n.all("tie").contains(where: { $0.attributes["type"] == "start" }) { note.tied = true }
            if n.first("accidental")?.attributes["cautionary"] == "yes" { note.courtesy = true }
            return note
        }

        private func duration(_ n: Node, _ length: Int, _ voice: String, _ tuplets: inout [String: (value: Tuplet, unit: Int, used: Int)]) -> Duration {
            guard let value = n.text("type").flatMap(typeNames.firstIndex(of:)).flatMap(NoteValue.init) else {
                return Duration.decompose(length).first ?? Duration(.quarter)
            }
            var d = Duration(value, dots: min(2, n.all("dot").count))
            guard let tm = n.first("time-modification"), let a = tm.text("actual-notes").flatMap(Int.init),
                let b = tm.text("normal-notes").flatMap(Int.init), (2...15).contains(a), (1...15).contains(b), a != b
            else {
                tuplets[voice] = nil
                return d
            }
            var group = tuplets[voice] ?? (Tuplet(actual: a, normal: b), value.ticks, 0)
            if group.value.actual != a || group.value.normal != b { group = (Tuplet(actual: a, normal: b), value.ticks, 0) }
            d.tuplet = group.value
            group.used += d.ticks
            let stop = n.all("notations").flatMap { $0.all("tuplet") }.contains { $0.attributes["type"] == "stop" }
            tuplets[voice] = stop || group.used >= group.unit * b ? nil : group
            return d
        }

        private mutating func close(_ w: (crescendo: Bool, from: UUID, staff: Int), at end: UUID) {
            if let l = score.location(of: w.from) { score[l].hairpin = Hairpin(crescendo: w.crescendo, to: end) }
        }

        private mutating func notations(_ n: Node, _ e: inout Event, _ staff: Int) {
            for w in closingWedges where w.staff == staff { close(w, at: e.id) }
            closingWedges.removeAll { $0.staff == staff }
            for block in n.all("notations") {
                for s in block.all("slur").sorted(by: { a, _ in a.attributes["type"] == "stop" }) {
                    let number = s.attributes["number"] ?? "1"
                    if s.attributes["type"] == "start" { openSlurs[number] = e.id }
                    if s.attributes["type"] == "stop", let from = openSlurs.removeValue(forKey: number), let l = score.location(of: from) {
                        score[l].slurTo = e.id
                    }
                }
                var marks: [Mark] = []
                for (tag, table) in [("articulations", articulations), ("ornaments", ornaments), ("technical", technical)] {
                    for c in block.all(tag).flatMap(\.children) {
                        if let mark = table.first(where: { $0.value == c.name })?.key { marks.append(mark) }
                    }
                }
                if block.first("fermata") != nil { marks.append(.fermata) }
                if !marks.isEmpty { e.marks = marks }
            }
        }
    }

    final class Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        var text = ""

        init(_ name: String, _ attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }

        func first(_ n: String) -> Node? { children.first { $0.name == n } }
        func all(_ n: String) -> [Node] { children.filter { $0.name == n } }
        func text(_ n: String) -> String? { first(n)?.text }

        static func parse(_ data: Data) throws -> Node {
            let delegate = Builder()
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            guard parser.parse(), let root = delegate.root else { throw ImportError.invalid("O arquivo XML está corrompido.") }
            return root
        }

        private final class Builder: NSObject, XMLParserDelegate {
            var root: Node?
            var stack: [Node] = []

            func parser(
                _: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?,
                attributes: [String: String]
            ) {
                let node = Node(name, attributes)
                stack.last?.children.append(node)
                if root == nil { root = node }
                stack.append(node)
            }
            func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) {
                let node = stack.removeLast()
                node.text = node.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            func parser(_: XMLParser, foundCharacters s: String) { stack.last?.text += s }
        }
    }
}
