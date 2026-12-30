import PautasCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let store: ProjectStore
    @State private var path: [URL] = []
    @State private var open: Editor?
    @State private var message: String?
    @State private var reception: Reception
    @State private var reading: Reading?
    @State private var drive: DriveSync
    @Environment(\.scenePhase) private var phase

    init(store: ProjectStore) {
        self.store = store
        _reception = State(initialValue: Reception(store: store))
        _drive = State(initialValue: DriveSync(store: store))
    }

    var body: some View {
        NavigationStack(path: $path) {
            FolderView(store: store, folder: store.root, title: "Pautas", reception: reception, drive: drive, reading: $reading, open: openProject)
                .navigationDestination(for: URL.self) { FolderView(store: store, folder: $0, title: $0.lastPathComponent, reception: reception, drive: drive, reading: $reading, open: openProject) }
        }
        .modifier(Receiving(reception: reception, active: open == nil))
        .fullScreenCover(item: $open) { EditorView(editor: $0).modifier(Receiving(reception: reception)) }
        .onOpenURL { reception.take([$0], into: store.root) }
        .onAppear {
            reception.open = openProject
            // O que ainda não foi gravado precisa entrar na comparação.
            reception.prepare = {
                open?.close()
                reading?.editor.close()
                reading = nil
            }
            // O que está aberto não pode mudar por baixo.
            drive.isOpen = { url in [open?.url, reading?.editor.url].contains { $0?.standardizedFileURL == url.standardizedFileURL } }
            // A aberta foi substituída: a próxima gravação dela apagaria a que chegou.
            reception.replaced = { urls in if let e = open, urls.contains(where: { $0.standardizedFileURL == e.url.standardizedFileURL }) { openProject(e.url) } }
        }
        .onChange(of: phase, initial: true) { if phase == .active, open == nil, reading == nil { drive.quietly() } }
        .alert("Não foi possível abrir", isPresented: .init(get: { message != nil }, set: { if !$0 { message = nil } })) {} message: { Text(message ?? "") }
        #if DEBUG
            .task {
                // Usado pelos testes de interface e pelas capturas de tela da integração contínua.
                if ProcessInfo.processInfo.arguments.contains("-demo"), open == nil, let url = try? Demo.create(in: store) {
                    openProject(url)
                    if ProcessInfo.processInfo.arguments.contains("-chegada"), let files = try? Demo.arrival(store.load(url)) { reception.take(files, into: store.root) }
                }
            }
        #endif
    }

    private func openProject(_ url: URL) {
        do { open = try Editor(url: url, store: store) } catch { message = error.localizedDescription }
    }
}

extension Editor: Identifiable {}

private struct FolderView: View {
    let store: ProjectStore
    let folder: URL
    let title: String
    let reception: Reception
    let drive: DriveSync
    @Binding var reading: Reading?
    let open: (URL) -> Void

    @State private var entries: [ProjectStore.Entry] = []
    @State private var creating = false
    @State private var importing = false
    @State private var sending = false
    @State private var leaving: ExportItem?
    @State private var training = false
    @State private var zipping = false
    @State private var namingFolder = false
    @State private var renaming: ProjectStore.Entry?
    @State private var deleting: ProjectStore.Entry?
    @State private var moving: ProjectStore.Entry?
    @State private var name = ""
    @State private var notice: (title: String, text: String)?

    @State private var listing = false
    @State private var syncing = false
    @State private var query = ""
    @State private var index: [(entry: ProjectStore.Entry, text: String)] = []
    @AppStorage("ordem") private var byName = false

    private var isRoot: Bool { folder == store.root }

