import Foundation

public enum MusicXML {
    static let typeNames = ["whole", "half", "quarter", "eighth", "16th", "32nd", "64th"]
    static let accidentalNames = [-2: "flat-flat", -1: "flat", 0: "natural", 1: "sharp", 2: "double-sharp"]
    static let articulations: [Mark: String] = [
        .staccato: "staccato", .staccatissimo: "staccatissimo", .tenuto: "tenuto", .accent: "accent",
        .marcato: "strong-accent",
    ]
    static let ornaments: [Mark: String] = [.trill: "trill-mark", .mordent: "mordent", .turn: "turn"]
    static let technical: [Mark: String] = [.upBow: "up-bow", .downBow: "down-bow"]

    public static func export(_ original: Score) -> Data {
        let score = original.transposed()
        // Menor divisão que representa todas as durações, para arquivos legíveis em outros programas.
        var g = ticksPerQuarter
        for m in score.measures.indices { g = gcd(g, score.capacity(at: m)) }
        for e in score.parts.flatMap(\.staves).joined().flatMap(\.voices).joined() { g = gcd(g, e.ticks) }
        for c in score.parts.flatMap(\.staves).joined().flatMap({ $0.clefs ?? [] }) { g = gcd(g, c.tick) }
        for c in score.parts.flatMap(\.staves).joined().flatMap({ $0.chords ?? [] }) { g = gcd(g, c.tick) }

        var x = Writer()
        x.raw("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>")
        x.raw(
            "<!DOCTYPE score-partwise PUBLIC \"-//Recordare//DTD MusicXML 4.0 Partwise//EN\" \"http://www.musicxml.org/dtds/partwise.dtd\">"
        )
        x.open("score-partwise", ["version": "4.0"])
        x.open("work")
        x.leaf("work-title", score.title)
        x.close("work")
        if let s = score.subtitle, !s.isEmpty { x.leaf("movement-title", s) }
        x.open("identification")
        if !score.composer.isEmpty { x.leaf("creator", score.composer, ["type": "composer"]) }
        x.open("encoding")
        x.leaf("software", "Pautas")
        x.close("encoding")
        x.close("identification")
        x.open("part-list")
        for (p, part) in score.parts.enumerated() {
            let id = "P\(p + 1)"
            x.open("score-part", ["id": id])
            x.leaf("part-name", part.name)
            x.leaf("part-abbreviation", part.abbreviation)
            x.open("score-instrument", ["id": "\(id)-I1"])
            x.leaf("instrument-name", part.name)
            x.close("score-instrument")
            x.open("midi-instrument", ["id": "\(id)-I1"])
            x.leaf("midi-channel", part.instrument.isPercussion ? "10" : "\([1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16][p % 15])")
            x.leaf("midi-program", "\(part.instrument.program + 1)")
            x.leaf("volume", String(format: "%.0f", part.volume * 100))
            x.leaf("pan", String(format: "%.0f", part.pan * 90))
            x.close("midi-instrument")
            x.close("score-part")
        }
        x.close("part-list")
        for p in score.parts.indices {
            x.open("part", ["id": "P\(p + 1)"])
            write(score, part: p, unit: g, to: &x)
            x.close("part")
        }
        x.close("score-partwise")
        return Data(x.text.utf8)
    }

