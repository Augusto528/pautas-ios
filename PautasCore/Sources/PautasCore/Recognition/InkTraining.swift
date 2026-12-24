import Foundation

/// O que se espera ler em uma amostra: figura 4 = semínima, posições em meios espaços abaixo da linha de cima, vazio = pausa.
public struct InkFigure: Codable, Equatable, Sendable {
    public var figura: Int
    public var pontos: Int
    public var posicoes: [Int]

    public init(_ figura: Int, _ posicoes: [Int], pontos: Int = 0) {
        self.figura = figura
        self.pontos = pontos
        self.posicoes = posicoes.sorted()
    }

    init(_ e: Event) {
        self.init(1 << e.duration.value.rawValue, e.notes.map { InkFigure.topLine - $0.pitch.step }, pontos: e.duration.dots)
    }

    /// Fá 5, na clave de sol.
    private static let topLine = 38

    var event: Event {
        Event(Duration(NoteValue(rawValue: figura.trailingZeroBitCount) ?? .quarter, dots: pontos), pitches: posicoes.map { Pitch(step: InkFigure.topLine - $0) })
    }
}

/// Uma amostra de caligrafia. O formato é o mesmo no iPad e no Android; não leva nome nem aparelho.
public struct InkSample: Codable, Equatable, Sendable {
    public var exercicio: String
    /// Classe da rede. Ausente nos grupos.
    public var simbolo: String?
    public var esperado: [InkFigure]?
    /// Cada traço é [x, y, x, y, …] em espaços de pauta, com y = 0 na linha de cima e crescendo para baixo.
    public var tracos: [[Double]]
    public var data: String

    public init(exercise: InkExercise, strokes: [InkStroke], date: Date = .now) {
        exercicio = exercise.id
        simbolo = exercise.code
        esperado = exercise.figures
        tracos = strokes.map { $0.points.flatMap { [InkSample.round($0.x), InkSample.round($0.y)] } }
        let d = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        data = String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }

    /// Exemplo que a pessoa deu ao corrigir um traço na partitura.
    public init(symbol: InkSymbol, strokes: [InkStroke]) {
        self.init(exercise: InkExercise(id: symbol.code, title: symbol.name, section: "", code: symbol.code), strokes: strokes)
    }

    /// Nota corrigida na partitura, na altura em que foi escrita.
    init(figure: InkFigure, strokes: [InkStroke]) {
        let names = [1: "Whole-Note", 2: "Half-Note", 4: "Quarter-Note", 8: "Eighth-Note", 16: "Sixteenth-Note", 32: "Thirty-Two-Note"]
        let single = figure.pontos == 0 && figure.posicoes.count == 1 ? names[figure.figura] : nil
        self.init(exercise: InkExercise(id: single ?? InkSample.corrected, title: "", section: "", code: single, figures: [figure]), strokes: strokes)
    }

    /// Acordes e notas pontuadas corrigidos, que não têm exercício próprio no treino.
    public static let corrected = "corrigida"

    private static func round(_ v: CGFloat) -> Double { (Double(v) * 1000).rounded() / 1000 }

    var strokes: [InkStroke] {
        tracos.map { t in InkStroke(stride(from: 0, to: t.count - 1, by: 2).map { CGPoint(x: t[$0], y: t[$0 + 1]) }) }.filter { !$0.points.isEmpty }
    }

    public var symbol: InkSymbol? { simbolo.flatMap { InkSymbol(code: $0) } }
}

/// Arquivo de amostras, para guardar e para enviar.
public struct InkSampleFile: Codable, Sendable {
    public var formato = "pautas-amostras"
    public var versao = 1
    public var amostras: [InkSample]

    public init(_ samples: [InkSample]) { amostras = samples }
}

extension InkSymbol {
    private static let codes: [InkSymbol: String] = {
        var c = Dictionary(uniqueKeysWithValues: zip(SymbolNet.classes, SymbolNet.symbols).compactMap { n, s in s.map { ($0, n) } })
        c[.trill] = "Trill"
        c[.upBow] = "Up-Bow"
        c[.downBow] = "Down-Bow"
        c[.flag] = "Flag"
        for s in allCases where s.digit != nil { c[s] = "Digit-\(s.digit!)" }
        return c
    }()

    /// Nome no arquivo de amostras.
    var code: String { InkSymbol.codes[self] ?? rawValue }
    init?(code: String) {
        guard let s = InkSymbol.allCases.first(where: { $0.code == code }) else { return nil }
        self = s
    }
}

