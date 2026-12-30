import Foundation

/// Operações de edição. São funções puras sobre o valor `Score`, então desfazer é guardar o valor anterior.
extension Score {
    // MARK: Notas

    /// Insere na posição pedida, empurrando o que vem depois dentro do compasso.
    public mutating func insert(_ event: Event, at l: Location) {
        let count = parts[l.part].staves[l.staff][l.measure].voices[l.voice].count
        parts[l.part].staves[l.staff][l.measure].voices[l.voice].insert(event, at: min(l.index, count))
    }

    /// Nota no meio do compasso vira pausa, para não deslocar as seguintes. No fim, some.
    /// Pausas não escolhidas ficam onde estão.
    public mutating func delete(_ ids: Set<UUID>) {
        for p in parts.indices {
            for s in parts[p].staves.indices {
                for m in parts[p].staves[s].indices {
                    for v in parts[p].staves[s][m].voices.indices {
                        var voice = parts[p].staves[s][m].voices[v]
                        guard voice.contains(where: { ids.contains($0.id) }) else { continue }
                        while let last = voice.last, ids.contains(last.id), last.duration.tuplet == nil { voice.removeLast() }
                        voice = voice.compactMap { e in
                            guard ids.contains(e.id) else { return e }
                            // Dentro de uma quiáltera a pausa preserva o grupo.
                            return e.isRest && e.duration.tuplet == nil ? nil : Event(e.duration)
                        }
                        // Quiáltera que ficou só com pausas não tem mais o que preservar, a não ser o tempo que ocupa.
                        let silent = Set(voice.compactMap(\.duration.tuplet?.id)).subtracting(voice.filter { !$0.isRest }.compactMap(\.duration.tuplet?.id))
                        while let t = voice.last?.duration.tuplet, silent.contains(t.id) { voice.removeLast() }
                        for id in silent {
                            guard let i = voice.firstIndex(where: { $0.duration.tuplet?.id == id }), let j = voice.lastIndex(where: { $0.duration.tuplet?.id == id }) else { continue }
                            let ticks = voice[i...j].reduce(0) { $0 + $1.ticks }
                            let rests = Event.rests(ticks)
                            guard voice[i...j].allSatisfy({ $0.duration.tuplet?.id == id }), rests.reduce(0, { $0 + $1.ticks }) == ticks else { continue }
                            voice.replaceSubrange(i...j, with: rests)
                        }
                        parts[p].staves[s][m].voices[v] = voice
                    }
                }
            }
        }
        dropBrokenTies()
    }

    /// Remove uma única cabeça de um acorde.
    public mutating func deleteNote(_ step: Int, in id: UUID) {
        guard let l = location(of: id) else { return }
        if self[l].notes.count <= 1 { return delete([id]) }
        self[l].notes.removeAll { $0.pitch.step == step }
        dropBrokenTies()
    }

    public mutating func update(_ ids: Set<UUID>, _ change: (inout Event) -> Void) {
        for p in parts.indices {
            for s in parts[p].staves.indices {
                for m in parts[p].staves[s].indices {
                    for v in parts[p].staves[s][m].voices.indices {
                        for i in parts[p].staves[s][m].voices[v].indices
                        where ids.contains(parts[p].staves[s][m].voices[v][i].id) {
                            change(&parts[p].staves[s][m].voices[v][i])
                        }
                    }
                }
            }
        }
    }

    /// Move por graus da pauta. A nota passa a seguir a armadura.
    public mutating func moveDiatonic(_ ids: Set<UUID>, by steps: Int, onlyStep: Int? = nil) {
        guard steps != 0 else { return }
        let before = self
        for l in locations(ids) {
            let key = writtenKey(part: l.part, measure: l.measure)
            var e = self[l]
            for i in e.notes.indices where onlyStep == nil || e.notes[i].pitch.step == onlyStep {
                var p = Pitch(step: e.notes[i].pitch.step + steps)
                p.alter = key.alter(letterIndex: p.letterIndex)
                // Ou todas se movem, ou nenhuma.
                guard (0...127).contains(p.midi) else {
                    self = before
                    return
                }
                e.notes[i].pitch = p
            }
            if onlyStep == nil {
                for i in (e.grace?.notes ?? []).indices {
                    var p = Pitch(step: max(0, min(80, e.grace!.notes[i].pitch.step + steps)))
                    p.alter = key.alter(letterIndex: p.letterIndex)
                    e.grace!.notes[i].pitch = p
                }
            }
            e.notes = Event(e.duration, e.notes).notes
            var seen = Set<Int>()
            e.notes = e.notes.filter { seen.insert($0.pitch.step).inserted }
            self[l] = e
        }
        dropBrokenTies()
    }