    private static func write(_ score: Score, part p: Int, unit: Int, to x: inout Writer) {
        let part = score.parts[p]
        let instrument = part.instrument
        // Numera ligaduras e reguladores abertos ao mesmo tempo.
        var slurEnds: [UUID: [Int]] = [:]
        var wedgeEnds: [UUID: [Int]] = [:]
        var busySlurs = Set<Int>()
        var busyWedges = Set<Int>()
        /// Estrofes, por voz, no meio de uma palavra.
        var openWords = Set<[Int]>()
        let known = Set(part.staves.joined().flatMap(\.voices).joined().map(\.id))
        func free(_ busy: inout Set<Int>) -> Int {
            let n = (1...16).first { !busy.contains($0) } ?? 16
            busy.insert(n)
            return n
        }

        for m in score.measures.indices {
            let info = score.measures[m]
            let capacity = score.capacity(at: m)
            var attributes: [String: String] = ["number": "\(m + 1)"]
            if info.length != nil { attributes["implicit"] = "yes" }
            x.open("measure", attributes)

            if info.repeatStart == true || (info.ending != nil && (m == 0 || score.measures[m - 1].ending != info.ending)) {
                x.open("barline", ["location": "left"])
                if let e = info.ending, m == 0 || score.measures[m - 1].ending != e {
                    x.empty("ending", ["number": e.map(String.init).joined(separator: ","), "type": "start"])
                }
                if info.repeatStart == true { x.empty("repeat", ["direction": "forward"]) }
                x.close("barline")
            }

            let clefs = part.staves.indices.compactMap { s in part.staves[s][m].clef.map { (s, $0) } }
            if m == 0 || info.time != nil || info.key != nil || !clefs.isEmpty {
                x.open("attributes")
                if m == 0 { x.leaf("divisions", "\(ticksPerQuarter / unit)") }
                if info.key != nil || m == 0 {
                    x.open("key")
                    x.leaf("fifths", "\(score.writtenKey(part: p, measure: m).fifths)")
                    x.close("key")
                }
                if let t = info.time ?? (m == 0 ? score.time(at: 0) : nil) {
                    x.open("time", t.symbol.map { ["symbol": $0.rawValue] } ?? [:])
                    x.leaf("beats", "\(t.beats)")
                    x.leaf("beat-type", "\(t.unit)")
                    x.close("time")
                }
                if m == 0 { x.leaf("staves", "\(part.staves.count)") }
                for (s, c) in clefs {
                    writeClef(&x, c, staff: s)
                }
                if m == 0, instrument.transposeSemitones != 0 {
                    let octaves = instrument.transposeSemitones / 12
                    x.open("transpose")
                    x.leaf("diatonic", "\(instrument.transposeSteps - octaves * 7)")
                    x.leaf("chromatic", "\(instrument.transposeSemitones - octaves * 12)")
                    if octaves != 0 { x.leaf("octave-change", "\(octaves)") }
                    x.close("transpose")
                }
                x.close("attributes")
            }
            if p == 0 {
                for l in info.landmarks ?? [] where l.atStart { landmark(&x, l) }
                if let r = info.rehearsal { direction(&x, "above", staff: 1) { $0.leaf("rehearsal", r) } }
                if let t = info.tempo {
                    x.open("direction", ["placement": "above"])
                    if let text = t.text, !text.isEmpty {
                        x.open("direction-type")
                        x.leaf("words", text)
                        x.close("direction-type")
                    }
                    x.open("direction-type")
                    x.open("metronome")
                    x.leaf("beat-unit", typeNames[t.beat.value.rawValue])
                    for _ in 0..<t.beat.dots { x.raw("<beat-unit-dot/>") }
                    x.leaf("per-minute", format(t.bpm))
                    x.close("metronome")
                    x.close("direction-type")
                    x.empty("sound", ["tempo": format(t.quartersPerMinute)])
                    x.close("direction")
                }
            }

            var cursor = 0
            for (s, staff) in part.staves.enumerated() {
                let shown = score.shownAccidentals(part: p, staff: s, measure: m)
                // Claves do meio do compasso vão antes das notas, cada uma no seu instante.
                func jump(to tick: Int) {
                    guard cursor != tick else { return }
                    let ahead = tick > cursor
                    x.open(ahead ? "forward" : "backup")
                    x.leaf("duration", "\(abs(tick - cursor) / unit)")
                    x.close(ahead ? "forward" : "backup")
                    cursor = tick
                }
                for c in staff[m].chords ?? [] where c.tick < capacity {
                    jump(to: c.tick)
                    harmony(&x, c.text, staff: s + 1)
                }
                for c in staff[m].clefs ?? [] where c.tick < capacity {
                    jump(to: c.tick)
                    x.open("attributes")
                    writeClef(&x, c.clef, staff: s)
                    x.close("attributes")
                }
                for (v, voice) in staff[m].voices.enumerated() where v == 0 || !voice.isEmpty {
                    if cursor > 0 {
                        x.open("backup")
                        x.leaf("duration", "\(cursor / unit)")
                        x.close("backup")
                        cursor = 0
                    }
                    let voiceNumber = s * 4 + v + 1
                    if voice.isEmpty {
                        x.open("note")
                        x.empty("rest", ["measure": "yes"])
                        x.leaf("duration", "\(capacity / unit)")
                        x.leaf("voice", "\(voiceNumber)")
                        x.leaf("staff", "\(s + 1)")
                        x.close("note")
                        cursor = capacity
                        continue
                    }
                    var tiedIn: [Pitch] = []
                    if m > 0, let l = staff[m - 1].voices[v].last { tiedIn = l.notes.filter { $0.tied == true }.map(\.pitch) }
                    for (i, e) in voice.enumerated() {
                        let staffNumber = s + 1
                        if let t = e.text { direction(&x, "above", staff: staffNumber) { $0.leaf("words", t) } }
                        if let t = e.expression {
                            direction(&x, "below", staff: staffNumber) { $0.leaf("words", t, ["font-style": "italic"]) }
                        }
                        if let d = e.dynamic {
                            direction(&x, "below", staff: staffNumber) {
                                $0.open("dynamics")
                                $0.raw("<\(d.rawValue)/>")
                                $0.close("dynamics")
                            }
                        }
                        for n in wedgeEnds.removeValue(forKey: e.id) ?? [] {
                            busyWedges.remove(n)
                            direction(&x, "below", staff: staffNumber) { $0.empty("wedge", ["type": "stop", "number": "\(n)"]) }
                        }
                        if let h = e.hairpin, known.contains(h.to) {
                            let n = free(&busyWedges)
                            wedgeEnds[h.to, default: []].append(n)
                            direction(&x, "below", staff: staffNumber) {
                                $0.empty("wedge", ["type": h.crescendo ? "crescendo" : "diminuendo", "number": "\(n)"])
                            }
                        }
                        let slurStops = slurEnds.removeValue(forKey: e.id) ?? []
                        slurStops.forEach { busySlurs.remove($0) }
                        var slurStart: Int?
                        if let to = e.slurTo, known.contains(to) {
                            slurStart = free(&busySlurs)
                            slurEnds[to, default: []].append(slurStart!)
                        }
                        let tuplet = e.duration.tuplet
                        let startsTuplet = tuplet != nil && (i == 0 || voice[i - 1].duration.tuplet?.id != tuplet?.id)
                        let stopsTuplet =
                            tuplet != nil && (i == voice.count - 1 || voice[i + 1].duration.tuplet?.id != tuplet?.id)

                        for (g, n) in (e.isRest ? [] : e.grace?.notes ?? []).enumerated() {
                            x.open("note")
                            x.empty("grace", ["slash": e.grace!.slash ? "yes" : "no"])
                            writePitch(&x, n.pitch, instrument)
                            x.leaf("voice", "\(voiceNumber)")
                            x.leaf("type", e.grace!.notes.count == 1 ? "eighth" : "16th")
                            if let a = shown.graces[e.id]?[g], let name = accidentalNames[a] { x.leaf("accidental", name) }
                            x.leaf("staff", "\(staffNumber)")
                            x.close("note")
                        }
                        for k in 0..<max(1, e.notes.count) {
                            x.open("note")
                            if k > 0 { x.raw("<chord/>") }
                            if e.isRest {
                                x.raw("<rest/>")
                            } else {
                                writePitch(&x, e.notes[k].pitch, instrument)
                            }
                            x.leaf("duration", "\(e.ticks / unit)")
                            let tieStop = !e.isRest && tiedIn.contains(e.notes[k].pitch)
                            let tieStart = !e.isRest && e.notes[k].tied == true
                            if tieStop { x.empty("tie", ["type": "stop"]) }
                            if tieStart { x.empty("tie", ["type": "start"]) }
                            x.leaf("voice", "\(voiceNumber)")
                            x.leaf("type", typeNames[e.duration.value.rawValue])
                            for _ in 0..<e.duration.dots { x.raw("<dot/>") }
                            if !e.isRest, let a = shown.notes[e.id]?[k], let name = accidentalNames[a] {
                                x.leaf("accidental", name, e.notes[k].courtesy == true ? ["cautionary": "yes"] : [:])
                            }
                            if let tuplet {
                                x.open("time-modification")
                                x.leaf("actual-notes", "\(tuplet.actual)")
                                x.leaf("normal-notes", "\(tuplet.normal)")
                                x.close("time-modification")
                            }
                            if !e.isRest, instrument.usesCross(e.notes[k].pitch) { x.leaf("notehead", "x") }
                            x.leaf("staff", "\(staffNumber)")

                            var notations = Writer(depth: x.depth + 1)
                            if tieStop { notations.empty("tied", ["type": "stop"]) }
                            if tieStart { notations.empty("tied", ["type": "start"]) }
                            if k == 0 {
                                for n in slurStops { notations.empty("slur", ["type": "stop", "number": "\(n)"]) }
                                if let slurStart { notations.empty("slur", ["type": "start", "number": "\(slurStart)"]) }
                                if startsTuplet { notations.empty("tuplet", ["type": "start", "bracket": "yes"]) }
                                if stopsTuplet { notations.empty("tuplet", ["type": "stop"]) }
                                let marks = e.marks ?? []
                                for (tag, table) in [("ornaments", ornaments), ("technical", technical), ("articulations", articulations)] {
                                    let present = marks.compactMap { table[$0] }
                                    guard !present.isEmpty else { continue }
                                    notations.open(tag)
                                    present.forEach { notations.raw("<\($0)/>") }
                                    notations.close(tag)
                                }
                                if marks.contains(.fermata) { notations.raw("<fermata/>") }
                            }
                            if !notations.text.isEmpty {
                                x.open("notations")
                                x.append(notations)
                                x.close("notations")
                            }
                            if k == 0 { for verse in 0..<Event.verses { writeLyric(&x, e, verse, &openWords, voiceNumber) } }
                            x.close("note")
                        }
                        tiedIn = e.notes.filter { $0.tied == true }.map(\.pitch)
                        cursor += e.ticks
                    }
                    if cursor < capacity {
                        x.open("forward")
                        x.leaf("duration", "\((capacity - cursor) / unit)")
                        x.leaf("voice", "\(voiceNumber)")
                        x.leaf("staff", "\(s + 1)")
                        x.close("forward")
                        cursor = capacity
                    }
                }
            }

            if p == 0 { for l in info.landmarks ?? [] where !l.atStart { landmark(&x, l) } }
            let endsEnding = info.ending != nil && (m == score.measures.count - 1 || score.measures[m + 1].ending != info.ending)
            if info.barline != nil || info.repeatEnd != nil || endsEnding {
                x.open("barline", ["location": "right"])
                if info.repeatEnd != nil || info.barline == .final {
                    x.leaf("bar-style", "light-heavy")
                } else if info.barline == .double {
                    x.leaf("bar-style", "light-light")
                }
                if endsEnding, let e = info.ending {
                    x.empty("ending", ["number": e.map(String.init).joined(separator: ","), "type": info.repeatEnd != nil ? "stop" : "discontinue"])
                }
                if let times = info.repeatEnd {
                    x.empty("repeat", times == 2 ? ["direction": "backward"] : ["direction": "backward", "times": "\(times)"])
                }
                x.close("barline")
            }
            x.close("measure")
        }
    }

