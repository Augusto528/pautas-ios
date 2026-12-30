import PautasCore
import SwiftUI

struct EditorView: View {
    @State var editor: Editor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("dedoEscreve") private var fingerDraws = false
    @AppStorage("esperaDaEscrita") private var delay = 1.2
    @State private var sheet: SheetKind?
    @State private var export: ExportItem?
    @State private var exporting = false
    @State private var textField: TextKind?
    @State private var text = ""
    @State private var reading: Reading?
    /// Com espaço, os botões de cima mostram o nome.
    @State private var wide = false

    enum SheetKind: String, Identifiable {
        case parts, measure, info, versions, handwriting, clef, lyrics, grace, correction, transpose
        var id: String { rawValue }
    }
    enum TextKind: String, Identifiable {
        case text = "Texto acima da pauta"
        case expression = "Expressão abaixo da pauta"
        case chord = "Cifra"
        case version = "Nome da versão"
        var id: String { rawValue }

        /// Campo da nota que o texto preenche.
        var field: WritableKeyPath<Event, String?>? {
            switch self {
            case .text: \.text
            case .expression: \.expression
            case .chord, .version: nil
            }
        }
    }

    var body: some View {
        NavigationStack {
            CanvasHost(editor: editor, fingerDraws: fingerDraws, delay: delay)
                .ignoresSafeArea()
                .overlay(alignment: .leading) { ToolRail(editor: editor).padding(.leading, 12) }
                .overlay(alignment: .top) { InkHelp(editor: editor) { sheet = .correction }.padding(.top, 10) }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    NotationBar(editor: editor) { kind in
                        text = kind == .chord ? editor.chord : kind.field.flatMap { editor.selectedEvents.first?[keyPath: $0] } ?? ""
                        textField = kind
                    } show: { sheet = $0 }
                }
                .navigationTitle(editor.score.title.isEmpty ? "Sem título" : editor.score.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 1200 } action: { wide = $0 }
        // Na leitura, as setas e o espaço viram a página.
        .background { if reading == nil { shortcuts } }
        .fullScreenCover(item: $reading) { ReaderView(reading: $0) }
        .onAppear {
            editor.checkClip()
            Keyboard.shared.play = { [weak editor] in editor?.strike($0) }
            Keyboard.shared.start()
        }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .parts: PartsView(editor: editor)
            case .measure: MeasureView(editor: editor)
            case .clef: if let c = editor.tappedClef { ClefView(editor: editor, box: c) }
            case .lyrics: LyricsView(editor: editor)
            case .grace: if let e = editor.selectedEvents.first(where: { !$0.isRest }) { GraceView(editor: editor, event: e) }
            case .info: InfoView(editor: editor)
            case .correction: if let c = editor.correction { CorrectionView(editor: editor, ink: c) }
            case .transpose: TransposeView(editor: editor)
            case .versions: VersionsView(editor: editor)
            case .handwriting: HandwritingView(fingerDraws: $fingerDraws, delay: $delay)
            }
        }
        .onChange(of: editor.request) {
            guard let r = editor.request else { return }
            sheet = r == .clef ? .clef : .measure
            editor.request = nil
        }
        .sheet(item: $export) { ShareSheet(items: $0.urls) }
        .alert(textField?.rawValue ?? "", isPresented: .init(get: { textField != nil }, set: { if !$0 { textField = nil } }), presenting: textField) { kind in
            TextField("Texto", text: $text)
            Button("OK") {
                if let field = kind.field { return editor.setText(text, field) }
                if kind == .chord { return editor.setChord(text) }
                editor.commitInk()
                do { try editor.store.saveVersion(editor.score, label: text) } catch { editor.message = error.localizedDescription }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { kind in
            if kind == .chord { Text("Por exemplo: C, Am7, F#m7(b5), G/B") }
        }
        .alert("Pautas", isPresented: .init(get: { editor.message != nil }, set: { if !$0 { editor.message = nil } })) {} message: { Text(editor.message ?? "") }
        .overlay { if exporting { ProgressView("Gerando áudio").padding(28).background(.regularMaterial, in: .rect(cornerRadius: 14)) } }
        // Sair do app a qualquer momento não pode perder trabalho.
        .onChange(of: phase) { if phase != .active { editor.suspend() } else { editor.checkClip() } }
        .interactiveDismissDisabled()
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Biblioteca", systemImage: "chevron.left") {
                guard editor.close() else { return }
                editor.matchName()
                NotificationCenter.default.post(name: .libraryChanged, object: nil)
                dismiss()
            }
            Button("Desfazer", systemImage: "arrow.uturn.backward", action: editor.undo).disabled(!editor.canUndo)
            Button("Refazer", systemImage: "arrow.uturn.forward", action: editor.redo).disabled(!editor.canRedo)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            PlayControls(editor: editor)
            Button { reading = Reading(editor) } label: { NamedIcon("Ler", "book", wide) }
            Menu {
                Button("Grade completa", systemImage: "square.stack.3d.up") { editor.show(nil) }.disabled(editor.visibleParts == nil)
                if editor.score.parts.count > 1 {
                    Menu("Só uma", systemImage: "person") {
                        ForEach(editor.score.parts.indices, id: \.self) { i in Button(editor.score.parts[i].name) { editor.show([i]) } }
                    }
                    Section("À vista") {
                        ForEach(editor.score.parts.indices, id: \.self) { i in
                            Toggle(editor.score.parts[i].name, isOn: .init(get: { editor.visibleParts?.contains(i) ?? true }, set: { _ in editor.toggle(part: i) }))
                        }
                    }
                    // Fica aberto para marcar várias.
                    .menuActionDismissBehavior(.disabled)
                }
                if editor.score.parts.contains(where: { $0.instrument.transposeSemitones % 12 != 0 }) {
                    Toggle("Em sons reais", isOn: .init(get: { editor.score.concert == true }, set: { on in editor.edit { $0.setConcert(on) } }))
                }
            } label: { NamedIcon("Partes", "rectangle.stack", wide) }
            Button { sheet = .parts } label: { NamedIcon("Instrumentos", "slider.vertical.3", wide) }
            Button { sheet = .measure } label: { NamedIcon("Compasso", "ruler", wide) }
            Menu {
                Button("PDF", systemImage: "doc.richtext") { exportPDF([(editor.visibleParts.map { $0.map { editor.score.parts[$0].name }.joined(separator: ", ") }, [editor.visibleParts])]) }
                if editor.score.parts.count > 1 {
                    // Numeradas, porque duas partes podem ter o mesmo nome.
                    Button("PDF de cada parte", systemImage: "doc.on.doc") { exportPDF(editor.score.parts.enumerated().map { ("\($0 + 1) \($1.name)", [[$0]]) }) }
                    Button("Todas as partes em um PDF", systemImage: "doc.append") { exportPDF([("partes", editor.score.parts.indices.map { [$0] })]) }
                }
                Button("MusicXML", systemImage: "music.note.list") { exportData("musicxml") { MusicXML.export($0) } }
                Button("MIDI", systemImage: "pianokeys") { exportData("mid") { MIDIFile.export($0) } }
                Button("Áudio WAV", systemImage: "waveform", action: exportAudio)
            } label: { NamedIcon("Compartilhar", "square.and.arrow.up", wide) }
            Menu {
                Section {
                    Button("Transpor partitura", systemImage: "arrow.up.arrow.down") { sheet = .transpose }
                    Button("Título e página", systemImage: "doc.text") { sheet = .info }
                    Button("Salvar versão", systemImage: "clock.badge.checkmark") {
                        text = ""
                        textField = .version
                    }
                    Button("Versões", systemImage: "clock.arrow.circlepath") { sheet = .versions }
                    Button("Escrita à mão", systemImage: "scribble.variable") { sheet = .handwriting }
                }
            } label: { NamedIcon("Mais", "ellipsis.circle", wide) }
        }
    }

    /// Atalhos de teclado, sem ocupar a tela.
    private var shortcuts: some View {
        ZStack {
            key("Desfazer", "z", .command, editor.undo)
            key("Refazer", "z", [.command, .shift], editor.redo)
            key("Copiar", "c", .command, editor.copy)
            key("Recortar", "x", .command, editor.cut)
            key("Colar", "v", .command, editor.paste)
            key("Selecionar tudo", "a", .command, editor.selectAll)
            key("Apagar", .delete, [], editor.deleteSelection)
            key("Tocar", .space, [], editor.togglePlay)
            key("Subir", .upArrow, []) { editor.move(steps: 1) }
            key("Descer", .downArrow, []) { editor.move(steps: -1) }
        }
        .opacity(0)
    }

    private func key(_ name: String, _ key: KeyEquivalent, _ modifiers: EventModifiers, _ action: @escaping () -> Void) -> some View {
        Button("Atalho: \(name)", action: action).keyboardShortcut(key, modifiers: modifiers).accessibilityHidden(true)
    }

    // MARK: Exportação

    private func file(_ ext: String, part: String? = nil) -> URL {
        let name = [editor.score.title.isEmpty ? editor.url.deletingPathExtension().lastPathComponent : editor.score.title, part].compactMap { $0.map(ProjectStore.clean) }.joined(separator: " - ")
        return URL.temporaryDirectory.appending(path: name).appendingPathExtension(ext)
    }

    private func exportData(_ ext: String, _ make: (Score) -> Data) {
        editor.commitInk()
        do {
            let url = file(ext)
            try make(editor.score).write(to: url)
            export = ExportItem(urls: [url])
        } catch { editor.message = error.localizedDescription }
    }

    /// Um arquivo por item, com uma ou mais formações dentro.
    private func exportPDF(_ files: [(name: String?, sets: [[Int]?])]) {
        editor.commitInk()
        do {
            export = ExportItem(
                urls: try files.map { name, sets in
                    // O sistema recusa nomes compridos, e uma orquestra passa do limite.
                    let url = file("pdf", part: name.map { String($0.prefix(80)) })
                    try ScoreRenderer.pdf(editor.score, sets: sets).write(to: url)
                    return url
                })
        } catch { editor.message = error.localizedDescription }
    }

    private func exportAudio() {
        editor.commitInk()
        let score = editor.score
        let url = file("wav")
        let chords = editor.player.playsChords
        editor.player.stop()
        exporting = true
        Task {
            do {
                try await Task.detached { try AudioExport.wav(score, to: url, chords: chords) }.value
                export = ExportItem(urls: [url])
            } catch { editor.message = "Não foi possível gerar o áudio: \(error.localizedDescription)" }
            exporting = false
        }
    }
}

