import Foundation

/// Apojatura: notas pequenas tocadas logo antes da nota principal.
public struct Grace: Codable, Hashable, Sendable {
    public var notes: [Note]
    /// Cortada por um traço: a mais curta.
    public var slash: Bool

    public init(_ notes: [Note], slash: Bool = true) {
        self.notes = notes
        self.slash = slash
    }
}

extension Event {
    public static let verses = 4

    /// Sílaba de uma estrofe. Hífen no fim liga à sílaba seguinte e "_" prolonga a anterior.
    public func lyric(_ verse: Int) -> String? {
        guard let l = lyrics, l.indices.contains(verse), !l[verse].isEmpty else { return nil }
        return l[verse]
    }

    public mutating func setLyric(_ syllable: String?, verse: Int) {
        var l = lyrics ?? []
        while l.count <= verse { l.append("") }
        l[verse] = syllable ?? ""
        while l.last?.isEmpty == true { l.removeLast() }
        lyrics = l.isEmpty ? nil : l
    }
}

extension Score {
    /// Notas que recebem sílabas: da escolhida até o fim da voz, sem pausas nem continuações de ligadura.
    /// Com várias escolhidas, só elas.
    private func singable(_ ids: Set<UUID>) -> [Event] {
        guard let first = locations(ids).min(by: { ($0.part, $0.staff, $0.voice, $0.measure, $0.index) < ($1.part, $1.staff, $1.voice, $1.measure, $1.index) })
        else { return [] }
        var out: [Event] = []
        var tied = false
        let staff = parts[first.part].staves[first.staff]
        for m in first.measure..<staff.count {
            let voice = staff[m].voices[first.voice]
            for (i, e) in voice.enumerated() where m > first.measure || i >= first.index {
                if !e.isRest, !tied, ids.count == 1 || ids.contains(e.id) { out.append(e) }
                tied = !e.isRest && e.notes.allSatisfy { $0.tied == true }
            }
        }
        return out
    }

    /// Letra como texto corrido, no mesmo formato que `setLyrics` lê.
    public func lyrics(_ ids: Set<UUID>, verse: Int) -> String {
        let syllables = singable(ids).map { $0.lyric(verse) }
        guard let last = syllables.lastIndex(where: { $0 != nil }) else { return "" }
        let text = syllables[...last].map { s in s.map { $0.hasSuffix("-") ? $0 : $0 + " " } ?? "_ " }.joined()
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Distribui o texto pelas notas: espaço separa palavras, hífen separa sílabas. Devolve quantas sílabas não couberam.
    @discardableResult
    public mutating func setLyrics(_ text: String, on ids: Set<UUID>, verse: Int) -> Int {
        var syllables: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            let pieces = word.split(separator: "-")
            for (i, p) in pieces.enumerated() { syllables.append(i < pieces.count - 1 || word.hasSuffix("-") ? p + "-" : String(p)) }
        }
        let events = singable(ids)
        for (i, e) in events.enumerated() { update([e.id]) { $0.setLyric(i < syllables.count ? syllables[i] : nil, verse: verse) } }
        return max(0, syllables.count - events.count)
    }

    // MARK: Transposição

    /// Quanto a nota escrita da parte soa acima. Em sons reais só resta a diferença de oitava.
    public func transposition(part: Int) -> (steps: Int, semitones: Int) { Score.transposition(parts[part].instrument, concert: concert == true) }

    static func transposition(_ i: Instrument, concert: Bool) -> (steps: Int, semitones: Int) {
        guard concert else { return (i.transposeSteps, i.transposeSemitones) }
        let octaves = i.transposeSemitones / 12
        return (octaves * 7, octaves * 12)
    }

    public func soundingMidi(_ written: Pitch, part: Int) -> Int {
        let i = parts[part].instrument
        return i.isPercussion ? i.soundingMidi(written) : max(0, min(127, written.midi + transposition(part: part).semitones))
    }

    /// Mostra a partitura em sons reais ou como cada instrumento lê. O som não muda.
    public mutating func setConcert(_ on: Bool) {
        guard on != (concert == true) else { return }
        for p in parts.indices where !parts[p].instrument.isPercussion {
            let old = transposition(part: p)
            let new = Score.transposition(parts[p].instrument, concert: on)
            guard old != new else { continue }
            for s in parts[p].staves.indices {
                for m in parts[p].staves[s].indices {
                    for v in parts[p].staves[s][m].voices.indices {
                        for i in parts[p].staves[s][m].voices[v].indices {
                            parts[p].staves[s][m].voices[v][i].transpose(steps: old.steps - new.steps, semitones: old.semitones - new.semitones)
                        }
                    }
                    parts[p].staves[s][m].transposeChords(steps: old.steps - new.steps, semitones: old.semitones - new.semitones)
                }
            }
        }
        concert = on ? true : nil
    }

