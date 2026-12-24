import Foundation
import Testing

@testable import PautasCore

@Suite struct LayoutTests {
    @Test func everyEventIsPlacedInOrder() {
        let s = MusicXMLTests.rich()
        let l = ScoreLayout(s)
        dump(l, "rich")
        let boxes = l.pages.flatMap(\.systems).flatMap(\.events)
        let ids = s.parts.flatMap(\.staves).joined().flatMap(\.voices).joined().map(\.id)
        #expect(Set(boxes.map(\.id)) == Set(ids) && boxes.count == ids.count)
        // No mesmo compasso e voz, x cresce.
        for group in Dictionary(grouping: boxes, by: { [$0.location.part, $0.location.staff, $0.location.measure, $0.location.voice] }).values {
            let xs = group.sorted { $0.location.index < $1.location.index }.map(\.rect.minX)
            #expect(xs == xs.sorted() && Set(xs).count == xs.count)
        }
    }

    @Test func headsSitOnTheRightLine() {
        // Mi4 na linha inferior da clave de sol, Sol2 na da clave de fá.
        var s = Score(title: "", instruments: [.with(id: "piano")], measureCount: 1)
        s.parts[0].staves[0][0].voices[0] = [n("E", 4)]
        s.parts[0].staves[1][0].voices[0] = [n("G", 2)]
        let l = ScoreLayout(s)
        let system = l.pages[0].systems[0]
        for (e, staff) in zip(system.events, system.staves) {
            #expect(abs(e.heads[0].rect.midY - (staff.top + 4 * l.space)) < 0.01)
        }
        let h = l.hit(page: 0, CGPoint(x: 200, y: system.staves[1].top + 3))
        #expect(h?.staff == 1 && h?.measure.index == 0)
        #expect(l.pick(page: 0, CGPoint(x: system.events[0].heads[0].rect.midX, y: system.events[0].heads[0].rect.midY))?.box.id == s.bar(0)[0].id)
    }

    @Test func simultaneousNotesAlign() {
        var s = Score(title: "", instruments: Ensemble.all[4].instruments, measureCount: 1)
        s.parts[0].staves[0][0].voices[0] = [n("E", 5, .eighth), n("F", 5, .eighth), n("G", 5, .half, alter: 1)]
        s.parts[3].staves[0][0].voices[0] = [n("C", 3), n("D", 3)]
        let e = ScoreLayout(s).pages[0].systems[0].events
        #expect(e[2].rect.minX == e[4].rect.minX)
    }

    @Test func staysInsideThePage() {
        for ensemble in Ensemble.all {
            for landscape in [false, true] {
                var s = Score(title: "X", instruments: ensemble.instruments, measureCount: 20)
                s.landscape = landscape
                for p in s.parts.indices { for m in 0..<20 { s.parts[p].staves[0][m].voices[0] = (0..<8).map { _ in n("C", 7, .eighth, alter: 1) } } }
                let l = ScoreLayout(s)
                for page in l.pages {
                    for sys in page.systems {
                        #expect(sys.bottom < l.pageSize.height - 20, "\(ensemble.name)")
                        #expect(sys.measures.last!.x1 <= l.pageSize.width - 35)
                        #expect(sys.measures[0].x0 > 20)
                    }
                }
                #expect(l.pages.flatMap(\.systems).flatMap(\.measures).map(\.index) == Array(0..<20))
            }
        }
    }

    @Test func showcase() {
        var s = Score(title: "Peça de teste", composer: "Pautas", instruments: Ensemble.all[3].instruments, measureCount: 14, key: KeySignature(-3))
        let line: [(Character, Int, NoteValue)] = [("G", 4, .eighth), ("A", 4, .eighth), ("B", 4, .sixteenth), ("C", 5, .sixteenth), ("D", 5, .eighth), ("E", 5, .quarter), ("C", 6, .eighth)]
        for m in 0..<8 {
            s.parts[0].staves[0][m].voices[0] = line.map { n($0.0, $0.1, $0.2, alter: $0.0 == "A" ? 0 : -1) } + [n("G", 3, .eighth)]
            s.parts[1].staves[0][m].voices[0] = [n("C", 2, .half), n("G", 3, .quarter, dots: 1), Event(Duration(.eighth))]
            s.parts[2].staves[0][m].voices[0] = [
                Event(Duration(.half), pitches: [Pitch("C", 4), Pitch("D", 4), Pitch("G", 4, alter: 1), Pitch("B", 4)]),
                Event(Duration(.quarter)), Event(Duration(.eighth)), Event(Duration(.sixteenth)), n("C", 6, .sixteenth),
            ]
            s.parts[2].staves[1][m].voices = [[n("C", 3, .whole)], [n("E", 2, .half), n("F", 2, .half)]]
        }
        for m in 0..<7 {
            let a = s.parts[0].staves[0][m].voices[0]
            s.parts[0].staves[0][m].voices[0][0].slurTo = a[5].id
            s.parts[0].staves[0][m].voices[0][0].dynamic = .mf
            s.parts[0].staves[0][m].voices[0][0].hairpin = Hairpin(crescendo: m % 2 == 0, to: s.bar(m + 1)[0].id)
            s.parts[0].staves[0][m].voices[0][5].marks = [.accent, .staccato, .fermata]
            s.parts[0].staves[0][m].voices[0][6].marks = [.tenuto, .downBow]
            s.parts[2].staves[1][m].voices[0][0].notes[0].tied = true
        }
        s.measures[3].tempo = Tempo(bpm: 132, text: "Allegro")
        s.measures[2].rehearsal = "A"
        s.measures[5].key = KeySignature(2)
        s.measures[6].time = TimeSignature(12, 8)
        dump(ScoreLayout(s), "show")
    }

