import PautasCore
import SwiftUI

/// Instrumentos: ordem, volume, mudo e solo.
struct PartsView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var removing: Int?

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(editor.score.parts.enumerated()), id: \.element.id) { i, part in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Nome", text: bind(i, \.name)).font(.headline)
                            TextField("Abreviação", text: bind(i, \.abbreviation)).frame(width: 90).foregroundStyle(.secondary)
                            Menu(part.instrument.name) {
                                ForEach(Instrument.Family.allCases, id: \.self) { f in
                                    Menu(f.rawValue) { ForEach(Instrument.all.filter { $0.family == f }) { n in Button(n.name) { editor.edit { $0.setInstrument(n, part: i) } } } }
                                }
                            }
                        }
                        HStack(spacing: 14) {
                            Lamp(name: "Mudo", color: .red, on: bind(i, \.muted))
                            Lamp(name: "Solo", color: Color("Latao"), on: bind(i, \.solo))
                            MixSlider(label: "Volume", value: part.volume, range: 0...1) { v in editor.edit { $0.parts[i].volume = v } }
                            MixSlider(label: "Esquerda ou direita", low: "Esq.", high: "Dir.", value: part.pan, range: -1...1) { v in editor.edit { $0.parts[i].pan = v } }.frame(width: 210)
                        }
                    }
                    .padding(.vertical, 6)
                    .swipeActions { if editor.score.parts.count > 1 { Button("Remover", role: .destructive) { removing = i } } }
                }
                .onMove { from, to in editor.edit { $0.parts.move(fromOffsets: from, toOffset: to) } }
                InstrumentMenu(label: "Adicionar instrumento") { i in editor.edit { $0.addPart(i) } }
            }
            .onDesk()
            .navigationTitle("Instrumentos")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } }
            }
            .confirmationDialog(
                "Remover este instrumento e a sua música?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing
            ) { i in Button("Remover", role: .destructive) { editor.edit { $0.parts.remove(at: i) } } }
        }
        .presentationSizing(.page)
    }

    private func bind<T>(_ i: Int, _ key: WritableKeyPath<Part, T>) -> Binding<T> {
        Binding(
            // A lista pode encolher enquanto o campo ainda existe.
            get: { editor.score.parts[min(i, editor.score.parts.count - 1)][keyPath: key] },
            set: { v in editor.edit { if $0.parts.indices.contains(i) { $0.parts[i][keyPath: key] = v } } })
    }
}

/// Botão que acende, como numa mesa de som.
private struct Lamp: View {
    let name: String
    let color: Color
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            Text(name).font(.subheadline.weight(.semibold)).frame(width: 60, height: 36)
                .foregroundStyle(on ? AnyShapeStyle(color == .red ? .white : Color("Breu")) : AnyShapeStyle(.secondary))
                .background(on ? AnyShapeStyle(color) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 9))
                .shadow(color: on ? color.opacity(0.6) : .clear, radius: 5)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Grava só ao soltar, para o arrasto não encher o histórico de desfazer.
private struct MixSlider: View {
    let label: String
    var low: String?
    var high: String?
    let value: Double
    let range: ClosedRange<Double>
    let commit: (Double) -> Void
    @State private var current = 0.0

    var body: some View {
        HStack {
            Text(low ?? label).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: $current, in: range) { editing in if !editing { commit(current) } }.accessibilityLabel(label)
            if let high { Text(high).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
        .onAppear { current = value }
        .onChange(of: value) { current = value }
    }
}

/// Tudo o que vale para o compasso do cursor.
struct MeasureView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var beats = 4
    @State private var unit = 4
    @State private var bpm = 100.0
    @State private var tempoText = ""
    @State private var rehearsal = ""
    @State private var newClef = false
    @AppStorage("abaDoCompasso") private var repeats = false