    var body: some View {
        VStack(spacing: 0) {
            // Sempre escuro, para ter a mesma cor da barra de cima.
            if isRoot { Stage(store: store, latest: latest, open: open) { creating = true }.environment(\.colorScheme, .dark) }
            shelf
        }
        .background(Color("Mesa"))
        .overlay { if zipping { Working(text: "Juntando as partituras…") } }
        .navigationTitle(isRoot ? "" : title)
        .navigationBarTitleDisplayMode(isRoot ? .inline : .automatic)
        // Sobre o palco escuro, os botões e a hora ficam claros.
        .toolbarColorScheme(isRoot ? .dark : nil, for: .navigationBar)
        .toolbarBackground(isRoot ? AnyShapeStyle(Color("Palco")) : AnyShapeStyle(.bar), for: .navigationBar)
        .toolbarBackground(isRoot ? .visible : .automatic, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { training = true } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "pencil.and.scribble")
                        Text("Treinar com minha letra").fixedSize()
                    }
                }
                .tint(isRoot ? .white : nil)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Nova pasta", systemImage: "folder.badge.plus") {
                    name = ""
                    namingFolder = true
                }
                .tint(isRoot ? .white : nil)
                Button("Importar", systemImage: "square.and.arrow.down") { importing = true }.tint(isRoot ? .white : nil)
                if isRoot, !entries.isEmpty {
                    Menu("Enviar", systemImage: "square.and.arrow.up.on.square") {
                        Button("Escolher partituras", systemImage: "checklist") { sending = true }
                        Button("Todas em um ZIP de MusicXML", systemImage: "doc.zipper") { zip("pautas-biblioteca.zip") { try $0.exportAll() } }
                        // Volumes, tamanho da pauta, anotações e repertórios só cabem no formato do app.
                        Button("Backup completo", systemImage: "externaldrive") {
                            zip("pautas-backup-\(Date.now.formatted(.iso8601.year().month().day())).zip") { try $0.backup() }
                        }
                    }
                    .tint(.white)
                }
                if isRoot {
                    Button("Google Drive", systemImage: drive.busy ? "arrow.triangle.2.circlepath" : "arrow.triangle.2.circlepath.icloud") { syncing = true }.tint(.white)
                    Button("Repertórios", systemImage: "music.note.list") { listing = true }.tint(.white)
                }
            }
        }
    }

    private func zip(_ name: String, _ make: @escaping @Sendable (ProjectStore) throws -> (data: Data, failed: [String])) {
        zipping = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { [store] in
                Result { () throws -> (url: URL, failed: [String]) in
                    let url = URL.temporaryDirectory.appending(path: name)
                    let all = try make(store)
                    try all.data.write(to: url)
                    return (url, all.failed)
                }
            }.value
            zipping = false
            attempt {
                let all = try r.get()
                leaving = ExportItem(urls: [all.url], left: all.failed)
            }
        }
    }

    private var latest: ProjectStore.Entry? { entries.filter { !$0.isFolder }.max { $0.modified < $1.modified } }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// A busca olha todas as pastas; sem ela, aparece só esta.
    private var shown: [ProjectStore.Entry] {
        let words = ProjectStore.searchable(query).split(separator: " ")
        let found = searching ? index.filter { i in words.allSatisfy(i.text.contains) }.map(\.entry) : entries
        return found.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return byName ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.modified > b.modified
        }
    }

    private var finder: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Título, compositor ou nome", text: $query).autocorrectionDisabled().submitLabel(.search).accessibilityLabel("Buscar")
                if !query.isEmpty { Button("Limpar busca", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(.background.secondary, in: .capsule)
            .frame(maxWidth: 420)
            Spacer()
            Menu {
                Picker("Ordem", selection: $byName) {
                    Text("Mais recentes").tag(false)
                    Text("Nome").tag(true)
                }
            } label: { Label(byName ? "Nome" : "Mais recentes", systemImage: "arrow.up.arrow.down") }
            .accessibilityLabel("Ordem")
        }
        .padding(.horizontal, 32)
        .padding(.top, 22)
        .task(id: query.isEmpty) { await reindex() }
    }

    private func reindex() async {
        guard !query.isEmpty else { return index = [] }
        index = await Task.detached(priority: .userInitiated) { [store] in store.index() }.value
    }

    private var shelf: some View {
        ScrollView {
            if entries.isEmpty, !isRoot {
                ContentUnavailableView {
                    Label("Nenhuma partitura aqui", systemImage: "music.quarternote.3")
                } description: {
                    Text("Crie uma partitura ou importe um arquivo MusicXML ou MIDI.")
                } actions: {
                    Button("Importar") { importing = true }
                }
                .padding(.top, 60)
            }
            if !entries.isEmpty { finder }
            if searching, shown.isEmpty { ContentUnavailableView.search(text: query).padding(.top, 40) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 30, alignment: .top)], alignment: .leading, spacing: 34) {
                if !searching { Button { creating = true } label: { BlankSheet() }.buttonStyle(.plain) }
                ForEach(shown) { entry in card(entry).buttonStyle(.plain).contextMenu { menu(entry) } }
            }
            .padding(32)
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .libraryChanged)) { _ in reload() }
        .sheet(isPresented: $creating) {
            NewScoreView { score in
                attempt { open(try store.create(score, in: folder)) }
            }
        }
        .sheet(item: $leaving) { item in
            ShareSheet(items: item.urls).onDisappear {
                if !item.left.isEmpty { notice = ("Algumas ficaram de fora", "Não foi possível ler: " + item.left.joined(separator: ", ") + ".") }
            }
        }
        .fullScreenCover(isPresented: $training) { TrainingView() }
        .sheet(isPresented: $listing) { RepertoiresView(store: store, reading: $reading) }
        .sheet(isPresented: $syncing) { DriveView(drive: drive) }
        .sheet(item: $moving) { entry in
            FolderPicker(store: store) { target in attempt { try store.move(entry.url, to: target) } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Importer.types, allowsMultipleSelection: true) { result in
            attempt { reception.take(try result.get(), into: folder) }
        }
        .sheet(isPresented: $sending) { SendView(store: store) }
        .alert("Nova pasta", isPresented: $namingFolder) {
            TextField("Nome", text: $name)
            Button("Criar") { attempt { try store.createFolder(name, in: folder) } }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("Renomear", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { entry in
            TextField("Nome", text: $name)
            Button("Renomear") { attempt { _ = try store.rename(entry, to: name) } }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog(
            "Apagar \"\(deleting?.name ?? "")\"?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible,
            presenting: deleting
        ) { entry in
            Button("Apagar", role: .destructive) {
                attempt {
                    // Vai para os apagados do app Arquivos quando o sistema permite.
                    do { try FileManager.default.trashItem(at: entry.url, resultingItemURL: nil) } catch { try FileManager.default.removeItem(at: entry.url) }
                }
            }
        } message: { entry in
            Text(entry.isFolder ? "As partituras dentro da pasta também serão apagadas." : "Esta ação não pode ser desfeita no Pautas.")
        }
        .alert(notice?.title ?? "", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) {} message: { Text(notice?.text ?? "") }
    }

    @ViewBuilder private func card(_ entry: ProjectStore.Entry) -> some View {
        if entry.isFolder {
            NavigationLink(value: entry.url) { Card(store: store, entry: entry) }
        } else {
            Button { open(entry.url) } label: { Card(store: store, entry: entry) }
        }
    }

    @ViewBuilder private func menu(_ entry: ProjectStore.Entry) -> some View {
        Button("Renomear", systemImage: "pencil") {
            name = entry.name
            renaming = entry
        }
        if !entry.isFolder { Button("Duplicar", systemImage: "plus.square.on.square") { attempt { _ = try store.duplicate(entry.url) } } }
        Button("Mover", systemImage: "folder") { moving = entry }
        Button("Apagar", systemImage: "trash", role: .destructive) { deleting = entry }
    }

    private func reload() {
        entries = (try? store.entries(in: folder)) ?? []
        if searching { Task { await reindex() } }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { notice = ("Algo deu errado", error.localizedDescription) }
        reload()
    }
}

extension Notification.Name { static let libraryChanged = Notification.Name("libraryChanged") }

private struct Card: View {
    let store: ProjectStore
    let entry: ProjectStore.Entry
    @State private var image: UIImage?
    @State private var title = ""
    @State private var count = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                if entry.isFolder {
                    Portfolio(count: count)
                } else {
                    Rectangle().fill(.white).shadow(color: Color("Palco").opacity(0.22), radius: 7, y: 4)
                    if let image { Image(uiImage: image).resizable().scaledToFit() }
                }
            }
            .aspectRatio(595.0 / 842, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                // O nome do arquivo só aparece quando diz mais que o título, como em "Hino (2)".
                Text(title.isEmpty || entry.name.hasPrefix(title) ? entry.name : title).font(.system(.headline, design: .serif)).lineLimit(2)
                Text(entry.modified, format: .dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
        .task(id: entry) {
            guard !entry.isFolder else {
                count = (try? store.entries(in: entry.url).count) ?? 0
                return
            }
            let page = await Task.detached(priority: .utility) { [store, entry] in (try? store.load(entry.url)).map { (thumbnail($0), $0.title) } }.value
            image = page?.0
            title = page?.1 ?? ""
        }
    }
}

/// Capa de pasta de partituras, com a lombada em latão.
private struct Portfolio: View {
    let count: Int

    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 12, topTrailingRadius: 12).fill(Color("Palco"))
            .overlay(alignment: .leading) { Rectangle().fill(Color("Latao")).frame(width: 9).padding(.leading, 14) }
            .overlay {
                VStack(spacing: 4) {
                    Text("\(count)").font(.system(size: 44, weight: .semibold, design: .serif))
                    Text(count == 1 ? "item" : "itens").font(.subheadline)
                }
                .foregroundStyle(.white)
                .padding(.leading, 20)
            }
            .shadow(color: Color("Palco").opacity(0.25), radius: 7, y: 4)
    }
}