/// Uma figura pedida no treino.
public struct InkExercise: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var section: String
    var code: String?
    var figures: [InkFigure]?

    /// Modelo impresso da figura, com a área da página que interessa.
    public var model: (page: PageLayout, area: CGRect, space: CGFloat) {
        guard let figures else { return symbolModel }
        var score = InkReader.blank(figures.map(\.event))
        // Só a figura interessa, sem fórmula nem andamento por perto.
        score.measures[0].time = nil
        score.measures[0].tempo = nil
        let layout = ScoreLayout(score)
        let s = layout.space
        let (_, system, box) = layout.locate(measure: 0)!
        let page = layout.pages[0]
        let top = page.systems[system].staves[0].top
        let right = page.systems[system].events.flatMap(\.heads).map(\.rect.maxX).max() ?? box.contentX
        return (page, CGRect(x: box.contentX - 0.2 * s, y: top - 4.5 * s, width: right - box.contentX + 3 * s, height: 13 * s), s)
    }

    private var symbolModel: (page: PageLayout, area: CGRect, space: CGFloat) {
        var page = PageLayout()
        for i in 0..<5 { page.items.append(DrawItem(op: .line(CGPoint(x: 0, y: i), CGPoint(x: 8, y: i), width: 0.13))) }
        for (g, y) in code.flatMap({ InkSymbol(code: $0) })?.printed ?? [] { page.items.append(DrawItem(op: .glyph(g, CGPoint(x: 3, y: y), scale: 1))) }
        if let s = code.flatMap({ InkSymbol(code: $0) }), s.chordOnly, let c = s.chordText {
            page.items.append(DrawItem(op: .text(String(c), CGPoint(x: 4, y: -1.5), .roman, size: 3, .center)))
        }
        return (page, CGRect(x: 0, y: -4.5, width: 8, height: 13), 1)
    }

    public static let sections = ["Notas", "Pontos", "Figuras juntas", "Acordes", "Pausas", "Acidentes", "Claves e compassos", "Sinais", "Cifras"]

    public static let all: [InkExercise] = {
        func notes(_ section: String, _ list: [(String, String, String?, [InkFigure])]) -> [InkExercise] {
            list.map { InkExercise(id: $0.0, title: $0.1, section: section, code: $0.2, figures: $0.3) }
        }
        func symbols(_ section: String, _ list: [InkSymbol]) -> [InkExercise] {
            list.map { InkExercise(id: $0.code, title: $0.name, section: section, code: $0.code) }
        }
        func f(_ v: Int, _ p: Int...) -> InkFigure { InkFigure(v, p) }
        return notes("Notas", [
            ("Whole-Note", "Semibreve", "Whole-Note", [f(1, 4)]),
            ("Half-Note", "Mínima", "Half-Note", [f(2, 5)]),
            ("minima-baixo", "Mínima com haste para baixo", "Half-Note", [f(2, 2)]),
            ("Quarter-Note", "Semínima", "Quarter-Note", [f(4, 6)]),
            ("seminima-baixo", "Semínima com haste para baixo", "Quarter-Note", [f(4, 1)]),
            ("Eighth-Note", "Colcheia", "Eighth-Note", [f(8, 5)]),
            ("colcheia-baixo", "Colcheia com haste para baixo", "Eighth-Note", [f(8, 2)]),
            ("Sixteenth-Note", "Semicolcheia", "Sixteenth-Note", [f(16, 5)]),
        ]) + notes("Pontos", [
            ("minima-ponto", "Mínima pontuada", nil, [InkFigure(2, [5], pontos: 1)]),
            ("seminima-ponto", "Semínima pontuada", nil, [InkFigure(4, [5], pontos: 1)]),
            ("seminima-ponto-colcheia", "Semínima pontuada e colcheia", nil, [InkFigure(4, [5], pontos: 1), f(8, 6)]),
        ]) + notes("Figuras juntas", [
            ("colcheias-2", "Duas colcheias", nil, [f(8, 5), f(8, 6)]),
            ("colcheias-2-baixo", "Duas colcheias com hastes para baixo", nil, [f(8, 2), f(8, 1)]),
            ("colcheias-4", "Quatro colcheias", nil, [f(8, 7), f(8, 6), f(8, 5), f(8, 6)]),
            ("semicolcheias-4", "Quatro semicolcheias", nil, [f(16, 7), f(16, 6), f(16, 5), f(16, 6)]),
            ("colcheia-semicolcheias", "Colcheia e duas semicolcheias", nil, [f(8, 6), f(16, 5), f(16, 6)]),
            ("colcheia-ponto-semicolcheia", "Colcheia pontuada e semicolcheia", nil, [InkFigure(8, [5], pontos: 1), f(16, 6)]),
            ("seminimas-3", "Três semínimas próximas", nil, [f(4, 7), f(4, 6), f(4, 5)]),
        ]) + notes("Acordes", [
            ("acorde-seminima", "Acorde de semínimas", nil, [f(4, 3, 5, 7)]),
            ("acorde-minima", "Acorde de mínimas", nil, [f(2, 3, 5, 7)]),
            ("acorde-semibreve", "Acorde de semibreves", nil, [f(1, 3, 5)]),
            ("acordes-colcheias-2", "Dois acordes de colcheias", nil, [f(8, 5, 7), f(8, 4, 6)]),
        ]) + symbols("Pausas", [.barRest, .quarterRest, .eighthRest, .sixteenthRest, .thirtySecondRest])
            + symbols("Acidentes", [.sharp, .flat, .natural, .doubleSharp])
            + symbols("Claves e compassos", [.gClef, .fClef, .cClef, .commonTime, .cutTime, .time24, .time34, .time44, .time68])
            + symbols("Sinais", [.accent, .marcato, .fermata, .trill, .upBow, .downBow, .letterP, .letterM, .letterF])
            + symbols("Cifras", [.chordA, .chordB, .chordC, .chordD, .chordE, .chordF, .chordG, .chordMinor, .chordMajor, .chordDiminished])
    }()
}

