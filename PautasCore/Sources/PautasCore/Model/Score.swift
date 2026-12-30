import Foundation

// Formato do arquivo: estes tipos são gravados em JSON. Campo novo precisa ser opcional,
// senão projetos antigos deixam de abrir.

public enum Mark: String, Codable, CaseIterable, Sendable {
    case staccato, staccatissimo, tenuto, accent, marcato, fermata, trill, mordent, turn, upBow, downBow
}

public enum Dynamic: String, Codable, CaseIterable, Sendable {
    case ppp, pp, p, mp, mf, f, ff, fff, sf, sfz, fp

    public var velocity: Int {
        switch self {
        case .ppp: 20
        case .pp: 34
        case .p: 48
        case .mp: 62
        case .mf: 76
        case .f: 92
        case .ff: 108
        case .fff: 122
        case .sf, .sfz: 112
        case .fp: 96
        }
    }
}

public struct Hairpin: Codable, Hashable, Sendable {
    public var crescendo: Bool
    /// Evento em que termina.
    public var to: UUID

    public init(crescendo: Bool, to: UUID) {
        self.crescendo = crescendo
        self.to = to
    }
}

public struct Note: Codable, Hashable, Sendable {
    /// Altura escrita, como aparece na pauta do instrumento.
    public var pitch: Pitch
    /// Ligada à mesma altura do evento seguinte.
    public var tied: Bool?
    /// Mostra o acidente mesmo quando a armadura o dispensa.
    public var courtesy: Bool?

    public init(_ pitch: Pitch, tied: Bool? = nil) {
        self.pitch = pitch
        self.tied = tied
    }
}

/// Nota, acorde ou pausa (sem notas).
public struct Event: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var duration: Duration
    public var notes: [Note]
    public var marks: [Mark]?
    public var dynamic: Dynamic?
    public var slurTo: UUID?
    public var hairpin: Hairpin?
    /// Texto acima da pauta (técnica, anotação).
    public var text: String?
    /// Texto em itálico abaixo da pauta (expressão).
    public var expression: String?
    /// Só em projetos da 0.11.0: a cifra agora fica no compasso. Ver `moveOldChords`.
    var chord: String?
    /// Uma sílaba por estrofe. Vazia = nenhuma.
    public var lyrics: [String]?
    public var grace: Grace?

    public init(_ duration: Duration, _ notes: [Note] = [], id: UUID = UUID()) {
        self.id = id
        self.duration = duration
        self.notes = notes.sorted { $0.pitch.step < $1.pitch.step }
    }

    public init(_ duration: Duration, pitches: [Pitch]) {
        self.init(duration, pitches.map { Note($0) })
    }

    public var isRest: Bool { notes.isEmpty }
    public var ticks: Int { duration.ticks }

    public mutating func toggle(_ mark: Mark) {
        var m = marks ?? []
        if let i = m.firstIndex(of: mark) { m.remove(at: i) } else { m.append(mark) }
        marks = m.isEmpty ? nil : m
    }

    public mutating func add(_ note: Note) {
        notes.removeAll { $0.pitch.step == note.pitch.step }
        notes.append(note)
        notes.sort { $0.pitch.step < $1.pitch.step }
    }

    /// Fá e Fá♯ juntos ocupariam a mesma cabeça: o segundo passa a Sol♭. Repetidas somem.
    mutating func separateHeads() {
        var out: [Note] = []
        for var n in notes.sorted(by: { $0.pitch.midi < $1.pitch.midi }) where !out.contains(where: { $0.pitch == n.pitch }) {
            var p = n.pitch
            while out.contains(where: { $0.pitch.step == p.step }), p.alter > -2 { p = p.respelled(by: 1) }
            // Sem grafia possível, fica como estava, para não perder a nota.
            if p.alter >= -2 { n.pitch = p }
            out.append(n)
        }
        notes = out.sorted { $0.pitch.step < $1.pitch.step }
    }
}

/// Mudança de clave depois do início do compasso.
public struct ClefChange: Codable, Hashable, Sendable {
    public var tick: Int
    public var clef: Clef
}

/// Cifra acima da pauta, em um instante do compasso.
public struct ChordMark: Codable, Hashable, Sendable {
    public var tick: Int
    public var text: String
}