/// Folha pautada vazia: é onde se começa uma partitura.
private struct BlankSheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Canvas { context, size in
                let gap = size.width / 48
                for system in 0..<5 {
                    let top = size.height * (0.16 + 0.165 * Double(system))
                    for line in 0..<5 {
                        let y = top + Double(line) * gap
                        context.stroke(Path { $0.move(to: CGPoint(x: size.width * 0.1, y: y)); $0.addLine(to: CGPoint(x: size.width * 0.9, y: y)) }, with: .color(Color("Tinta").opacity(0.38)), lineWidth: 0.7)
                    }
                }
            }
            .background(.white)
            .overlay { Image(systemName: "plus").font(.title.weight(.semibold)).foregroundStyle(.white).frame(width: 60, height: 60).background(Color("Palco"), in: .circle) }
            .aspectRatio(595.0 / 842, contentMode: .fit)
            .shadow(color: Color("Palco").opacity(0.22), radius: 7, y: 4)
            Text("Nova partitura").font(.system(.headline, design: .serif))
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nova partitura")
        .accessibilityAddTraits(.isButton)
    }
}

/// Alto da biblioteca: os primeiros compassos da última partitura, prontos para continuar.
private struct Stage: View {
    let store: ProjectStore
    let latest: ProjectStore.Entry?
    let open: (URL) -> Void
    let create: () -> Void
    @State private var music: (title: String, composer: String, image: UIImage)?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .lastTextBaseline, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(latest == nil ? "Pautas" : music?.title ?? latest?.name ?? "").font(.system(size: 40, weight: .semibold, design: .serif)).lineLimit(1).minimumScaleFactor(0.6)
                    if let composer = music?.composer, !composer.isEmpty { Text(composer).font(.title3).opacity(0.75) }
                    if latest == nil { Text("Escreva com o lápis e a música vira partitura.").font(.title3).opacity(0.75) }
                }
                Spacer()
                Button { if let latest { open(latest.url) } else { create() } } label: {
                    Text(latest == nil ? "Começar" : "Continuar").font(.headline).foregroundStyle(Color("Breu")).padding(.horizontal, 22).padding(.vertical, 12)
                        .background(Color("Latao"), in: .capsule)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 32)
            staff
        }
        .foregroundStyle(.white)
        .padding(.top, 14)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background(Color("Palco").ignoresSafeArea(edges: .top))
        .task(id: latest) {
            guard let latest else {
                music = nil
                return
            }
            music = await Task.detached(priority: .userInitiated) { [store] () -> (title: String, composer: String, image: UIImage)? in
                guard let score = try? store.load(latest.url), let image = Incipit.image(score, space: 11, width: 1500, height: 170) else { return nil }
                return (score.title.isEmpty ? latest.name : score.title, score.composer, image)
            }.value
        }
    }

    /// A pauta atravessa a tela e some na margem direita.
    private var staff: some View {
        // A imagem é mais larga que a tela, então fica por cima e não conta na largura.
        Color.clear.frame(height: 170).overlay(alignment: .leading) {
            if let music {
                Image(uiImage: music.image).opacity(0.92)
            } else {
                VStack(spacing: 9.6) { ForEach(0..<5, id: \.self) { _ in Rectangle().frame(height: 1.4) } }.opacity(0.5)
            }
        }
        .clipped()
        .padding(.leading, 32)
        .mask { LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
        .accessibilityHidden(true)
    }
}

