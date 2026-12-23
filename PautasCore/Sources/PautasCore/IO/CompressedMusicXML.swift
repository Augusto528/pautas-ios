import Foundation

#if canImport(Compression)
    import Compression

    /// Lê `.mxl`: um ZIP com a partitura MusicXML dentro.
    public enum CompressedMusicXML {
        public static func extract(_ data: Data) throws -> Data {
            let bytes = [UInt8](data)
            let broken = ImportError.invalid("O arquivo MXL está corrompido.")
            func int(_ at: Int, _ n: Int) throws -> Int {
                guard at >= 0, at + n <= bytes.count else { throw broken }
                return (0..<n).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
            }
            // O diretório central fica no fim e é a única fonte confiável dos tamanhos.
            guard let end = (0...max(0, bytes.count - 22)).reversed().first(where: { (try? int($0, 4)) == 0x0605_4B50 }) else { throw broken }
            var at = try int(end + 16, 4)
            var files: [(name: String, data: () throws -> Data)] = []
            for _ in 0..<(try int(end + 10, 2)) {
                guard try int(at, 4) == 0x0201_4B50 else { throw broken }
                let method = try int(at + 10, 2)
                let packed = try int(at + 20, 4)
                let size = try int(at + 24, 4)
                let nameLength = try int(at + 28, 2)
                let local = try int(at + 42, 4)
                guard at + 46 + nameLength <= bytes.count else { throw broken }
                let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
                files.append(
                    (
                        name,
                        {
                            let start = try local + 30 + int(local + 26, 2) + int(local + 28, 2)
                            guard start + packed <= bytes.count, size < 200_000_000 else { throw broken }
                            let body = Array(bytes[start..<start + packed])
                            if method == 0 { return Data(body) }
                            guard method == 8 else { throw broken }
                            var out = [UInt8](repeating: 0, count: size)
                            let written = compression_decode_buffer(&out, size, body, body.count, nil, COMPRESSION_ZLIB)
                            guard written == size else { throw broken }
                            return Data(out)
                        }
                    ))
                at += try 46 + nameLength + int(at + 30, 2) + int(at + 32, 2)
            }
            guard let score = files.first(where: { !$0.name.hasPrefix("META-INF") && ($0.name.hasSuffix(".xml") || $0.name.hasSuffix(".musicxml")) })
            else { throw ImportError.invalid("O arquivo MXL não contém uma partitura.") }
            return try score.data()
        }
    }
#endif