    public mutating func moveChromatic(_ ids: Set<UUID>, by semitones: Int) {
        let places = locations(ids)
        guard places.allSatisfy({ self[$0].notes.allSatisfy { (0...127).contains($0.pitch.midi + semitones) } }) else { return }
        for l in places {
            let key = writtenKey(part: l.part, measure: l.measure)
            func moved(_ old: Pitch) -> Pitch {
                semitones % 12 == 0
                    ? Pitch(step: old.step + semitones / 12 * 7, alter: old.alter)
                    : Pitch.spelled(midi: old.midi + semitones, key: key)
            }
            for i in self[l].notes.indices {
                self[l].notes[i].pitch = moved(self[l].notes[i].pitch)
            }
            self[l].separateHeads()
            for i in (self[l].grace?.notes ?? []).indices { self[l].grace!.notes[i].pitch = moved(self[l].grace!.notes[i].pitch) }
        }
        dropBrokenTies()
    }

    public mutating func setDuration(_ ids: Set<UUID>, value: NoteValue? = nil, dots: Int? = nil) {
        update(ids) { e in
            if let value { e.duration.value = value }
            if let dots { e.duration.dots = dots }
        }
    }

    /// Liga cada nota selecionada à seguinte de mesma altura. Se tudo já estiver ligado, desliga.
    public mutating func toggleTie(_ ids: Set<UUID>) {
        let targets = locations(ids).compactMap { l in next(after: l).map { (l, $0) } }
        func ties(_ a: Location, _ b: Location) -> [Int] {
            self[a].notes.indices.filter { i in self[b].notes.contains { $0.pitch == self[a].notes[i].pitch } }
        }
        let allTied = targets.allSatisfy { a, b in ties(a, b).allSatisfy { self[a].notes[$0].tied == true } }
        for (a, b) in targets { for i in ties(a, b) { self[a].notes[i].tied = allTied ? nil : true } }
    }

    public func next(after l: Location) -> Location? {
        let staff = parts[l.part].staves[l.staff]
        var n = l
        if l.index + 1 < staff[l.measure].voices[l.voice].count {
            n.index += 1
            return n
        }
        guard l.measure + 1 < staff.count, !staff[l.measure + 1].voices[l.voice].isEmpty else { return nil }
        n.measure += 1
        n.index = 0
        return n
    }

    /// Uma ligadura de valor só existe entre alturas iguais e vizinhas.
    public mutating func dropBrokenTies() {
        for p in parts.indices {
            for s in parts[p].staves.indices {
                for m in parts[p].staves[s].indices {
                    for v in parts[p].staves[s][m].voices.indices {
                        for i in parts[p].staves[s][m].voices[v].indices
                        where parts[p].staves[s][m].voices[v][i].notes.contains(where: { $0.tied == true }) {
                            let l = Location(part: p, staff: s, measure: m, voice: v, index: i)
                            let following = next(after: l).map { self[$0].notes.map(\.pitch) } ?? []
                            for n in self[l].notes.indices where !following.contains(self[l].notes[n].pitch) {
                                self[l].notes[n].tied = nil
                            }
                        }
                    }
                }
            }
        }
    }