private func thumbnail(_ score: Score) -> UIImage {
    let layout = ScoreLayout(score.opening(80))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: layout.pageSize, format: format).image { ctx in
        UIColor.white.setFill()
        ctx.fill(CGRect(origin: .zero, size: layout.pageSize))
        ScoreRenderer.draw(layout.pages[0], space: layout.space, in: ctx.cgContext)
    }
}

private struct FolderPicker: View {
    let store: ProjectStore
    let choose: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(store.folders(), id: \.self) { url in
                Button(url == store.root ? "Início" : url.lastPathComponent, systemImage: "folder") {
                    choose(url)
                    dismiss()
                }
            }
            .navigationTitle("Mover para")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
    }
}

struct NewScoreView: View {
    let create: (Score) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var composer = ""
    @State private var instruments = Ensemble.all[0].instrumentIDs
    @State private var beats = 4
    @State private var unit = 4
    @State private var fifths = 0
    @State private var bpm = 100.0
    @State private var measures = 32
    @State private var landscape = false

    private var score: Score {
        var s = Score(
            title: title, composer: composer, instruments: instruments.map(Instrument.with), measureCount: measures,
            time: TimeSignature(beats, unit), key: KeySignature(fifths), tempo: Tempo(bpm: bpm))
        s.landscape = landscape
        return s
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                form
                if !instruments.isEmpty { FirstPage(score: score).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .background(Color("Mesa"))
            .navigationTitle("Nova partitura")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Criar") {
                        let s = score
                        dismiss()
                        create(s)
                    }
                    .disabled(instruments.isEmpty)
                }
            }
        }
        .presentationSizing(.page)
    }

    private var form: some View {
        Form {
            Section {
                TextField("Título", text: $title)
                TextField("Compositor", text: $composer)
            }
            Section("Instrumentos") {
                Picker("Formação", selection: $instruments) {
                    ForEach(Ensemble.all) { Text($0.name).tag($0.instrumentIDs) }
                    if !Ensemble.all.contains(where: { $0.instrumentIDs == instruments }) { Text("Personalizada").tag(instruments) }
                }
                ForEach(Array(instruments.enumerated()), id: \.offset) { Text(Instrument.with(id: $0.element).name) }
                    .onDelete { instruments.remove(atOffsets: $0) }
                    .onMove { instruments.move(fromOffsets: $0, toOffset: $1) }
                InstrumentMenu(label: "Adicionar instrumento") { instruments.append($0.id) }
            }
            Section("Música") {
                TimePicker(beats: $beats, unit: $unit)
                Picker("Armadura", selection: $fifths) { ForEach(-7...7, id: \.self) { Text(KeySignature($0).name).tag($0) } }
                LabeledContent("Andamento") {
                    Stepper("\(Int(bpm)) semínimas por minuto", value: $bpm, in: 20...300, step: 2)
                }
                Stepper("\(measures) compassos", value: $measures, in: 1...500)
                Toggle("Página deitada", isOn: $landscape)
            }
        }
        .scrollContentBackground(.hidden)
    }
}