    private var m: Int { editor.cursor.measure }
    private var info: MeasureInfo { editor.score.measures[m] }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Mostrar", selection: $repeats) {
                    Text("Básico").tag(false)
                    Text("Repetições").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
                if repeats { repetition } else { basics }
            }
            .sheet(isPresented: $newClef) { ClefView(editor: editor, at: editor.cursor) }
            .onDesk()
            .navigationTitle("Compasso \(m + 1)")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") {
                saveRehearsal()
                dismiss()
            } } }
            .onAppear(perform: load)
        }
    }

    @ViewBuilder private var basics: some View {
        Section("Compassos") {
            Button("Selecionar notas do compasso") {
                editor.selectMeasure()
                dismiss()
            }
            Button("Colar aqui") {
                editor.paste()
                dismiss()
            }
            Button("Inserir compasso antes") {
                saveRehearsal()
                insert(at: m)
                load()
            }
            Button("Inserir compasso depois") { insert(at: m + 1) }
            Button("Acrescentar 8 no fim") { editor.edit { $0.appendMeasures(8) } }
            Stepper(
                "Largura extra para escrever: \(Int(info.extraSpace ?? 0))",
                value: .init(get: { info.extraSpace ?? 0 }, set: { v in editor.edit { $0.measures[m].extraSpace = v == 0 ? nil : v } }), in: 0...40, step: 4)
            Button("Apagar compasso", role: .destructive) {
                editor.edit { $0.deleteMeasures(m...m) }
                load()
            }
        }
        Section("Fórmula e armadura") {
            TimePicker(beats: $beats, unit: $unit)
            Button("Aplicar fórmula") { editor.edit { $0.setTime(TimeSignature(beats, unit), at: m) } }
                .disabled(editor.score.time(at: m) == TimeSignature(beats, unit))
            Picker("Armadura", selection: .init(get: { editor.score.key(at: m).fifths }, set: { k in editor.edit { $0.setKey(KeySignature(k), at: m) } })) {
                ForEach(-7...7, id: \.self) { Text(KeySignature($0).name).tag($0) }
            }
            if editor.score.parts.indices.contains(editor.cursor.part) {
                let c = editor.cursor
                LabeledContent("Clave no cursor", value: editor.score.clef(part: c.part, staff: c.staff, measure: m, tick: c.tick).name)
                Button("Mudar a clave a partir do cursor…") { newClef = true }
            }
            Toggle("Compasso incompleto (anacruse)", isOn: .init(get: { info.length != nil }, set: { on in
                editor.edit { s in
                    let used = s.parts.flatMap(\.staves).flatMap { [$0[m].ticks(voice: 0), $0[m].ticks(voice: 1)] }.max() ?? 0
                    s.measures[m].length = on ? max(ticksPerQuarter / 2, used) : nil
                }
            }))
            if let length = info.length {
                let time = editor.score.time(at: m)
                let beat = ticksPerQuarter * 4 / time.unit
                let count = (Double(length) / Double(beat)).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "pt_BR")))
                Stepper(count == "1" ? "Duração: 1 tempo" : "Duração: \(count) tempos", value: .init(get: { length }, set: { v in editor.edit { $0.measures[m].length = v } }), in: beat / 2...time.ticks, step: beat / 2)
            }
        }
        Section("Andamento") {
            Stepper("Semínima = \(Int(bpm))", value: $bpm, in: 20...300)
            TextField("Indicação (Allegro, Lento...)", text: $tempoText)
            Button("Aplicar andamento") { editor.edit { $0.measures[m].tempo = Tempo(bpm: bpm, text: tempoText.isEmpty ? nil : tempoText) } }
            if m > 0, info.tempo != nil { Button("Remover andamento", role: .destructive) { editor.edit { $0.measures[m].tempo = nil } } }
        }
        Section("Letra de ensaio") { TextField("A, B, C...", text: $rehearsal).onSubmit(saveRehearsal) }
    }

    private var repetition: some View {
        Section("Barras e repetição") {
            Picker("Barra final", selection: bind(\.barline)) {
                Text("Simples").tag(Barline?.none)
                Text("Dupla").tag(Barline?.some(.double))
                Text("Final").tag(Barline?.some(.final))
            }
            Toggle("Começa repetição", isOn: .init(get: { info.repeatStart == true }, set: { on in editor.edit { $0.measures[m].repeatStart = on ? true : nil } }))
            Picker("Termina repetição", selection: bind(\.repeatEnd)) {
                Text("Não").tag(Int?.none)
                // Um arquivo importado pode pedir mais vezes.
                ForEach(2...max(4, info.repeatEnd ?? 2), id: \.self) { Text("Tocar \($0) vezes").tag(Int?.some($0)) }
            }
            Picker("Casa", selection: bind(\.ending)) {
                Text("Nenhuma").tag([Int]?.none)
                ForEach(endings, id: \.self) { e in Text(e.map { "\($0)ª" }.joined(separator: " e ")).tag([Int]?.some(e)) }
            }
            ForEach([Landmark.segno, .coda, .toCoda, .fine], id: \.self) { l in
                Toggle(l.atStart ? "\(l.name) no começo" : "\(l.name) no fim", isOn: .init(get: { info.landmarks?.contains(l) == true }, set: { on in editor.edit { $0.measures[m].set(l, on) } }))
            }
            Picker("Salto no fim", selection: .init(get: { info.landmarks?.first(where: Landmark.jumps.contains) }, set: { l in
                editor.edit { s in
                    if let l { s.measures[m].set(l, true) } else { Landmark.jumps.forEach { s.measures[m].set($0, false) } }
                }
            })) {
                Text("Nenhum").tag(Landmark?.none)
                ForEach(Landmark.jumps, id: \.self) { Text($0.name).tag(Landmark?.some($0)) }
            }
        }
    }

    /// Os campos valem para o compasso do cursor, que passa a ser outro ao inserir antes ou apagar.
    private func load() {
        let t = editor.score.time(at: m)
        beats = t.beats
        unit = t.unit
        let tempo = editor.score.measures[...m].last { $0.tempo != nil }?.tempo
        bpm = tempo?.quartersPerMinute.rounded() ?? 100
        tempoText = info.tempo?.text ?? ""
        rehearsal = info.rehearsal ?? ""
    }

    private func saveRehearsal() {
        guard rehearsal != info.rehearsal ?? "" else { return }
        editor.edit { $0.measures[m].rehearsal = rehearsal.isEmpty ? nil : rehearsal }
    }

    private func insert(at index: Int) {
        editor.edit {
            $0.insertMeasures(1, at: index)
            $0.dropBrokenTies()
        }
    }

    private var endings: [[Int]] {
        let usual = [[1], [2], [3], [4], [1, 2]]
        guard let own = info.ending, !usual.contains(own) else { return usual }
        return usual + [own]
    }

    private func bind<T>(_ key: WritableKeyPath<MeasureInfo, T>) -> Binding<T> {
        Binding(get: { info[keyPath: key] }, set: { v in editor.edit { $0.measures[m][keyPath: key] = v } })
    }
}