    /// Transforma eventos vizinhos da mesma voz e compasso em uma quiáltera. Falso se não formam um grupo.
    @discardableResult
    public mutating func makeTuplet(_ ids: Set<UUID>, actual: Int) -> Bool {
        let ls = locations(ids)
        guard let first = ls.first, let last = ls.last, last.index - first.index == ls.count - 1,
            ls.allSatisfy({ $0.measure == first.measure && $0.staff == first.staff && $0.voice == first.voice
                && $0.part == first.part })
        else { return false }
        if ls.allSatisfy({ self[$0].duration.tuplet != nil }) {
            for l in ls { self[l].duration.tuplet = nil }
            return true
        }
        guard ls.allSatisfy({ self[$0].duration.tuplet == nil }) else { return false }
        // A soma precisa preencher `actual` figuras iguais: três colcheias, ou semínima + colcheia.
        let total = ls.reduce(0) { $0 + self[$1].ticks }
        guard total % actual == 0, NoteValue.allCases.contains(where: { $0.ticks == total / actual }) else {
            return false
        }
        let tuplet = Tuplet.usual(actual)
        for l in ls { self[l].duration.tuplet = tuplet }
        return true
    }

    // MARK: Escrita por tempo

    /// Substitui o conteúdo a partir de um instante, atravessando barras com ligaduras quando preciso.
    /// Cria compassos no fim se faltarem.
    public mutating func overwrite(
        part: Int, staff: Int, voice: Int, measure: Int, offset: Int, with events: [Event]
    ) {
        var m = measure
        var o = offset
        var pending: [Event] = []
        var start = offset
        func room() -> Int { (m < measures.count ? capacity(at: m) : time(at: measures.count - 1).ticks) - o }

        func flush(_ score: inout Score) {
            guard !pending.isEmpty else { return }
            score.replaceRange(part: part, staff: staff, voice: voice, measure: m, from: start, with: pending)
            pending = []
        }
        for event in events {
            var e = event
            while true {
                if room() <= 0 {
                    flush(&self)
                    m += 1
                    o = 0
                    start = 0
                }
                if m >= measures.count { appendMeasures(1) }
                // shortcut: quiáltera que cruza a barra fica inteira no compasso, e a interface marca o excesso.
                if e.ticks <= room() || e.duration.tuplet != nil {
                    pending.append(e)
                    o += e.ticks
                    break
                }
                let head = Duration.decompose(room())
                let tail = Duration.decompose(e.ticks - room())
                guard !head.isEmpty, let firstTail = tail.first else {
                    pending.append(e)
                    o += e.ticks
                    break
                }
                pending += Event.chain(e, head, tieLast: true)
                o += head.reduce(0) { $0 + $1.ticks }
                var rest = Event(firstTail, e.notes)
                rest.slurTo = nil
                let chain = Event.chain(rest, tail, tieLast: false)
                if chain.count == 1 {
                    e = chain[0]
                } else {
                    // O restante pode não caber em uma figura só: segue como sequência própria.
                    flush(&self)
                    m += 1
                    if m >= measures.count { appendMeasures(1) }
                    let after = events.drop { $0.id != event.id }.dropFirst()
                    overwrite(
                        part: part, staff: staff, voice: voice, measure: m, offset: 0, with: chain + Array(after))
                    return
                }
            }
        }
        flush(&self)
    }

    /// Troca um intervalo dentro de um compasso, aparando o que ficar parcialmente coberto.
    mutating func replaceRange(part: Int, staff: Int, voice: Int, measure: Int, from: Int, with new: [Event]) {
        let end = from + new.reduce(0) { $0 + $1.ticks }
        var before: [Event] = []
        var after: [Event] = []
        var filled = 0
        var onset = 0
        for e in parts[part].staves[staff][measure].voices[voice] {
            let eEnd = onset + e.ticks
            if eEnd <= from {
                before.append(e)
                filled = eEnd
            } else if onset < from {
                before += Event.chain(e, Duration.decompose(from - onset), tieLast: false)
                filled = from
            }
            if onset >= end {
                if after.isEmpty { after = Event.rests(onset - end) }
                after.append(e)
            }
            onset = eEnd
        }
        if after.isEmpty, onset > end { after = Event.rests(onset - end) }
        if filled < from { before += Event.rests(from - filled) }
        parts[part].staves[staff][measure].voices[voice] = before + new + after
    }

    // MARK: Compassos

    public mutating func appendMeasures(_ count: Int) {
        insertMeasures(count, at: measures.count)
    }

