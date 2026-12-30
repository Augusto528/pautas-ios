import Foundation

public struct Instrument: Identifiable, Hashable, Sendable {
    public enum Family: String, CaseIterable, Sendable {
        case strings = "Cordas"
        case woodwinds = "Madeiras"
        case brass = "Metais"
        case keyboards = "Teclas"
        case plucked = "Cordas dedilhadas"
        case voices = "Vozes"
        case percussion = "Percussão"
    }

    public let id: String
    public let name: String
    public let abbreviation: String
    public let family: Family
    /// Uma clave por pauta.
    public let clefs: [Clef]
    /// Programa General MIDI, de 0 a 127.
    public let program: Int
    /// Som real = escrito + transposição.
    public let transposeSteps: Int
    public let transposeSemitones: Int

    public var isPercussion: Bool { clefs == [.percussion] }

    init(
        _ id: String, _ name: String, _ abbreviation: String, _ family: Family, _ clefs: [Clef], _ program: Int,
        steps: Int = 0, semitones: Int = 0
    ) {
        self.id = id
        self.name = name
        self.abbreviation = abbreviation
        self.family = family
        self.clefs = clefs
        self.program = program
        transposeSteps = steps
        transposeSemitones = semitones
    }

    public static func with(id: String) -> Instrument { all.first { $0.id == id } ?? all[0] }

    public static let all: [Instrument] = [
        Instrument("piano", "Piano", "Pno.", .keyboards, [.treble, .bass], 0),
        Instrument("harpsichord", "Cravo", "Crv.", .keyboards, [.treble, .bass], 6),
        Instrument("organ", "Órgão", "Órg.", .keyboards, [.treble, .bass], 19),
        Instrument("celesta", "Celesta", "Cel.", .keyboards, [.treble, .bass], 8, steps: 7, semitones: 12),
        Instrument("violin", "Violino", "Vln.", .strings, [.treble], 40),
        Instrument("viola", "Viola", "Vla.", .strings, [.alto], 41),
        Instrument("cello", "Violoncelo", "Vc.", .strings, [.bass], 42),
        Instrument("contrabass", "Contrabaixo", "Cb.", .strings, [.bass], 43, steps: -7, semitones: -12),
        Instrument("strings", "Naipe de cordas", "Cds.", .strings, [.treble, .bass], 48),
        Instrument("piccolo", "Flautim", "Picc.", .woodwinds, [.treble], 72, steps: 7, semitones: 12),
        Instrument("flute", "Flauta", "Fl.", .woodwinds, [.treble], 73),
        Instrument("oboe", "Oboé", "Ob.", .woodwinds, [.treble], 68),
        Instrument("englishHorn", "Corne inglês", "C.i.", .woodwinds, [.treble], 69, steps: -4, semitones: -7),
        Instrument("clarinet", "Clarinete em Si♭", "Cl.", .woodwinds, [.treble], 71, steps: -1, semitones: -2),
        Instrument("bassClarinet", "Clarone em Si♭", "Clne.", .woodwinds, [.treble], 71, steps: -8, semitones: -14),
        Instrument("bassoon", "Fagote", "Fg.", .woodwinds, [.bass], 70),
        Instrument("sopranoSax", "Sax soprano", "Sax s.", .woodwinds, [.treble], 64, steps: -1, semitones: -2),
        Instrument("altoSax", "Sax alto", "Sax a.", .woodwinds, [.treble], 65, steps: -5, semitones: -9),
        Instrument("tenorSax", "Sax tenor", "Sax t.", .woodwinds, [.treble], 66, steps: -8, semitones: -14),
        Instrument("baritoneSax", "Sax barítono", "Sax b.", .woodwinds, [.treble], 67, steps: -12, semitones: -21),
        Instrument("horn", "Trompa em Fá", "Tpa.", .brass, [.treble], 60, steps: -4, semitones: -7),
        Instrument("trumpet", "Trompete em Si♭", "Tpt.", .brass, [.treble], 56, steps: -1, semitones: -2),
        Instrument("trumpetC", "Trompete em Dó", "Tpt. Dó", .brass, [.treble], 56),
        Instrument("trombone", "Trombone", "Tbn.", .brass, [.bass], 57),
        Instrument("euphonium", "Eufônio", "Euf.", .brass, [.bass], 58),
        Instrument("tuba", "Tuba", "Tba.", .brass, [.bass], 58),
        Instrument("guitar", "Violão", "Vio.", .plucked, [.treble8vb], 24),
        Instrument("electricGuitar", "Guitarra", "Gtr.", .plucked, [.treble8vb], 27),
        Instrument("bassGuitar", "Baixo elétrico", "Bx.", .plucked, [.bass], 33, steps: -7, semitones: -12),
        Instrument("harp", "Harpa", "Hpa.", .plucked, [.treble, .bass], 46),
        Instrument("soprano", "Soprano", "S.", .voices, [.treble], 52),
        Instrument("altoVoice", "Contralto", "A.", .voices, [.treble], 52),
        Instrument("tenorVoice", "Tenor", "T.", .voices, [.treble8vb], 52),
        Instrument("bassVoice", "Baixo", "B.", .voices, [.bass], 52),
        Instrument("timpani", "Tímpanos", "Tímp.", .percussion, [.bass], 47),
        Instrument("glockenspiel", "Glockenspiel", "Glock.", .percussion, [.treble], 9, steps: 14, semitones: 24),
        Instrument("xylophone", "Xilofone", "Xil.", .percussion, [.treble], 13, steps: 7, semitones: 12),
        Instrument("marimba", "Marimba", "Mar.", .percussion, [.treble, .bass], 12),
        Instrument("vibraphone", "Vibrafone", "Vib.", .percussion, [.treble], 11),
        Instrument("tubularBells", "Sinos tubulares", "Sinos", .percussion, [.treble], 14),
        Instrument("drums", "Bateria", "Bat.", .percussion, [.percussion], 0),
    ]

