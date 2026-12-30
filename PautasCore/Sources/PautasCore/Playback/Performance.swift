import Foundation

/// A partitura desenrolada no tempo: repetições expandidas, dinâmicas e articulações viram valores concretos.
public struct Performance: Sendable {
    public struct PlayedNote: Hashable, Sendable {
        public var part: Int
        public var start: Int
        public var length: Int
        public var midi: Int
        public var velocity: Int
    }
    public struct Bar: Hashable, Sendable {
        public var measure: Int
        public var start: Int
        public var length: Int
    }
    public struct TempoChange: Hashable, Sendable {
        public var tick: Int
        public var quartersPerMinute: Double
    }
    public struct Beat: Hashable, Sendable {
        public var tick: Int
        public var accented: Bool
    }

    public private(set) var bars: [Bar] = []
    public private(set) var notes: [PlayedNote] = []
    /// Cifras, tocadas ao piano. `part` é a parte em que cada uma está escrita.
    public private(set) var chords: [PlayedNote] = []
    public private(set) var tempos: [TempoChange] = []
    public private(set) var beats: [Beat] = []
    public var totalTicks: Int { bars.last.map { $0.start + $0.length } ?? 0 }

    public init(_ score: Score) {
        // Compasso com excesso toca por inteiro, para que o erro seja ouvido e nada suma.
        let lengths = score.measures.indices.map { m in
            max(score.capacity(at: m), score.parts.flatMap(\.staves).flatMap { [$0[m].ticks(voice: 0), $0[m].ticks(voice: 1)] }.max() ?? 0)
        }
        var t = 0
        for m in Performance.order(score.measures) {
            bars.append(Bar(measure: m, start: t, length: lengths[m]))
            t += lengths[m]
        }
        var linear: [Int] = []
        t = 0
        for l in lengths {
            linear.append(t)
            t += l
        }

        var perMeasure = Array(repeating: [PlayedNote](), count: score.measures.count)
        var fermatas = Array(repeating: [ClosedRange<Int>](), count: score.measures.count)
        for p in score.parts.indices {
            Performance.play(score, part: p, linear: linear, into: &perMeasure, fermatas: &fermatas)
        }

        if score.swing == true {
            for m in score.measures.indices where !score.time(at: m).isCompound {
                perMeasure[m] = Performance.swung(perMeasure[m], shift: max(0, score.time(at: m).ticks - lengths[m]))
            }
        }

        var tempo = 100.0
        for bar in bars {
            // Em uma repetição volta a valer o andamento daquele ponto da partitura.
            tempo = score.measures[...bar.measure].last { $0.tempo != nil }?.tempo?.quartersPerMinute ?? tempo
            if tempos.last?.quartersPerMinute != tempo { tempos.append(TempoChange(tick: bar.start, quartersPerMinute: tempo)) }
            if let f = fermatas[bar.measure].max(by: { $0.lowerBound < $1.lowerBound }) {
                tempos.append(TempoChange(tick: bar.start + f.lowerBound, quartersPerMinute: tempo / 2))
                tempos.append(TempoChange(tick: bar.start + f.upperBound, quartersPerMinute: tempo))
            }
            for n in perMeasure[bar.measure] {
                var n = n
                n.start += bar.start
                notes.append(n)
            }
            let time = score.time(at: bar.measure)
            // Na anacruse os pulsos contam a partir do fim.
            let missing = max(0, time.ticks - bar.length)
            for b in stride(from: 0, to: max(time.ticks, bar.length), by: time.beatTicks) where b >= missing {
                beats.append(Beat(tick: bar.start + b - missing, accented: b == 0))
            }
        }
        notes.sort { ($0.start, $0.part, $0.midi) < ($1.start, $1.part, $1.midi) }
        playChords(score)
    }

    /// Balanço de 2 para 1. Só muda os tempos feitos de colcheias: tercinas e semicolcheias ficam como estão.
    private static func swung(_ notes: [PlayedNote], shift: Int) -> [PlayedNote] {
        let q = ticksPerQuarter
        var other = Set<[Int]>()
        for n in notes where (n.start + shift) % q != 0 && (n.start + shift) % q != q / 2 { other.insert([n.part, (n.start + shift) / q]) }
        return notes.map { n in
            func moved(_ t: Int) -> Int {
                let (beat, f) = ((t + shift) / q, (t + shift) % q)
                guard !other.contains([n.part, beat]) else { return t }
                return beat * q - shift + (f < q / 2 ? f * 4 / 3 : q * 2 / 3 + (f - q / 2) * 2 / 3)
            }
            var n = n
            let end = moved(n.start + n.length)
            n.start = moved(n.start)
            n.length = max(1, end - n.start)
            return n
        }
    }