    /// Muda o tom da partitura inteira: notas, armaduras e cifras. Falso, sem mudar nada, se alguma nota sairia da extensão do MIDI.
    @discardableResult
    public mutating func transpose(semitones: Int) -> Bool {
        guard semitones != 0 else { return true }
        var new = self
        for m in measures.indices { new.measures[m].key = measures[m].key.map { $0.transposed(semitones) } }
        for p in parts.indices where !parts[p].instrument.isPercussion {
            for m in measures.indices {
                // Os graus seguem a armadura escrita da parte, que pode trocar de enarmonia sozinha.
                let letters = (new.writtenKey(part: p, measure: m).fifths - writtenKey(part: p, measure: m).fifths) * 4
                let near = Double(semitones) * 7 / 12
                let steps = letters + Int(((near - Double(letters)) / 7).rounded()) * 7
                for s in parts[p].staves.indices {
                    for v in 0..<2 { for i in parts[p].staves[s][m].voices[v].indices { new.parts[p].staves[s][m].voices[v][i].transpose(steps: steps, semitones: semitones) } }
                    new.parts[p].staves[s][m].transposeChords(steps: steps, semitones: semitones)
                }
            }
        }
        let fits = new.parts.allSatisfy { p in
            p.instrument.isPercussion || p.staves.joined().allSatisfy { $0.voices.joined().allSatisfy { $0.notes.allSatisfy { (0...127).contains($0.pitch.midi) } } }
        }
        guard fits else { return false }
        new.dropBrokenTies()
        self = new
        return true
    }

    /// Cópia com cada parte escrita como o instrumento lê, para partes avulsas e MusicXML.
    public func transposed() -> Score {
        var s = self
        s.setConcert(false)
        return s
    }
}

extension Event {
    mutating func transpose(steps: Int, semitones: Int) {
        for i in notes.indices { notes[i].pitch = notes[i].pitch.transposed(steps: steps, semitones: semitones) }
        for i in (grace?.notes ?? []).indices { grace!.notes[i].pitch = grace!.notes[i].pitch.transposed(steps: steps, semitones: semitones) }
    }
}

extension StaffMeasure {
    mutating func transposeChords(steps: Int, semitones: Int) {
        chords = chords?.map { c in ChordMark(tick: c.tick, text: ChordName.map(c.text) { $0.transposed(steps: steps, semitones: semitones) }) }
    }
}

extension Score {
    /// Cifra em um instante. Nulo ou vazio tira a que estiver lá.
    public mutating func setChord(_ text: String?, part: Int, staff: Int, measure: Int, tick: Int) {
        var all = (parts[part].staves[staff][measure].chords ?? []).filter { $0.tick != tick }
        if let text, !text.isEmpty { all.append(ChordMark(tick: tick, text: text)) }
        parts[part].staves[staff][measure].chords = all.isEmpty ? nil : all.sorted { $0.tick < $1.tick }
    }

    /// A 0.11.0 guardava a cifra na nota.
    mutating func moveOldChords() {
        for p in parts.indices {
            for s in parts[p].staves.indices {
                for m in parts[p].staves[s].indices {
                    for v in parts[p].staves[s][m].voices.indices {
                        var tick = 0
                        for i in parts[p].staves[s][m].voices[v].indices {
                            let e = parts[p].staves[s][m].voices[v][i]
                            if let c = e.chord {
                                parts[p].staves[s][m].voices[v][i].chord = nil
                                setChord(c, part: p, staff: s, measure: m, tick: tick)
                            }
                            tick += e.ticks
                        }
                    }
                }
            }
        }
    }
}

/// Cifra escrita como texto: "C#m7", "Bb7M/D".
enum ChordName {
    struct Parsed: Equatable {
        var root: Pitch
        var kind: String
        var bass: Pitch?
    }

    /// Nulo quando não começa por uma nota, como "N.C.".
    static func parse(_ text: String) -> Parsed? {
        func note(_ s: Substring) -> (Pitch, Substring)? {
            guard let c = s.first, let letter = Pitch.letters.firstIndex(of: c) else { return nil }
            var rest = s.dropFirst()
            var alter = 0
            if let a = rest.first, a == "#" || a == "♯" || a == "b" || a == "♭" {
                alter = a == "#" || a == "♯" ? 1 : -1
                rest = rest.dropFirst()
            }
            return (Pitch(step: 28 + letter, alter: alter), rest)
        }
        guard let (root, rest) = note(text[...]) else { return nil }
        // Barra só é baixo quando o que vem depois é uma nota: em "C6/9" é parte do tipo.
        if let slash = rest.lastIndex(of: "/"), let (bass, end) = note(rest[rest.index(after: slash)...]), end.isEmpty {
            return Parsed(root: root, kind: String(rest[..<slash]), bass: bass)
        }
        return Parsed(root: root, kind: String(rest))
    }

