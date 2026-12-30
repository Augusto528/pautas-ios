import Foundation

public enum ImportError: LocalizedError, Equatable {
    case invalid(String)
    public var errorDescription: String? {
        switch self {
        case .invalid(let why): why
        }
    }
}

/// Resultado de uma importação, com avisos do que não pôde ser preservado.
public struct Imported: Sendable {
    public var score: Score
    public var warnings: [String]

    public init(score: Score, warnings: [String]) {
        self.score = score
        self.warnings = warnings
    }
}

public enum MIDIFile {
    /// Divisão usual; `ticksPerQuarter` interno é grande demais para alguns programas.
    public static let division = 480

    // MARK: Exportação

    /// Tipo 1: faixa 0 com andamento, depois uma faixa por parte.
    /// `metronome` acrescenta uma última faixa de cliques, usada só na reprodução interna.
    public static func export(_ score: Score, metronome: Bool = false) -> Data {
        export(score, performance: Performance(score), metronome: metronome)
    }

    /// Com `metronome` vão também as cifras, na penúltima faixa. O arquivo exportado leva só o que está nas pautas.
    public static func export(_ score: Score, performance: Performance, metronome: Bool) -> Data {
        func midiTick(_ t: Int) -> Int { t * division / ticksPerQuarter }

        var conductor = Track()
        conductor.meta(0, 0x03, Array(score.title.utf8))
        for c in performance.tempos {
            let us = max(1, min(0xFF_FFFF, Int(60_000_000 / c.quartersPerMinute)))
            conductor.meta(midiTick(c.tick), 0x51, [UInt8(us >> 16), UInt8(us >> 8 & 255), UInt8(us & 255)])
        }
        var time: TimeSignature?
        var key: KeySignature?
        for bar in performance.bars {
            let t = score.time(at: bar.measure)
            if t != time {
                let power = t.unit.trailingZeroBitCount
                conductor.meta(
                    midiTick(bar.start), 0x58, [UInt8(t.beats), UInt8(power), UInt8(t.beatTicks * 24 / ticksPerQuarter), 8])
                time = t
            }
            let k = score.key(at: bar.measure)
            if k != key {
                conductor.meta(midiTick(bar.start), 0x59, [UInt8(bitPattern: Int8(k.fifths)), 0])
                key = k
            }
        }
        let end = midiTick(performance.totalTicks)
        var tracks = [conductor.finished(at: end)]

        let melodic = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15]
        var used = 0
        let byPart = Dictionary(grouping: performance.notes, by: \.part)
        for (p, part) in score.parts.enumerated() {
            var track = Track()
            track.meta(0, 0x03, Array(part.name.utf8))
            let channel: Int
            if part.instrument.isPercussion {
                channel = 9
            } else {
                channel = melodic[used % melodic.count]
                // Mais de 15 instrumentos: porta seguinte.
                if used >= melodic.count { track.meta(0, 0x21, [UInt8(used / melodic.count)]) }
                used += 1
            }
            track.add(0, [0xC0 | UInt8(channel), UInt8(part.instrument.program)])
            track.add(0, [0xB0 | UInt8(channel), 7, UInt8(max(0, min(127, part.volume * 127)))])
            track.add(0, [0xB0 | UInt8(channel), 10, UInt8(max(0, min(127, 64 + part.pan * 63)))])
            for n in byPart[p] ?? [] {
                track.note(n.midi, channel, n.velocity, midiTick(n.start), midiTick(n.start + n.length))
            }
            tracks.append(track.finished(at: end))
        }
        if metronome {
            var chords = Track()
            for n in performance.chords { chords.note(n.midi, 0, n.velocity, midiTick(n.start), midiTick(n.start + n.length)) }
            tracks.append(chords.finished(at: end))
            var track = Track()
            for b in performance.beats {
                let t = midiTick(b.tick)
                track.note(b.accented ? 76 : 77, 9, b.accented ? 120 : 90, t, t + division / 8)
            }
            tracks.append(track.finished(at: end))
        }

