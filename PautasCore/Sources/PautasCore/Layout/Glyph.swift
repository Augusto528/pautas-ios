import Foundation

/// Símbolos da fonte Bravura (padrão SMuFL). O valor é o código Unicode.
public enum Glyph: UInt32, CaseIterable, Sendable {
    case brace = 0xE000
    case repeatDot = 0xE044
    case segno = 0xE047
    case coda = 0xE048
    case gClef = 0xE050
    case gClef8vb = 0xE052
    case cClef = 0xE05C
    case fClef = 0xE062
    case percussionClef = 0xE069
    case time0 = 0xE080
    case time1 = 0xE081
    case time2 = 0xE082
    case time3 = 0xE083
    case time4 = 0xE084
    case time5 = 0xE085
    case time6 = 0xE086
    case time7 = 0xE087
    case time8 = 0xE088
    case time9 = 0xE089
    case timeCommon = 0xE08A
    case timeCut = 0xE08B
    case noteheadWhole = 0xE0A2
    case noteheadHalf = 0xE0A3
    case noteheadBlack = 0xE0A4
    case noteheadX = 0xE0A9
    case augmentationDot = 0xE1E7
    case flag8Up = 0xE240
    case flag8Down = 0xE241
    case flag16Up = 0xE242
    case flag16Down = 0xE243
    case flag32Up = 0xE244
    case flag32Down = 0xE245
    case flag64Up = 0xE246
    case flag64Down = 0xE247
    case flat = 0xE260
    case natural = 0xE261
    case sharp = 0xE262
    case doubleSharp = 0xE263
    case doubleFlat = 0xE264
    case accentAbove = 0xE4A0
    case accentBelow = 0xE4A1
    case staccato = 0xE4A2
    case tenuto = 0xE4A4
    case staccatissimoAbove = 0xE4A6
    case staccatissimoBelow = 0xE4A7
    case marcatoAbove = 0xE4AC
    case marcatoBelow = 0xE4AD
    case fermataAbove = 0xE4C0
    case fermataBelow = 0xE4C1
    case restWhole = 0xE4E3
    case restHalf = 0xE4E4
    case restQuarter = 0xE4E5
    case rest8th = 0xE4E6
    case rest16th = 0xE4E7
    case rest32nd = 0xE4E8
    case rest64th = 0xE4E9
    case dynP = 0xE520
    case dynM = 0xE521
    case dynF = 0xE522
    case dynS = 0xE524
    case dynZ = 0xE525
    case trill = 0xE566
    case turn = 0xE567
    case mordent = 0xE56D
    case downBow = 0xE610
    case upBow = 0xE612
    case tuplet0 = 0xE880
    case tuplet1 = 0xE881
    case tuplet2 = 0xE882
    case tuplet3 = 0xE883
    case tuplet4 = 0xE884
    case tuplet5 = 0xE885
    case tuplet6 = 0xE886
    case tuplet7 = 0xE887
    case tuplet8 = 0xE888
    case tuplet9 = 0xE889
    case metWhole = 0xECA2
    case metHalf = 0xECA3
    case metQuarter = 0xECA5
    case met8th = 0xECA7
    case met16th = 0xECA9
    case metDot = 0xECB7

    public var string: String { String(Unicode.Scalar(rawValue)!) }

    /// Medidas em espaços de pauta, com y para cima a partir da linha de base. Extraídas da fonte.
    struct Metrics: Sendable {
        let width, left, bottom, right, top: Double
        init(_ width: Double, _ left: Double, _ bottom: Double, _ right: Double, _ top: Double) {
            self.width = width
            self.left = left
            self.bottom = bottom
            self.right = right
            self.top = top
        }
    }

    var metrics: Metrics { Glyph.table[self]! }

