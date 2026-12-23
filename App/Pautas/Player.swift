import AVFoundation
import Observation
import PautasCore

/// Reprodução com um sampler por instrumento, sobre o MIDI gerado pelo núcleo.
@MainActor @Observable
final class Player {
    private(set) var isPlaying = false
    /// Instante atual na execução (com repetições), em ticks.
    private(set) var tick = 0
    var rate: Double = 1 { didSet { sequencer?.rate = Float(rate) } }
    var metronome = false { didSet { click?.volume = metronome ? 1 : 0 } }
    private(set) var error: String?

    private(set) var performance: Performance?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var samplers: [AVAudioUnitSampler] = []
    @ObservationIgnored private var click: AVAudioUnitSampler?
    @ObservationIgnored private var sequencer: AVAudioSequencer?
    @ObservationIgnored private var loaded: [String] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    let source = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        // Outro motor, como o da exportação de áudio, não interrompe este.
                        if let source, source != self.engine.map(ObjectIdentifier.init) { return }
                        self.reset()
                    }
                })
        }
    }

    /// Toca a partir de um instante da execução.
    func play(_ score: Score, from start: Int = 0) {
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            let performance = Performance(score)
            let ids = score.parts.map(\.instrumentID)
            if ids != loaded || engine == nil {
                reset()
                let rack = try SoundRack(instruments: score.parts.map(\.instrument), click: true)
                engine = rack.engine
                samplers = rack.samplers
                click = rack.click
                loaded = ids
            }
            guard let engine, let click else { return }
            updateMix(score)
            click.volume = metronome ? 1 : 0
            if !engine.isRunning { try engine.start() }
            let sequencer = AVAudioSequencer(audioEngine: engine)
            try sequencer.load(from: MIDIFile.export(score, performance: performance, metronome: true), options: [])
            // A faixa de andamento pode ou não aparecer na lista, então as partes são contadas do fim.
            let units = samplers + [click]
            for (track, unit) in zip(sequencer.tracks.suffix(units.count), units) { track.destinationAudioUnit = unit }
            sequencer.rate = Float(rate)
            sequencer.currentPositionInBeats = Double(start) / Double(ticksPerQuarter)
            sequencer.prepareToPlay()
            try sequencer.start()
            self.sequencer = sequencer
            self.performance = performance
            tick = start
            isPlaying = true
            error = nil
            timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        } catch {
            self.error = "Não foi possível tocar: \(error.localizedDescription)"
            stop()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        // O relógio da tela pode estar atrasado; a pausa vale onde a música está.
        if let sequencer { tick = Int(sequencer.currentPositionInBeats * Double(ticksPerQuarter)) }
        sequencer?.stop()
        sequencer = nil
        isPlaying = false
    }

    func rewind() {
        stop()
        tick = 0
    }

    private func reset() {
        stop()
        engine?.stop()
        engine = nil
        samplers = []
        click = nil
        loaded = []
    }

    private func update() {
        guard let sequencer, let performance else { return }
        tick = Int(sequencer.currentPositionInBeats * Double(ticksPerQuarter))
        // Uma semínima a mais deixa a última nota soar.
        if tick >= performance.totalTicks + ticksPerQuarter { rewind() }
    }

    /// Aplica volume, mudo e solo, também durante a reprodução.
    func updateMix(_ score: Score) {
        let soloing = score.parts.contains(where: \.solo)
        for (part, sampler) in zip(score.parts, samplers) {
            sampler.volume = part.muted || (soloing && !part.solo) ? 0 : Float(part.volume)
            sampler.pan = Float(part.pan)
        }
    }

    /// Compasso e instante dentro dele, para o cursor na página.
    var position: (measure: Int, tick: Int)? {
        guard let performance, let bar = performance.bars.last(where: { $0.start <= tick }) else { return nil }
        return (bar.measure, min(tick - bar.start, bar.length))
    }
}

/// Motor de áudio com os instrumentos carregados do SoundFont.
struct SoundRack {
    let engine = AVAudioEngine()
    var samplers: [AVAudioUnitSampler] = []
    var click: AVAudioUnitSampler?