    public mutating func insertMeasures(_ count: Int, at index: Int) {
        guard count > 0 else { return }
        let atEnd = index == measures.count
        var new = MeasureInfo()
        // Dentro de uma casa de repetição, o compasso novo também é dela.
        if index > 0, !atEnd, measures[index - 1].ending == measures[index].ending { new.ending = measures[index].ending }
        measures.insert(contentsOf: Array(repeating: new, count: count), at: index)
        if atEnd, index > 0, measures[index - 1].barline == .final {
            measures[index - 1].barline = nil
            measures[measures.count - 1].barline = .final
        }
        if index == 0 { moveSignatures(from: count, to: 0) }
        for p in parts.indices {
            for s in parts[p].staves.indices {
                parts[p].staves[s].insert(contentsOf: Array(repeating: StaffMeasure(), count: count), at: index)
                if index == 0 {
                    parts[p].staves[s][0].clef = parts[p].staves[s][count].clef
                    parts[p].staves[s][count].clef = nil
                }
            }
        }
    }

    private mutating func moveSignatures(from: Int, to: Int) {
        measures[to].time = measures[from].time
        measures[to].key = measures[from].key
        measures[to].tempo = measures[from].tempo
        measures[from].time = nil
        measures[from].key = nil
        measures[from].tempo = nil
    }

    public mutating func deleteMeasures(_ range: ClosedRange<Int>) {
        guard range.count < measures.count else {
            // Uma partitura tem sempre ao menos um compasso.
            for p in parts.indices {
                for s in parts[p].staves.indices {
                    for m in range { parts[p].staves[s][m] = StaffMeasure(clef: parts[p].staves[s][m].clef) }
                }
            }
            return
        }
        let next = range.upperBound + 1
        // Quem herda o início continua com a mesma fórmula, armadura, andamento e clave.
        if next < measures.count {
            measures[next].time = time(at: next)
            measures[next].key = key(at: next)
            if range.lowerBound > 0 {
                if time(at: range.lowerBound - 1) == measures[next].time { measures[next].time = nil }
                if key(at: range.lowerBound - 1) == measures[next].key { measures[next].key = nil }
            }
            if measures[next].tempo == nil { measures[next].tempo = measures[range].last { $0.tempo != nil }?.tempo }
        }
        let hadFinal = measures[range.upperBound].barline == .final && next == measures.count
        for p in parts.indices {
            for s in parts[p].staves.indices {
                if next < measures.count {
                    let c = clef(part: p, staff: s, measure: next)
                    let previous = range.lowerBound > 0 ? clef(part: p, staff: s, measure: range.lowerBound - 1, tick: .max) : nil
                    parts[p].staves[s][next].clef = c == previous ? nil : c
                }
                parts[p].staves[s].removeSubrange(range)
            }
        }
        measures.removeSubrange(range)
        if hadFinal { measures[measures.count - 1].barline = .final }
        dropBrokenTies()
    }

    /// Só os primeiros compassos: miniaturas e prévias não precisam diagramar a obra inteira.
    public func opening(_ count: Int) -> Score {
        guard measures.count > count else { return self }
        var s = self
        s.deleteMeasures(count...(measures.count - 1))
        return s
    }