struct ExportItem: Identifiable {
    let id = UUID()
    let urls: [URL]
    /// Partituras que não puderam ser lidas.
    var left: [String] = []
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// Isolada para que o cursor de reprodução não redesenhe as barras.
private struct CanvasHost: View {
    let editor: Editor
    let fingerDraws: Bool
    let delay: Double

    var body: some View {
        ScoreCanvas(
            editor: editor, revision: editor.revision, selection: editor.selection, selectedStep: editor.selectedStep, tool: editor.tool, ink: editor.pendingInk,
            cursor: editor.cursor,
            playhead: editor.player.isPlaying ? editor.player.position.map { .init(measure: $0.measure, tick: $0.tick) } : nil, fingerDraws: fingerDraws,
            delay: delay)
    }
}

private struct PlayControls: View {
    let editor: Editor

    var body: some View {
        let player = editor.player
        Button("Voltar ao início", systemImage: "backward.end.fill", action: player.rewind)
        Button(player.isPlaying ? "Pausar" : "Tocar", systemImage: player.isPlaying ? "pause.fill" : "play.fill", action: editor.togglePlay)
            .buttonStyle(.borderedProminent)
            .tint(Color("Palco"))
        Menu("Reprodução", systemImage: "metronome") {
            Button("Tocar do cursor", systemImage: "play.square", action: editor.playFromCursor)
            if !editor.selection.isEmpty { Button("Tocar a seleção", systemImage: "selection.pin.in.out", action: editor.playSelection) }
            Toggle("Repetir sem parar", isOn: .init(get: { player.loops }, set: { player.loops = $0 }))
            Toggle("Contagem antes de tocar", isOn: .init(get: { player.countsIn }, set: { player.countsIn = $0 }))
            Toggle("Tocar cifras", isOn: .init(get: { player.playsChords }, set: { player.playsChords = $0 }))
            Toggle("Swing nas colcheias", isOn: .init(get: { editor.score.swing == true }, set: { on in editor.edit { $0.swing = on ? true : nil } }))
            Toggle("Metrônomo", isOn: .init(get: { player.metronome }, set: { player.metronome = $0 }))
            Picker("Velocidade", selection: .init(get: { player.rate }, set: { player.rate = $0 })) {
                ForEach([0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.25, 1.5], id: \.self) { Text($0, format: .percent).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }
}

private struct ToolRail: View {
    @Bindable var editor: Editor
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Tool.allCases, id: \.self) { tool in
                Button { editor.tool = tool } label: {
                    Image(systemName: tool.icon).font(.title2).frame(width: 48, height: 48)
                    .foregroundStyle(editor.tool == tool ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background { if editor.tool == tool { RoundedRectangle(cornerRadius: 13).fill(Color("Palco")).matchedGeometryEffect(id: "ferramenta", in: space) } }
                    .contentShape(.rect)
                }
                .accessibilityLabel(tool.name)
                .accessibilityAddTraits(editor.tool == tool ? .isSelected : [])
            }
            Divider().frame(width: 34)
            Button { editor.voice = 1 - editor.voice } label: {
                VStack(spacing: 0) {
                    Text("\(editor.voice + 1)").font(.system(.title2, design: .serif).weight(.semibold)).contentTransition(.numericText())
                    Text("voz").font(.caption2)
                }
                .frame(width: 48, height: 48)
                .contentShape(.rect)
            }
            .accessibilityLabel("Voz \(editor.voice + 1)")
        }
        .buttonStyle(.plain)
        .padding(6)
        .floatingBar()
        .animation(still ? nil : .snappy(duration: 0.25), value: editor.tool)
        .animation(still ? nil : .snappy(duration: 0.25), value: editor.voice)
    }
}

/// Aparece quando algum traço não foi entendido ou logo depois de uma leitura, que pode ter saído errada.
private struct InkHelp: View {
    let editor: Editor
    let correct: () -> Void

