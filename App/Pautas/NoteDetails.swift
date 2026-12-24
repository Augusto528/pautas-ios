import PautasCore
import SwiftUI

/// Letra a partir da nota escolhida, uma estrofe por vez.
struct LyricsView: View {
    let editor: Editor
    let notes: Set<UUID>
    @Environment(\.dismiss) private var dismiss
    @State private var verse = 0
    @State private var texts: [String]

    init(editor: Editor) {
        self.editor = editor
        notes = editor.selection
        let score = editor.score
        let selection = editor.selection
        _texts = State(initialValue: (0..<Event.verses).map { score.lyrics(selection, verse: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Estrofe", selection: $verse) { ForEach(0..<Event.verses, id: \.self) { Text("\($0 + 1)ª estrofe").tag($0) } }.pickerStyle(.segmented)
                    TextEditor(text: $texts[verse]).font(.system(.title3, design: .serif)).frame(minHeight: 160).autocorrectionDisabled().accessibilityLabel("Letra")
                } footer: {
                    Text("Separe as sílabas com hífen: ca-mi-nho. Cada sílaba vai para uma nota, a partir da escolhida, pulando as pausas. Use _ para prolongar a sílaba por mais uma nota.")
                }
            }
            .onDesk()
            .navigationTitle("Letra")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        var left = 0
                        editor.edit { s in for v in texts.indices { left = max(left, s.setLyrics(texts[v], on: notes, verse: v)) } }
                        if left > 0 { editor.message = left == 1 ? "Uma sílaba não coube nas notas." : "\(left) sílabas não couberam nas notas." }
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Apojaturas da nota escolhida.
struct GraceView: View {
    let editor: Editor
    let event: Event
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row]
    @State private var slash: Bool

    private struct Row: Identifiable {
        let id = UUID()
        var pitch: Pitch
    }

    private var grace: Grace? { rows.isEmpty ? nil : Grace(rows.map { Note($0.pitch) }, slash: slash) }

    init(editor: Editor, event: Event) {
        self.editor = editor
        self.event = event
        let main = event.notes.last?.pitch ?? Pitch("C", 5)
        _rows = State(initialValue: (event.grace?.notes.map(\.pitch) ?? [Self.moved(main, 1, in: editor, event)]).map { Row(pitch: $0) })
        _slash = State(initialValue: event.grace?.slash ?? true)
    }

    /// Grau vizinho, com a alteração da armadura.
    private static func moved(_ p: Pitch, _ steps: Int, in editor: Editor, _ event: Event) -> Pitch {
        let step = max(7, min(70, p.step + steps))
        guard let l = editor.score.location(of: event.id) else { return Pitch(step: step) }
        return Pitch(step: step, alter: editor.score.writtenKey(part: l.part, measure: l.measure).alter(letterIndex: Pitch(step: step).letterIndex))
    }

    private static let names = ["Dó", "Ré", "Mi", "Fá", "Sol", "Lá", "Si"]
    private func name(_ p: Pitch) -> String { Self.names[p.letterIndex] + (["♭♭", "♭", "", "♯", "𝄪"][p.alter + 2]) + " \(p.octave)" }

    private var preview: Score {
        var s = Score(title: "", instruments: [.with(id: "flute")], measureCount: 1)
        s.measures[0].time = nil
        s.measures[0].tempo = nil
        if let l = editor.score.location(of: event.id) {
            s.setClef(editor.score.clef(part: l.part, staff: l.staff, measure: l.measure, tick: 0), part: 0, staff: 0, measure: 0)
            s.measures[0].key = editor.score.writtenKey(part: l.part, measure: l.measure)
        }
        var e = Event(event.duration, event.notes)
        e.duration.tuplet = nil
        e.grace = grace
        s.parts[0].staves[0][0].voices[0] = [e]
        return s
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { Excerpt(score: preview, label: "Prévia da apojatura", size: CGSize(width: 30, height: 12)).frame(maxWidth: .infinity) }.listRowBackground(Color.white)
                Section {
                    ForEach($rows) { $row in
                        HStack(spacing: 16) {
                            Text(name(row.pitch)).font(.headline).frame(width: 70, alignment: .leading)
                            Stepper("Altura") { row.pitch = Self.moved(row.pitch, 1, in: editor, event) } onDecrement: { row.pitch = Self.moved(row.pitch, -1, in: editor, event) }
                                .labelsHidden()
                            Picker("Acidente", selection: $row.pitch.alter) {
                                Text("♭").tag(-1)
                                Text("♮").tag(0)
                                Text("♯").tag(1)
                            }
                            .pickerStyle(.segmented).labelsHidden()
                        }
                    }
                    .onDelete { rows.remove(atOffsets: $0) }
                    if rows.count < 8 {
                        Button("Acrescentar nota", systemImage: "plus") {
                            rows.append(Row(pitch: Self.moved(rows.last?.pitch ?? event.notes.last?.pitch ?? Pitch("C", 5), 1, in: editor, event)))
                        }
                    }
                } footer: { Text("Deslize uma nota para o lado para tirá-la.") }
                Section {
                    Toggle("Cortada por um traço", isOn: $slash)
                } footer: { Text("Com o traço ela é tocada bem curta. Sem ele, toma uma parte maior do tempo da nota principal.") }
                if event.grace != nil {
                    Button("Remover a apojatura", role: .destructive) { apply(nil) }
                }
            }
            .onDesk()
            .navigationTitle("Apojatura")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Aplicar") { apply(grace) } }
            }
        }
    }

    private func apply(_ g: Grace?) {
        editor.edit { $0.update([event.id]) { $0.grace = g } }
        dismiss()
    }
}