/// A primeira página, redesenhada a cada escolha.
private struct FirstPage: View {
    let score: Score

    var body: some View {
        let layout = ScoreLayout(score.opening(80))
        return Canvas { context, size in
            context.withCGContext { cg in
                cg.scaleBy(x: size.width / layout.pageSize.width, y: size.width / layout.pageSize.width)
                ScoreRenderer.draw(layout.pages[0], space: layout.space, in: cg)
            }
        }
        .aspectRatio(layout.pageSize.width / layout.pageSize.height, contentMode: .fit)
        .background(.white)
        .shadow(color: Color("Palco").opacity(0.22), radius: 9, y: 4)
        .accessibilityElement()
        .accessibilityLabel("Prévia da primeira página")
    }
}

struct TimePicker: View {
    @Binding var beats: Int
    @Binding var unit: Int

    var body: some View {
        LabeledContent("Fórmula de compasso") {
            HStack {
                Picker("Tempos", selection: $beats) { ForEach(1...16, id: \.self) { Text("\($0)").tag($0) } }
                Text("/")
                Picker("Figura", selection: $unit) { ForEach([1, 2, 4, 8, 16], id: \.self) { Text("\($0)").tag($0) } }
            }
            .labelsHidden()
        }
    }
}

struct InstrumentMenu: View {
    let label: String
    let pick: (Instrument) -> Void

