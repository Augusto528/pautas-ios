import CryptoKit
import Foundation
import Observation
import PautasCore

/// Mantém a biblioteca igual à pasta "Pautas" do Google Drive. Formato combinado com o Android: um MusicXML por partitura,
/// com `pautasId` e `pautasPasta` nas propriedades do arquivo.
@MainActor @Observable final class DriveSync {
    private(set) var connected = Vault.read() != nil
    private(set) var busy = false
    private(set) var report = UserDefaults.standard.string(forKey: "driveResumo") ?? "" { didSet { UserDefaults.standard.set(report, forKey: "driveResumo") } }
    var client = UserDefaults.standard.string(forKey: "driveCliente") ?? "" { didSet { UserDefaults.standard.set(client, forKey: "driveCliente") } }
    /// Se a partitura está na tela agora.
    @ObservationIgnored var isOpen: (URL) -> Bool = { _ in false }

    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private var token: (value: String, until: Date)?
    @ObservationIgnored private var verifier = ""
    @ObservationIgnored private var expected = ""

    init(store: ProjectStore) { self.store = store }

    // MARK: Entrada

    /// O Google devolve a pessoa ao app por este endereço, que é o ID do cliente ao contrário.
    var scheme: String { client.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").reversed().joined(separator: ".") }
    var validClient: Bool { scheme.hasPrefix("com.googleusercontent.apps.") }
    private var redirect: String { scheme + ":/oauth2redirect" }

    func loginURL() -> URL {
        verifier = Self.random()
        expected = Self.random()
        var u = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        u.queryItems = [
            "client_id": client.trimmingCharacters(in: .whitespacesAndNewlines), "redirect_uri": redirect, "response_type": "code", "scope": "https://www.googleapis.com/auth/drive.file",
            "code_challenge": Self.base64(Data(SHA256.hash(data: Data(verifier.utf8)))), "code_challenge_method": "S256", "state": expected, "access_type": "offline", "prompt": "consent",
        ].map { URLQueryItem(name: $0, value: $1) }
        return u.url!
    }

    func finishLogin(_ back: URL) async throws {
        let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard value("state") == expected, let code = value("code") else { throw Problem("O Google não autorizou a entrada.") }
        let t = try await tokens(["code": code, "code_verifier": verifier, "grant_type": "authorization_code", "redirect_uri": redirect])
        guard let refresh = t.refresh_token else { throw Problem("O Google não devolveu a autorização. Tente entrar de novo.") }
        try Vault.write(refresh)
        connected = true
    }

    /// Só esquece a conta neste aparelho. Nada é apagado, aqui ou no Drive.
    func disconnect() {
        Vault.delete()
        token = nil
        connected = false
        report = ""
    }

    private struct Tokens: Decodable {
        var access_token: String
        var expires_in: Double
        var refresh_token: String?
    }

    private func tokens(_ fields: [String: String]) async throws -> Tokens {
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = fields.merging(["client_id": client.trimmingCharacters(in: .whitespacesAndNewlines)]) { a, _ in a }.map { URLQueryItem(name: $0, value: $1) }
        // Num formulário, "+" quer dizer espaço.
        r.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, answer) = try await URLSession.shared.data(for: r)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else {
            if String(decoding: data, as: UTF8.self).contains("invalid_grant") {
                disconnect()
                throw Problem("A autorização do Google venceu. Entre de novo.")
            }
            throw Problem(Self.reason(data))
        }
        let t = try JSONDecoder().decode(Tokens.self, from: data)
        token = (t.access_token, .now + t.expires_in - 60)
        return t
    }

    // MARK: Sincronização

    /// Ao abrir o app, sem interromper ninguém se não der certo.
    func quietly() { if connected { Task { await sync() } } }

    func sync() async {
        guard connected, !busy else { return }
        busy = true
        defer {
            busy = false
            NotificationCenter.default.post(name: .libraryChanged, object: nil)
        }
        do { report = try await run() } catch { report = "Não terminou: \(error.localizedDescription)" }
    }