    /// Notação usual de bateria: posição escrita (clave de percussão lida como sol) para nota MIDI.
    public static let drumMap: [Int: Int] = [
        Pitch("D", 4).step: 44,  // chimbal com o pé
        Pitch("F", 4).step: 36,  // bumbo
        Pitch("A", 4).step: 41,  // surdo
        Pitch("C", 5).step: 38,  // caixa
        Pitch("D", 5).step: 45,  // tom médio
        Pitch("E", 5).step: 48,  // tom agudo
        Pitch("F", 5).step: 51,  // condução
        Pitch("G", 5).step: 42,  // chimbal fechado
        Pitch("A", 5).step: 49,  // ataque
        Pitch("B", 5).step: 46,  // chimbal aberto
    ]

    /// Pratos usam cabeça em x.
    static let cymbals: Set<Int> = [42, 44, 46, 49, 51]

    public func soundingMidi(_ written: Pitch) -> Int {
        guard isPercussion else { return max(0, min(127, written.midi + transposeSemitones)) }
        if let n = Instrument.drumMap[written.step] { return n }
        // O empate se decide pela posição, porque a ordem do dicionário muda a cada abertura do app.
        return Instrument.drumMap.min { (abs($0.key - written.step), $0.key) < (abs($1.key - written.step), $1.key) }?.value ?? 38
    }

    /// Sons do General MIDI sem posição própria e a peça mais parecida.
    private static let similarDrums = [35: 36, 37: 38, 39: 38, 40: 38, 43: 41, 47: 45, 50: 48, 52: 49, 53: 51, 55: 49, 57: 49, 59: 51]

    static func drumStep(_ midi: Int) -> Int {
        let sound = similarDrums[midi] ?? midi
        return drumMap.min { (abs($0.value - sound), $0.key) < (abs($1.value - sound), $1.key) }!.key
    }

    func usesCross(_ written: Pitch) -> Bool { isPercussion && Instrument.cymbals.contains(soundingMidi(written)) }
}

/// Formações prontas para criar uma partitura.
public struct Ensemble: Identifiable, Hashable, Sendable {
    public let name: String
    public let instrumentIDs: [String]
    public var id: String { name }
    public var instruments: [Instrument] { instrumentIDs.map(Instrument.with) }

    public static let all: [Ensemble] = [
        Ensemble(name: "Piano solo", instrumentIDs: ["piano"]),
        Ensemble(name: "Violão solo", instrumentIDs: ["guitar"]),
        Ensemble(name: "Violino e piano", instrumentIDs: ["violin", "piano"]),
        Ensemble(name: "Trio com piano", instrumentIDs: ["violin", "cello", "piano"]),
        Ensemble(name: "Quarteto de cordas", instrumentIDs: ["violin", "violin", "viola", "cello"]),
        Ensemble(name: "Quinteto de sopros", instrumentIDs: ["flute", "oboe", "clarinet", "horn", "bassoon"]),
        Ensemble(name: "Quinteto de metais", instrumentIDs: ["trumpet", "trumpet", "horn", "trombone", "tuba"]),
        Ensemble(name: "Coro SATB", instrumentIDs: ["soprano", "altoVoice", "tenorVoice", "bassVoice"]),
        Ensemble(
            name: "Banda",
            instrumentIDs: [
                "flute", "clarinet", "clarinet", "altoSax", "tenorSax", "trumpet", "trumpet", "horn", "trombone",
                "euphonium", "tuba", "drums",
            ]),
        Ensemble(
            name: "Orquestra",
            instrumentIDs: [
                "flute", "flute", "oboe", "oboe", "clarinet", "clarinet", "bassoon", "bassoon", "horn", "horn",
                "trumpet", "trumpet", "trombone", "trombone", "tuba", "timpani", "violin", "violin", "viola", "cello",
                "contrabass",
            ]),
    ]
}