    var body: some View {
        Menu(label, systemImage: "plus") {
            ForEach(Instrument.Family.allCases, id: \.self) { family in
                Menu(family.rawValue) {
                    ForEach(Instrument.all.filter { $0.family == family }) { i in Button(i.name) { pick(i) } }
                }
            }
        }
    }
}

#if DEBUG
    enum Demo {
        static func create(in store: ProjectStore) throws -> URL {
            var s = Score(title: "Demonstração", composer: "Pautas", instruments: Ensemble.all[3].instruments, measureCount: 8, key: KeySignature(1))
            let melody: [(Int, NoteValue)] = [(34, .eighth), (35, .eighth), (36, .quarter), (38, .eighth), (37, .eighth), (36, .quarter)]
            for m in 0..<3 {
                s.parts[0].staves[0][m].voices[0] = melody.map { step, v in
                    let p = Pitch(step: step + m)
                    return Event(Duration(v), pitches: [Pitch(step: p.step, alter: KeySignature(1).alter(letterIndex: p.letterIndex))])
                }
                s.parts[1].staves[0][m].voices[0] = [Event(Duration(.half), pitches: [Pitch("G", 2)]), Event(Duration(.half), pitches: [Pitch("D", 3)])]
                s.parts[2].staves[0][m].voices[0] = [Event(Duration(.whole), pitches: [Pitch("G", 4), Pitch("B", 4), Pitch("D", 5)])]
                s.parts[2].staves[1][m].voices[0] = [Event(Duration(.whole), pitches: [Pitch("G", 2), Pitch("D", 3)])]
            }
            let first = s.parts[0].staves[0][0].voices[0]
            s.parts[0].staves[0][0].voices[0][0].slurTo = first[2].id
            s.parts[0].staves[0][0].voices[0][0].dynamic = .mf
            for e in try store.entries(in: store.root) where e.name.hasPrefix("Demonstração") { try FileManager.default.removeItem(at: e.url) }
            return try store.create(s, in: store.root)
        }

        /// Três arquivos: a mesma música, outra com o mesmo título e uma nova.
        static func arrival(_ s: Score) throws -> [URL] {
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var other = s
            other.transpose(semitones: 2)
            var new = other
            new.title = "Demonstração nova"
            new.transpose(semitones: 1)
            return try [("a", s), ("b", other), ("c", new)].map { name, score in
                let url = folder.appending(path: name + ".musicxml")
                try MusicXML.export(score).write(to: url)
                return url
            }
        }
    }
#endif
