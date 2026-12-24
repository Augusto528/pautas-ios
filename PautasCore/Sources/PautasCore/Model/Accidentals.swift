import Foundation

extension Score {
    /// Acidentes que precisam aparecer no compasso, por evento e por nota (nulo = não mostrar).
    public func shownAccidentals(part: Int, staff: Int, measure: Int) -> (notes: [UUID: [Int?]], graces: [UUID: [Int?]]) {
        if parts[part].instrument.isPercussion { return ([:], [:]) }
        let key = writtenKey(part: part, measure: measure)
        let voices = parts[part].staves[staff][measure].voices
        var state: [Int: Int] = [:]
        var out: [UUID: [Int?]] = [:]
        var graces: [UUID: [Int?]] = [:]

        var ordered: [(onset: Int, voice: Int, index: Int)] = []
        for v in voices.indices {
            var t = 0
            for i in voices[v].indices {
                ordered.append((t, v, i))
                t += voices[v][i].ticks
            }
        }
        ordered.sort { ($0.onset, $0.voice) < ($1.onset, $1.voice) }

        for o in ordered {
            let e = voices[o.voice][o.index]
            var tiedIn: [Pitch] = []
            if o.index == 0, measure > 0 {
                let last = parts[part].staves[staff][measure - 1].voices[o.voice].last
                tiedIn = last?.notes.filter { $0.tied == true }.map(\.pitch) ?? []
            }
            if let g = e.grace {
                graces[e.id] = g.notes.map { n in
                    let current = state[n.pitch.step] ?? key.alter(letterIndex: n.pitch.letterIndex)
                    state[n.pitch.step] = n.pitch.alter
                    return current != n.pitch.alter ? n.pitch.alter : nil
                }
            }
            out[e.id] = e.notes.map { n in
                let current = state[n.pitch.step] ?? key.alter(letterIndex: n.pitch.letterIndex)
                // Vinda de ligadura sobre a barra, a alteração vale sem ser repetida.
                if tiedIn.contains(n.pitch) { return n.courtesy == true ? n.pitch.alter : nil }
                state[n.pitch.step] = n.pitch.alter
                return current != n.pitch.alter || n.courtesy == true ? n.pitch.alter : nil
            }
        }
        return (out, graces)
    }

    /// Alteração vigente em uma altura da pauta, antes de um instante: é o que uma nota escrita sem acidente assume.
    public func impliedAlter(part: Int, staff: Int, measure: Int, tick: Int, step: Int) -> Int {
        if parts[part].instrument.isPercussion { return 0 }
        let p = Pitch(step: step)
        var alter = writtenKey(part: part, measure: measure).alter(letterIndex: p.letterIndex)
        var latest = -1
        for voice in parts[part].staves[staff][measure].voices {
            var t = 0
            for e in voice {
                if t < tick, t > latest, let n = e.notes.first(where: { $0.pitch.step == step }) {
                    alter = n.pitch.alter
                    latest = t
                }
                t += e.ticks
            }
        }
        return alter
    }
}