public struct StaffMeasure: Codable, Hashable, Sendable {
    /// Até duas vozes por pauta. Voz vazia equivale a pausa de compasso.
    public var voices: [[Event]]
    /// Mudança de clave no início do compasso.
    public var clef: Clef?
    /// Mudanças no meio do compasso, em ordem.
    public var clefs: [ClefChange]?
    /// Cifras, em ordem.
    public var chords: [ChordMark]?

    public init(voices: [[Event]] = [[], []], clef: Clef? = nil) {
        self.voices = voices
        self.clef = clef
    }

    public func ticks(voice: Int) -> Int { voices[voice].reduce(0) { $0 + $1.ticks } }
}

public enum Barline: String, Codable, CaseIterable, Sendable {
    case double, final
}

public struct Tempo: Codable, Hashable, Sendable {
    public var bpm: Double
    public var beat: Duration
    public var text: String?

    public init(bpm: Double, beat: Duration = Duration(.quarter), text: String? = nil) {
        self.bpm = bpm
        self.beat = beat
        self.text = text
    }

    public var quartersPerMinute: Double { bpm * Double(beat.ticks) / Double(ticksPerQuarter) }
}

/// Sinais que mudam o caminho da música, no começo ou no fim de um compasso.
public enum Landmark: String, Codable, CaseIterable, Sendable {
    // No começo do compasso.
    case segno, coda
    // No fim do compasso.
    case toCoda, fine, dc, dcFine, dcCoda, ds, dsFine, dsCoda

    public var name: String {
        switch self {
        case .segno: "Segno"
        case .coda: "Coda"
        case .toCoda: "Para a coda"
        case .fine: "Fine"
        case .dc: "D.C."
        case .dcFine: "D.C. al Fine"
        case .dcCoda: "D.C. al Coda"
        case .ds: "D.S."
        case .dsFine: "D.S. al Fine"
        case .dsCoda: "D.S. al Coda"
        }
    }
    public var atStart: Bool { self == .segno || self == .coda }
    public static let jumps: [Landmark] = [.dc, .dcFine, .dcCoda, .ds, .dsFine, .dsCoda]
}

/// Atributos comuns a todas as pautas de um compasso.
public struct MeasureInfo: Codable, Hashable, Sendable {
    public var time: TimeSignature?
    /// Armadura em sons reais. Cada parte calcula a sua armadura escrita.
    public var key: KeySignature?
    public var tempo: Tempo?
    public var barline: Barline?
    public var repeatStart: Bool?
    /// Quantas vezes o trecho é tocado.
    public var repeatEnd: Int?
    /// Casas de repetição (1, 2...).
    public var ending: [Int]?
    public var rehearsal: String?
    public var landmarks: [Landmark]?
    /// Duração real quando difere da fórmula: anacruse ou compasso dividido.
    public var length: Int?
    /// Largura que a pessoa acrescentou ao compasso, em espaços de pauta.
    public var extraSpace: Double?
    /// Anotações à mão.
    public var scribbles: [Scribble]?

    public init() {}

    /// Põe ou tira um sinal. Só cabe um salto por compasso.
    public mutating func set(_ l: Landmark, _ on: Bool) {
        var all = (landmarks ?? []).filter { $0 != l && !(on && Landmark.jumps.contains(l) && Landmark.jumps.contains($0)) }
        if on { all.append(l) }
        landmarks = all.isEmpty ? nil : Landmark.allCases.filter(all.contains)
    }
}

public struct Part: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var instrumentID: String
    public var name: String
    public var abbreviation: String
    /// staves[pauta][compasso]
    public var staves: [[StaffMeasure]]
    public var volume: Double
    public var pan: Double
    public var muted: Bool
    public var solo: Bool

    public init(instrument: Instrument, measureCount: Int, id: UUID = UUID()) {
        self.id = id
        instrumentID = instrument.id
        name = instrument.name
        abbreviation = instrument.abbreviation
        staves = instrument.clefs.map { clef in
            var m = Array(repeating: StaffMeasure(), count: measureCount)
            if !m.isEmpty { m[0].clef = clef }
            return m
        }
        volume = 0.8
        pan = 0
        muted = false
        solo = false
    }

    public var instrument: Instrument { Instrument.with(id: instrumentID) }
}

public struct Score: Codable, Hashable, Sendable {
    public static let currentFormat = 1