    /// Barra desenhada no meio do compasso: o que está à direita vai para um compasso novo.
    public mutating func splitMeasure(_ measure: Int, atTick tick: Int) {
        // Antes de inserir: um compasso novo no fim levaria a barra final com ele.
        let barline = measures[measure].barline
        insertMeasures(1, at: measure + 1)
        measures[measure + 1].barline = barline
        measures[measure + 1].ending = measures[measure].ending
        measures[measure + 1].repeatEnd = measures[measure].repeatEnd
        measures[measure].barline = nil
        measures[measure].repeatEnd = nil
        for l in measures[measure].landmarks ?? [] where !l.atStart {
            measures[measure].set(l, false)
            measures[measure + 1].set(l, true)
        }
        let total = capacity(at: measure)
        if tick > 0, tick < total {
            measures[measure].length = tick
            measures[measure + 1].length = total - tick
        }
        for p in parts.indices {
            for s in parts[p].staves.indices {
                let clefs = parts[p].staves[s][measure].clefs ?? []
                parts[p].staves[s][measure].clefs = nil
                for c in clefs { setClef(c.clef, part: p, staff: s, measure: c.tick < tick ? measure : measure + 1, tick: c.tick < tick ? c.tick : c.tick - tick) }
                let chords = parts[p].staves[s][measure].chords ?? []
                parts[p].staves[s][measure].chords = nil
                for c in chords { setChord(c.text, part: p, staff: s, measure: c.tick < tick ? measure : measure + 1, tick: c.tick < tick ? c.tick : c.tick - tick) }
                for v in parts[p].staves[s][measure].voices.indices {
                    var onset = 0
                    let voice = parts[p].staves[s][measure].voices[v]
                    let cut = voice.firstIndex { e in
                        defer { onset += e.ticks }
                        return onset >= tick
                    } ?? voice.count
                    parts[p].staves[s][measure].voices[v] = Array(voice[..<cut])
                    parts[p].staves[s][measure + 1].voices[v] = Array(voice[cut...])
                }
            }
        }
    }

    /// Nova fórmula de compasso até a próxima mudança, redistribuindo a música existente.
    public mutating func setTime(_ new: TimeSignature, at measure: Int) {
        guard new != time(at: measure) else {
            measures[measure].time = new
            return
        }
        // A anacruse não é redistribuída, para que os tempos fortes continuem no lugar.
        if measure == 0, let pickup = measures[0].length, pickup < new.ticks, measures.count > 1, measures[1].length == nil {
            if measures[1].time == nil {
                setTime(new, at: 1)
                measures[1].time = nil
            }
            measures[0].time = new
            return
        }
        let old = time(at: measure)
        let end = measures.indices.first { $0 > measure && measures[$0].time != nil } ?? measures.count
        if end < measures.count { measures[end].time = time(at: end) }
        guard old.ticks != new.ticks else {
            measures[measure].time = new
            return
        }

        // Recolhe cada voz como sequência contínua, completando compassos incompletos com pausas.
        var streams: [(p: Int, s: Int, v: Int, events: [Event])] = []
        for p in parts.indices {
            for s in parts[p].staves.indices {
                for v in 0..<2 {
                    var events: [Event] = []
                    var gap = 0
                    for m in measure..<end {
                        let voice = parts[p].staves[s][m].voices[v]
                        if voice.isEmpty {
                            gap += capacity(at: m)
                            continue
                        }
                        events += Event.rests(gap) + voice
                        gap = max(0, capacity(at: m) - parts[p].staves[s][m].ticks(voice: v))
                    }
                    if !events.isEmpty { streams.append((p, s, v, events)) }
                    for m in measure..<end { parts[p].staves[s][m].voices[v] = [] }
                }
            }
        }
        // As claves e as cifras acompanham a música que mudou de compasso.
        var chords: [(p: Int, s: Int, at: Int, text: String)] = []
        var clefs: [(p: Int, s: Int, at: Int, clef: Clef)] = []
        for p in parts.indices {
            for s in parts[p].staves.indices {
                var start = 0
                for m in measure..<end {
                    if m > measure, let c = parts[p].staves[s][m].clef {
                        clefs.append((p, s, start, c))
                        parts[p].staves[s][m].clef = nil
                    }
                    clefs += (parts[p].staves[s][m].clefs ?? []).map { (p, s, start + $0.tick, $0.clef) }
                    parts[p].staves[s][m].clefs = nil
                    chords += (parts[p].staves[s][m].chords ?? []).map { (p, s, start + $0.tick, $0.text) }
                    parts[p].staves[s][m].chords = nil
                    start += capacity(at: m)
                }
            }
        }
        measures[measure].time = new
        for m in measure..<end { measures[m].length = nil }
        let longest = streams.map { $0.events.reduce(0) { $0 + $1.ticks } }.max() ?? 0
        let needed = max((longest + new.ticks - 1) / new.ticks, (chords.map(\.at).max() ?? -1) / new.ticks + 1)
        let newEnd = max(end, measure + needed)
        if newEnd > end { insertMeasures(newEnd - end, at: end) }
        for c in clefs {
            let m = measure + c.at / new.ticks
            if m < newEnd {
                setClef(c.clef, part: c.p, staff: c.s, measure: m, tick: c.at % new.ticks)
            } else if newEnd < measures.count, parts[c.p].staves[c.s][newEnd].clef == nil {
                setClef(c.clef, part: c.p, staff: c.s, measure: newEnd)
            }
        }
        for c in chords { setChord(c.text, part: c.p, staff: c.s, measure: measure + c.at / new.ticks, tick: c.at % new.ticks) }
        for s in streams {
            overwrite(part: s.p, staff: s.s, voice: s.v, measure: measure, offset: 0, with: s.events)
            // Compassos só de pausas voltam a ser vazios.
            for m in measure..<newEnd where parts[s.p].staves[s.s][m].voices[s.v].allSatisfy(\.isRest) {
                parts[s.p].staves[s.s][m].voices[s.v] = []
            }
        }
    }