    private static func writePitch(_ x: inout Writer, _ pitch: Pitch, _ instrument: Instrument) {
        let tag = instrument.isPercussion ? "unpitched" : "pitch"
        let prefix = instrument.isPercussion ? "display-" : ""
        x.open(tag)
        x.leaf(prefix + "step", String(pitch.letter))
        if !instrument.isPercussion, pitch.alter != 0 { x.leaf("alter", "\(pitch.alter)") }
        x.leaf(prefix + "octave", "\(pitch.octave)")
        x.close(tag)
    }

    private static func writeLyric(_ x: inout Writer, _ e: Event, _ verse: Int, _ open: inout Set<[Int]>, _ voice: Int) {
        guard let text = e.lyric(verse) else { return }
        x.open("lyric", ["number": "\(verse + 1)"])
        if text == "_" {
            x.raw("<extend/>")
        } else {
            let continues = text.hasSuffix("-")
            let started = open.contains([voice, verse])
            x.leaf("syllabic", started ? (continues ? "middle" : "end") : (continues ? "begin" : "single"))
            x.leaf("text", continues ? String(text.dropLast()) : text)
            if continues { open.insert([voice, verse]) } else { open.remove([voice, verse]) }
        }
        x.close("lyric")
    }

    private static func harmony(_ x: inout Writer, _ text: String, staff: Int) {
        func note(_ tag: String, _ p: Pitch) {
            x.open(tag)
            x.leaf("\(tag)-step", String(p.letter))
            if p.alter != 0 { x.leaf("\(tag)-alter", "\(p.alter)") }
            x.close(tag)
        }
        x.open("harmony")
        if let c = ChordName.parse(text) {
            note("root", c.root)
            let kind = ChordName.kinds.first { $0.1.contains(c.kind) }?.0 ?? "other"
            x.leaf("kind", kind, c.kind.isEmpty ? [:] : ["text": c.kind])
            if let b = c.bass { note("bass", b) }
        } else {
            // Sem fundamental, como "N.C.".
            note("root", Pitch("C", 4))
            x.leaf("kind", "none", ["text": text])
        }
        x.leaf("staff", "\(staff)")
        x.close("harmony")
    }

