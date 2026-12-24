import Foundation

/// Rede convolucional pequena treinada com escrita musical real (HOMUS, 100 pessoas). Ver Treino/treinar.py,
/// que define o formato dos pesos. A rasterização daqui precisa ser idêntica à de lá.
struct SymbolNet: Sendable {
    static let classes: [String] = [
        "12-8-Time", "2-2-Time", "2-4-Time", "3-4-Time", "3-8-Time", "4-4-Time", "6-8-Time", "9-8-Time", "Barline", "C-Clef", "Common-Time",
        "Cut-Time", "Dot", "Double-Sharp", "Eighth-Note", "Eighth-Rest", "F-Clef", "Flat", "G-Clef", "Half-Note", "Natural", "Quarter-Note",
        "Quarter-Rest", "Sharp", "Sixteenth-Note", "Sixteenth-Rest", "Sixty-Four-Note", "Sixty-Four-Rest", "Thirty-Two-Note", "Thirty-Two-Rest",
        "Whole-Half-Rest", "Whole-Note", "Notehead", "Letter-P", "Letter-F", "Letter-M", "Letter-S", "Letter-Z", "Digit-3", "Accent", "Marcato",
        "Fermata", "Junk",
    ]

    private static let mapping: [String: InkSymbol] = [
        "Barline": .stem, "C-Clef": .cClef, "Common-Time": .commonTime, "Cut-Time": .cutTime, "Dot": .dot, "Double-Sharp": .doubleSharp,
        "Eighth-Rest": .eighthRest, "F-Clef": .fClef, "Flat": .flat, "G-Clef": .gClef, "Natural": .natural, "Quarter-Rest": .quarterRest,
        "Sharp": .sharp, "Sixteenth-Rest": .sixteenthRest, "Thirty-Two-Rest": .thirtySecondRest, "Whole-Half-Rest": .barRest, "Whole-Note": .openHead,
        "Notehead": .filledHead, "Letter-P": .letterP, "Letter-F": .letterF, "Letter-M": .letterM, "Letter-S": .letterS, "Letter-Z": .letterZ,
        "Digit-3": .digit3, "Accent": .accent, "Marcato": .marcato, "Fermata": .fermata, "2-2-Time": .time22, "2-4-Time": .time24,
        "3-4-Time": .time34, "4-4-Time": .time44, "3-8-Time": .time38, "6-8-Time": .time68, "9-8-Time": .time98, "12-8-Time": .time128,
    ]
    static let symbols: [InkSymbol?] = classes.map { mapping[$0] }

    static let shared = SymbolNet("symbols", outputs: classes.count)
    /// Letras, algarismos e sinais de cifra (NIST SD19, domínio público, e HOMUS), na ordem de `chordClasses`. Treinada em pautas-android.
    static let chords = SymbolNet("chords", outputs: chordClasses.count + 1)
    static let chordClasses = Array("ABCDEFG#bmM012345679/+")

    private static let size = 32
    struct Layer: Codable, Sendable {
        var weights: [Float]
        var bias: [Float]
    }
    private let convolutions: [Layer]
    private var dense: [Layer]

    private init(_ file: String, outputs: Int) {
        // O arquivo vai dentro do app; faltar é erro de montagem, não de uso.
        let data = [UInt8](try! Data(contentsOf: Bundle.module.url(forResource: file, withExtension: "bin")!))
        var at = 0
        func float() -> Float {
            defer { at += 4 }
            return Float(bitPattern: UInt32(data[at]) | UInt32(data[at + 1]) << 8 | UInt32(data[at + 2]) << 16 | UInt32(data[at + 3]) << 24)
        }
        func layer(_ inputs: Int, _ outputs: Int) -> Layer {
            let scale = float()
            let weights = data[at..<at + inputs * outputs].map { Float(Int8(bitPattern: $0)) * scale }
            at += inputs * outputs
            return Layer(weights: weights, bias: (0..<outputs).map { _ in float() })
        }
        convolutions = [layer(9 * 3, 16), layer(9 * 16, 32), layer(9 * 32, 48)]
        dense = [layer(4 * 4 * 48 + 3, 96), layer(96, outputs)]
    }

    /// Probabilidade de cada classe para um grupo de traços, em espaços de pauta.
    func probabilities(_ strokes: [InkStroke]) -> [Float] { SymbolNet.softmax(SymbolNet.multiply(features(strokes), dense[1])) }

    private static func softmax(_ x: [Float]) -> [Float] {
        let top = x.max()!
        let e = x.map { exp($0 - top) }
        let sum = e.reduce(0, +)
        return e.map { $0 / sum }
    }

    func with(_ head: Layer) -> SymbolNet {
        var n = self
        n.dense[1] = head
        return n
    }