        var data = Data("MThd".utf8)
        data.append(big: 6, bytes: 4)
        data.append(big: 1, bytes: 2)
        data.append(big: tracks.count, bytes: 2)
        data.append(big: division, bytes: 2)
        for t in tracks { data.append(t) }
        return data
    }

    private struct Track {
        /// `order` põe note-off antes de note-on no mesmo instante, para notas repetidas soarem.
        var events: [(tick: Int, order: Int, bytes: [UInt8])] = []

        mutating func add(_ tick: Int, _ bytes: [UInt8], order: Int = 0) { events.append((tick, order, bytes)) }

        mutating func meta(_ tick: Int, _ type: UInt8, _ payload: [UInt8]) {
            add(tick, [0xFF, type] + Track.variable(payload.count) + payload)
        }

        mutating func note(_ midi: Int, _ channel: Int, _ velocity: Int, _ start: Int, _ end: Int) {
            add(start, [0x90 | UInt8(channel), UInt8(midi), UInt8(velocity)], order: 2)
            add(max(start + 1, end), [0x80 | UInt8(channel), UInt8(midi), 0], order: 1)
        }

        func finished(at end: Int) -> Data {
            var body: [UInt8] = []
            var last = 0
            let sorted = events.enumerated().sorted {
                ($0.element.tick, $0.element.order, $0.offset) < ($1.element.tick, $1.element.order, $1.offset)
            }
            for (_, e) in sorted {
                body += Track.variable(e.tick - last) + e.bytes
                last = e.tick
            }
            body += Track.variable(max(0, end - last)) + [0xFF, 0x2F, 0]
            var data = Data("MTrk".utf8)
            data.append(big: body.count, bytes: 4)
            data.append(contentsOf: body)
            return data
        }

        static func variable(_ n: Int) -> [UInt8] {
            var out = [UInt8(n & 0x7F)]
            var rest = n >> 7
            while rest > 0 {
                out.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                rest >>= 7
            }
            return out
        }
    }

    // MARK: Importação

    private struct RawNote {
        var start: Double  // em semínimas
        var end: Double
        var midi: Int
    }

    private struct RawTrack {
        var name = ""
        var program = 0
        var drums = false
        var notes: [RawNote] = []
    }

    /// Quantiza em semicolcheias ou tercinas de colcheia, o que errar menos em cada tempo.
    public static func importScore(_ data: Data, title: String) throws -> Imported {
        let bytes = [UInt8](data)
        guard bytes.count > 14, bytes[0..<4].elementsEqual("MThd".utf8) else {
            throw ImportError.invalid("O arquivo não é um MIDI válido.")
        }
        func int(_ at: Int, _ n: Int) throws -> Int {
            guard at + n <= bytes.count else { throw ImportError.invalid("O arquivo MIDI está incompleto.") }
            return bytes[at..<at + n].reduce(0) { $0 << 8 | Int($1) }
        }
        let division = try int(12, 2)
        guard division & 0x8000 == 0, division > 0 else {
            throw ImportError.invalid("MIDI com tempo SMPTE não é aceito.")
        }
        var pos = try 8 + int(4, 4)
        var tracks: [RawTrack] = []
        var tempos: [(Double, Double)] = []
        var times: [(Double, TimeSignature)] = []
        var keys: [(Double, KeySignature)] = []
        while pos + 8 <= bytes.count {
            let length = try int(pos + 4, 4)
            let isTrack = bytes[pos..<pos + 4].elementsEqual("MTrk".utf8)
            let end = min(bytes.count, pos + 8 + length)
            var i = pos + 8
            pos = end
            guard isTrack else { continue }

            func next() throws -> Int {
                guard i < end else { throw ImportError.invalid("O arquivo MIDI está incompleto.") }
                defer { i += 1 }
                return Int(bytes[i])
            }
            func variable() throws -> Int {
                var v = 0
                while true {
                    let b = try next()
                    v = v << 7 | (b & 0x7F)
                    if b & 0x80 == 0 { return v }
                    guard v < 1 << 28 else { throw ImportError.invalid("O arquivo MIDI está corrompido.") }
                }
            }
            var byChannel: [Int: RawTrack] = [:]
            var open: [Int: Double] = [:]
            var name = ""
            var tick = 0
            var running = 0
            while i < end {
                tick += try variable()
                let now = Double(tick) / Double(division)
                var status = try next()
                if status < 0x80 {
                    i -= 1
                    status = running
                }
                switch status {
                case 0xFF:
                    let type = try next()
                    let count = try variable()
                    guard i + count <= end else { throw ImportError.invalid("O arquivo MIDI está incompleto.") }
                    let payload = bytes[i..<i + count].map(Int.init)
                    i += count
                    if type == 0x03 { name = String(bytes: payload.map(UInt8.init), encoding: .utf8) ?? String(bytes: payload.map(UInt8.init), encoding: .isoLatin1) ?? "" }
                    if type == 0x51, count == 3 {
                        let us = payload[0] << 16 | payload[1] << 8 | payload[2]
                        if us > 0 { tempos.append((now, 60_000_000 / Double(us))) }
                    }
                    if type == 0x58, count >= 2, (1...64).contains(payload[0]), payload[1] <= 5 {
                        times.append((now, TimeSignature(payload[0], 1 << payload[1])))
                    }
                    if type == 0x59, count >= 1 { keys.append((now, KeySignature(Int(Int8(truncatingIfNeeded: payload[0]))))) }
                    if type == 0x2F { i = end }
                case 0xF0, 0xF7:
                    i += try variable()
                case 0x80...0xEF:
                    running = status
                    let channel = status & 15
                    let a = try next()
                    let kind = status >> 4
                    let b = kind == 0xC || kind == 0xD ? 0 : try next()
                    var t = byChannel[channel] ?? RawTrack(drums: channel == 9)
                    let slot = channel << 8 | a
                    if kind == 0x9 && b > 0 || kind == 0x8 || kind == 0x9, let start = open.removeValue(forKey: slot) {
                        t.notes.append(RawNote(start: start, end: now, midi: a))
                    }
                    if kind == 0x9, b > 0 { open[slot] = now }
                    if kind == 0xC { t.program = a }
                    byChannel[channel] = t
                default:
                    throw ImportError.invalid("O arquivo MIDI está corrompido.")
                }
            }
            for (_, var t) in byChannel.sorted(by: { $0.key < $1.key }) where !t.notes.isEmpty {
                t.name = name
                tracks.append(t)
            }
        }
        guard !tracks.isEmpty else { throw ImportError.invalid("O MIDI não contém notas.") }

        var warnings: [String] = []
        let instruments = tracks.map { t -> Instrument in
            if t.drums { return .with(id: "drums") }
            let match = Instrument.all.filter { $0.program == t.program && !$0.isPercussion }
            return match.first { t.name.localizedCaseInsensitiveContains($0.name) } ?? match.first
                ?? Instrument.all.filter { !$0.isPercussion && $0.transposeSemitones == 0 }
                .min { abs($0.program - t.program) < abs($1.program - t.program) }!
        }
        let length = tracks.flatMap(\.notes).map(\.end).max() ?? 0
        guard length < 40_000 else { throw ImportError.invalid("O MIDI é longo demais.") }
        let first = times.first { $0.0 == 0 }?.1 ?? TimeSignature(4, 4)
        let key = keys.first { $0.0 == 0 }?.1 ?? KeySignature(0)
        var score = Score(
            title: title, instruments: instruments, measureCount: 1, time: first, key: key,
            tempo: Tempo(importing: (tempos.first?.1 ?? 120).rounded()))

        // Compassos até cobrir a música, com as mudanças arredondadas para a barra mais próxima.
        var starts = [0]
        while Double(starts.last! + score.time(at: starts.count - 1).ticks) / Double(ticksPerQuarter) < length - 0.02 {
            let m = starts.count
            starts.append(starts.last! + score.time(at: m - 1).ticks)
            score.appendMeasures(1)
            let from = Double(starts[m]) / Double(ticksPerQuarter)
            if let t = times.last(where: { $0.0 <= from + 0.1 })?.1, t != score.time(at: m - 1) { score.measures[m].time = t }
            if let k = keys.last(where: { $0.0 <= from + 0.1 })?.1, k != score.key(at: m - 1) { score.measures[m].key = k }
            let until = from + Double(score.time(at: m).ticks) / Double(ticksPerQuarter)
            if let b = tempos.last(where: { $0.0 >= from - 0.1 && $0.0 < until - 0.1 })?.1 {
                let current = score.measures[..<m].last { $0.tempo != nil }?.tempo?.bpm
                if b.rounded() != current { score.measures[m].tempo = Tempo(importing: b.rounded()) }
            }
        }

        for (p, track) in tracks.enumerated() {
            let instrument = instruments[p]
            if !track.name.isEmpty { score.parts[p].name = track.name }
            let staves = instrument.clefs.count
            for s in 0..<staves {
                let notes = staves == 1 ? track.notes : track.notes.filter { ($0.midi >= 60) == (s == 0) }
                write(notes, to: &score, part: p, staff: s, starts: starts)
            }
        }
        if tracks.contains(where: \.drums) {
            warnings.append("Na bateria, sons fora da notação usual foram aproximados.")
        }
        warnings.append("O ritmo foi ajustado à semicolcheia ou à tercina mais próxima.")
        return Imported(score: score, warnings: warnings)
    }

    private static func write(_ notes: [RawNote], to score: inout Score, part: Int, staff: Int, starts: [Int]) {
        guard !notes.isEmpty else { return }
        let q = ticksPerQuarter
        // Escolhe a grade de cada tempo pelo erro dos ataques.
        var errors: [Int: (binary: Double, triplet: Double)] = [:]
        func distance(_ x: Double, _ n: Double) -> Double { abs(x * n - (x * n).rounded()) / n }
        for n in notes {
            let beat = Int(n.start + 0.04)
            let x = n.start - Double(beat)
            errors[beat, default: (0, 0)].binary += distance(x, 4)
            errors[beat, default: (0, 0)].triplet += distance(x, 3)
        }
        func isTriplet(_ beat: Int) -> Bool { errors[beat].map { $0.triplet + 0.03 < $0.binary } ?? false }
        func quantize(_ x: Double) -> Int {
            let beat = Int(max(0, x) + 0.04)
            let grid = isTriplet(beat) ? 3.0 : 4.0
            return beat * q + Int(((x - Double(beat)) * grid).rounded()) * q / Int(grid)
        }
        var chords: [Int: (midis: Set<Int>, end: Int)] = [:]
        for n in notes {
            let start = quantize(n.start)
            // Figura mínima de uma célula da grade; staccato curto não vira pausa minúscula.
            let end = max(start + (isTriplet(start / q) ? q / 3 : q / 4), quantize(n.end))
            chords[start, default: ([], end)].midis.insert(n.midi)
            chords[start]!.end = max(chords[start]!.end, end)
        }
        let onsets = chords.keys.sorted()
        // shortcut: uma voz por pauta, notas longas são cortadas no próximo ataque; separar vozes se o MIDI polifônico importar.
        var spans: [(start: Int, end: Int, midis: Set<Int>)] = []
        var t = 0
        for (i, on) in onsets.enumerated() {
            if on > t { spans.append((t, on, [])) }
            let limit = i + 1 < onsets.count ? onsets[i + 1] : Int.max
            let end = min(chords[on]!.end, limit)
            spans.append((on, end, chords[on]!.midis))
            t = end
        }

        let instrument = score.parts[part].instrument
        for (m, start) in starts.enumerated() {
            let capacity = score.time(at: m).ticks
            let key = score.writtenKey(part: part, measure: m)
            var voice: [Event] = []
            var tuplet: (beat: Int, value: Tuplet)?
            for span in spans where span.start < start + capacity && span.end > start {
                var a = max(span.start, start)
                let b = min(span.end, start + capacity)
                let pitches = span.midis.map { midi -> Pitch in
                    if instrument.isPercussion {
                        return Pitch(step: Instrument.drumStep(midi))
                    }
                    return Pitch.spelled(midi: midi - instrument.transposeSemitones, key: key)
                }
                while a < b {
                    let beat = a / q
                    let nextBeat = (beat + 1) * q
                    var piece = b
                    var durations: [Duration]
                    if isTriplet(beat), a % q != 0 || b < nextBeat {
                        piece = min(b, nextBeat)
                        if tuplet?.beat != beat { tuplet = (beat, .usual(3)) }
                        durations = [Duration(piece - a == q / 3 ? .eighth : .quarter, tuplet: tuplet!.value)]
                    } else {
                        // Para antes de um tempo em tercina e não deixa síncope escondida.
                        if a % q != 0 { piece = min(b, nextBeat) }
                        var scan = (a / q + 1) * q
                        while scan < piece {
                            if isTriplet(scan / q), b < scan + q {
                                piece = scan
                                break
                            }
                            scan += q
                        }
                        durations = Duration.decompose(piece - a)
                        if durations.isEmpty { durations = [Duration(.sixteenth)] }
                    }
                    var event = Event(durations[0], pitches: pitches)
                    event.separateHeads()
                    if instrument.isPercussion == false, piece < span.end {
                        for i in event.notes.indices { event.notes[i].tied = true }
                    }
                    voice += Event.chain(event, durations, tieLast: false)
                    a = piece
                }
            }
            if !voice.allSatisfy(\.isRest) { score.parts[part].staves[staff][m].voices[0] = voice }
        }
        score.dropBrokenTies()
    }
}

extension Tempo {
    /// Arquivos de fora podem trazer andamentos que o projeto não aceita.
    init(importing bpm: Double, beat: Duration = Duration(.quarter)) { self.init(bpm: max(5, min(600, bpm)), beat: beat) }
}

extension Data {
    mutating func append(big value: Int, bytes: Int) {
        for i in (0..<bytes).reversed() { append(UInt8(truncatingIfNeeded: value >> (i * 8))) }
    }
}