    public var format = Score.currentFormat
    /// Identifica o projeto entre renomeações, para achar suas versões.
    public var id: UUID? = UUID()
    public var title: String
    public var subtitle: String?
    public var composer: String
    public var measures: [MeasureInfo]
    public var parts: [Part]
    public var landscape: Bool?
    /// Espaço entre linhas da pauta, em pontos. Nulo = tamanho automático.
    public var staffSpace: Double?
    /// Verdadeiro quando as notas estão guardadas em sons reais, e não como o instrumento lê.
    public var concert: Bool?
    /// Colcheias tocadas com balanço: a primeira longa, a segunda curta.
    public var swing: Bool?

    public init(
        title: String, composer: String = "", instruments: [Instrument], measureCount: Int = 32,
        time: TimeSignature = TimeSignature(4, 4), key: KeySignature = KeySignature(0),
        tempo: Tempo = Tempo(bpm: 100)
    ) {
        self.title = title
        self.composer = composer
        measures = Array(repeating: MeasureInfo(), count: max(1, measureCount))
        measures[0].time = time
        measures[0].key = key
        measures[0].tempo = tempo
        measures[measures.count - 1].barline = .final
        parts = instruments.map { Part(instrument: $0, measureCount: max(1, measureCount)) }
        numberDuplicates()
    }

    /// Dois violinos viram "Violino 1" e "Violino 2".
    public mutating func numberDuplicates() {
        for (id, group) in Dictionary(grouping: parts.indices, by: { parts[$0].instrumentID }) where group.count > 1 {
            let base = Instrument.with(id: id)
            // Nome escrito à mão, como "Violino solo", não muda.
            for (n, i) in group.enumerated() where parts[i].name == base.name || parts[i].name.hasPrefix(base.name + " ") && parts[i].name.dropFirst(base.name.count + 1).allSatisfy(\.isNumber) {
                parts[i].name = "\(base.name) \(n + 1)"
                parts[i].abbreviation = "\(base.abbreviation) \(n + 1)"
            }
        }
    }

    // MARK: Validação

    /// Confere o que o resto do código supõe. Arquivos vêm de fora e podem estar danificados.
    public func validate() throws {
        guard format <= Score.currentFormat else {
            throw ImportError.invalid("Este projeto foi criado por uma versão mais nova do Pautas. Atualize o app para abri-lo.")
        }
        let events = parts.lazy.flatMap(\.staves).joined().flatMap(\.voices).joined()
        let ok =
            !measures.isEmpty && parts.allSatisfy { p in !p.staves.isEmpty && p.staves.allSatisfy { $0.count == measures.count } }
            && parts.lazy.flatMap(\.staves).joined().allSatisfy { m in
                m.voices.count == 2 && (m.clefs ?? []).allSatisfy { $0.tick > 0 && $0.tick < ticksPerQuarter * 512 }
                    && zip(m.clefs ?? [], (m.clefs ?? []).dropFirst()).allSatisfy { $0.tick < $1.tick }
                    && (m.chords ?? []).allSatisfy { $0.tick >= 0 && $0.tick < ticksPerQuarter * 512 }
                    && zip(m.chords ?? [], (m.chords ?? []).dropFirst()).allSatisfy { $0.tick < $1.tick }
            }
            && events.allSatisfy { e in
                (0...2).contains(e.duration.dots) && (e.duration.tuplet.map { (2...15).contains($0.actual) && (1...15).contains($0.normal) } ?? true)
                    && (e.notes + (e.grace?.notes ?? [])).allSatisfy { (-30...110).contains($0.pitch.step) && (-2...2).contains($0.pitch.alter) }
                    && (e.lyrics?.count ?? 0) <= Event.verses && (e.grace.map { (1...8).contains($0.notes.count) } ?? true)
            }
            && measures.allSatisfy { m in
                (m.time.map { (1...64).contains($0.beats) && [1, 2, 4, 8, 16, 32].contains($0.unit) } ?? true)
                    && (m.key.map { (-7...7).contains($0.fifths) } ?? true) && (m.tempo.map { (5...600).contains($0.bpm) } ?? true)
                    && (m.length.map { $0 > 0 && $0 < ticksPerQuarter * 512 } ?? true) && (m.repeatEnd.map { (2...16).contains($0) } ?? true)
            }
        guard ok else { throw ImportError.invalid("O projeto está danificado e não pôde ser aberto.") }
    }

