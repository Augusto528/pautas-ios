import Foundation

/// Sinal que pode ser apagado sozinho, sem levar a nota junto.
public enum ScoreSymbol: Hashable, Sendable {
    case accidental(UUID, step: Int)
    case dot(UUID)
    case mark(UUID, Mark)
    case dynamic(UUID)
    case hairpin(UUID)
    case slur(UUID)
    case tie(UUID, step: Int)
    /// Id da quiáltera, não do evento.
    case tuplet(UUID)
    case text(UUID)
    case expression(UUID)
    case chord(part: Int, staff: Int, measure: Int, tick: Int)
    case lyric(UUID, verse: Int)
    case grace(UUID)
    case clef(part: Int, staff: Int, measure: Int, tick: Int)
    case key(measure: Int)
    case time(measure: Int)
    /// Barra no fim do compasso.
    case barline(measure: Int)
    case repeatStart(measure: Int)
    case landmark(measure: Int, Landmark)
}

extension Score {
    /// Desfaz o efeito de escrever o sinal. Não muda nada quando a partitura não pode ficar sem ele.
    public mutating func erase(_ symbol: ScoreSymbol) {
        switch symbol {
        case .accidental(let id, let step):
            guard let l = location(of: id), let n = self[l].notes.firstIndex(where: { $0.pitch.step == step }) else { return }
            let tick = parts[l.part].staves[l.staff][l.measure].voices[l.voice][..<l.index].reduce(0) { $0 + $1.ticks }
            self[l].notes[n].pitch.alter = impliedAlter(part: l.part, staff: l.staff, measure: l.measure, tick: tick, step: step)
            self[l].notes[n].courtesy = nil
            dropBrokenTies()
        case .dot(let id): update([id]) { $0.duration.dots = max(0, $0.duration.dots - 1) }
        case .mark(let id, let mark): update([id]) { if $0.marks?.contains(mark) == true { $0.toggle(mark) } }
        case .dynamic(let id): update([id]) { $0.dynamic = nil }
        case .hairpin(let id): update([id]) { $0.hairpin = nil }
        case .slur(let id): update([id]) { $0.slurTo = nil }
        case .tie(let id, let step): update([id]) { e in for i in e.notes.indices where e.notes[i].pitch.step == step { e.notes[i].tied = nil } }
        case .tuplet(let id):
            let ids = parts.lazy.flatMap(\.staves).joined().flatMap(\.voices).joined().filter { $0.duration.tuplet?.id == id }.map(\.id)
            update(Set(ids)) { $0.duration.tuplet = nil }
        case .text(let id): update([id]) { $0.text = nil }
        case .expression(let id): update([id]) { $0.expression = nil }
        case .chord(let part, let staff, let measure, let tick): setChord(nil, part: part, staff: staff, measure: measure, tick: tick)
        case .lyric(let id, let verse): update([id]) { $0.setLyric(nil, verse: verse) }
        case .grace(let id): update([id]) { $0.grace = nil }
        case .clef(let part, let staff, let measure, let tick):
            // A clave repetida no começo da linha foi escrita antes.
            let o = clefOrigin(part: part, staff: staff, measure: measure, tick: tick)
            if o.measure == 0, o.tick == 0 {
                let usual = parts[part].instrument.clefs
                if usual.indices.contains(staff) { parts[part].staves[staff][0].clef = usual[staff] }
            } else {
                removeClef(part: part, staff: staff, measure: o.measure, tick: o.tick)
            }
        case .key(let measure):
            let m = measures[...measure].lastIndex { $0.key != nil } ?? 0
            measures[m].key = m == 0 ? KeySignature(0) : nil
        case .time(let m):
            guard measures[m].time != nil else { return }
            setTime(m == 0 ? TimeSignature(4, 4) : time(at: m - 1), at: m)
            if m > 0 { measures[m].time = nil }
        case .repeatStart(let m): measures[m].repeatStart = nil
        case .landmark(let m, let l): measures[m].set(l, false)
        case .barline(let m):
            if measures[m].repeatEnd != nil {
                measures[m].repeatEnd = nil
            } else if measures[m].barline != nil {
                measures[m].barline = nil
            } else {
                eraseBarline(m)
            }
        }
    }

    /// Barra simples: junta o compasso que ela dividiu ou tira o que ela criou.
    private mutating func eraseBarline(_ m: Int) {
        let next = m + 1
        guard next < measures.count else {
            measures[m].length = nil
            return
        }
        let plain = measures[next].time == nil && measures[next].key == nil && measures[next].repeatStart != true && measures[next].landmarks == nil
            && measures[next].tempo == nil && measures[next].rehearsal == nil
        let empty = parts.allSatisfy { $0.staves.allSatisfy { $0[next].voices.allSatisfy(\.isEmpty) && $0[next].chords == nil } }
        guard let left = measures[m].length else {
            if next == measures.count - 1, empty, plain { deleteMeasures(next...next) }
            return
        }
        guard let right = measures[next].length, plain, left + right <= time(at: m).ticks else {
            measures[m].length = nil
            return
        }
        measures[m].length = left + right == time(at: m).ticks ? nil : left + right
        measures[m].barline = measures[next].barline
        measures[m].repeatEnd = measures[next].repeatEnd
        if let moved = measures[next].scribbles { measures[m].scribbles = (measures[m].scribbles ?? []) + moved }
        for p in parts.indices {
            for s in parts[p].staves.indices {
                let moved = parts[p].staves[s][next]
                if let c = moved.clef { setClef(c, part: p, staff: s, measure: m, tick: left) }
                for c in moved.clefs ?? [] { setClef(c.clef, part: p, staff: s, measure: m, tick: left + c.tick) }
                for c in moved.chords ?? [] { setChord(c.text, part: p, staff: s, measure: m, tick: left + c.tick) }
                for v in moved.voices.indices where !moved.voices[v].isEmpty {
                    let gap = max(0, left - parts[p].staves[s][m].ticks(voice: v))
                    parts[p].staves[s][m].voices[v] += Event.rests(gap) + moved.voices[v]
                }
                parts[p].staves[s].remove(at: next)
            }
        }
        measures.remove(at: next)
        dropBrokenTies()
    }
}
