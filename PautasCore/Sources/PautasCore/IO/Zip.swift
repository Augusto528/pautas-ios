import Foundation

#if canImport(Compression)
    import Compression
#endif

/// O mínimo do formato ZIP: `.mxl` é um deles, e a biblioteca inteira viaja em outro.
public enum Zip {
    public static func files(_ data: Data) throws -> [(name: String, data: () throws -> Data)] {
        let bytes = [UInt8](data)
        let broken = ImportError.invalid("O arquivo compactado está corrompido.")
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
                        #if canImport(Compression)
                        var out = [UInt8](repeating: 0, count: size)
                        let written = compression_decode_buffer(&out, size, body, body.count, nil, COMPRESSION_ZLIB)
                        guard written == size else { throw broken }
                        return Data(out)
                        #else
                            throw ImportError.invalid("Este sistema não abre arquivos compactados.")
                        #endif
                    }
                ))
            at += try 46 + nameLength + int(at + 30, 2) + int(at + 32, 2)
        }
        return files
    }

    /// Nomes em UTF-8, com "/" entre pasta e arquivo.
    public static func archive(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var directory = Data()
        for f in files {
            var body = f.data
            var method = 0
            #if canImport(Compression)
                if let small = try? (f.data as NSData).compressed(using: .zlib), small.length < f.data.count {
                    body = small as Data
                    method = 8
                }
            #endif
            let name = Data(f.name.utf8)
            var common = Data()
            // 0x0800: nome em UTF-8. A data é 1/1/1980, a menor que o formato aceita.
            for v in [20, 0x0800, method, 0, 0x21] { common.append(little: v, bytes: 2) }
            for v in [crc32(f.data), body.count, f.data.count] { common.append(little: v, bytes: 4) }
            for v in [name.count, 0] { common.append(little: v, bytes: 2) }
            let start = out.count
            out.append(little: 0x0403_4B50, bytes: 4)
            out.append(common + name + body)
            directory.append(little: 0x0201_4B50, bytes: 4)
            directory.append(little: 20, bytes: 2)
            directory.append(common)
            for (v, n) in [(0, 2), (0, 2), (0, 2), (0, 4), (start, 4)] { directory.append(little: v, bytes: n) }
            directory.append(name)
        }
        let at = out.count
        out.append(directory)
        out.append(little: 0x0605_4B50, bytes: 4)
        for (v, n) in [(0, 2), (0, 2), (files.count, 2), (files.count, 2), (directory.count, 4), (at, 4), (0, 2)] { out.append(little: v, bytes: n) }
        return out
    }

    private static func crc32(_ data: Data) -> Int {
        let table: [UInt32] = (0..<256).map { (i: UInt32) -> UInt32 in
            var c = i
            for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
            return c
        }
        var crc = ~UInt32(0)
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 255)
            crc = table[index] ^ (crc >> 8)
        }
        return Int(~crc)
    }

    /// A partitura dentro de um `.mxl`.
    public static func score(_ data: Data) throws -> Data {
        guard let score = try files(data).first(where: { !$0.name.hasPrefix("META-INF") && ($0.name.hasSuffix(".xml") || $0.name.hasSuffix(".musicxml")) })
        else { throw ImportError.invalid("O arquivo MXL não contém uma partitura.") }
        return try score.data()
    }
}

extension Data {
    fileprivate mutating func append(little value: Int, bytes: Int) { for i in 0..<bytes { append(UInt8(truncatingIfNeeded: value >> (8 * i))) } }
}