    /// Clave nova a partir de um instante. As notas mantêm a altura e mudam de lugar na pauta.
    public mutating func setClef(_ clef: Clef, part: Int, staff: Int, measure: Int, tick: Int = 0) {
        removeClef(part: part, staff: staff, measure: measure, tick: tick)
        if tick == 0 {
            let previous = measure > 0 ? self.clef(part: part, staff: staff, measure: measure - 1, tick: .max) : nil
            parts[part].staves[staff][measure].clef = clef == previous ? nil : clef
        } else if self.clef(part: part, staff: staff, measure: measure, tick: tick) != clef {
            let all = (parts[part].staves[staff][measure].clefs ?? []) + [ClefChange(tick: tick, clef: clef)]
            parts[part].staves[staff][measure].clefs = all.sorted { $0.tick < $1.tick }
        }
    }

    /// Volta a valer a clave anterior. A primeira da partitura não pode ser tirada.
    public mutating func removeClef(part: Int, staff: Int, measure: Int, tick: Int) {
        if tick == 0 {
            if measure > 0 { parts[part].staves[staff][measure].clef = nil }
        } else {
            let left = parts[part].staves[staff][measure].clefs?.filter { $0.tick != tick }
            parts[part].staves[staff][measure].clefs = left?.isEmpty == false ? left : nil
        }
    }

    public mutating func setKey(_ key: KeySignature, at measure: Int) {
        measures[measure].key = measure > 0 && self.key(at: measure - 1) == key ? nil : key
    }

    // MARK: Partes

    public mutating func addPart(_ instrument: Instrument) {
        parts.append(Part(instrument: instrument, measureCount: measures.count))
        numberDuplicates()
    }

    /// Troca o instrumento mantendo o som: reescreve as alturas se a transposição mudar.
    public mutating func setInstrument(_ instrument: Instrument, part p: Int) {
        let old = parts[p].instrument
        let from = Score.transposition(old, concert: concert == true)
        let to = Score.transposition(instrument, concert: concert == true)
        var part = Part(instrument: instrument, measureCount: measures.count, id: parts[p].id)
        part.volume = parts[p].volume
        part.pan = parts[p].pan
        part.muted = parts[p].muted
        part.solo = parts[p].solo
        // Pautas a mais só são descartadas quando vazias, para não perder música.
        for (i, staff) in parts[p].staves.enumerated() {
            var s = i
            if i >= part.staves.count {
                guard staff.contains(where: { $0.voices.contains { !$0.isEmpty } || $0.chords != nil }) else { continue }
                part.staves.append(staff)
                s = part.staves.count - 1
            }
            for m in staff.indices {
                part.staves[s][m].chords = staff[m].chords
                // A clave inicial é a do instrumento novo; as mudanças escritas depois ficam.
                if m > 0 { part.staves[s][m].clef = staff[m].clef }
                part.staves[s][m].clefs = staff[m].clefs
                if !old.isPercussion && !instrument.isPercussion {
                    part.staves[s][m].transposeChords(steps: from.steps - to.steps, semitones: from.semitones - to.semitones)
                }
                part.staves[s][m].voices = staff[m].voices.map { voice in
                    voice.map { e in
                        var e = e
                        if !old.isPercussion && !instrument.isPercussion {
                            e.transpose(steps: from.steps - to.steps, semitones: from.semitones - to.semitones)
                        }
                        return e
                    }
                }
            }
        }
        parts[p] = part
        numberDuplicates()
    }