    private static func writeClef(_ x: inout Writer, _ c: Clef, staff: Int) {
        x.open("clef", ["number": "\(staff + 1)"])
        x.leaf("sign", c.sign.rawValue)
        if c.sign != .percussion { x.leaf("line", "\(c.line)") }
        if c.octave != 0 { x.leaf("clef-octave-change", "\(c.octave)") }
        x.close("clef")
    }

    private static func direction(_ x: inout Writer, _ placement: String, staff: Int, _ body: (inout Writer) -> Void) {
        x.open("direction", ["placement": placement])
        x.open("direction-type")
        body(&x)
        x.close("direction-type")
        x.leaf("staff", "\(staff)")
        x.close("direction")
    }

    private static func landmark(_ x: inout Writer, _ l: Landmark) {
        x.open("direction", ["placement": "above"])
        x.open("direction-type")
        if l.atStart { x.empty(l.rawValue, [:]) } else { x.leaf("words", l == .toCoda ? "To Coda" : l.name) }
        x.close("direction-type")
        let sound: [String: String] =
            switch l {
            case .segno: ["segno": "segno"]
            case .coda: ["coda": "coda"]
            case .toCoda: ["tocoda": "coda"]
            case .fine: ["fine": "yes"]
            case .dc, .dcFine, .dcCoda: ["dacapo": "yes"]
            case .ds, .dsFine, .dsCoda: ["dalsegno": "segno"]
            }
        x.empty("sound", sound)
        x.close("direction")
    }

