import PautasCore
import SwiftUI
import UniformTypeIdentifiers

/// Traz arquivos para a biblioteca e pergunta o que fazer com os que já existem nela.
@MainActor @Observable final class Reception {
    var match: ScoreMatch?
    var choices: [UUID: ScoreMatch.Choice]?
    var notice: (title: String, text: String)?
    private(set) var busy = false
    private var failed: [String] = []
    /// Um backup traz também os repertórios.
    private var zips: [Data] = []
    private var folder = URL.temporaryDirectory

    @ObservationIgnored private let store: ProjectStore
    /// Fecha a partitura aberta antes de mexer nos arquivos.
    @ObservationIgnored var prepare: () -> Void = {}
    @ObservationIgnored var replaced: ([URL]) -> Void = { _ in }
    @ObservationIgnored var open: (URL) -> Void = { _ in }

    init(store: ProjectStore) { self.store = store }

    func take(_ urls: [URL], into folder: URL) {
        guard !busy, !urls.isEmpty else { return }
        // Já está na biblioteca: abre no lugar.
        let home = store.root.standardizedFileURL.path + "/"
        if urls.count == 1, urls[0].pathExtension == ProjectStore.fileExtension, urls[0].standardizedFileURL.path.hasPrefix(home) {
            prepare()
            return open(urls[0])
        }
        busy = true
        self.folder = folder
        prepare()
        Task {
            let r = await Task.detached(priority: .userInitiated) { [store] () -> (failed: [String], zips: [Data], match: Result<ScoreMatch, any Error>) in
                let read = Importer.read(urls)
                return (read.failed, read.zips, Result { try ScoreMatch(read.scores, existing: read.scores.isEmpty ? [] : store.library()) })
            }.value
            busy = false
            failed = r.failed
            zips = r.zips
            do {
                let m = try r.match.get()
                if m.twins.isEmpty { try finish(m, [:]) } else { match = m }
            } catch { notice = ("Algo deu errado", error.localizedDescription) }
        }
    }

    /// Depois que a pergunta sai da tela. Sem resposta, nada é importado.
    func answered(_ m: ScoreMatch) {
        guard let choices else { return }
        self.choices = nil
        do { try finish(m, choices) } catch { notice = ("Algo deu errado", error.localizedDescription) }
    }

    private func finish(_ m: ScoreMatch, _ choices: [UUID: ScoreMatch.Choice]) throws {
        defer { NotificationCenter.default.post(name: .libraryChanged, object: nil) }
        let r = try store.receive(m, choices, into: folder)
        for z in zips { try store.receiveRepertoires(z) }
        zips = []
        let warnings = m.scores.flatMap(\.warnings)
        if m.scores.count == 1, failed.isEmpty, warnings.isEmpty, let url = r.added.first ?? r.replaced.first ?? m.twins.values.first?.other.url { return open(url) }
        replaced(r.replaced)
        func line(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
        var lines = [
            line(r.added.count, "partitura acrescentada.", "partituras acrescentadas."), line(r.replaced.count, "partitura substituída. A anterior ficou nas versões.", "partituras substituídas. As anteriores ficaram nas versões."),
            line(r.skipped, "partitura pulada.", "partituras puladas."),
        ].compactMap { $0 }
        if !failed.isEmpty { lines.append("Não foi possível ler: " + failed.joined(separator: ", ") + ".") }
        // Muitos avisos repetidos não ajudam ninguém.
        lines += Array(NSOrderedSet(array: warnings)).prefix(6).compactMap { $0 as? String }
        notice = (m.scores.isEmpty ? "Nada foi importado" : warnings.isEmpty ? "Importação concluída" : "Importada com ressalvas", lines.joined(separator: "\n"))
    }
}

enum Importer {
    static let types: [UTType] = [.init(filenameExtension: "pautas"), .init(filenameExtension: "musicxml"), .init(filenameExtension: "mxl"), .xml, .midi, .zip].compactMap { $0 }

    /// Lê os arquivos escolhidos, sem alterar os originais. Uma pasta vale pelos arquivos dela.
    static func read(_ urls: [URL]) -> (scores: [TravelingScore], failed: [String], zips: [Data]) {
        var out: (scores: [TravelingScore], failed: [String], zips: [Data]) = ([], [], [])
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                let r = read(files.filter { ["pautas", "musicxml", "mxl", "xml", "mid", "midi", "zip"].contains($0.pathExtension.lowercased()) })
                out.scores += r.scores
                out.failed += r.failed
                out.zips += r.zips
                continue
            }
            do {
                var data: Result<Data, any Error> = .failure(CocoaError(.fileReadUnknown))
                var problem: NSError?
                // Um arquivo do Drive ou do iCloud pode ainda não ter sido baixado.
                NSFileCoordinator().coordinate(readingItemAt: url, error: &problem) { at in data = Result { try Data(contentsOf: at) } }
                if let problem { throw problem }
                if url.pathExtension.lowercased() == "zip" { out.zips.append(try data.get()) }
                let r = try TravelingScore.read(url.lastPathComponent, data.get(), modified: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate)
                out.scores += r.scores
                out.failed += r.failed
            } catch { out.failed.append(url.lastPathComponent) }
        }
        return out
    }
}