    // MARK: Consultas

    public func time(at measure: Int) -> TimeSignature {
        measures[...measure].last { $0.time != nil }?.time ?? TimeSignature(4, 4)
    }

    /// Quanto cabe no compasso.
    public func capacity(at measure: Int) -> Int { measures[measure].length ?? time(at: measure).ticks }

    public func key(at measure: Int) -> KeySignature {
        measures[...measure].last { $0.key != nil }?.key ?? KeySignature(0)
    }

    public func writtenKey(part: Int, measure: Int) -> KeySignature {
        let instrument = parts[part].instrument
        if instrument.isPercussion { return KeySignature(0) }
        return key(at: measure).written(forTransposition: transposition(part: part).semitones)
    }

    /// Clave em vigor em um instante. O padrão é o começo do compasso.
    public func clef(part: Int, staff: Int, measure: Int, tick: Int = 0) -> Clef {
        let o = clefOrigin(part: part, staff: staff, measure: measure, tick: tick)
        let m = parts[part].staves[staff][o.measure]
        return (o.tick == 0 ? m.clef : m.clefs?.first { $0.tick == o.tick }?.clef) ?? .treble
    }

    /// Onde foi escrita a clave em vigor em um instante.
    public func clefOrigin(part: Int, staff: Int, measure: Int, tick: Int = 0) -> (measure: Int, tick: Int) {
        let staves = parts[part].staves[staff]
        for m in (0...measure).reversed() {
            if let c = staves[m].clefs?.last(where: { m < measure || $0.tick <= tick }) { return (m, c.tick) }
            if staves[m].clef != nil { return (m, 0) }
        }
        return (0, 0)
    }

    /// Lugares dos eventos, em ordem de parte, pauta, compasso e voz.
    public func locations(_ ids: Set<UUID>) -> [Location] {
        guard !ids.isEmpty else { return [] }
        var out: [Location] = []
        for (p, part) in parts.enumerated() {
            for (s, staff) in part.staves.enumerated() {
                for (m, bar) in staff.enumerated() {
                    for (v, voice) in bar.voices.enumerated() {
                        for (i, e) in voice.enumerated() where ids.contains(e.id) { out.append(Location(part: p, staff: s, measure: m, voice: v, index: i)) }
                    }
                }
            }
        }
        return out
    }

    public func location(of id: UUID) -> Location? {
        for p in parts.indices {
            for s in parts[p].staves.indices {
                for m in parts[p].staves[s].indices {
                    for v in parts[p].staves[s][m].voices.indices {
                        if let i = parts[p].staves[s][m].voices[v].firstIndex(where: { $0.id == id }) {
                            return Location(part: p, staff: s, measure: m, voice: v, index: i)
                        }
                    }
                }
            }
        }
        return nil
    }

    /// Instante do evento dentro do compasso.
    public func tick(of l: Location) -> Int {
        parts[l.part].staves[l.staff][l.measure].voices[l.voice][..<l.index].reduce(0) { $0 + $1.ticks }
    }

    public subscript(location: Location) -> Event {
        get { parts[location.part].staves[location.staff][location.measure].voices[location.voice][location.index] }
        set {
            parts[location.part].staves[location.staff][location.measure].voices[location.voice][location.index] =
                newValue
        }
    }

    /// Diferença entre o conteúdo escrito e a capacidade: positivo = sobra, negativo = falta.
    public func imbalance(part: Int, staff: Int, measure: Int) -> Int {
        let capacity = capacity(at: measure)
        let m = parts[part].staves[staff][measure]
        let used = m.voices.indices.filter { !m.voices[$0].isEmpty }.map { m.ticks(voice: $0) }
        guard let widest = used.max() else { return 0 }
        let off = widest > capacity ? widest - capacity : (used.min() ?? 0) - capacity
        // Quiálteras de 11 ou 13 não dividem o tempo em partes inteiras: sobram alguns instantes.
        return abs(off) < 64 ? 0 : off
    }
}

public struct Location: Hashable, Sendable {
    public var part: Int
    public var staff: Int
    public var measure: Int
    public var voice: Int
    public var index: Int

    public init(part: Int, staff: Int, measure: Int, voice: Int, index: Int) {
        self.part = part
        self.staff = staff
        self.measure = measure
        self.voice = voice
        self.index = index
    }
}