struct InfoView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var subtitle = ""
    @State private var composer = ""
    @State private var landscape = false
    @State private var automatic = true
    @State private var space = 5.2

    var body: some View {
        NavigationStack {
            Form {
                TextField("Título", text: $title)
                TextField("Subtítulo", text: $subtitle)
                TextField("Compositor", text: $composer)
                Toggle("Página deitada", isOn: $landscape)
                Toggle("Tamanho automático da pauta", isOn: $automatic)
                if !automatic { LabeledContent("Tamanho da pauta") { Slider(value: $space, in: 2.5...8) } }
            }
            .onDesk()
            .navigationTitle("Título e página")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        editor.edit {
                            $0.title = title
                            $0.subtitle = subtitle.isEmpty ? nil : subtitle
                            $0.composer = composer
                            $0.landscape = landscape ? true : nil
                            $0.staffSpace = automatic ? nil : space
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                title = editor.score.title
                subtitle = editor.score.subtitle ?? ""
                composer = editor.score.composer
                landscape = editor.score.landscape == true
                automatic = editor.score.staffSpace == nil
                space = editor.score.staffSpace ?? editor.layout.space
            }
        }
    }
}

struct VersionsView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [ProjectStore.Version] = []

    var body: some View {
        NavigationStack {
            List(versions) { v in
                HStack {
                    VStack(alignment: .leading) {
                        Text(v.label).font(.headline)
                        Text(v.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restaurar") {
                        editor.restore(v)
                        dismiss()
                    }
                }
                .swipeActions {
                    Button("Apagar", role: .destructive) {
                        do { try FileManager.default.removeItem(at: v.url) } catch { editor.message = error.localizedDescription }
                        versions = editor.store.versions(of: editor.score)
                    }
                }
            }
            .onAppear { versions = editor.store.versions(of: editor.score) }
            .overlay { if versions.isEmpty { ContentUnavailableView("Nenhuma versão salva", systemImage: "clock", description: Text("Use \"Salvar versão\" para guardar o estado atual.")) } }
            .onDesk()
            .navigationTitle("Versões")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
        }
    }
}

struct HandwritingView: View {
    @Binding var fingerDraws: Bool
    @Binding var delay: Double
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Escrever também com o dedo", isOn: $fingerDraws)
                    LabeledContent("Espera antes de converter") {
                        HStack {
                            Slider(value: $delay, in: 0.3...2, step: 0.1)
                            Text("\(delay, format: .number.precision(.fractionLength(1))) s").monospacedDigit()
                        }
                    }
                } footer: { Text("Com o dedo ligado, use dois dedos para rolar a página.") }
                Section {
                    Toggle("Usar o que aprendeu com a minha letra", isOn: Bindable(Handwriting.shared).enabled)
                    LabeledContent("Amostras guardadas", value: "\(Handwriting.shared.samples.count)")
                } header: {
                    Text("Minha letra")
                } footer: {
                    Text("Quando a leitura sair errada, toque em \"Reconheci errado?\", diga o que era e o Pautas aprende. Para ensinar tudo de uma vez, use \"Treinar com minha letra\" na biblioteca.")
                }
                Section("Créditos") {
                    Text("Fonte musical Bravura, da Steinberg (SIL Open Font License). Sons: GeneralUser GS, de S. Christian Collins. Rede de reconhecimento treinada com o conjunto HOMUS, de J. Calvo-Zaragoza e J. Oncina, e com letras do NIST Special Database 19.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onDesk()
            .navigationTitle("Escrita à mão")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
        }
    }
}
