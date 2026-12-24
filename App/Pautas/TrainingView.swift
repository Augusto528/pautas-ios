import PautasCore
import PencilKit
import SwiftUI

/// Entrada da área de treino, separada das partituras.
struct TrainingButton: View {
    /// Cor do botão, sem passar para a tela que ele abre.
    var tint: Color?
    @State private var showing = false

    var body: some View {
        Button("Treinar com minha letra", systemImage: "pencil.and.scribble") { showing = true }
            .tint(tint)
            .labelStyle(.titleAndIcon)
            .fullScreenCover(isPresented: $showing) { TrainingView() }
    }
}

struct TrainingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var practice: Practice?
    @State private var clearing = false
    private let hand = Handwriting.shared

    struct Practice: Identifiable {
        let id = UUID()
        /// Nulo = treino guiado por todas as figuras.
        var only: InkExercise?
    }

    var body: some View {
        NavigationStack {
            List {
                summary
                ForEach(InkExercise.sections, id: \.self) { section in
                    Section(section) { ForEach(InkExercise.all.filter { $0.section == section }) { row($0) } }
                }
                taught
                sharing
            }
            .onDesk()
            .navigationTitle("Treinar com minha letra")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
            .fullScreenCover(item: $practice, onDismiss: { Task { await hand.refit() } }) { PracticeView(only: $0.only) }
            .confirmationDialog("Apagar todas as amostras?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Apagar tudo", role: .destructive, action: hand.removeAll)
            } message: {
                Text("O reconhecedor volta ao original. Não dá para desfazer.")
            }
        }
    }

    private var summary: some View {
        Section {
            Button { practice = Practice() } label: {
                Label(hand.samples.isEmpty ? "Começar o treino" : "Continuar o treino", systemImage: "play.fill").font(.headline)
            }
            Toggle("Usar o que aprendeu com a minha letra", isOn: Bindable(hand).enabled)
            if hand.fitting {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Ajustando o reconhecedor à sua letra…")
                }
            } else if let fit = hand.fit {
                LabeledContent("Reconhecedor original", value: "\(fit.before) de \(fit.total) certas")
                LabeledContent("Ajustado à sua letra", value: "\(fit.after) de \(fit.total) certas")
            }
        } footer: {
            Text("Copie cada figura do jeito que você costuma escrever, sem caprichar. Com três rodadas ou mais, o Pautas ajusta o reconhecedor à sua letra aqui mesmo no iPad. Os acertos são medidos em amostras deixadas de fora do ajuste.")
        }
    }

    private func row(_ e: InkExercise) -> some View {
        Button { practice = Practice(only: e) } label: {
            HStack {
                Text(e.title).foregroundStyle(.primary)
                Spacer()
                Text("\(hand.count(e.id))").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityValue("\(hand.count(e.id)) amostras")
        .swipeActions { if hand.count(e.id) > 0 { forget(e.id) } }
    }

    private func forget(_ id: String) -> some View {
        Button("Esquecer", role: .destructive) {
            hand.remove(id)
            Task { await hand.refit() }
        }
    }

    /// Símbolos ensinados durante a escrita que não fazem parte do treino guiado.
    @ViewBuilder private var taught: some View {
        let guided = Set(InkExercise.all.map(\.id))
        let others = Dictionary(grouping: hand.samples.filter { !guided.contains($0.exercicio) }, by: \.exercicio)
        if !others.isEmpty {
            Section("Ensinados na partitura") {
                ForEach(others.keys.sorted(), id: \.self) { id in
                    LabeledContent(others[id]?.first?.symbol?.name ?? id, value: "\(others[id]?.count ?? 0)").swipeActions { forget(id) }
                }
            }
        }
    }

    private var sharing: some View {
        Section {
            ShareLink("Exportar amostras", item: hand.url).disabled(hand.samples.isEmpty)
            Button("Apagar todas as amostras", role: .destructive) { clearing = true }.disabled(hand.samples.isEmpty)
        } footer: {
            Text("As amostras ficam só neste iPad. O arquivo exportado leva os traços, o nome de cada figura e o dia, sem o seu nome, e serve para melhorar o reconhecedor de todos.")
        }
    }
}

private struct PracticeView: View {
    let only: InkExercise?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("dedoEscreve") private var fingerDraws = false
    @State private var exercise: InkExercise
    @State private var skipped: Set<String> = []
    @State private var added = 0
    @State private var result: (text: String, right: Bool)?
    @State private var paper = Paper()
    private let hand = Handwriting.shared

    init(only: InkExercise?) {
        self.only = only
        _exercise = State(initialValue: only ?? Self.next(skipping: []))
    }

    /// A figura com menos amostras, na ordem da lista.
    private static func next(skipping: Set<String>) -> InkExercise {
        let left = InkExercise.all.filter { !skipping.contains($0.id) }
        return (left.isEmpty ? InkExercise.all : left).min { Handwriting.shared.count($0.id) < Handwriting.shared.count($1.id) }!
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(exercise.title).font(.title.bold())
                ModelView(exercise: exercise)
                PaperView(paper: paper, finger: fingerDraws)
                    .frame(height: Paper.height)
                    .background(.white, in: .rect(cornerRadius: 12))
                    .clipShape(.rect(cornerRadius: 12))
                Label(result?.text ?? "Escreva a figura na pauta, com o seu jeito de sempre.", systemImage: result.map { $0.right ? "checkmark.circle.fill" : "graduationcap.fill" } ?? "pencil")
                    .foregroundStyle(result?.right == true ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                HStack(spacing: 16) {
                    Button("Limpar", action: paper.clear)
                    if only == nil { Button("Pular") { skip() } }
                    Button("Guardar amostra", action: keep).buttonStyle(.borderedProminent)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(Color("Mesa"))
            .navigationTitle(added == 0 ? "Treino" : added == 1 ? "1 amostra" : "\(added) amostras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Refazer a anterior", action: redo).disabled(added == 0) }
                ToolbarItem(placement: .confirmationAction) { Button("Concluir") { dismiss() } }
            }
        }
    }

    private func skip() {
        skipped.insert(exercise.id)
        paper.clear()
        result = nil
        exercise = Self.next(skipping: skipped)
    }

    private func keep() {
        let strokes = paper.strokes
        guard !strokes.isEmpty else {
            result = ("A pauta está vazia. Escreva a figura primeiro.", false)
            return
        }
        let sample = InkSample(exercise: exercise, strokes: strokes)
        let right = InkReader(hand.profile).reads(sample)
        result = (right ? "\(exercise.title): o Pautas leu certo." : "\(exercise.title): o Pautas ainda não lê. Esta amostra ajuda a aprender.", right)
        hand.add(sample)
        added += 1
        paper.clear()
        if only == nil { exercise = Self.next(skipping: skipped) }
    }

    private func redo() {
        guard let last = hand.samples.last else { return }
        hand.removeLast()
        added -= 1
        paper.clear()
        result = nil
        exercise = InkExercise.all.first { $0.id == last.exercicio } ?? exercise
    }
}