    var body: some View {
        if !editor.pendingInk.isEmpty {
            HStack(spacing: 14) {
                Text("Não reconheci este traço").font(.callout)
                    #if DEBUG
                        .accessibilityValue("espaço \(editor.layout.space) \(editor.pendingInk.values.joined().map(\.points))")
                    #endif
                Button("O que é?", action: correct)
                .buttonStyle(.borderedProminent)
                Button("Descartar", action: editor.discardInk)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .floatingBar()
        } else if editor.lastInk != nil, editor.tool == .pen {
            Button("Reconheci errado?", systemImage: "arrow.uturn.backward.circle", action: correct)
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .floatingBar()
        }
    }
}

/// Símbolo da fonte musical como rótulo de botão.
struct GlyphLabel: View {
    let glyph: Glyph
    var size: CGFloat = 26

    var body: some View {
        // As alturas da fonte musical são enormes, então o quadro é fixo.
        Text(glyph.string).font(.custom("Bravura", fixedSize: size)).fixedSize().frame(width: 36, height: 42)
    }
}

private struct NotationBar: View {
    let editor: Editor
    let editText: (EditorView.TextKind) -> Void
    let show: (EditorView.SheetKind) -> Void

    private static let values: [(NoteValue, Glyph, String)] = [
        (.whole, .metWhole, "Semibreve"), (.half, .metHalf, "Mínima"), (.quarter, .metQuarter, "Semínima"), (.eighth, .met8th, "Colcheia"),
        (.sixteenth, .met16th, "Semicolcheia"),
    ]
    private static let marks: [(Mark, Glyph, String)] = [
        (.staccato, .staccato, "Staccato"), (.tenuto, .tenuto, "Tenuto"), (.accent, .accentAbove, "Acento"), (.marcato, .marcatoAbove, "Marcato"),
        (.fermata, .fermataAbove, "Fermata"), (.trill, .trill, "Trinado"), (.mordent, .mordent, "Mordente"), (.turn, .turn, "Grupeto"),
        (.staccatissimo, .staccatissimoAbove, "Staccatissimo"), (.upBow, .upBow, "Arco para cima"), (.downBow, .downBow, "Arco para baixo"),
    ]