extension InkSymbol {
    /// Símbolos impressos e a altura da linha de base, em espaços abaixo da linha de cima.
    fileprivate var printed: [(Glyph, CGFloat)] {
        switch self {
        case .barRest: [(.restHalf, 2)]
        case .quarterRest: [(.restQuarter, 2)]
        case .eighthRest: [(.rest8th, 2)]
        case .sixteenthRest: [(.rest16th, 2)]
        case .thirtySecondRest: [(.rest32nd, 2)]
        case .sharp: [(.sharp, 2)]
        case .flat: [(.flat, 2)]
        case .natural: [(.natural, 2)]
        case .doubleSharp: [(.doubleSharp, 2)]
        case .gClef: [(.gClef, 3)]
        case .fClef: [(.fClef, 1)]
        case .cClef: [(.cClef, 2)]
        case .commonTime: [(.timeCommon, 2)]
        case .cutTime: [(.timeCut, 2)]
        case .time24: [(.time2, 1), (.time4, 3)]
        case .time34: [(.time3, 1), (.time4, 3)]
        case .time44: [(.time4, 1), (.time4, 3)]
        case .time68: [(.time6, 1), (.time8, 3)]
        case .accent: [(.accentAbove, -1)]
        case .marcato: [(.marcatoAbove, -1)]
        case .fermata: [(.fermataAbove, -1)]
        case .trill: [(.trill, -1)]
        case .upBow: [(.upBow, -1)]
        case .downBow: [(.downBow, -1)]
        case .letterP: [(.dynP, 7)]
        case .letterM: [(.dynM, 7)]
        case .letterF: [(.dynF, 7)]
        default: []
        }
    }
}

/// Lê amostras como o editor leria, para saber se o reconhecedor acerta.
public struct InkReader: Sendable {
    private static let layout = ScoreLayout(blank())
    private let interpreter: InkInterpreter

    public init(_ profile: InkProfile) { interpreter = InkInterpreter(profile) }

    static func blank(_ events: [Event] = []) -> Score {
        var s = Score(title: "", composer: "", instruments: [Instrument.with(id: "violin")], measureCount: 1, key: KeySignature(0))
        s.parts[0].staves[0][0].voices[0] = events
        return s
    }