    private struct Local: Sendable {
        var url: URL
        var score: Score
        var folder: String
        var data: Data
        var key: String { DriveSync.md5(data) + "|" + folder }
    }

    private struct Remote: Decodable, Sendable {
        var id: String
        var name: String
        var md5Checksum: String?
        var appProperties: [String: String]?
        var folder: String { appProperties?["pautasPasta"] ?? "" }
        var key: String { (md5Checksum ?? "") + "|" + folder }
    }

    private struct State: Codable {
        var last: [UUID: SyncStep.Record] = [:]
    }

    private static let stateURL = URL.applicationSupportDirectory.appending(path: "drive.json")
    private var state: State {
        get { (try? JSONDecoder().decode(State.self, from: Data(contentsOf: Self.stateURL))) ?? State() }
        set {
            try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(newValue).write(to: Self.stateURL, options: .atomic)
        }
    }

    private func run() async throws -> String {
        let home = try await folder()
        var local = try await library()
        var remote: [UUID: Remote] = [:]
        // Dois arquivos com o mesmo id: alguém copiou no Drive. Vale o primeiro.
        for f in try await list(home) { if let id = f.appProperties?["pautasId"].flatMap(UUID.init), remote[id] == nil { remote[id] = f } }
        var names = Set(remote.values.map(\.name))
        var counts = (sent: 0, came: 0, both: 0, waiting: 0)
        var broken: [String] = []

        // A mesma música que os dois lados já tinham antes da primeira vez: passa a ter o id do Drive.
        for (id, f) in remote where local[id] == nil && state.last[id] == nil {
            let loose = local.filter { remote[$0.key] == nil && state.last[$0.key] == nil }
            guard !loose.isEmpty, let new = try? await fetch(f), let twin = loose.first(where: { $0.value.score.title == new.title && ScoreMatch.same($0.value.score, new) }), !isOpen(twin.value.url) else { continue }
            try store.adopt(id, twin.value.url)
            local[twin.key] = nil
            var l = twin.value
            l.score.id = id
            local[id] = l
            // A pasta de cada lado pode ser outra: vale a do Drive.
            state.last[id] = .init(local: l.key, remote: l.folder == f.folder ? f.key : "")
        }

        let plan = SyncStep.plan(local: local.mapValues(\.key), remote: remote.mapValues(\.key), last: state.last)
        for (id, step) in plan {
            if let l = local[id], isOpen(l.url) {
                counts.waiting += 1
                continue
            }
            switch step {
            case .same: state.last[id] = .init(local: local[id]!.key, remote: remote[id]!.key)
            case .upload:
                try await send(local[id]!, id, over: remote[id], home, &names)
                counts.sent += 1
            case .download, .both:
                let f = remote[id]!
                let new: Score
                do { new = try await fetch(f) } catch let e as URLError { throw e } catch {
                    broken.append(f.name)
                    continue
                }
                guard let l = local[id] else {
                    var s = new
                    s.id = id
                    let url = try store.create(s, in: place(f.folder), name: s.title.isEmpty ? String(f.name.dropLast(".musicxml".count)) : nil)
                    state.last[id] = .init(local: try Self.local(url, store).key, remote: f.key)
                    counts.came += 1
                    continue
                }
                // Mudou aqui enquanto baixava: fica para a próxima vez.
                guard let now = try? Self.local(l.url, store), now.key == l.key, !isOpen(l.url) else {
                    counts.waiting += 1
                    continue
                }
                if step == .both, l.folder == f.folder, l.score.title == new.title, ScoreMatch.same(l.score, new) {
                    state.last[id] = .init(local: l.key, remote: f.key)
                } else if step == .both {
                    var other = new
                    other.id = UUID()
                    other.title = (new.title.isEmpty ? l.url.deletingPathExtension().lastPathComponent : new.title) + " (outro aparelho)"
                    let made = try Self.local(store.create(other, in: place(f.folder)), store)
                    try await send(made, other.id!, over: nil, home, &names)
                    try await send(l, id, over: f, home, &names)
                    counts.both += 1
                } else {
                    try store.saveVersion(l.score, label: "Antes de sincronizar")
                    try store.save(l.score.updated(with: new), to: l.url)
                    var url = try store.follow(title: new.title, l.url)
                    if l.folder != f.folder {
                        let target = try place(f.folder)
                        try store.move(url, to: target)
                        // Pode ter mudado de nome para não cair em cima de outra.
                        url = try store.library().first { $0.score.id == id }?.url ?? target.appendingPathComponent(url.lastPathComponent)
                    }
                    state.last[id] = .init(local: try Self.local(url, store).key, remote: f.key)
                    counts.came += 1
                }
            }
        }
        var lines = ["\(counts.sent) \(counts.sent == 1 ? "enviada" : "enviadas"), \(counts.came) \(counts.came == 1 ? "recebida" : "recebidas")"]
        if counts.both > 0 { lines.append("\(counts.both) mudaram nos dois lados e ficaram em duas cópias") }
        if counts.waiting > 0 { lines.append("\(counts.waiting) em uso, para a próxima vez") }
        if !broken.isEmpty { lines.append("não foi possível ler: " + broken.joined(separator: ", ")) }
        return Date.now.formatted(.dateTime.day().month().hour().minute()) + ": " + lines.joined(separator: "; ") + "."
    }