    private typealias M = Metrics
    private static let table: [Glyph: Metrics] = [
        .brace: M(0.336, 0.008, 0, 0.328, 3.988),
        .repeatDot: M(0.4, 0, -0.2, 0.4, 0.2),
        .segno: M(2.228, 0.016, -0.108, 2.2, 3.036),
        .coda: M(3.816, -0.016, -0.632, 3.82, 3.592),
        .gClef: M(2.684, 0, -2.632, 2.684, 4.392),
        .gClef8vb: M(2.656, 0, -3.512, 2.684, 4.392),
        .cClef: M(2.796, 0, -2.024, 2.796, 2.024),
        .fClef: M(2.736, -0.02, -2.54, 2.736, 1.048),
        .percussionClef: M(1.528, 0, -1, 1.528, 1),
        .time0: M(1.88, 0.08, -1, 1.8, 1.004),
        .time1: M(1.336, 0.08, -1, 1.256, 1.004),
        .time2: M(1.784, 0.08, -1.028, 1.704, 1.016),
        .time3: M(1.684, 0.08, -1.004, 1.604, 0.996),
        .time4: M(1.88, 0.08, -1, 1.8, 1.004),
        .time5: M(1.612, 0.08, -1.004, 1.532, 0.984),
        .time6: M(1.736, 0.08, -0.996, 1.656, 1.004),
        .time7: M(1.764, 0.08, -1, 1.684, 0.996),
        .time8: M(1.744, 0.08, -1.036, 1.664, 1.036),
        .time9: M(1.736, 0.08, -0.996, 1.656, 1.004),
        .timeCommon: M(1.696, 0.02, -0.996, 1.696, 1.004),
        .timeCut: M(1.668, 0, -1.436, 1.672, 1.444),
        .noteheadWhole: M(1.688, 0, -0.5, 1.688, 0.5),
        .noteheadHalf: M(1.18, 0, -0.5, 1.18, 0.5),
        .noteheadBlack: M(1.18, 0, -0.5, 1.18, 0.5),
        .noteheadX: M(1.16, 0, -0.5, 1.16, 0.5),
        .augmentationDot: M(0.4, 0, -0.2, 0.4, 0.2),
        .flag8Up: M(1.056, 0, -3.241, 1.056, 0.036),
        .flag8Down: M(1.224, 0, -0.056, 1.224, 3.232),
        .flag16Up: M(1.116, 0, -3.252, 1.116, 0.008),
        .flag16Down: M(1.168, 0, -0.036, 1.164, 3.248),
        .flag32Up: M(1.048, 0, -3.248, 1.044, 0.596),
        .flag32Down: M(1.096, 0, -0.688, 1.092, 3.248),
        .flag64Up: M(1.048, 0, -3.248, 1.044, 1.388),
        .flag64Down: M(1.1, 0, -1.504, 1.092, 3.248),
        .flat: M(0.904, 0, -0.7, 0.904, 1.756),
        .natural: M(0.672, 0, -1.34, 0.672, 1.364),
        .sharp: M(0.996, 0, -1.392, 0.996, 1.4),
        .doubleSharp: M(1, 0, -0.5, 0.988, 0.508),
        .doubleFlat: M(1.652, 0, -0.7, 1.644, 1.748),
        .accentAbove: M(1.356, 0, 0.004, 1.356, 0.98),
        .accentBelow: M(1.356, 0, -0.976, 1.356, 0),
        .staccato: M(0.336, 0, 0, 0.336, 0.336),
        .tenuto: M(1.352, -0.004, 0, 1.352, 0.192),
        .staccatissimoAbove: M(0.408, 0.004, -0.008, 0.4, 1.172),
        .staccatissimoBelow: M(0.408, 0.004, -1.18, 0.4, 0),
        .marcatoAbove: M(0.944, -0.004, -0.004, 0.94, 1.012),
        .marcatoBelow: M(0.944, -0.004, -1.016, 0.94, 0),
        .fermataAbove: M(2.42, 0.012, -0.012, 2.42, 1.316),
        .fermataBelow: M(2.42, 0.012, -1.328, 2.42, 0),
        .restWhole: M(1.132, 0, -0.54, 1.128, 0.036),
        .restHalf: M(1.132, 0, -0.008, 1.128, 0.568),
        .restQuarter: M(1.08, 0.004, -1.5, 1.08, 1.492),
        .rest8th: M(1, 0, -1.004, 0.988, 0.696),
        .rest16th: M(1.28, 0, -2, 1.28, 0.716),
        .rest32nd: M(1.452, 0, -2, 1.452, 1.704),
        .rest64th: M(1.696, 0, -3.012, 1.692, 1.72),
        .dynP: M(1.46, -0.356, -0.568, 1.464, 1.096),
        .dynM: M(1.748, -0.08, -0.04, 1.784, 1.096),
        .dynF: M(1.456, -0.564, -0.608, 1.456, 1.776),
        .dynS: M(0.916, 0, -0.04, 0.916, 1.092),
        .dynZ: M(0.976, -0.12, -0.04, 0.976, 1.072),
        .trill: M(2.084, 0, -0.04, 2.084, 1.56),
        .turn: M(1.84, 0, 0, 1.84, 0.872),
        .mordent: M(2.916, 0.004, -0.292, 2.916, 1.276),
        .downBow: M(1.248, 0, 0, 1.248, 1.272),
        .upBow: M(1, 0.004, 0.004, 0.996, 1.98),
        .tuplet0: M(1.276, -0.001, -0.032, 1.273, 1.5),
        .tuplet1: M(0.984, 0.04, 0, 1.024, 1.488),
        .tuplet2: M(1.276, 0.04, -0.024, 1.316, 1.5),
        .tuplet3: M(1.184, 0.04, -0.032, 1.224, 1.5),
        .tuplet4: M(1.212, 0.04, 0, 1.252, 1.488),
        .tuplet5: M(1.268, 0.04, -0.032, 1.308, 1.492),
        .tuplet6: M(1.216, 0.041, -0.032, 1.256, 1.5),
        .tuplet7: M(1.212, 0.12, -0.016, 1.332, 1.488),
        .tuplet8: M(1.252, 0.04, -0.032, 1.292, 1.5),
        .tuplet9: M(1.216, 0.04, -0.032, 1.255, 1.5),
        .metWhole: M(1.836, 0, -0.5, 1.836, 0.592),
        .metHalf: M(1.364, 0, -0.564, 1.364, 2.752),
        .metQuarter: M(1.328, 0, -0.564, 1.328, 2.752),
        .met8th: M(2.136, 0, -0.564, 2.132, 2.784),
        .met16th: M(2.088, 0, -0.564, 2.084, 2.8),
        .metDot: M(0.4, 0, -0.2, 0.4, 0.2),
    ]
}
