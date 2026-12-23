import PautasCore
import SwiftUI

/// Troca a clave tocada ou cria outra no lugar do cursor.
struct ClefView: View {
    let editor: Editor
    let part: Int
    let staff: Int
    let measure: Int
    /// Instante da clave que já existe. Nulo = clave nova.
    let existing: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var clef: Clef
    @State private var tick: Int

    /// Clave já escrita, a que vale no lugar tocado.
    init(editor: Editor, box: ClefBox) {
        // A clave do começo de um sistema só repete a que foi escrita antes.
        let o = editor.score.clefOrigin(part: box.part, staff: box.staff, measure: box.measure, tick: box.tick)
        self.init(editor: editor, part: box.part, staff: box.staff, measure: o.measure, tick: o.tick, existing: o.tick, clef: box.clef)
    }

    /// Clave nova no cursor.
    init(editor: Editor, at c: Editor.Cursor) {
        let clef = editor.score.clef(part: c.part, staff: c.staff, measure: c.measure, tick: c.tick)
        self.init(editor: editor, part: c.part, staff: c.staff, measure: c.measure, tick: c.tick, existing: nil, clef: clef)
    }

    private init(editor: Editor, part: Int, staff: Int, measure: Int, tick: Int, existing: Int?, clef: Clef) {
        self.editor = editor
        self.part = part
        self.staff = staff
        self.measure = measure
        self.existing = existing
        _clef = State(initialValue: clef)
        _tick = State(initialValue: tick)
    }

    /// A primeira clave da partitura não sai do lugar.
    private var isFirst: Bool { existing == 0 && measure == 0 }

    /// Tempos do compasso, começos de nota e o lugar atual.
    private var ticks: [Int] {
        let capacity = editor.score.capacity(at: measure)
        var all = Set(stride(from: 0, to: capacity, by: ticksPerQuarter * 4 / editor.score.time(at: measure).unit))
        for voice in editor.score.parts[part].staves[staff][measure].voices {
            var t = 0
            for e in voice {
                if t < capacity { all.insert(t) }
                t += e.ticks
            }
        }
        all.insert(tick)
        return all.sorted()
    }

    private func label(_ t: Int) -> String {
        if t == 0 { return "Começo do compasso" }
        let beat = Double(t) * Double(editor.score.time(at: measure).unit) / Double(ticksPerQuarter * 4) + 1
        return "Tempo \(beat.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "pt_BR"))))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ClefModel(clef: clef).frame(maxWidth: .infinity)
                    Picker("Clave", selection: .init(get: { clef.sign }, set: { clef = Clef($0, octave: clef.octave) })) {
                        ForEach(Clef.Sign.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if clef.sign != .percussion {
                    Section {
                        Picker("Linha da nota de referência", selection: .init(get: { clef.line }, set: { clef = Clef(clef.sign, line: $0, octave: clef.octave) })) {
                            ForEach(1...5, id: \.self) { Text("\($0)ª linha").tag($0) }
                        }
                        Picker("Oitava", selection: .init(get: { clef.octave }, set: { clef = Clef(clef.sign, line: clef.line, octave: $0) })) {
                            Text("Normal").tag(0)
                            Text("8ª abaixo").tag(-1)
                            Text("8ª acima").tag(1)
                        }
                    } footer: {
                        Text("A nota \(clef.sign.name) \(clef.reference.octave) fica na \(clef.line)ª linha, contando de baixo. As notas já escritas mantêm o som e mudam de lugar na pauta.")
                    }
                }
                Section {
                    if isFirst {
                        LabeledContent("Posição", value: "Começo da partitura")
                    } else {
                        Picker("Posição no compasso \(measure + 1)", selection: $tick) { ForEach(ticks, id: \.self) { Text(label($0)).tag($0) } }
                    }
                }
                if let existing, !isFirst {
                    Button("Remover esta mudança de clave", role: .destructive) {
                        editor.edit { $0.removeClef(part: part, staff: staff, measure: measure, tick: existing) }
                        dismiss()
                    }
                }
            }
            .navigationTitle(existing == nil ? "Nova clave" : "Alterar clave")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        editor.edit { s in
                            if let existing, existing != tick { s.removeClef(part: part, staff: staff, measure: measure, tick: existing) }
                            s.setClef(clef, part: part, staff: staff, measure: measure, tick: tick)
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Pauta com a clave e a nota que ela marca.
private struct ClefModel: View {
    let clef: Clef

    var body: some View {
        let note = Event(Duration(.whole), clef.sign == .percussion ? [] : [Note(clef.reference)])
        let layout = ScoreLayout(Self.score(clef, note))
        let space = layout.space
        let system = layout.pages[0].systems[0]
        let scale = 13 / space
        let top = system.staves[0].top - 4 * space
        let left = system.measures[0].x0
        Canvas { context, _ in
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                cg.translateBy(x: -left, y: -top)
                ScoreRenderer.draw(layout.pages[0], space: space, in: cg)
            }
        }
        .frame(width: 16 * 13, height: 12 * 13)
        .clipped()
        .background(.white)
        .accessibilityLabel(clef.name)
    }

    private static func score(_ clef: Clef, _ note: Event) -> Score {
        var s = Score(title: "", instruments: [.with(id: "flute")], measureCount: 1)
        s.measures[0].time = nil
        s.measures[0].tempo = nil
        s.setClef(clef, part: 0, staff: 0, measure: 0)
        s.parts[0].staves[0][0].voices[0] = note.isRest ? [] : [note]
        return s
    }
}
