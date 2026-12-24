import Observation
import PautasCore
import SwiftUI

/// Amostras da letra do dono do iPad e o ajuste do reconhecedor feito com elas. Vale para todas as partituras e só sai daqui se ele exportar.
@MainActor @Observable
final class Handwriting {
    static let shared = Handwriting(folder: .applicationSupportDirectory)

    private(set) var samples: [InkSample] = []
    private(set) var fit: InkProfile.Fit?
    private(set) var fitting = false
    /// Desligado, o reconhecedor original volta a valer, sem perder nada.
    var enabled = UserDefaults.standard.object(forKey: "usarMinhaLetra") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "usarMinhaLetra") }
    }
    /// O próprio arquivo guardado é o que se exporta.
    let url: URL
    private let fitURL: URL
    private var current = InkProfile()

    var profile: InkProfile { enabled ? current : InkProfile() }

    init(folder: URL) {
        url = folder.appending(path: "pautas-amostras.json")
        fitURL = folder.appending(path: "ajuste.json")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: url) {
            if let file = try? JSONDecoder().decode(InkSampleFile.self, from: data) {
                samples = file.amostras
            } else {
                // Arquivo ilegível fica guardado em vez de ser sobrescrito.
                try? FileManager.default.moveItem(at: url, to: folder.appending(path: "pautas-amostras-\(Int(Date.now.timeIntervalSince1970)).json"))
            }
        } else if let old = try? JSONDecoder().decode([InkTemplate].self, from: Data(contentsOf: folder.appending(path: "caligrafia.json"))) {
            // Exemplos da versão 0.9.0.
            samples = old.map { InkSample(symbol: $0.symbol, strokes: $0.strokes) }
            save()
        }
        fit = try? JSONDecoder().decode(InkProfile.Fit.self, from: Data(contentsOf: fitURL))
        if let fit { current = fit.profile } else { for s in samples { current.learn(s) } }
    }

    func count(_ exercise: String) -> Int { samples.count { $0.exercicio == exercise } }

    func add(_ sample: InkSample) {
        samples.append(sample)
        current.learn(sample)
        save()
    }

    /// Junta as amostras de um arquivo exportado, do iPad ou do Android. Devolve quantas eram novas.
    func importSamples(_ data: Data) throws -> Int {
        guard let file = try? JSONDecoder().decode(InkSampleFile.self, from: data), file.formato == "pautas-amostras", file.versao == 1 else {
            throw ImportError.invalid("Este arquivo não tem amostras exportadas pelo Pautas.")
        }
        var new: [InkSample] = []
        for s in file.amostras where !samples.contains(s) && !new.contains(s) && !s.tracos.isEmpty { new.append(s) }
        samples += new
        new.forEach { current.learn($0) }
        save()
        return new.count
    }

    func removeLast() {
        guard !samples.isEmpty else { return }
        samples.removeLast()
        save()
    }

    func remove(_ exercise: String) {
        samples.removeAll { $0.exercicio == exercise }
        save()
    }

    func removeAll() {
        samples = []
        fit = nil
        current = InkProfile()
        save()
        try? FileManager.default.removeItem(at: fitURL)
    }

    /// Refaz o ajuste com todas as amostras, fora da tela.
    func refit() async {
        guard !fitting else { return }
        guard !samples.isEmpty else { return removeAll() }
        fitting = true
        defer { fitting = false }
        var used: [InkSample] = []
        // Se chegarem amostras durante o ajuste, ele recomeça com todas.
        while used != samples {
            used = samples
            guard !used.isEmpty else { return removeAll() }
            let now = used
            let result = await Task.detached(priority: .userInitiated) { InkProfile.fit(now) }.value
            guard used == samples else { continue }
            fit = result
            current = result.profile
            try? JSONEncoder().encode(result).write(to: fitURL, options: .atomic)
        }
    }

    private func save() { try? JSONEncoder().encode(InkSampleFile(samples)).write(to: url, options: .atomic) }
}