/// Espera, pergunta e aviso da importação. `active` evita que duas telas empilhadas mostrem a mesma coisa.
struct Receiving: ViewModifier {
    let reception: Reception
    var active = true
    @State private var asked: ScoreMatch?

    func body(content: Content) -> some View {
        content
            .overlay { if active, reception.busy { Working(text: "Lendo e comparando…") } }
            .sheet(item: .init(get: { active ? reception.match : nil }, set: { if active { reception.match = $0 } }), onDismiss: {
                if let asked { reception.answered(asked) }
                asked = nil
            }) { m in
                TwinsView(match: m, here: "Na biblioteca", there: "Chegando", action: "Importar") { reception.choices = $0 }.onAppear { asked = m }
            }
            .alert(reception.notice?.title ?? "", isPresented: .init(get: { active && reception.notice != nil }, set: { if active, !$0 { reception.notice = nil } })) {} message: {
                Text(reception.notice?.text ?? "")
            }
    }
}

struct Working: View {
    let text: String
    var body: some View {
        ProgressView(text).padding(28).background(.regularMaterial, in: .rect(cornerRadius: 18)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.12))
    }
}

/// As partituras duplicadas e o que fazer com cada uma.
struct TwinsView: View {
    let match: ScoreMatch
    let here: String
    let there: String
    let action: String
    let done: ([UUID: ScoreMatch.Choice]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [UUID: ScoreMatch.Choice]

    init(match: ScoreMatch, here: String, there: String, action: String, done: @escaping ([UUID: ScoreMatch.Choice]) -> Void) {
        self.match = match
        self.here = here
        self.there = there
        self.action = action
        self.done = done
        _choices = State(initialValue: match.suggested)
    }

    private var repeated: [TravelingScore] { match.scores.filter { match.twins[$0.id] != nil } }
    private var fresh: Int { match.scores.count - match.twins.count }

    var body: some View {
        NavigationStack {
            Form {
                if repeated.count > 1 {
                    Section {
                        Menu("Aplicar a todas") {
                            Button("Pular") { choices = choices.mapValues { _ in .skip } }
                            Button("Substituir") { choices = choices.mapValues { _ in .replace } }
                            Button("Manter as duas") { choices = choices.mapValues { _ in .keepBoth } }
                        }
                    } footer: {
                        if fresh > 0 { Text(fresh == 1 ? "Outra partitura não está repetida e segue normalmente." : "Outras \(fresh) partituras não estão repetidas e seguem normalmente.") }
                    }
                }
                ForEach(repeated) { s in
                    if let twin = match.twins[s.id] {
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(title(s)).font(.system(.headline, design: .serif))
                                Label(twin.same ? "É a mesma música" : "Mesmo título, música diferente", systemImage: twin.same ? "equal.circle" : "exclamationmark.triangle")
                                    .font(.subheadline).foregroundStyle(twin.same ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                            }
                            LabeledContent(twin.inBatch ? "Outra escolhida" : here, value: detail(twin.other))
                            LabeledContent(there, value: detail(s))
                            Picker("O que fazer com \(title(s))", selection: .init(get: { choices[s.id] ?? .skip }, set: { choices[s.id] = $0 })) {
                                Text("Pular").tag(ScoreMatch.Choice.skip)
                                Text("Substituir").tag(ScoreMatch.Choice.replace)
                                Text("Manter as duas").tag(ScoreMatch.Choice.keepBoth)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                }
            }
            .onDesk()
            .navigationTitle(repeated.count == 1 ? "1 partitura repetida" : "\(repeated.count) partituras repetidas")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action) {
                        done(choices)
                        dismiss()
                    }
                }
            }
        }
    }

    private func title(_ s: TravelingScore) -> String { s.score.title.isEmpty ? s.name : s.score.title }

    private func detail(_ s: TravelingScore) -> String {
        let bars = s.score.measures.count == 1 ? "1 compasso" : "\(s.score.measures.count) compassos"
        guard let date = s.modified else { return bars }
        return "\(bars), \(date.formatted(.dateTime.day().month().year().hour().minute()))"
    }
}