    /// Cada cifra é atacada de novo a cada compasso.
    private mutating func playChords(_ score: Score) {
        // A cifra vale até a próxima, de qualquer pauta: duas harmonias não soam juntas.
        var current: (part: Int, midi: [Int])?
        for bar in bars {
            var marks: [(tick: Int, part: Int, midi: [Int])] = []
            for (p, part) in score.parts.enumerated() {
                let transposition = part.instrument.isPercussion ? 0 : score.transposition(part: p).semitones
                for c in part.staves.flatMap({ $0[bar.measure].chords ?? [] }) where c.tick < bar.length && !marks.contains(where: { $0.tick == c.tick }) {
                    marks.append((c.tick, p, ChordName.midi(c.text, transposition: transposition)))
                }
            }
            marks.sort { $0.tick < $1.tick }
            // A cifra no contratempo acompanha a melodia balançada.
            if score.swing == true, !score.time(at: bar.measure).isCompound {
                for i in marks.indices where marks[i].tick % ticksPerQuarter == ticksPerQuarter / 2 { marks[i].tick += ticksPerQuarter / 6 }
            }
            if marks.first?.tick != 0, let current { marks.insert((0, current.part, current.midi), at: 0) }
            for (i, c) in marks.enumerated() {
                let end = i + 1 < marks.count ? marks[i + 1].tick : bar.length
                for n in c.midi { chords.append(PlayedNote(part: c.part, start: bar.start + c.tick, length: max(1, (end - c.tick) * 24 / 25), midi: n, velocity: 58)) }
            }
            current = marks.last.map { ($0.part, $0.midi) } ?? current
        }
        chords.sort { ($0.start, $0.midi) < ($1.start, $1.midi) }
    }

    /// Trecho a partir de `from`, com o tempo contado de zero e, se pedido, um compasso de contagem antes.
    /// Devolve também a duração da contagem.
    public func excerpt(from: Int, to: Int? = nil, countIn score: Score? = nil) -> (performance: Performance, lead: Int) {
        let to = to ?? totalTicks
        var out = self
        var lead = 0
        var count: [Beat] = []
        if let score, let bar = bars.last(where: { $0.start <= from }) {
            let time = score.time(at: bar.measure)
            // Na anacruse, ou no meio do compasso, conta também os tempos que faltam.
            lead = time.ticks + max(0, time.ticks - bar.length) + (from - bar.start)
            count = stride(from: 0, to: lead, by: time.beatTicks).map { Beat(tick: $0, accented: $0 % time.ticks == 0) }
        }
        func moved(_ n: PlayedNote) -> PlayedNote? {
            guard n.start >= from, n.start < to else { return nil }
            var n = n
            n.length = min(n.length, to - n.start)
            n.start += lead - from
            return n
        }
        out.notes = notes.compactMap(moved)
        out.chords = chords.compactMap(moved)
        out.beats = count + beats.filter { $0.tick >= from && $0.tick < to }.map { Beat(tick: $0.tick + lead - from, accented: $0.accented) }
        let start = tempos.last { $0.tick <= from }?.quartersPerMinute ?? 100
        out.tempos = [TempoChange(tick: 0, quartersPerMinute: start)]
            + tempos.filter { $0.tick > from && $0.tick < to }.map { TempoChange(tick: $0.tick + lead - from, quartersPerMinute: $0.quartersPerMinute) }
        out.bars = bars.filter { $0.start + $0.length > from && $0.start < to }.map { b in
            let start = max(b.start, from)
            return Bar(measure: b.measure, start: start + lead - from, length: min(b.start + b.length, to) - start)
        }
        return (out, lead)
    }

    /// Instantes em que o trecho entre dois compassos é tocado pela primeira vez.
    public func range(_ measures: ClosedRange<Int>) -> Range<Int>? {
        guard let first = bars.firstIndex(where: { $0.measure == measures.lowerBound }) else { return nil }
        let last = bars[first...].first { $0.measure == measures.upperBound } ?? bars[first]
        return bars[first].start..<last.start + last.length
    }