    @Test func largeScoreIsFast() {
        var s = Score(title: "Sinfonia", instruments: Ensemble.all.last!.instruments, measureCount: 200)
        for p in s.parts.indices { for m in 0..<200 { s.parts[p].staves[0][m].voices[0] = (0..<8).map { n("C", 5 - $0 % 2, .eighth) } } }
        let clock = ContinuousClock()
        let t = clock.measure { _ = ScoreLayout(s) }
        print("layout orquestra, 200 compassos:", t)
        #expect(t < .seconds(20))
    }

    /// Canção com piano: duas estrofes, cifras, apojaturas e dinâmica na mesma linha.
    @Test func song() {
        var s = Score(title: "Cantiga", composer: "Teste", instruments: [.with(id: "soprano"), .with(id: "piano")], measureCount: 4)
        let line: [[(Character, Int, NoteValue)]] = [
            [("G", 4, .quarter), ("A", 4, .eighth), ("B", 4, .eighth), ("C", 5, .half)], [("D", 5, .quarter), ("C", 5, .quarter), ("B", 4, .half)],
            [("A", 4, .eighth), ("G", 4, .eighth), ("F", 4, .quarter), ("E", 4, .half)], [("G", 4, .whole)],
        ]
        for (m, notes) in line.enumerated() {
            s.parts[0].staves[0][m].voices[0] = notes.map { Event(Duration($0.2), pitches: [Pitch($0.0, $0.1)]) }
            s.parts[1].staves[0][m].voices[0] = [Event(Duration(.whole), pitches: [Pitch("E", 4), Pitch("G", 4), Pitch("C", 5)])]
            for (beat, c) in [[(0, "C7M"), (2, "F#m7(b5)")], [(0, "G7/B"), (2, "Em")], [(0, "Am7"), (2, "Dm")], [(0, "C"), (2, "G7")]][m] { s.setChord(c, part: 0, staff: 0, measure: m, tick: beat * ticksPerQuarter) }
        }
        let first = s.parts[0].staves[0][0].voices[0][0].id
        s.setLyrics("Se_es-ta ru-a fos-se mi-nha eu man-da-va _ la-dri-lhar", on: [first], verse: 0)
        s.setLyrics("Com pe-dri-nhas de bri-lhan-te pa-ra_o meu a-mor", on: [first], verse: 1)
        s.parts[0].staves[0][0].voices[0][3].grace = Grace([Note(Pitch("B", 4, alter: -1))])
        s.parts[0].staves[0][1].voices[0][2].grace = Grace([Note(Pitch("C", 5)), Note(Pitch("D", 5)), Note(Pitch("C", 5, alter: 1))], slash: false)
        s.parts[0].staves[0][1].voices[0][0].dynamic = .mf
        let l = ScoreLayout(s)
        dump(l, "cancao")
        // A letra fica entre a voz e o piano.
        let system = l.pages[0].systems[0]
        for i in l.pages[0].items {
            if case .lyric? = i.symbol, i.op.bounds(l.space).maxY < l.pages[0].systems[1].top { #expect(i.op.bounds(l.space).minY > system.staves[0].top + 4 * l.space && i.op.bounds(l.space).maxY < system.staves[1].top) }
        }
    }

    /// Para inspeção visual: DUMP_SVG=/pasta swift test
    private func dump(_ l: ScoreLayout, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["DUMP_SVG"] else { return }
        for (i, page) in l.pages.enumerated() {
            var o = "<svg xmlns='http://www.w3.org/2000/svg' width='\(l.pageSize.width)' height='\(l.pageSize.height)'><style>.m{font-family:Bravura}text{font-family:serif}</style><rect width='100%' height='100%' fill='white'/>"
            for item in page.items {
                switch item.op {
                case .glyph(let g, let p, let s): o += "<text class='m' x='\(p.x)' y='\(p.y)' font-size='\(4 * l.space * s)'>&#\(g.rawValue);</text>"
                case .line(let a, let b, let w): o += "<line x1='\(a.x)' y1='\(a.y)' x2='\(b.x)' y2='\(b.y)' stroke='black' stroke-width='\(w)'/>"
                case .polygon(let ps): o += "<polygon points='\(ps.map { "\($0.x),\($0.y)" }.joined(separator: " "))'/>"
                case .curve(let a, let b, let c, let d, let t):
                    o += "<path fill='none' stroke='black' stroke-width='\(t)' d='M\(a.x) \(a.y)C\(b.x) \(b.y) \(c.x) \(c.y) \(d.x) \(d.y)'/>"
                case .text(let t, let p, let st, let z, let al):
                    let anchor = al == .left ? "start" : al == .center ? "middle" : "end"
                    o += "<text x='\(p.x)' y='\(p.y)' font-size='\(z)' text-anchor='\(anchor)' font-style='\(st == .italic ? "italic" : "normal")' font-weight='\(st == .bold ? "bold" : "normal")'>\(t)</text>"
                }
            }
            try? (o + "</svg>").write(toFile: "\(dir)/\(name)-\(i).svg", atomically: true, encoding: .utf8)
        }
    }
}