    private static func format(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.2f", v) }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    struct Writer {
        var text = ""
        var depth = 0

        mutating func raw(_ s: String) { text += String(repeating: " ", count: depth) + s + "\n" }
        mutating func open(_ tag: String, _ a: [String: String] = [:]) {
            raw("<\(tag)\(attributes(a))>")
            depth += 1
        }
        mutating func close(_ tag: String) {
            depth -= 1
            raw("</\(tag)>")
        }
        mutating func empty(_ tag: String, _ a: [String: String]) { raw("<\(tag)\(attributes(a))/>") }
        mutating func leaf(_ tag: String, _ value: String, _ a: [String: String] = [:]) {
            raw("<\(tag)\(attributes(a))>\(escape(value))</\(tag)>")
        }
        mutating func append(_ other: Writer) { text += other.text }

        private func attributes(_ a: [String: String]) -> String {
            a.sorted { $0.key < $1.key }.map { " \($0.key)=\"\(escape($0.value))\"" }.joined()
        }
        private func escape(_ s: String) -> String {
            var out = ""
            for u in s.unicodeScalars {
                switch u {
                case "&": out += "&amp;"
                case "<": out += "&lt;"
                case ">": out += "&gt;"
                case "\"": out += "&quot;"
                case "\n", "\t": out.unicodeScalars.append(u)
                case _ where u.value < 32: break  // proibidos em XML 1.0
                default: out.unicodeScalars.append(u)
                }
            }
            return out
        }
    }
}
