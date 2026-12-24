import Foundation

/// Tudo o que a escrita reconhece. Os nomes gravados fazem parte do arquivo de caligrafia do usuário.
public enum InkSymbol: String, Codable, CaseIterable, Hashable, Sendable {
    // Peças de notas
    case filledHead, openHead, stem, beam, flag, dot
    // Acidentes
    case sharp, flat, natural, doubleSharp
    // Pausas
    case quarterRest, eighthRest, sixteenthRest, thirtySecondRest, barRest
    // Claves e fórmulas
    case gClef, fClef, cClef, commonTime, cutTime
    case digit1, digit2, digit3, digit4, digit5, digit6, digit7, digit8, digit9
    case time22, time24, time34, time44, time38, time68, time98, time128
    // Linhas
    case arc, crescendo, diminuendo
    // Marcas
    case accent, marcato, fermata, trill, upBow, downBow
    case letterP, letterM, letterF, letterS, letterZ
    // Cifras. Acidentes e números são os mesmos de cima.
    case chordA, chordB, chordC, chordD, chordE, chordF, chordG, chordMinor, chordMajor, chordDiminished
    case scribble

    public var name: String {
        switch self {
        case .filledHead: "Cabeça cheia"
        case .openHead: "Cabeça vazia"
        case .stem: "Haste ou barra de compasso"
        case .beam: "Barra de ligação ou tenuto"
        case .flag: "Bandeirola"
        case .dot: "Ponto"
        case .sharp: "Sustenido"
        case .flat: "Bemol"
        case .natural: "Bequadro"
        case .doubleSharp: "Dobrado sustenido"
        case .quarterRest: "Pausa de semínima"
        case .eighthRest: "Pausa de colcheia"
        case .sixteenthRest: "Pausa de semicolcheia"
        case .thirtySecondRest: "Pausa de fusa"
        case .barRest: "Pausa de mínima ou semibreve"
        case .gClef: "Clave de sol"
        case .fClef: "Clave de fá"
        case .cClef: "Clave de dó"
        case .commonTime: "Compasso C"
        case .cutTime: "Compasso C cortado"
        case .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9: "Número \(digit!)"
        case .time22, .time24, .time34, .time44, .time38, .time68, .time98, .time128: "Compasso \(time!.beats)/\(time!.unit)"
        case .arc: "Ligadura"
        case .crescendo: "Crescendo"
        case .diminuendo: "Diminuendo"
        case .accent: "Acento"
        case .marcato: "Marcato"
        case .fermata: "Fermata"
        case .trill: "Trinado"
        case .upBow: "Arco para cima"
        case .downBow: "Arco para baixo"
        case .letterP: "Letra p"
        case .letterM: "Letra m"
        case .letterF: "Letra f"
        case .letterS: "Letra s"
        case .letterZ: "Letra z"
        case .chordA, .chordB, .chordC, .chordD, .chordE, .chordF, .chordG: "Cifra \(chordText!)"
        case .chordMinor: "Cifra: m de menor"
        case .chordMajor: "Cifra: M de maior"
        case .chordDiminished: "Cifra: ° de diminuto"
        case .scribble: "Rabisco para apagar"
        }
    }

    var digit: Int? {
        rawValue.hasPrefix("digit") ? rawValue.last?.wholeNumberValue : nil
    }

    /// Fórmula escrita inteira de uma vez.
    var time: TimeSignature? {
        guard rawValue.hasPrefix("time"), let n = Int(rawValue.dropFirst(4)) else { return nil }
        return TimeSignature(n / 10, n % 10)
    }

    var letter: Character? { rawValue.hasPrefix("letter") ? rawValue.last.map { Character($0.lowercased()) } : nil }

    /// Letra ou sinal que o símbolo representa em uma cifra.
    var chordText: Character? {
        switch self {
        case .sharp: "#"
        case .flat: "b"
        case .chordMinor: "m"
        case .chordMajor: "M"
        case .chordDiminished: "°"
        default: digit.map { Character("\($0)") } ?? (isChordLetter ? rawValue.last : nil)
        }
    }
    private var isChordLetter: Bool { rawValue.hasPrefix("chord") && rawValue.count == 6 }
    /// Só existe dentro de uma cifra.
    var chordOnly: Bool { rawValue.hasPrefix("chord") }

    /// Símbolos cuja forma se aprende por exemplos. Os demais são só geometria.
    public static let teachable: [InkSymbol] = [
        .filledHead, .openHead, .flag, .sharp, .flat, .natural, .doubleSharp, .quarterRest, .eighthRest, .sixteenthRest,
        .thirtySecondRest, .gClef, .fClef, .cClef, .commonTime, .cutTime, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8,
        .digit9, .accent, .marcato, .fermata, .trill, .upBow, .downBow, .letterP, .letterM, .letterF, .letterS, .letterZ,
        .chordA, .chordB, .chordC, .chordD, .chordE, .chordF, .chordG, .chordMinor, .chordMajor, .chordDiminished,
    ]
}

/// Forma de referência: nuvem de pontos com direção, sem ordem nem sentido dos traços.
public struct InkTemplate: Codable, Equatable, Sendable {
    public var symbol: InkSymbol
    public var strokes: [InkStroke]

    public init(_ symbol: InkSymbol, _ strokes: [InkStroke]) {
        self.symbol = symbol
        self.strokes = strokes
    }
}

struct PointCloud: Sendable {
    static let count = 40
    var x: [Float] = []
    var y: [Float] = []
    var angle: [Float] = []
    var width: CGFloat
    var height: CGFloat

    init(_ strokes: [InkStroke]) {
        let b = strokes.bounds
        width = b.width
        height = b.height
        // Escala única preserva a proporção, que distingue muitos símbolos.
        let scale = 1 / max(b.width, b.height, 0.01)
        let total = max(0.001, strokes.reduce(0) { $0 + $1.length })
        var points: [(CGPoint, CGFloat)] = []
        for s in strokes {
            let n = max(2, Int((CGFloat(Self.count) * s.length / total).rounded()))
            let p = s.resampled(n)
            for i in p.indices {
                let a = p[max(0, i - 1)]
                let c = p[min(p.count - 1, i + 1)]
                points.append((p[i], atan2(c.y - a.y, c.x - a.x)))
            }
        }
        let cx = points.reduce(0) { $0 + $1.0.x } / CGFloat(points.count)
        let cy = points.reduce(0) { $0 + $1.0.y } / CGFloat(points.count)
        for (p, a) in points {
            x.append(Float((p.x - cx) * scale))
            y.append(Float((p.y - cy) * scale))
            angle.append(Float(a))
        }
    }

    /// Distância média aos vizinhos mais próximos, nos dois sentidos. Perto de 0 = mesma forma.
    func distance(to o: PointCloud) -> CGFloat {
        func oneWay(_ a: PointCloud, _ b: PointCloud) -> Float {
            var sum: Float = 0
            for i in a.x.indices {
                var best = Float.infinity
                for j in b.x.indices {
                    let dx = a.x[i] - b.x[j]
                    let dy = a.y[i] - b.y[j]
                    let d = dx * dx + dy * dy
                    guard d < best else { continue }
                    // A direção conta sem sentido: ir ou voltar pelo mesmo traço é igual.
                    let s = sin(a.angle[i] - b.angle[j])
                    best = min(best, d + 0.02 * s * s)
                }
                sum += best.squareRoot()
            }
            return sum / Float(a.x.count)
        }
        return CGFloat(max(oneWay(self, o), oneWay(o, self)))
    }
}
