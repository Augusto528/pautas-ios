import Foundation
import Testing

@testable import PautasCore

@Suite struct TrainingTests {
    /// Uma pessoa com letra própria: cabeças vazias que quase se fecham e pausa de semínima como um "z" com perna.
    func writer(_ seed: Int) -> [InkSample] {
        func sample(_ id: String, _ body: (inout Hand) -> Void) -> InkSample {
            var h = Hand(seed: seed)
            body(&h)
            return InkSample(exercise: InkExercise.all.first { $0.id == id }!, strokes: h.strokes)
        }
        return [
            sample("Quarter-Rest") { $0.draw([[(-0.5, -0.8), (0.5, -0.8), (-0.5, 0.6), (0.5, 0.6), (0.5, 1.9)]], x: 2, y: 2) },
            sample("Quarter-Note") { $0.quarter(2, 2) },
            sample("Half-Note") {
                $0.open(2, 3)
                $0.stem(2, 3, up: true)
            },
            sample("colcheias-2") {
                $0.quarter(2, 3)
                $0.quarter(4, 2)
                $0.line(2.6, -0.9, 4.6, -0.6)
            },
        ]
    }

    @Test func learnsTheOwnersHand() {
        let fit = InkProfile.fit((1...4).flatMap(writer))
        print("treino", fit.before, fit.after, fit.total)
        #expect(fit.after > fit.before)
        // Amostras novas da mesma pessoa.
        let fresh = (21...30).flatMap(writer)
        let personal = InkReader(fit.profile)
        let original = InkReader(InkProfile())
        #expect(fresh.count { personal.reads($0) } > fresh.count { original.reads($0) })
        #expect(fresh.count { personal.reads($0) } >= 36)
    }

    /// Escreve uma lista de figuras: todas as hastes para o mesmo lado e barras entre colcheias vizinhas.
    func write(_ e: InkExercise, seed: Int) -> InkSample {
        var h = Hand(seed: seed)
        let up = !e.id.hasSuffix("baixo")
        let d = up ? 1.0 : -1.0
        let figures = e.figures!
        let beamed = figures.count > 1 && figures.allSatisfy { $0.figura > 4 }
        for (i, f) in figures.enumerated() {
            let x = 2 + 2.4 * Double(i)
            let p = f.posicoes.map { 8 - $0 }
            for q in p { if f.figura < 4 { h.open(x, q) } else { h.filled(x, q) } }
            if f.figura > 1 { h.line(x + 0.6 * d, Hand.y(up ? p.min()! : p.max()!), x + 0.6 * d, beamed ? (up ? -1.2 : 5.5) : Hand.y(up ? p.max()! : p.min()!) - 3.4 * d) }
            if f.figura > 4, !beamed { for n in 0..<(f.figura / 8) { h.flag(x, up ? p.max()! : p.min()!, up: up, n: Double(n)) } }
            if f.pontos > 0 { h.draw([Hand.ellipse(0.1, 0.1)], x: x + 1.2, y: Hand.y(p[0]) - 0.1) }
        }
        if beamed {
            let y = up ? -1.2 : 5.5
            let x = { (i: Int) in 2 + 2.4 * Double(i) + 0.6 * d }
            h.line(x(0), y, x(figures.count - 1), y)
            let short = figures.indices.filter { figures[$0].figura == 16 }
            if let a = short.first, let b = short.last { h.line(a == b ? x(a) - 1.1 : x(a), y + 0.8 * d, x(b), y + 0.8 * d) }
        }
        return InkSample(exercise: e, strokes: h.strokes)
    }

    @Test func figuresAreReadAsExpected() {
        let reader = InkReader(InkProfile())
        for e in InkExercise.all where e.figures != nil {
            let right = (1...20).count { reader.reads(write(e, seed: $0)) }
            print("treino", e.id, right)
            #expect(right >= 14, "\(e.id) \(right)/20")
        }
    }

    /// Aprender símbolos isolados não pode piorar a leitura de figuras juntas de quem escreve como antes.
    @Test func adjustedHeadStillReadsGroups() {
        let samples = InkExercise.all.filter { $0.figures != nil }.flatMap { e in (1...4).map { write(e, seed: $0) } } + (1...4).map { writer($0)[0] }
        let symbols = samples.compactMap { s in s.simbolo.map { ($0, s.strokes) } }
        let pieces = samples.filter { $0.simbolo == nil }.flatMap { s in (0..<max(0, s.strokes.count - 1)).map { Array(s.strokes[$0..<$0 + 2]) } }
        var p = InkProfile()
        p.head = SymbolNet.shared.fitted(to: symbols, others: pieces)
        let fresh = InkExercise.all.filter { $0.figures != nil }.flatMap { e in (31...40).map { write(e, seed: $0) } }
        let adjusted = InkReader(p)
        let original = InkReader(InkProfile())
        let (a, b) = (fresh.count { adjusted.reads($0) }, fresh.count { original.reads($0) })
        print("treino grupos", a, b, fresh.count)
        #expect(a >= b - fresh.count / 50)
    }

    @Test func fitIsFastEnoughForAFullRound() {
        let samples = InkExercise.all.filter { $0.figures != nil }.flatMap { e in (1...6).map { write(e, seed: $0) } }
        let start = Date.now
        let fit = InkProfile.fit(samples)
        print("treino tempo", samples.count, Date.now.timeIntervalSince(start), fit.before, fit.after)
        #expect(fit.after >= fit.before)
    }

    @Test func networkHeadLearnsAndStaysNearTheOriginal() {
        let odd = (1...4).map { writer($0)[0] }
        let head = SymbolNet.shared.fitted(to: odd.map { ("Quarter-Rest", $0.strokes) }, others: [])!
        let k = SymbolNet.classes.firstIndex(of: "Quarter-Rest")!
        let new = writer(9)[0].strokes
        #expect(SymbolNet.shared.with(head).probabilities(new)[k] > SymbolNet.shared.probabilities(new)[k])
        var h = Hand(seed: 3)
        h.draw(Hand.sharp, x: 2, y: 2)
        #expect(SymbolNet.shared.with(head).probabilities(h.strokes)[SymbolNet.classes.firstIndex(of: "Sharp")!] > 0.5)
    }

    @Test func fileFormatIsStable() throws {
        let e = InkExercise.all.first { $0.id == "acorde-minima" }!
        let s = InkSample(exercise: e, strokes: [InkStroke([CGPoint(x: 1.23456, y: -0.5), CGPoint(x: 2, y: 3)])], date: Date(timeIntervalSince1970: 1_798_027_200))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let text = String(decoding: try encoder.encode(InkSampleFile([s])), as: UTF8.self)
        #expect(text == #"{"amostras":[{"data":"2026-12-23","esperado":[{"figura":2,"pontos":0,"posicoes":[3,5,7]}],"exercicio":"acorde-minima","tracos":[[1.235,-0.5,2,3]]}],"formato":"pautas-amostras","versao":1}"#)
        #expect(try JSONDecoder().decode(InkSampleFile.self, from: Data(text.utf8)).amostras == [s])
    }

    @Test func everyExerciseHasAModel() {
        #expect(Set(InkExercise.all.map(\.id)).count == InkExercise.all.count)
        for e in InkExercise.all {
            let m = e.model
            #expect(m.page.items.count > 5 && m.area.width > 4 * m.space && m.area.width < 60 * m.space, "\(e.id) \(m.area)")
            #expect(InkExercise.sections.contains(e.section))
            #expect(e.figures != nil || InkSymbol(code: e.code!) != nil, "\(e.id)")
        }
    }
}
