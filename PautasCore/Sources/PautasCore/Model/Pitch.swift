import Foundation

public struct Pitch: Codable, Hashable, Sendable {
    /// Grau diatônico absoluto: oitava * 7 + (dó = 0 ... si = 6). Dó central (C4) = 28.
    public var step: Int
    public var alter: Int

    public init(step: Int, alter: Int = 0) {
        self.step = step
        self.alter = alter
    }

    public init(_ letter: Character, _ octave: Int, alter: Int = 0) {
        self.init(step: octave * 7 + (Pitch.letters.firstIndex(of: letter) ?? 0), alter: alter)
    }

    public static let letters: [Character] = ["C", "D", "E", "F", "G", "A", "B"]
    static let semitones = [0, 2, 4, 5, 7, 9, 11]

    public var octave: Int { Int((Double(step) / 7).rounded(.down)) }
    public var letterIndex: Int { step - octave * 7 }
    public var letter: Character { Pitch.letters[letterIndex] }
    public var midi: Int { (octave + 1) * 12 + Pitch.semitones[letterIndex] + alter }

    /// Transpõe por um intervalo exato (graus e semitons), como em instrumentos transpositores.
    public func transposed(steps: Int, semitones: Int) -> Pitch {
        var p = Pitch(step: step + steps)
        p.alter = midi + semitones - p.midi
        // Evita alterações impronunciáveis trocando por enarmônico.
        while p.alter > 2 { p = p.respelled(by: 1) }
        while p.alter < -2 { p = p.respelled(by: -1) }
        return p
    }

    func respelled(by steps: Int) -> Pitch {
        var p = Pitch(step: step + steps)
        p.alter = midi - p.midi
        return p
    }

    /// Escolhe a grafia mais natural para uma nota MIDI dentro da armadura.
    public static func spelled(midi: Int, key: KeySignature) -> Pitch {
        let octave = Int((Double(midi) / 12).rounded(.down)) - 1
        let candidates = (-1...7).flatMap { l -> [Pitch] in
            let base = Pitch(step: octave * 7 + l)
            let alter = midi - base.midi
            return abs(alter) <= 1 ? [Pitch(step: base.step, alter: alter)] : []
        }
        func cost(_ p: Pitch) -> Int {
            if p.alter == key.alter(letterIndex: p.letterIndex) { return 0 }
            if p.alter == 0 { return 1 }
            return (p.alter > 0) == (key.fifths >= 0) ? 2 : 3
        }
        return candidates.min { cost($0) < cost($1) } ?? Pitch(step: octave * 7)
    }
}

public struct KeySignature: Codable, Hashable, Sendable {
    /// Positivo = sustenidos, negativo = bemóis.
    public var fifths: Int

    public init(_ fifths: Int = 0) { self.fifths = max(-7, min(7, fifths)) }

    static let sharpOrder = [3, 0, 4, 1, 5, 2, 6]

    public func alter(letterIndex: Int) -> Int {
        if fifths > 0 { return KeySignature.sharpOrder.prefix(fifths).contains(letterIndex) ? 1 : 0 }
        if fifths < 0 { return KeySignature.sharpOrder.suffix(-fifths).contains(letterIndex) ? -1 : 0 }
        return 0
    }

    /// Armadura do mesmo modo, `semitones` acima, com o menor número de acidentes.
    public func transposed(_ semitones: Int) -> KeySignature {
        var f = fifths + semitones * 7
        while f > 6 { f -= 12 }
        while f < -6 { f += 12 }
        return semitones % 12 == 0 ? self : KeySignature(f)
    }

    /// Armadura escrita para um instrumento cuja nota escrita soa `semitones` acima.
    public func written(forTransposition semitones: Int) -> KeySignature {
        var f = fifths - semitones * 7
        while f > 6 { f -= 12 }
        while f < -6 { f += 12 }
        return semitones % 12 == 0 ? self : KeySignature(f)
    }

    public static let names = [
        "Dó♭ maior / Lá♭ menor", "Sol♭ maior / Mi♭ menor", "Ré♭ maior / Si♭ menor", "Lá♭ maior / Fá menor",
        "Mi♭ maior / Dó menor", "Si♭ maior / Sol menor", "Fá maior / Ré menor", "Dó maior / Lá menor",
        "Sol maior / Mi menor", "Ré maior / Si menor", "Lá maior / Fá♯ menor", "Mi maior / Dó♯ menor",
        "Si maior / Sol♯ menor", "Fá♯ maior / Ré♯ menor", "Dó♯ maior / Lá♯ menor",
    ]
    public var name: String { KeySignature.names[fifths + 7] }
}

public struct TimeSignature: Codable, Hashable, Sendable {
    public enum Symbol: String, Codable, Sendable { case common, cut }
    public var beats: Int
    public var unit: Int
    public var symbol: Symbol?