    /// Semitons acima da fundamental. Como na cifra brasileira, 9, 11 e 13 sem sétima são notas acrescentadas, 4 é sus4 e 2 é sus2.
    static func intervals(_ kind: String) -> [Int] {
        var k = kind
        for (a, b) in [("(", ""), (")", ""), (",", ""), (" ", ""), ("/", ""), ("♭", "b"), ("♯", "#"), ("7+5", "7#5"), ("7+", "7M"), ("maj7", "7M"), ("M7", "7M"), ("Δ", "7M"), ("maj", ""), ("min", "m"), ("ø", "m7b5"), ("º", "°"), ("dim", "°"), ("aug", "+"), ("5+", "+"), ("#5", "+"), ("5-", "b5")] {
            k = k.replacingOccurrences(of: a, with: b)
        }
        func take(_ s: String) -> Bool {
            guard let r = k.range(of: s) else { return false }
            k.removeSubrange(r)
            return true
        }
        var out: Set<Int> = [0]
        let altered = [("b9", 1), ("#9", 3), ("#11", 6), ("b13", 8)].filter { take($0.0) }.map(\.1)
        let diminished = take("°")
        var fifth = diminished ? 6 : 7
        if take("b5") { fifth = 6 }
        if take("+") { fifth = 8 }
        let major = take("7M")
        let seventh = !major && take("7")
        if major { out.insert(11) } else if seventh { out.insert(diminished ? 9 : 10) }
        // "7sus" e "6/9" já perderam o resto; o que sobra são algarismos soltos.
        var third: Int? = diminished ? 3 : 4
        if k.hasPrefix("m") || k.hasPrefix("-") { third = 3 }
        if take("13") { out.insert(9) }
        if take("11") { out.insert(5) }
        if take("9") || take("add2") { out.insert(2) }
        if take("6") { out.insert(9) }
        if take("sus2") || take("2") { third = 2 }
        if take("4") || take("sus") { third = 5 }
        if take("5"), !seventh, !major { third = nil }
        out.formUnion(altered)
        out.insert(fifth)
        if let third { out.insert(third) }
        return out.sorted()
    }

    /// Notas MIDI: o baixo na oitava grave do violão e o resto perto do dó central. Vazio quando não é um acorde, como "N.C.".
    static func midi(_ text: String, transposition: Int) -> [Int] {
        guard let c = parse(text) else { return [] }
        func pitchClass(_ n: Int) -> Int { ((n % 12) + 12) % 12 }
        let root = c.root.midi + transposition
        let bass = 36 + pitchClass((c.bass?.midi ?? c.root.midi) + transposition)
        return [bass] + intervals(c.kind).map { 55 + pitchClass(root + $0 - 55) }.sorted()
    }

    static func name(_ p: Pitch) -> String { "\(p.letter)" + (p.alter < 0 ? String(repeating: "b", count: -p.alter) : String(repeating: "#", count: p.alter)) }

    static func text(_ c: Parsed) -> String { name(c.root) + c.kind + (c.bass.map { "/" + name($0) } ?? "") }

    static func map(_ text: String, _ f: (Pitch) -> Pitch) -> String {
        guard var c = parse(text) else { return text }
        // Dobrados acidentes não se usam em cifra.
        func simple(_ p: Pitch) -> Pitch {
            let q = f(p)
            return abs(q.alter) < 2 ? q : Pitch.spelled(midi: q.midi, key: KeySignature(0))
        }
        c.root = simple(c.root)
        c.bass = c.bass.map(simple)
        return self.text(c)
    }

    /// Tipos do MusicXML e como cada um costuma ser cifrado. O primeiro é o usado ao importar sem texto.
    static let kinds: [(String, [String])] = [
        ("major", [""]), ("minor", ["m", "min", "-"]), ("augmented", ["aug", "+", "(#5)", "5+"]), ("diminished", ["dim", "°", "º"]),
        ("dominant", ["7"]), ("major-seventh", ["7M", "maj7", "M7", "Δ", "7+"]), ("minor-seventh", ["m7", "min7", "-7"]),
        ("diminished-seventh", ["dim7", "°7", "º7"]), ("half-diminished", ["m7(b5)", "ø", "m7b5"]), ("major-minor", ["m(7M)", "mM7", "m7M"]),
        ("major-sixth", ["6"]), ("minor-sixth", ["m6"]), ("dominant-ninth", ["9", "7(9)"]), ("major-ninth", ["7M(9)", "maj9"]), ("minor-ninth", ["m9", "m7(9)"]),
        ("suspended-second", ["sus2"]), ("suspended-fourth", ["sus4", "4", "sus"]), ("power", ["5"]),
    ]
}
