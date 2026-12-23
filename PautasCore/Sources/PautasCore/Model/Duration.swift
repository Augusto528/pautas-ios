import Foundation

/// Divisível por 64 avos com dois pontos e por quiálteras de 3, 5, 7 e 9, então todo tempo é inteiro.
public let ticksPerQuarter = 20160

public enum NoteValue: Int, Codable, CaseIterable, Sendable {
    case whole, half, quarter, eighth, sixteenth, thirtySecond, sixtyFourth

    public var ticks: Int { (ticksPerQuarter * 4) >> rawValue }
    /// Número de bandeirolas ou barras de ligação.
    public var flags: Int { max(0, rawValue - 2) }
    public var hasStem: Bool { self != .whole }
}

public struct Tuplet: Codable, Hashable, Sendable {
    public var actual: Int
    public var normal: Int
    /// Eventos consecutivos com o mesmo id formam um único grupo.
    public var id: UUID

    public init(actual: Int, normal: Int, id: UUID = UUID()) {
        self.actual = actual
        self.normal = normal
        self.id = id
    }

    /// Proporção usual: 3:2, 5:4, 6:4, 7:4, 9:8, 2:3, 4:3.
    public static func usual(_ actual: Int, id: UUID = UUID()) -> Tuplet {
        let normal = [2: 3, 3: 2, 4: 3, 5: 4, 6: 4, 7: 4, 8: 6, 9: 8][actual] ?? 2
        return Tuplet(actual: actual, normal: normal, id: id)
    }
}

public struct Duration: Codable, Hashable, Sendable {
    public var value: NoteValue
    public var dots: Int
    public var tuplet: Tuplet?

    public init(_ value: NoteValue, dots: Int = 0, tuplet: Tuplet? = nil) {
        self.value = value
        self.dots = dots
        self.tuplet = tuplet
    }

    public var ticks: Int {
        let dotted = value.ticks * 2 - (value.ticks >> dots)
        guard let tuplet else { return dotted }
        return dotted * tuplet.normal / tuplet.actual
    }

    /// Divide um intervalo em figuras simples ou pontuadas, da maior para a menor.
    public static func decompose(_ ticks: Int) -> [Duration] {
        var rest = ticks
        var out: [Duration] = []
        let candidates = NoteValue.allCases.flatMap { [Duration($0, dots: 1), Duration($0)] }
        for d in candidates {
            while rest >= d.ticks {
                out.append(d)
                rest -= d.ticks
            }
        }
        return out
    }
}