    /// Recalcula só a última camada para os exemplos, sem deixá-la se afastar muito da original.
    /// `others` são traços que não formam um símbolo: neles a resposta original deve ficar como era, senão a rede passa a ver símbolos em tudo.
    func fitted(to samples: [(name: String, strokes: [InkStroke])], others: [[InkStroke]]) -> Layer? {
        var data = samples.compactMap { s in
            SymbolNet.classes.firstIndex(of: s.name).map { y in (x: features(s.strokes), target: SymbolNet.classes.indices.map { $0 == y ? Float(1) : 0 }) }
        }
        guard !data.isEmpty else { return nil }
        data += others.map { (features($0), probabilities($0)) }
        let original = dense[1]
        var layer = original
        let n = original.bias.count
        let energy = 1 + data.reduce(Float(0)) { $0 + $1.x.reduce(0) { $0 + $1 * $1 } } / Float(data.count)
        let pull = 0.01 * energy
        let step = 1 / (0.5 * energy + pull)
        for _ in 0..<150 {
            var weights = zip(layer.weights, original.weights).map { pull * ($0 - $1) }
            var bias = zip(layer.bias, original.bias).map { pull * ($0 - $1) }
            for d in data {
                var error = SymbolNet.softmax(SymbolNet.multiply(d.x, layer))
                for k in 0..<n { error[k] = (error[k] - d.target[k]) / Float(data.count) }
                for i in d.x.indices where d.x[i] != 0 { for k in 0..<n { weights[i * n + k] += d.x[i] * error[k] } }
                for k in 0..<n { bias[k] += error[k] }
            }
            for i in weights.indices { layer.weights[i] -= step * weights[i] }
            for k in 0..<n { layer.bias[k] -= step * bias[k] }
        }
        return layer
    }

    /// O que a rede enxerga antes de decidir a classe.
    private func features(_ strokes: [InkStroke]) -> [Float] {
        let (image, extra) = SymbolNet.raster(strokes)
        var x = image
        var side = SymbolNet.size
        var channels = 3
        for c in convolutions {
            x = SymbolNet.convolvePool(x, side: side, channels: channels, c)
            side /= 2
            channels = c.bias.count
        }
        x += extra
        return SymbolNet.multiply(x, dense[0]).map { max(0, $0) }
    }

    private static func multiply(_ x: [Float], _ l: Layer) -> [Float] {
        var out = l.bias
        let n = out.count
        l.weights.withUnsafeBufferPointer { w in
            out.withUnsafeMutableBufferPointer { o in
                for i in x.indices where x[i] != 0 {
                    let v = x[i]
                    for j in 0..<n { o[j] += v * w[i * n + j] }
                }
            }
        }
        return out
    }

    /// Convolução 3x3 com borda zero, ReLU e máximo 2x2. Dados em altura, largura, canal.
    private static func convolvePool(_ x: [Float], side: Int, channels: Int, _ l: Layer) -> [Float] {
        let n = l.bias.count
        let half = side / 2
        var out = [Float](repeating: 0, count: half * half * n)
        var cell = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { x in
            l.weights.withUnsafeBufferPointer { w in
                out.withUnsafeMutableBufferPointer { out in
                    cell.withUnsafeMutableBufferPointer { cell in
                        for r in 0..<side {
                            for c in 0..<side {
                                for k in 0..<n { cell[k] = l.bias[k] }
                                for dr in -1...1 where r + dr >= 0 && r + dr < side {
                                    for dc in -1...1 where c + dc >= 0 && c + dc < side {
                                        let source = ((r + dr) * side + c + dc) * channels
                                        let kernel = ((dr + 1) * 3 + dc + 1) * channels * n
                                        for i in 0..<channels {
                                            let v = x[source + i]
                                            if v == 0 { continue }
                                            let row = kernel + i * n
                                            for k in 0..<n { cell[k] += v * w[row + k] }
                                        }
                                    }
                                }
                                let target = (r / 2 * half + c / 2) * n
                                // Começa em zero, então o máximo já aplica a ReLU.
                                for k in 0..<n { out[target + k] = max(out[target + k], cell[k]) }
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    /// Três canais de 32x32 (tinta, horizontalidade, diagonalidade) e três medidas de tamanho.
    static func raster(_ strokes: [InkStroke]) -> (image: [Float], extra: [Float]) {
        let b = strokes.bounds
        let scale = 26 / max(b.width, b.height, 0.001)
        let g = CGFloat(size - 1) / 2
        func grid(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - b.midX) * scale + g, y: (p.y - b.midY) * scale + g) }
        var image = [CGFloat](repeating: 0, count: size * size * 3)
        func splat(_ p: CGPoint, _ weight: CGFloat, _ d: CGPoint) {
            let fx = p.x.rounded(.down)
            let fy = p.y.rounded(.down)
            let rx = p.x - fx
            let ry = p.y - fy
            for dx in 0...1 {
                for dy in 0...1 {
                    let share = (dx == 1 ? rx : 1 - rx) * (dy == 1 ? ry : 1 - ry) * weight
                    let at = ((Int(fy) + dy) * size + Int(fx) + dx) * 3
                    image[at] += share
                    image[at + 1] += share * d.x * d.x
                    image[at + 2] += share * d.x * d.y
                }
            }
        }
        for s in strokes {
            let p = s.points.map(grid)
            var drew = false
            for (a, c) in zip(p, p.dropFirst()) {
                let dx = c.x - a.x
                let dy = c.y - a.y
                let length = hypot(dx, dy)
                guard length > 1e-6 else { continue }
                drew = true
                let n = Int((length / 0.5).rounded(.up))
                for j in 0..<n {
                    let t = (CGFloat(j) + 0.5) / CGFloat(n)
                    splat(CGPoint(x: a.x + dx * t, y: a.y + dy * t), length / CGFloat(n), CGPoint(x: dx / length, y: dy / length))
                }
            }
            if !drew, let f = p.first { splat(f, 1, .zero) }
        }
        // O treino guarda a imagem em inteiros de 8 bits.
        let quantized = image.map { Float((max(-1, min(1, $0)) * 127).rounded(.towardZero) / 127) }
        return (quantized, [Float(log2(b.width + 0.1)), Float(log2(b.height + 0.1)), Float(strokes.count) / 4])
    }
}