    private func library() async throws -> [UUID: Local] {
        var out: [UUID: Local] = [:]
        let all = try await Task.detached { [store] in try store.library().compactMap { s in try s.url.map { try Self.local($0, store) } } }.value
        for var l in all {
            // Sem id, ou copiada pelo app Arquivos com o id da outra.
            if l.score.id == nil || out[l.score.id!] != nil {
                guard !isOpen(l.url) else { continue }
                l.score.id = UUID()
                try store.save(l.score, to: l.url)
            }
            out[l.score.id!] = l
        }
        return out
    }

    private nonisolated static func local(_ url: URL, _ store: ProjectStore) throws -> Local {
        let score = try store.load(url)
        let base = store.root.standardizedFileURL.path
        let folder = url.deletingLastPathComponent().standardizedFileURL.path
        return Local(url: url, score: score, folder: String(folder.dropFirst(base.count).drop { $0 == "/" }), data: MusicXML.export(score))
    }

    /// A pasta vem de fora: nenhum nome dela pode sair da biblioteca.
    private func place(_ path: String) throws -> URL {
        let url = path.split(separator: "/").map { ProjectStore.clean(String($0)) }.reduce(store.root) { $0.appendingPathComponent($1, isDirectory: true) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Drive

    private func fetch(_ f: Remote) async throws -> Score {
        let data = try await call("GET", "https://www.googleapis.com/drive/v3/files/\(f.id)", ["alt": "media"])
        return try await Task.detached { try MusicXML.importScore(data, fallbackTitle: "").score }.value
    }

    private func send(_ l: Local, _ id: UUID, over old: Remote?, _ home: String, _ names: inout Set<String>) async throws {
        if let old { names.remove(old.name) }
        let title = ProjectStore.clean(l.score.title.isEmpty ? l.url.deletingPathExtension().lastPathComponent : l.score.title)
        var name = title + ".musicxml"
        var n = 2
        while names.contains(name) {
            name = "\(title) (\(n)).musicxml"
            n += 1
        }
        names.insert(name)
        var meta: [String: Any] = ["name": name, "mimeType": "application/vnd.recordare.musicxml+xml", "appProperties": ["pautasId": id.uuidString.lowercased(), "pautasPasta": l.folder]]
        if old == nil { meta["parents"] = [home] }
        let edge = "pautas-\(UUID().uuidString)"
        var body = Data("--\(edge)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
        body += try JSONSerialization.data(withJSONObject: meta)
        body += Data("\r\n--\(edge)\r\nContent-Type: application/vnd.recordare.musicxml+xml\r\n\r\n".utf8) + l.data + Data("\r\n--\(edge)--".utf8)
        let base = "https://www.googleapis.com/upload/drive/v3/files"
        let answer = try await call(old == nil ? "POST" : "PATCH", old.map { base + "/" + $0.id } ?? base, ["uploadType": "multipart", "fields": "id,name,md5Checksum,appProperties"], body: body, type: "multipart/related; boundary=\(edge)")
        state.last[id] = .init(local: l.key, remote: try JSONDecoder().decode(Remote.self, from: answer).key)
    }

    private struct Page: Decodable {
        var files: [Remote]
        var nextPageToken: String?
    }

    private func query(_ q: String) async throws -> [Remote] {
        var out: [Remote] = []
        var next: String?
        repeat {
            var fields = ["q": q, "fields": "nextPageToken,files(id,name,md5Checksum,appProperties)", "pageSize": "1000", "orderBy": "createdTime"]
            fields["pageToken"] = next
            let page = try JSONDecoder().decode(Page.self, from: await call("GET", "https://www.googleapis.com/drive/v3/files", fields))
            out += page.files
            next = page.nextPageToken
        } while next != nil
        return out
    }

    private func list(_ home: String) async throws -> [Remote] { try await query("'\(home)' in parents and trashed = false") }

    private func folder() async throws -> String {
        let kind = "application/vnd.google-apps.folder"
        if let f = try await query("name = 'Pautas' and mimeType = '\(kind)' and 'root' in parents and trashed = false").first { return f.id }
        let body = try JSONSerialization.data(withJSONObject: ["name": "Pautas", "mimeType": kind])
        return try JSONDecoder().decode(Remote.self, from: await call("POST", "https://www.googleapis.com/drive/v3/files", ["fields": "id,name"], body: body, type: "application/json")).id
    }

    private func call(_ method: String, _ address: String, _ query: [String: String], body: Data? = nil, type: String? = nil) async throws -> Data {
        if token.map({ $0.until < .now }) ?? true {
            guard let refresh = Vault.read() else { throw Problem("Entre no Google primeiro.") }
            _ = try await tokens(["refresh_token": refresh, "grant_type": "refresh_token"])
        }
        var u = URLComponents(string: address)!
        u.queryItems = query.map { URLQueryItem(name: $0, value: $1) }
        var r = URLRequest(url: u.url!)
        r.httpMethod = method
        r.httpBody = body
        r.setValue("Bearer \(token?.value ?? "")", forHTTPHeaderField: "Authorization")
        if let type { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        let (data, answer) = try await URLSession.shared.data(for: r)
        guard let code = (answer as? HTTPURLResponse)?.statusCode, 200..<300 ~= code else { throw Problem(Self.reason(data)) }
        return data
    }

    // MARK: Miudezas

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// O motivo que o Google escreveu, para dar para resolver no painel dele.
    private static func reason(_ data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let text = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error_description"] as? String ?? json?["error"] as? String
        return "O Google recusou o pedido" + (text.map { ": \($0)" } ?? ".")
    }

    nonisolated static func md5(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func random() -> String { base64(Data(SymmetricKey(size: .bits256).withUnsafeBytes(Array.init))) }
    private static func base64(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

/// A autorização do Google, nas Chaves do iPad.
private enum Vault {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.pautas.drive"]

    static func read() -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(_ s: String) throws {
        delete()
        let code = SecItemAdd(query.merging([kSecValueData: Data(s.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { a, _ in a } as CFDictionary, nil)
        guard code == errSecSuccess else { throw DriveSync.Problem("O iPad não guardou a autorização (\(code)).") }
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
