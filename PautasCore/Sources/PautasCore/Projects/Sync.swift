import Foundation

/// O que fazer com cada partitura para dois lados ficarem iguais. Apagar em um lado nunca apaga no outro.
public enum SyncStep: Equatable, Sendable {
    case upload, download
    /// Mudou dos dois lados: ficam as duas.
    case both
    /// Já são iguais e falta só anotar isso.
    case same

    /// Como cada lado estava na última sincronização.
    public struct Record: Codable, Equatable, Sendable {
        public var local: String
        public var remote: String
        public init(local: String, remote: String) {
            self.local = local
            self.remote = remote
        }
    }

    /// `local` e `remote` são resumos do conteúdo, por partitura.
    public static func plan(local: [UUID: String], remote: [UUID: String], last: [UUID: Record]) -> [UUID: SyncStep] {
        var out: [UUID: SyncStep] = [:]
        for id in Set(local.keys).union(remote.keys) {
            let known = last[id]
            switch (local[id], remote[id]) {
            case (let l?, nil): if known?.local != l { out[id] = .upload }
            case (nil, let r?): if known?.remote != r { out[id] = .download }
            case (let l?, let r?):
                switch (known?.local != l, known?.remote != r) {
                case (true, true): out[id] = l == r ? .same : .both
                case (true, false): out[id] = .upload
                case (false, true): out[id] = .download
                case (false, false): break
                }
            case (nil, nil): break
            }
        }
        return out
    }
}

extension Score {
    /// A música que chegou por MusicXML, com o que esse formato não guarda: som, tamanho da pauta e anotações.
    public func updated(with new: Score) -> Score {
        var s = new
        s.id = id
        s.landscape = landscape
        s.staffSpace = staffSpace
        s.swing = swing
        if concert == true { s.setConcert(true) }
        for p in s.parts.indices where parts.indices.contains(p) && parts[p].instrumentID == s.parts[p].instrumentID {
            s.parts[p].id = parts[p].id
            s.parts[p].volume = parts[p].volume
            s.parts[p].pan = parts[p].pan
            s.parts[p].muted = parts[p].muted
            s.parts[p].solo = parts[p].solo
        }
        for m in s.measures.indices where measures.indices.contains(m) {
            s.measures[m].scribbles = measures[m].scribbles
            s.measures[m].extraSpace = measures[m].extraSpace
        }
        return s
    }
}
