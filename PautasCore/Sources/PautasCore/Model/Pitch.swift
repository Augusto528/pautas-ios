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

public enum Clef: String, Codable, CaseIterable, Sendable {
    case treble, bass, alto, tenor, treble8vb, percussion

    /// Grau diatônico da linha inferior da pauta.
    public var bottomLineStep: Int {
        switch self {
        case .treble, .percussion: 30  // E4
        case .treble8vb: 23
        case .bass: 18  // G2
        case .alto: 24  // F3
        case .tenor: 22  // D3
        }
    }

    public var name: String {
        switch self {
        case .treble: "Sol"
        case .bass: "Fá"
        case .alto: "Dó (contralto)"
        case .tenor: "Dó (tenor)"
        case .treble8vb: "Sol 8ª abaixo"
        case .percussion: "Percussão"
        }
    }

    /// Posições (0 = linha inferior, 8 = superior) dos acidentes da armadura, na ordem usual.
    public func keyPositions(sharps: Bool) -> [Int] {
        let base: [Int] = sharps ? [8, 5, 9, 6, 3, 7, 4] : [4, 7, 3, 6, 2, 5, 1]
        switch self {
        case .treble, .treble8vb, .percussion: return base
        case .bass: return base.map { $0 - 2 }
        case .alto: return base.map { $0 - 1 }
        case .tenor: return sharps ? [2, 6, 3, 7, 4, 8, 5] : base.map { $0 + 1 }
        }
    }
}