/// Escolhe partituras da biblioteca e manda como arquivos MusicXML para uma pasta, que pode ser a do Drive.
struct SendView: View {
    let store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var scores: [TravelingScore]?
    @State private var chosen = Set<UUID>()
    @State private var asking = false
    @State private var comparing = false
    @State private var busy = false
    @State private var match: ScoreMatch?
    @State private var answer: (match: ScoreMatch, choices: [UUID: ScoreMatch.Choice])?
    @State private var leaving: ExportItem?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Group {
                if let scores {
                    List {
                        Section {
                            ForEach(scores) { s in
                                Button { chosen.formSymmetricDifference([s.id]) } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: chosen.contains(s.id) ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(chosen.contains(s.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(s.name).font(.system(.headline, design: .serif))
                                            Text(place(s)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(chosen.contains(s.id) ? .isSelected : [])
                            }
                        } footer: { Text("Cada partitura vira um arquivo MusicXML. Escolha sempre a mesma pasta, como uma do Google Drive, e em outro aparelho use Importar para pegar as que quiser. As anotações à mão não vão junto.") }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onDesk()
            .navigationTitle("Enviar partituras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    let all = Set((scores ?? []).map(\.id))
                    Button(chosen == all && !all.isEmpty ? "Nenhuma" : "Todas") { chosen = chosen == all ? [] : all }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Enviar") { asking = true }.disabled(chosen.isEmpty || busy) }
            }
            .alert("Já há partituras na pasta de destino?", isPresented: $asking) {
                Button("Sim, conferir repetidas") { comparing = true }
                Button("Não, enviar") { compare(with: []) }
                Button("Cancelar", role: .cancel) {}
            } message: { Text("Para conferir, marque na próxima tela os arquivos que já estão lá.") }
            .fileImporter(isPresented: $comparing, allowedContentTypes: Importer.types + [.folder], allowsMultipleSelection: true) { r in
                switch r {
                case .success(let urls): compare(with: urls)
                case .failure(let e): problem = e.localizedDescription
                }
            }
            .sheet(item: $match, onDismiss: {
                guard let answer else { return }
                self.answer = nil
                export(answer.match, answer.choices)
            }) { m in
                TwinsView(match: m, here: "Na pasta", there: "Na biblioteca", action: "Continuar") { answer = (m, $0) }
            }
            .sheet(item: $leaving) { item in
                FolderExporter(urls: item.urls) { sent in
                    leaving = nil
                    if sent { dismiss() }
                }
                .ignoresSafeArea()
            }
            .alert("Não foi possível enviar", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
        }
        .overlay { if busy { Working(text: "Comparando…") } }
        .task {
            scores = await Task.detached { [store] in (try? store.library()) ?? [] }.value.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        }
    }

    private func place(_ s: TravelingScore) -> String {
        let folder = s.url?.deletingLastPathComponent().standardizedFileURL
        let name = folder == store.root.standardizedFileURL ? nil : folder?.lastPathComponent
        return [name, s.modified?.formatted(.dateTime.day().month().year().hour().minute())].compactMap { $0 }.joined(separator: ", ")
    }

    private func compare(with urls: [URL]) {
        let going = (scores ?? []).filter { chosen.contains($0.id) }
        busy = true
        Task {
            let (m, failed) = await Task.detached(priority: .userInitiated) { () -> (ScoreMatch, [String]) in
                let there = Importer.read(urls)
                return (ScoreMatch(going, existing: there.scores), there.failed)
            }.value
            busy = false
            // Sem ler tudo, a comparação deixaria passar uma repetida.
            if !failed.isEmpty { problem = "Estes arquivos da pasta não puderam ser lidos para comparar: " + failed.joined(separator: ", ") + ". Tente de novo sem marcar esses arquivos." } else if m.twins.isEmpty { export(m, [:]) } else { match = m }
        }
    }

    private func export(_ m: ScoreMatch, _ choices: [UUID: ScoreMatch.Choice]) {
        do {
            let files = m.files(choices)
            guard !files.isEmpty else { return dismiss() }
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            leaving = ExportItem(urls: try files.map { f in
                let url = folder.appending(path: f.name)
                try f.data.write(to: url)
                return url
            })
        } catch { problem = error.localizedDescription }
    }
}

/// Seletor do sistema para guardar cópias em qualquer pasta que o app Arquivos alcança.
private struct FolderExporter: UIViewControllerRepresentable {
    let urls: [URL]
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let c = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (Bool) -> Void
        init(done: @escaping (Bool) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(true) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(false) }
    }
}
