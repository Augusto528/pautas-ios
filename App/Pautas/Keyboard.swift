import CoreMIDI
import Observation

/// Teclado MIDI ligado ao iPad, por cabo ou já pareado pelo sistema.
@MainActor @Observable final class Keyboard {
    static let shared = Keyboard()

    /// Alguma nota já chegou. Fontes sem nada ligado também aparecem na lista do sistema, então só isto prova que há um teclado.
    private(set) var heard = false
    @ObservationIgnored var play: (Int) -> Void = { _ in }
    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var port = MIDIPortRef()

    func start() {
        guard client == 0 else { return }
        // Ligar o cabo depois de abrir a partitura também vale.
        let changed: @Sendable (UnsafePointer<MIDINotification>) -> Void = { note in
            guard note.pointee.messageID == .msgSetupChanged else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { Keyboard.shared.connect() } }
        }
        guard MIDIClientCreateWithBlock("Pautas" as CFString, &client, changed) == noErr else { return client = 0 }
        let received: @Sendable (UnsafePointer<MIDIEventList>, UnsafeMutableRawPointer?) -> Void = { list, _ in
            let notes = Self.notes(list)
            guard !notes.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Keyboard.shared.heard = true
                    notes.forEach(Keyboard.shared.play)
                }
            }
        }
        guard MIDIInputPortCreateWithProtocol(client, "Entrada" as CFString, ._1_0, &port, received) == noErr else { return }
        connect()
    }

    private func connect() {
        // Ligar de novo uma fonte já ligada não duplica as notas.
        for i in 0..<MIDIGetNumberOfSources() { MIDIPortConnectSource(port, MIDIGetSource(i), nil) }
    }

    private nonisolated static func notes(_ list: UnsafePointer<MIDIEventList>) -> [Int] {
        list.unsafeSequence().flatMap { packet -> [Int] in
            let words = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIEventPacket>.offset(of: \.words)!).assumingMemoryBound(to: UInt32.self)
            return (0..<Int(packet.pointee.wordCount)).compactMap { Self.note(words[$0]) }
        }
    }

    /// Tecla abaixada em uma palavra de MIDI 1.0. Intensidade zero é tecla solta.
    nonisolated static func note(_ word: UInt32) -> Int? { word >> 28 == 2 && (word >> 20) & 0xF == 9 && word & 0x7F > 0 ? Int((word >> 8) & 0x7F) : nil }
}