    public init(_ beats: Int, _ unit: Int, symbol: Symbol? = nil) {
        self.beats = beats
        self.unit = unit
        self.symbol = symbol
    }

    public var ticks: Int { beats * ticksPerQuarter * 4 / unit }

    public var isCompound: Bool { unit >= 8 && beats % 3 == 0 }

    /// Unidade que agrupa colcheias e serve de pulso ao metrônomo.
    public var beatTicks: Int {
        if isCompound { return 3 * ticksPerQuarter * 4 / unit }
        return max(ticksPerQuarter * 4 / unit, ticksPerQuarter / 2)
    }

    /// Fora dos compostos, colcheias se ligam sempre por semínima.
    public var beamTicks: Int { isCompound ? beatTicks : ticksPerQuarter }
}

public struct Clef: Hashable, Sendable {
    public enum Sign: String, CaseIterable, Sendable {
        case g = "G"
        case f = "F"
        case c = "C"
        case percussion = "percussion"

        public var name: String {
            switch self {
            case .g: "Sol"
            case .f: "Fá"
            case .c: "Dó"
            case .percussion: "Percussão"
            }
        }
        /// Linha em que a clave costuma ficar.
        public var usualLine: Int {
            switch self {
            case .g: 2
            case .f: 4
            case .c, .percussion: 3
            }
        }
        /// Grau diatônico da nota que a clave marca: Sol 4, Fá 3 ou Dó 4.
        fileprivate var step: Int {
            switch self {
            case .g: 32
            case .f: 24
            case .c: 28
            case .percussion: 34
            }
        }
    }

    public var sign: Sign
    /// Linha da nota de referência, de 1 (inferior) a 5 (superior).
    public var line: Int
    /// -1 = soa e se lê uma oitava abaixo, 1 = acima.
    public var octave: Int

    public init(_ sign: Sign, line: Int? = nil, octave: Int = 0) {
        self.sign = sign
        self.line = sign == .percussion ? 3 : max(1, min(5, line ?? sign.usualLine))
        self.octave = sign == .percussion ? 0 : max(-1, min(1, octave))
    }

    public static let treble = Clef(.g)
    public static let bass = Clef(.f)
    public static let alto = Clef(.c)
    public static let tenor = Clef(.c, line: 4)
    public static let treble8vb = Clef(.g, octave: -1)
    public static let percussion = Clef(.percussion)

    /// Grau diatônico da linha inferior da pauta.
    public var bottomLineStep: Int { sign.step - 2 * (line - 1) + 7 * octave }

    /// Nota marcada pela clave, para mostrar a quem edita.
    public var reference: Pitch { Pitch(step: sign.step + 7 * octave) }

    public var name: String {
        let suffix = octave < 0 ? ", 8ª abaixo" : octave > 0 ? ", 8ª acima" : ""
        if sign == .percussion { return sign.name }
        return "\(sign.name) na \(line)ª linha\(suffix)"
    }

    /// Posições (0 = linha inferior, 8 = superior) dos acidentes da armadura, na ordem usual.
    public func keyPositions(sharps: Bool) -> [Int] {
        if sharps, bottomLineStep % 7 == Clef.tenor.bottomLineStep % 7 { return [2, 6, 3, 7, 4, 8, 5] }
        let base: [Int] = sharps ? [8, 5, 9, 6, 3, 7, 4] : [4, 7, 3, 6, 2, 5, 1]
        var shift = (Clef.treble.bottomLineStep - bottomLineStep) % 7
        if shift > 3 { shift -= 7 }
        if shift < -3 { shift += 7 }
        // Sai da pauta? Vai para a oitava que cabe.
        return base.map { p in p + shift > 9 ? p + shift - 7 : p + shift < -1 ? p + shift + 7 : p + shift }
    }
}

/// Gravada como texto. As claves comuns mantêm os nomes dos primeiros projetos.
extension Clef: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard let clef = Clef(rawValue: try c.decode(String.self)) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Clave desconhecida") }
        self = clef
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    private static let names: [String: Clef] = [
        "treble": .treble, "bass": .bass, "alto": .alto, "tenor": .tenor, "treble8vb": .treble8vb, "percussion": .percussion,
    ]

    public init?(rawValue: String) {
        if let c = Clef.names[rawValue] {
            self = c
            return
        }
        // Exemplo: "F3" ou "G2+1".
        guard let sign = rawValue.first.flatMap({ Sign(rawValue: String($0)) }), let line = rawValue.dropFirst().first?.wholeNumberValue, (1...5).contains(line)
        else { return nil }
        let rest = rawValue.dropFirst(2)
        guard let octave = rest.isEmpty ? 0 : Int(rest), (-1...1).contains(octave) else { return nil }
        self.init(sign, line: line, octave: octave)
    }

    public var rawValue: String {
        Clef.names.first { $0.value == self }?.key ?? "\(sign.rawValue)\(line)" + (octave == 0 ? "" : octave > 0 ? "+1" : "-1")
    }
}
