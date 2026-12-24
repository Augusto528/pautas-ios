import PautasCore
import SwiftUI

/// A pessoa mostra os traços lidos errado e diz o que eram.
struct CorrectionView: View {
    let editor: Editor
    let ink: Editor.Correction
    @Environment(\.dismiss) private var dismiss
    @State private var marked: Set<Int>
    @State private var meaning: InkAnswer.Meaning?
    @State private var rest = false
    @State private var dots = 0
    @State private var chord = ""

    private static let notes: [(NoteValue, Glyph, String)] = [
        (.whole, .metWhole, "Semibreve"), (.half, .metHalf, "Mínima"), (.quarter, .metQuarter, "Semínima"), (.eighth, .met8th, "Colcheia"), (.sixteenth, .met16th, "Semicolcheia"),
    ]
    private static let rests: [(NoteValue, Glyph, String)] = [
        (.whole, .restWhole, "Pausa de semibreve"), (.half, .restHalf, "Pausa de mínima"), (.quarter, .restQuarter, "Pausa de semínima"), (.eighth, .rest8th, "Pausa de colcheia"),
        (.sixteenth, .rest16th, "Pausa de semicolcheia"),
    ]

    init(editor: Editor, ink: Editor.Correction) {
        self.editor = editor
        self.ink = ink
        // Um grupo só de traços próximos já vem marcado.
        let boxes = ink.strokes.map(\.frame).sorted { $0.minX < $1.minX }
        var right = boxes.first?.maxX ?? 0
        var together = true
        for b in boxes {
            if b.minX > right + ink.layout.space { together = false }
            right = max(right, b.maxX)
        }
        let few = together && (boxes.last?.minX ?? 0) - (boxes.first?.minX ?? 0) < 4 * ink.layout.space
        _marked = State(initialValue: few || ink.strokes.count == 1 ? Set(ink.strokes.indices) : [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    InkSheet(ink: ink, marked: $marked).frame(height: 220).listRowInsets(EdgeInsets()).listRowBackground(Color.white)
                } footer: { Text("Toque nos traços que o Pautas leu errado.") }
                Section("Eram uma nota ou pausa") {
                    Picker("Figura", selection: $rest) {
                        Text("Nota").tag(false)
                        Text("Pausa").tag(true)
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        ForEach(rest ? Self.rests : Self.notes, id: \.0) { value, glyph, name in
                            option(.figure(value, dots: dots, rest: rest), name) { GlyphLabel(glyph: glyph) }
                        }
                    }
                    Picker("Ponto de aumento", selection: $dots) {
                        Text("Sem ponto").tag(0)
                        Text("Um").tag(1)
                        Text("Dois").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Eram uma cifra") {
                    TextField("Por exemplo: F#m7", text: $chord)
                        .autocorrectionDisabled()
                        .onChange(of: chord) { meaning = chord.isEmpty ? nil : .chord(chord) }
                }
                Section("Eram um sinal") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                        ForEach(InkAnswer.symbols, id: \.self) { s in
                            option(.symbol(s), s.name) { Text(s.name).font(.callout).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44) }
                        }
                    }
                }
            }
            .onChange(of: rest) { refresh() }
            .onChange(of: dots) { refresh() }
            .onDesk()
            .navigationTitle("O que você escreveu?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Corrigir") {
                        if let meaning { editor.correct(ink, marked.sorted().map { ink.strokes[$0] }, meaning) }
                        dismiss()
                    }
                    .disabled(marked.isEmpty || meaning == nil)
                }
            }
        }
    }

    /// Mudar o ponto ou trocar nota por pausa mantém a figura escolhida.
    private func refresh() {
        if case .figure(let value, _, _) = meaning { meaning = .figure(value, dots: dots, rest: rest) }
    }

    private func option(_ m: InkAnswer.Meaning, _ name: String, @ViewBuilder label: () -> some View) -> some View {
        Button {
            meaning = m
        } label: {
            label()
                .foregroundStyle(meaning == m ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 8)
                .background(meaning == m ? AnyShapeStyle(Color("Palco")) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(meaning == m ? .isSelected : [])
    }
}

/// Os traços sobre a pauta, como foram escritos.
private struct InkSheet: View {
    let ink: Editor.Correction
    @Binding var marked: Set<Int>

    var body: some View {
        GeometryReader { g in
            let all = ink.strokes.map(\.frame).reduce(CGRect.null) { $0.union($1) }
            let space = ink.layout.space
            let top = ink.layout.hit(page: ink.page, CGPoint(x: all.midX, y: all.midY))?.staffTop ?? all.minY
            let area = all.union(CGRect(x: all.midX, y: top, width: 0, height: 4 * space)).insetBy(dx: -2 * space, dy: -1.5 * space)
            let scale = min(g.size.width / area.width, g.size.height / area.height, 34 / space)
            let origin = CGPoint(x: area.midX - g.size.width / 2 / scale, y: area.midY - g.size.height / 2 / scale)
            Canvas { context, size in
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -origin.x, y: -origin.y)
                for i in 0..<5 {
                    let y = top + CGFloat(i) * space
                    context.fill(Path(CGRect(x: origin.x, y: y - 0.3, width: size.width / scale, height: 0.6)), with: .color(.black.opacity(0.45)))
                }
                for (i, s) in ink.strokes.enumerated() {
                    var p = Path()
                    p.addLines(s.points.count > 1 ? s.points : s.points + s.points.map { CGPoint(x: $0.x + 0.1, y: $0.y) })
                    context.stroke(p, with: .color(marked.contains(i) ? Color("Selecao") : .black), style: StrokeStyle(lineWidth: marked.contains(i) ? 2 : 1.4, lineCap: .round, lineJoin: .round))
                }
            }
            .contentShape(.rect)
            .onTapGesture { at in
                let p = CGPoint(x: at.x / scale + origin.x, y: at.y / scale + origin.y)
                func distance(_ i: Int) -> CGFloat { ink.strokes[i].points.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? .infinity }
                guard let i = ink.strokes.indices.min(by: { distance($0) < distance($1) }), distance(i) < 1.5 * space else { return }
                marked.formSymmetricDifference([i])
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Traços escritos")
        .accessibilityValue("\(marked.count) de \(ink.strokes.count) marcados")
        .accessibilityAction(named: "Marcar todos") { marked = Set(ink.strokes.indices) }
    }
}

extension InkStroke {
    fileprivate var frame: CGRect { points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }
}

/// Muda o tom da partitura inteira.
struct TransposeView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var semitones = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(semitones == 0 ? "Sem mudança" : "\(abs(semitones)) \(abs(semitones) == 1 ? "semitom" : "semitons") \(semitones > 0 ? "acima" : "abaixo")", value: $semitones, in: -12...12)
                    LabeledContent("Tom atual", value: editor.score.key(at: 0).name)
                    LabeledContent("Tom novo", value: editor.score.key(at: 0).transposed(semitones).name)
                } footer: { Text("Mudam as notas, as armaduras e as cifras de todas as partes. A percussão fica como está.") }
            }
            .onDesk()
            .navigationTitle("Transpor partitura")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        var s = editor.score
                        s.transpose(semitones: semitones)
                        if (try? s.validate()) == nil {
                            editor.message = "Algumas notas sairiam da extensão que cabe na partitura. Escolha um intervalo menor."
                        } else {
                            editor.edit { $0 = s }
                        }
                        dismiss()
                    }
                    .disabled(semitones == 0)
                }
            }
        }
    }
}