    /// Ordem dos compassos com repetições, casas e saltos.
    public static func order(_ measures: [MeasureInfo]) -> [Int] {
        var out: [Int] = []
        var m = 0
        var start = 0
        var pass = 1
        /// Salto já feito. Na volta não se repete nada e vale a última casa.
        var jump: Landmark?
        func isLastEnding(_ m: Int) -> Bool {
            let first = measures[...m].lastIndex { $0.ending == nil }.map { $0 + 1 } ?? 0
            let end = measures[m...].firstIndex { $0.ending == nil } ?? measures.count
            return measures[first..<end].compactMap { $0.ending?.max() }.max() == measures[m].ending?.max()
        }
        // O limite protege contra marcações contraditórias.
        while m < measures.count, out.count < measures.count * 16 {
            let info = measures[m]
            if info.repeatStart == true, m != start {
                start = m
                pass = 1
            }
            let marks = info.landmarks ?? []
            if let ending = info.ending, jump == nil ? !ending.contains(pass) : !isLastEnding(m) {
                m += 1
                // Depois das casas começa um trecho novo.
                if m < measures.count, measures[m].ending == nil {
                    pass = 1
                    start = m
                }
                continue
            }
            out.append(m)
            if let j = jump {
                if marks.contains(.fine), j == .dcFine || j == .dsFine { break }
                if marks.contains(.toCoda), j == .dcCoda || j == .dsCoda, let coda = measures[m...].dropFirst().firstIndex(where: { $0.landmarks?.contains(.coda) == true }) {
                    m = coda
                } else {
                    m += 1
                }
                continue
            }
            if let times = info.repeatEnd {
                // Com 3ª casa em diante, toca-se tantas vezes quantas forem as casas.
                let more = info.ending != nil && m + 1 < measures.count && measures[m + 1].ending?.contains(pass + 1) == true
                if pass < times || more {
                    pass += 1
                    m = start
                    continue
                }
                pass = 1
                start = m + 1
            }
            if let j = marks.first(where: Landmark.jumps.contains) {
                jump = j
                let segno = measures[...m].lastIndex { $0.landmarks?.contains(.segno) == true }
                m = [.ds, .dsFine, .dsCoda].contains(j) ? segno ?? 0 : 0
                continue
            }
            if info.repeatEnd == nil, info.ending != nil, m + 1 < measures.count, measures[m + 1].ending == nil {
                pass = 1
                start = m + 1
            }
            m += 1
        }
        return out
    }

    /// Segundos desde o início até um instante.
    public func seconds(at tick: Int) -> Double {
        var total = 0.0
        for (i, c) in tempos.enumerated() where c.tick < tick {
            let end = i + 1 < tempos.count ? min(tempos[i + 1].tick, tick) : tick
            total += Double(end - c.tick) / Double(ticksPerQuarter) * 60 / c.quartersPerMinute
        }
        return total
    }