    // MARK: Área de transferência

    /// Copia a seleção como trechos por pauta e voz, com pausas nos vazios.
    public func copy(_ ids: Set<UUID>) -> Clip? {
        let ls = locations(ids)
        guard let firstPart = ls.map({ staffIndex(part: $0.part, staff: $0.staff) }).min() else { return nil }
        var starts = [0]
        for m in measures.indices { starts.append(starts[m] + capacity(at: m)) }
        func onset(_ l: Location) -> Int {
            let voice = parts[l.part].staves[l.staff][l.measure].voices[l.voice]
            return starts[l.measure] + voice[..<l.index].reduce(0) { $0 + $1.ticks }
        }
        let origin = ls.map(onset).min() ?? 0
        let end = ls.map { onset($0) + self[$0].ticks }.max() ?? 0
        let groups = Dictionary(grouping: ls) { [staffIndex(part: $0.part, staff: $0.staff) - firstPart, $0.voice] }
        let lanes = groups.map { key, group -> Clip.Lane in
            var t = origin
            var events: [Event] = []
            for l in group.sorted(by: { onset($0) < onset($1) }) {
                events += Event.rests(onset(l) - t) + [self[l]]
                t = onset(l) + self[l].ticks
            }
            // As cifras do trecho vão junto, contadas do começo dele, também as de compassos vazios no meio.
            let place = group[0]
            let chords = measures.indices.flatMap { m in
                (parts[place.part].staves[place.staff][m].chords ?? []).filter { (origin..<end).contains(starts[m] + $0.tick) }.map { ChordMark(tick: starts[m] + $0.tick - origin, text: $0.text) }
            }
            let t10n = transposition(part: place.part)
            return Clip.Lane(staff: key[0], voice: key[1], events: events, chords: chords, written: parts[place.part].instrument.isPercussion ? nil : [t10n.steps, t10n.semitones])
        }
        return Clip(lanes: lanes, ticks: end - origin)
    }

    /// Cola sobre o conteúdo existente. Devolve os ids novos, para seleção.
    @discardableResult
    public mutating func paste(_ clip: Clip, part: Int, staff: Int, measure: Int, offset: Int) -> Set<UUID> {
        var fresh = Set<UUID>()
        for (p, s, lane) in landing(clip, part: part, staff: staff) {
            let ids = Dictionary(lane.events.map { ($0.id, UUID()) }, uniquingKeysWith: { a, _ in a })
            var tuplets: [UUID: UUID] = [:]
            let events = lane.events.map { e -> Event in
                var e = e
                e.id = ids[e.id]!
                e.slurTo = e.slurTo.flatMap { ids[$0] }
                e.hairpin = e.hairpin.flatMap { h in ids[h.to].map { Hairpin(crescendo: h.crescendo, to: $0) } }
                if let t = e.duration.tuplet?.id {
                    e.duration.tuplet?.id = tuplets[t] ?? UUID()
                    tuplets[t] = e.duration.tuplet?.id
                }
                fresh.insert(e.id)
                return e
            }
            overwrite(part: p, staff: s, voice: lane.voice, measure: measure, offset: offset, with: events)
            place(lane.chords ?? [], part: p, staff: s, measure: measure, offset: offset)
        }
        dropBrokenTies()
        return fresh
    }

    /// Cola só as cifras do trecho, no lugar das que houver ali. As notas não mudam. Falso quando o trecho não tem cifras.
    @discardableResult
    public mutating func pasteChords(_ clip: Clip, part: Int, staff: Int, measure: Int, offset: Int) -> Bool {
        guard clip.lanes.contains(where: { $0.chords?.isEmpty == false }) else { return false }
        for (p, s, lane) in landing(clip, part: part, staff: staff) where lane.chords?.isEmpty == false {
            var start = -offset
            for m in measure..<measures.count {
                let old = (parts[p].staves[s][m].chords ?? []).filter { !(0..<(clip.ticks ?? 0)).contains(start + $0.tick) }
                parts[p].staves[s][m].chords = old.isEmpty ? nil : old
                start += capacity(at: m)
            }
            place(lane.chords!, part: p, staff: s, measure: measure, offset: offset)
        }
        return true
    }