/// A figura impressa, para copiar.
private struct ModelView: View {
    let exercise: InkExercise

    var body: some View {
        let (page, area, space) = exercise.model
        let scale = 16 / space
        Canvas { context, _ in
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                cg.translateBy(x: -area.minX, y: -area.minY)
                ScoreRenderer.draw(page, space: space, in: cg)
            }
        }
        .frame(width: area.width * scale, height: area.height * scale)
        .clipped()
        .background(.white, in: .rect(cornerRadius: 12))
        .accessibilityLabel("Modelo: \(exercise.title)")
    }
}

/// Pauta em branco. O tamanho é parecido com o da partitura na tela, para a letra sair igual.
@MainActor
private final class Paper {
    static let height: CGFloat = 260
    static let space: CGFloat = 10
    static let top = (height - 4 * space) / 2
    let canvas = PKCanvasView()

    func clear() { canvas.drawing = PKDrawing() }

    var strokes: [InkStroke] {
        canvas.drawing.strokes.map { s in
            InkStroke(Ink.points(s).map { CGPoint(x: $0.x / Self.space, y: ($0.y - Self.top) / Self.space) })
        }
    }
}

private struct PaperView: UIViewRepresentable {
    let paper: Paper
    let finger: Bool

    func makeUIView(context: Context) -> StaffView { StaffView(canvas: paper.canvas) }

    func updateUIView(_ view: StaffView, context: Context) { paper.canvas.drawingPolicy = finger ? .anyInput : .pencilOnly }

    final class StaffView: UIView {
        private let canvas: PKCanvasView

        init(canvas: PKCanvasView) {
            self.canvas = canvas
            super.init(frame: .zero)
            backgroundColor = .white
            contentMode = .redraw
            overrideUserInterfaceStyle = .light
            canvas.isOpaque = false
            canvas.backgroundColor = .clear
            canvas.isScrollEnabled = false
            canvas.overrideUserInterfaceStyle = .light
            canvas.tool = PKInkingTool(.pen, color: UIColor(named: "Tinta") ?? .black, width: 3)
            canvas.isAccessibilityElement = true
            canvas.accessibilityLabel = "Pauta para escrever"
            addSubview(canvas)
        }
        required init?(coder: NSCoder) { fatalError("não usado") }

        override func layoutSubviews() {
            super.layoutSubviews()
            canvas.frame = bounds
        }

        override func draw(_ rect: CGRect) {
            UIColor.black.setFill()
            for i in 0..<5 { UIRectFill(CGRect(x: 24, y: Paper.top + CGFloat(i) * Paper.space - 0.6, width: bounds.width - 48, height: 1.2)) }
        }
    }
}