    private static func play(
        _ score: Score, part p: Int, linear: [Int], into out: inout [[PlayedNote]], fermatas: inout [[ClosedRange<Int>]]
    ) {
        let part = score.parts[p]
        // Dinâmicas valem para a parte inteira, como na escrita de piano.
        var levels: [(tick: Int, velocity: Int)] = [(0, Dynamic.mf.velocity)]
        var onsets: [UUID: (tick: Int, dynamic: Dynamic?)] = [:]
        var hairpins: [(from: Int, h: Hairpin)] = []
        var slurs: [(staff: Int, voice: Int, from: Int, to: UUID)] = []
        for (s, staff) in part.staves.enumerated() {
            for m in staff.indices {
                for v in staff[m].voices.indices {
                    var t = linear[m]
                    for e in staff[m].voices[v] {
                        onsets[e.id] = (t, e.dynamic)
                        switch e.dynamic {
                        case .sf, .sfz, nil: break
                        case .fp: levels.append((t + 1, Dynamic.p.velocity))
                        case let d?: levels.append((t, d.velocity))
                        }
                        if let h = e.hairpin { hairpins.append((t, h)) }
                        if let to = e.slurTo { slurs.append((s, v, t, to)) }
                        t += e.ticks
                    }
                }
            }
        }
        levels.sort { $0.tick < $1.tick }
        func level(_ t: Int) -> Int { levels.last { $0.tick <= t }?.velocity ?? 76 }
        struct Ramp { var from: Int, to: Int, start: Int, end: Int }
        var ramps: [Ramp] = []
        for (from, h) in hairpins.sorted(by: { $0.from < $1.from }) {
            guard let end = onsets[h.to], end.tick > from else { continue }
            let start = level(from)
            let target = end.dynamic?.velocity ?? max(15, min(125, start + (h.crescendo ? 18 : -18)))
            ramps.append(Ramp(from: from, to: end.tick, start: start, end: target))
            // Sem dinâmica no fim, o nível alcançado permanece até a próxima indicação.
            if end.dynamic == nil {
                levels.append((end.tick, target))
                levels.sort { $0.tick < $1.tick }
            }
        }
        func velocity(_ t: Int, _ e: Event) -> Int {
            var v = level(t)
            if let r = ramps.last(where: { $0.from <= t && t < $0.to }) {
                v = r.start + (r.end - r.start) * (t - r.from) / (r.to - r.from)
            }
            if let d = e.dynamic, [.sf, .sfz, .fp].contains(d) { v = d.velocity }
            if e.marks?.contains(.accent) == true { v += 16 }
            if e.marks?.contains(.marcato) == true { v += 22 }
            return max(1, min(127, v))
        }
        let slurRanges = slurs.compactMap { s in onsets[s.to].map { (s.staff, s.voice, s.from, $0.tick) } }

        for s in part.staves.indices {
            for v in 0..<2 {
                var sustained: [Pitch] = []
                for m in part.staves[s].indices {
                    var t = 0
                    let voice = part.staves[s][m].voices[v]
                    for (i, e) in voice.enumerated() {
                        defer { t += e.ticks }
                        let marks = e.marks ?? []
                        if marks.contains(.fermata) { fermatas[m].append(t...(t + e.ticks)) }
                        let absolute = linear[m] + t
                        let slurred = slurRanges.contains { $0.0 == s && $0.1 == v && $0.2 <= absolute && absolute < $0.3 }
                        var ratio = slurred || marks.contains(.tenuto) ? 1.0 : 0.94
                        if marks.contains(.staccato) { ratio = 0.5 }
                        if marks.contains(.staccatissimo) { ratio = 0.3 }
                        if marks.contains(.marcato) { ratio = 0.8 }
                        // Apojaturas tomam o tempo do começo da nota: no máximo metade dela.
                        let graces = e.isRest ? [] : e.grace?.notes ?? []
                        let unit = graces.isEmpty ? 0 : min(e.grace!.slash ? ticksPerQuarter / 10 : ticksPerQuarter / 2, e.ticks / 2 / graces.count)
                        for (g, n) in graces.enumerated() {
                            out[m].append(
                                PlayedNote(part: p, start: t + g * unit, length: max(1, unit), midi: score.soundingMidi(n.pitch, part: p), velocity: max(1, velocity(absolute, e) - 8)))
                        }
                        let late = unit * graces.count
                        var carried: [Pitch] = []
                        for n in e.notes {
                            if n.tied == true { carried.append(n.pitch) }
                            if sustained.contains(n.pitch) { continue }
                            var length = Double(e.ticks) * ratio
                            var at = Location(part: p, staff: s, measure: m, voice: v, index: i)
                            var note = n
                            var held = e.ticks
                            while note.tied == true, let following = score.next(after: at),
                                let same = score[following].notes.first(where: { $0.pitch == n.pitch })
                            {
                                held += score[following].ticks
                                length = Double(held) * 0.97
                                at = following
                                note = same
                            }
                            let base = PlayedNote(
                                part: p, start: t + late, length: max(1, Int(length) - late), midi: score.soundingMidi(n.pitch, part: p),
                                velocity: velocity(absolute, e))
                            out[m] += ornament(base, n.pitch, marks, total: held - late, score: score, part: p, measure: m)
                        }
                        sustained = carried
                    }
                    if voice.isEmpty { sustained = [] }
                }
            }
        }
    }

    private static func ornament(
        _ n: PlayedNote, _ pitch: Pitch, _ marks: [Mark], total: Int, score: Score, part: Int, measure: Int
    ) -> [PlayedNote] {
        let instrument = score.parts[part].instrument
        guard !instrument.isPercussion else { return [n] }
        let key = score.writtenKey(part: part, measure: measure)
        func neighbour(_ d: Int) -> Int {
            var q = Pitch(step: pitch.step + d)
            q.alter = key.alter(letterIndex: q.letterIndex)
            return score.soundingMidi(q, part: part)
        }
        func sequence(_ pitches: [Int], unit: Int) -> [PlayedNote] {
            pitches.enumerated().map { i, midi in
                var x = n
                x.midi = midi
                x.start += i * unit
                x.length = i == pitches.count - 1 ? max(1, total - i * unit) : unit
                return x
            }
        }
        let fast = ticksPerQuarter / 8
        if marks.contains(.trill), total >= fast * 4 {
            let count = total / fast
            return sequence((0..<count).map { $0 % 2 == 0 ? n.midi : neighbour(1) }, unit: fast)
        }
        if marks.contains(.mordent), total > fast * 2 { return sequence([n.midi, neighbour(-1), n.midi], unit: fast) }
        if marks.contains(.turn), total > fast * 4 {
            return sequence([neighbour(1), n.midi, neighbour(-1), n.midi], unit: fast)
        }
        return [n]
    }
}