    private mutating func place(_ chords: [ChordMark], part: Int, staff: Int, measure: Int, offset: Int) {
        for c in chords {
            var m = measure
            var tick = offset + c.tick
            while m < measures.count, tick >= capacity(at: m) { (m, tick) = (m + 1, tick - capacity(at: m)) }
            if m < measures.count { setChord(c.text, part: part, staff: staff, measure: m, tick: tick) }
        }
    }

    /// Em que pauta cada faixa cai, já reescrita para a transposição do instrumento de lá.
    private func landing(_ clip: Clip, part: Int, staff: Int) -> [(part: Int, staff: Int, lane: Clip.Lane)] {
        let base = staffIndex(part: part, staff: staff)
        let slots = parts.indices.flatMap { p in parts[p].staves.indices.map { (p, $0) } }
        return clip.lanes.filter { base + $0.staff < slots.count }.map { lane in
            var lane = lane
            let (p, s) = slots[base + lane.staff]
            let to = transposition(part: p)
            if let from = lane.written, from.count == 2, !parts[p].instrument.isPercussion, from != [to.steps, to.semitones] {
                let (steps, semitones) = (from[0] - to.steps, from[1] - to.semitones)
                for i in lane.events.indices { lane.events[i].transpose(steps: steps, semitones: semitones) }
                var m = StaffMeasure()
                m.chords = lane.chords
                m.transposeChords(steps: steps, semitones: semitones)
                lane.chords = m.chords
            }
            return (p, s, lane)
        }
    }

    // MARK: Teclado

    /// Escreve no lugar pedido o que foi tocado num teclado MIDI, ou uma pausa. Devolve onde entra a próxima figura.
    public mutating func enter(_ midi: Set<Int>, _ duration: Duration, part: Int, staff: Int, voice: Int, measure: Int, tick: Int) -> (measure: Int, tick: Int) {
        let instrument = parts[part].instrument
        let key = writtenKey(part: part, measure: measure)
        let shift = transposition(part: part).semitones
        var event = Event(duration, pitches: midi.sorted().map { instrument.isPercussion ? Pitch(step: Instrument.drumStep($0)) : Pitch.spelled(midi: $0 - shift, key: key) })
        event.separateHeads()
        overwrite(part: part, staff: staff, voice: voice, measure: measure, offset: tick, with: [event])
        dropBrokenTies()
        var (m, t) = (measure, tick + duration.ticks)
        while t >= capacity(at: m) {
            t -= capacity(at: m)
            m += 1
            if m == measures.count { appendMeasures(1) }
        }
        return (m, t)
    }

    private func staffIndex(part: Int, staff: Int) -> Int {
        parts[..<part].reduce(0) { $0 + $1.staves.count } + staff
    }
}

public struct Clip: Codable, Sendable {
    public struct Lane: Codable, Sendable {
        public var staff: Int
        public var voice: Int
        public var events: [Event]
        var chords: [ChordMark]?
        /// Transposição de onde foi copiado: graus e semitons. Nulo na percussão.
        var written: [Int]?
    }
    public var lanes: [Lane]
    var ticks: Int?
}

extension Event {
    /// A mesma nota em várias figuras ligadas. A primeira mantém o id e as marcas.
    static func chain(_ e: Event, _ durations: [Duration], tieLast: Bool) -> [Event] {
        durations.enumerated().map { i, d in
            var c = i == 0 ? e : Event(d, e.notes)
            c.duration = d
            let last = i == durations.count - 1
            for n in c.notes.indices { c.notes[n].tied = !last || tieLast ? true : e.notes[n].tied }
            return c
        }
    }

    public static func rests(_ ticks: Int) -> [Event] { Duration.decompose(ticks).map { Event($0) } }
}