    public func reads(_ sample: InkSample) -> Bool {
        let ink = sample.strokes
        guard !ink.isEmpty else { return false }
        guard let expected = sample.esperado else {
            guard let symbol = sample.symbol else { return false }
            if symbol.chordOnly { return interpreter.chords.letter(ink, capital: symbol.chordText.map(Pitch.letters.contains) ?? false) == symbol.chordText }
            let r = interpreter.classifier.classify(ink)
            let got = r.units.map(\.symbol)
            // Uma fórmula também pode ser lida número por número.
            return r.unknown.isEmpty && (got == [symbol] || symbol.time.map { t in got.map(\.digit) == [t.beats, t.unit] } ?? false)
        }
        let layout = Self.layout
        let (page, system, box) = layout.locate(measure: 0)!
        let top = layout.pages[page].systems[system].staves[0].top
        let left = ink.bounds.minX - 0.5
        let placed = ink.map { $0.mapped { CGPoint(x: box.contentX + ($0.x - left) * layout.space, y: top + $0.y * layout.space) } }
        let r = interpreter.interpret(placed, score: Self.blank(), layout: layout, page: page, voice: 0)
        let events = r.score.parts[0].staves[0][0].voices[0]
        return r.leftover.isEmpty && events.prefix(expected.count).map(InkFigure.init) == expected && events.dropFirst(expected.count).allSatisfy(\.isRest)
    }
}

/// O que o reconhecedor sabe da letra de uma pessoa. Vazio = reconhecedor original.
public struct InkProfile: Codable, Sendable {
    var templates: [InkTemplate] = []
    /// Última camada da rede ajustada; a original nunca muda.
    var head: SymbolNet.Layer?
    /// Quanto os vazios das cabeças desta pessoa fogem do comum.
    var hollow: CGFloat = 0

    public init() {}

    init(templates: [InkTemplate]) { self.templates = templates }

    /// Passa a comparar com este exemplo já, sem esperar um novo ajuste.
    public mutating func learn(_ s: InkSample) { templates += Self.templates([s]) }

    private static func templates(_ samples: [InkSample]) -> [InkTemplate] {
        // Mais exemplos por símbolo só deixariam a leitura lenta.
        Dictionary(grouping: samples.filter { $0.symbol.map(InkSymbol.teachable.contains) ?? false }, by: { $0.symbol! })
            .flatMap { symbol, list in list.suffix(8).map { InkTemplate(symbol, $0.strokes) } }
    }

    public struct Fit: Codable, Sendable {
        public var profile: InkProfile
        /// Amostras lidas certo com o reconhecedor original e com o ajustado, sempre em amostras fora do ajuste.
        public var before: Int
        public var after: Int
        public var total: Int
    }

    private struct Recipe {
        var templates = true
        var head = false
        var hollow: CGFloat = 0

        func profile(_ samples: [InkSample]) -> InkProfile {
            var p = InkProfile()
            if templates { p.templates = InkProfile.templates(samples) }
            if head {
                // Pedaços de dois e três traços dos grupos são o que a rede mais vê e que não é símbolo nenhum.
                let pieces = samples.filter { $0.simbolo == nil }.flatMap { s in
                    let k = s.strokes
                    return [2, 3].flatMap { n in k.count > n ? (0...(k.count - n)).map { Array(k[$0..<$0 + n]) } : [] }
                }
                p.head = SymbolNet.shared.fitted(to: samples.compactMap { s in s.simbolo.map { ($0, s.strokes) } }, others: pieces)
            }
            p.hollow = hollow
            return p
        }
    }

    /// Tenta alguns ajustes e fica com o que mais acerta em amostras que ele não viu. Demora alguns segundos.
    public static func fit(_ samples: [InkSample]) -> Fit {
        var seen: [String: Int] = [:]
        let folds = samples.map { s in
            seen[s.exercicio, default: 0] += 1
            return seen[s.exercicio]! % 3
        }
        func score(_ r: Recipe) -> Int {
            (0..<3).reduce(0) { sum, fold in
                let reader = InkReader(r.profile(zip(samples, folds).filter { $0.1 != fold }.map(\.0)))
                return sum + zip(samples, folds).count { $0.1 == fold && reader.reads($0.0) }
            }
        }
        var best = Recipe()
        var right = score(best)
        func attempt(_ r: Recipe) {
            let n = score(r)
            if n > right { (best, right) = (r, n) }
        }
        let before = score(Recipe(templates: false))
        if before > right { (best, right) = (Recipe(templates: false), before) }
        var r = best
        r.head = true
        attempt(r)
        for h in [-0.12, -0.06, 0.06, 0.12] {
            r = best
            r.hollow = h
            attempt(r)
        }
        return Fit(profile: best.profile(samples), before: before, after: right, total: samples.count)
    }
}