    private enum Group: String, CaseIterable { case expression = "Expressão", text = "Texto", edit = "Edição" }
    /// Grupo aberto acima da barra.
    @State private var group: Group?

    var body: some View {
        let events = editor.selectedEvents
        let active = !events.isEmpty
        if active || editor.tool == .insert || (editor.tool == .select && editor.hasClip) {
            VStack(spacing: 8) {
                if active, let group { bar { drawer(group, events) } }
                bar { main(events, active) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        let row = HStack(spacing: 2, content: content).padding(.horizontal, 10).padding(.vertical, 5)
        // Centrada quando cabe; em telas estreitas, rola para o lado.
        return ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }.scrollIndicators(.hidden).clipShape(.rect(cornerRadius: 18))
        }
        // Os menus ficam na mesma cor dos botões.
        .tint(.primary)
        .floatingBar()
    }

    @ViewBuilder private func main(_ events: [Event], _ active: Bool) -> some View {
        if active || editor.tool == .insert {
            let duration = events.first?.duration ?? editor.insertDuration
            ForEach(Self.values, id: \.0) { value, glyph, name in
                button(name, on: duration.value == value) { editor.setDuration(value) } label: { GlyphLabel(glyph: glyph) }
            }
            Menu {
                Button("Fusa") { editor.setDuration(.thirtySecond) }
                Button("Semifusa") { editor.setDuration(.sixtyFourth) }
            } label: { Image(systemName: "chevron.down").frame(width: 24, height: 42) }
            .accessibilityLabel("Figuras menores")
            button("Ponto de aumento", on: duration.dots > 0) { editor.toggleDot() } label: {
                Text(duration.dots == 2 ? "••" : "•").font(.title2).frame(width: 34, height: 42)
            }
            if !active {
                button("Pausa", on: editor.insertRest) { editor.insertRest.toggle() } label: { GlyphLabel(glyph: .restQuarter) }
            }
            if active {
                separator
                ForEach([(-1, Glyph.flat, "Bemol"), (0, .natural, "Bequadro"), (1, .sharp, "Sustenido")], id: \.0) { alter, glyph, name in
                    button(name, on: events.first?.notes.first?.pitch.alter == alter) { editor.setAccidental(alter) } label: { GlyphLabel(glyph: glyph) }
                }
            }
        }
        if active {
            separator
            ForEach(Group.allCases, id: \.self) { g in
                button(g.rawValue, on: group == g) { group = group == g ? nil : g } label: { Text(g.rawValue).padding(.horizontal, 9).frame(height: 42) }
            }
            separator
            icon("Copiar", "doc.on.doc", editor.copy)
        }
        if active || editor.tool == .select {
            icon("Colar", "doc.on.clipboard", editor.paste).disabled(!editor.hasClip).opacity(editor.hasClip ? 1 : 0.35)
        }
        if active {
            icon("Apagar", "trash", editor.deleteSelection)
        } else if editor.tool == .select {
            Button("Colar só as cifras", action: editor.pasteChords).frame(height: 42).padding(.horizontal, 6)
        } else if Keyboard.shared.heard {
            separator
            Button("Pausa no cursor", action: editor.enterRest).frame(height: 42).padding(.horizontal, 6)
        }
    }

    @ViewBuilder private func drawer(_ group: Group, _ events: [Event]) -> some View {
        switch group {
        case .expression:
            ForEach(Self.marks, id: \.0) { mark, glyph, name in
                button(name, on: events.first?.marks?.contains(mark) == true) { editor.toggle(mark) } label: { GlyphLabel(glyph: glyph) }
            }
            separator
            Menu {
                ForEach(Dynamic.allCases, id: \.self) { d in Button(d.rawValue) { editor.setDynamic(d) } }
                Button("Sem dinâmica", role: .destructive) { editor.setDynamic(nil) }
            } label: { GlyphLabel(glyph: .dynF) }
            .accessibilityLabel("Dinâmica")
            Menu("Linhas") {
                Button("Ligadura de valor", action: editor.toggleTie)
                Button("Ligadura de expressão", action: editor.toggleSlur)
                Button("Crescendo") { editor.toggleHairpin(true) }
                Button("Diminuendo") { editor.toggleHairpin(false) }
            }
            .frame(height: 42)
            .padding(.horizontal, 6)
            word("Apojatura…") { show(.grace) }.disabled(events.allSatisfy(\.isRest))
        case .text:
            word("Letra…") { show(.lyrics) }.disabled(events.allSatisfy(\.isRest))
            word("Cifra…") { editText(.chord) }
            word("Texto acima") { editText(.text) }
            word("Expressão abaixo") { editText(.expression) }
        case .edit:
            word("½ tom acima") { editor.transpose(1) }.accessibilityLabel("Meio tom acima")
            word("½ tom abaixo") { editor.transpose(-1) }.accessibilityLabel("Meio tom abaixo")
            word("8ª acima") { editor.transpose(12) }.accessibilityLabel("Oitava acima")
            word("8ª abaixo") { editor.transpose(-12) }.accessibilityLabel("Oitava abaixo")
            separator
            Menu("Quiáltera") { ForEach(2...9, id: \.self) { n in Button("\(n)") { editor.tuplet(n) } } }.frame(height: 42).padding(.horizontal, 6)
            Menu("Dobrados") {
                Button("Dobrado bemol") { editor.setAccidental(-2) }
                Button("Dobrado sustenido") { editor.setAccidental(2) }
            }
            .frame(height: 42)
            .padding(.horizontal, 6)
            separator
            icon("Recortar", "scissors", editor.cut)
            word("Colar só as cifras", editor.pasteChords).disabled(!editor.hasClip)
        }
    }

    private func word(_ name: String, _ action: @escaping () -> Void) -> some View { Button(name, action: action).frame(height: 42).padding(.horizontal, 9) }

    private var separator: some View { Divider().frame(height: 28).padding(.horizontal, 6) }

    private func icon(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        button(name, on: false, action: action) { Image(systemName: symbol).frame(width: 40, height: 42) }
    }

    private func button(_ name: String, on: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action, label: label)
            .buttonStyle(.plain)
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(on ? AnyShapeStyle(Color("Palco")) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
            .accessibilityLabel(name)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Ícone da barra de cima, com o nome embaixo quando há espaço. A barra ignora `labelStyle`, por isso o rótulo é montado aqui.
private struct NamedIcon: View {
    let name: String
    let symbol: String
    let wide: Bool

    init(_ name: String, _ symbol: String, _ wide: Bool) {
        self.name = name
        self.symbol = symbol
        self.wide = wide
    }

    var body: some View {
        Group {
            if wide {
                VStack(spacing: 1) {
                    Image(systemName: symbol).font(.system(size: 16)).frame(height: 19)
                    Text(name).font(.system(size: 10, weight: .medium)).lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 3)
            } else {
                Image(systemName: symbol)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }
}