    init(instruments: [Instrument], click wantsClick: Bool) throws {
        guard let bank = Bundle.main.url(forResource: "GeneralUser-GS", withExtension: "sf2") else { throw CocoaError(.fileNoSuchFile) }
        let hall = AVAudioUnitReverb()
        hall.loadFactoryPreset(.mediumHall)
        hall.wetDryMix = 18
        let mixer = AVAudioMixerNode()
        engine.attach(hall)
        engine.attach(mixer)
        engine.connect(mixer, to: hall, format: nil)
        engine.connect(hall, to: engine.mainMixerNode, format: nil)
        // Muitas partes somadas estouram o nível.
        mixer.outputVolume = Float(1 / max(1, Double(instruments.count)).squareRoot())
        for i in instruments {
            let s = AVAudioUnitSampler()
            engine.attach(s)
            engine.connect(s, to: mixer, format: nil)
            let melodic = UInt8(kAUSampler_DefaultMelodicBankMSB)
            let drums = UInt8(kAUSampler_DefaultPercussionBankMSB)
            try s.loadSoundBankInstrument(at: bank, program: i.isPercussion ? 0 : UInt8(i.program), bankMSB: i.isPercussion ? drums : melodic, bankLSB: 0)
            samplers.append(s)
        }
        if wantsClick {
            let s = AVAudioUnitSampler()
            engine.attach(s)
            engine.connect(s, to: engine.mainMixerNode, format: nil)
            try s.loadSoundBankInstrument(at: bank, program: 0, bankMSB: UInt8(kAUSampler_DefaultPercussionBankMSB), bankLSB: 0)
            click = s
        }
    }
}

enum AudioExport {
    /// Renderiza mais rápido que o tempo real em um WAV de 16 bits e 44,1 kHz.
    static func wav(_ score: Score, to url: URL) throws {
        let performance = Performance(score)
        let rack = try SoundRack(instruments: score.parts.map(\.instrument), click: false)
        let engine = rack.engine
        let rate = 44100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let chunk: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: chunk)
        let soloing = score.parts.contains(where: \.solo)
        for (part, s) in zip(score.parts, rack.samplers) {
            s.volume = part.muted || (soloing && !part.solo) ? 0 : Float(part.volume)
            s.pan = Float(part.pan)
        }
        try engine.start()
        defer { engine.stop() }

        struct Command {
            var frame: Int
            var on: Bool
            var note: Performance.PlayedNote
        }
        // Percorre o mapa de andamento uma vez só, em ordem.
        func frame(_ tick: Int) -> Int { Int(performance.seconds(at: tick) * rate) }
        var cache: [Int: Int] = [:]
        func cached(_ tick: Int) -> Int {
            if let f = cache[tick] { return f }
            let f = frame(tick)
            cache[tick] = f
            return f
        }
        let commands = performance.notes.flatMap { n in
            [Command(frame: cached(n.start), on: true, note: n), Command(frame: max(cached(n.start) + 1, cached(n.start + n.length)), on: false, note: n)]
        }
        .sorted { ($0.frame, $0.on ? 1 : 0) < ($1.frame, $1.on ? 1 : 0) }

        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: chunk)!
        let end = frame(performance.totalTicks) + Int(rate * 2.5)  // cauda da reverberação
        var now = 0
        var next = 0
        while now < end {
            try Task.checkCancellation()
            while next < commands.count, commands[next].frame <= now {
                let c = commands[next]
                let s = rack.samplers[c.note.part]
                if c.on { s.startNote(UInt8(c.note.midi), withVelocity: UInt8(c.note.velocity), onChannel: 0) } else { s.stopNote(UInt8(c.note.midi), onChannel: 0) }
                next += 1
            }
            let until = next < commands.count ? min(end, commands[next].frame) : end
            let frames = AVAudioFrameCount(max(1, min(Int(chunk), until - now)))
            guard try engine.renderOffline(frames, to: buffer) == .success else { throw CocoaError(.fileWriteUnknown) }
            try file.write(from: buffer)
            now += Int(frames)
        }
    }
}
