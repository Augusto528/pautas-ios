import Foundation
import Testing

@testable import PautasCore

@Suite struct ProjectTests {
    let store: ProjectStore
    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = ProjectStore(root: root)
    }

    @Test func projectLifecycle() throws {
        let score = violin([[n("C", 5)]])
        let a = try store.create(score, in: store.root)
        let b = try store.create(score, in: store.root)
        #expect(a != b && b.lastPathComponent == "Teste 2.pautas")
        #expect(try store.load(a) == score)

        try store.createFolder("Obras/2026", in: store.root)
        let folder = try store.entries(in: store.root).first { $0.isFolder }!
        #expect(folder.name == "Obras-2026")
        try store.move(b, to: folder.url)
        try store.move(folder.url, to: folder.url)
        #expect(try store.entries(in: folder.url).map(\.name) == ["Teste 2"])
        #expect(try store.entries(in: store.root).count == 2)

        let copy = try store.duplicate(a)
        #expect(try store.load(copy).id != score.id)
        let renamed = try store.rename(ProjectStore.Entry(url: a, isFolder: false, modified: Date()), to: "../fora")
        #expect(renamed.deletingLastPathComponent().standardizedFileURL.path == store.root.standardizedFileURL.path)
    }

    @Test func versionsSurviveRename() throws {
        var score = violin([[n("C", 5)]])
        try store.saveVersion(score, label: "Rascunho", date: Date(timeIntervalSince1970: 1))
        score.title = "Outro"
        try store.saveVersion(score, label: "", date: Date(timeIntervalSince1970: 2))
        let v = store.versions(of: score)
        #expect(v.map(\.label) == ["Sem título", "Rascunho"])
        #expect(try store.load(v[1].url).title == "Teste")
        #expect(try store.entries(in: store.root).isEmpty)
    }

    @Test func damagedFilesAreRefused() throws {
        let url = store.root.appendingPathComponent("x.pautas")
        try Data("{".utf8).write(to: url)
        #expect(throws: ImportError.self) { try store.load(url) }
        var s = violin([[n("C", 5)]])
        s.parts[0].staves[0].removeAll()
        try store.save(s, to: url)
        #expect(throws: ImportError.self) { try store.load(url) }
        s = violin([[n("C", 5)]])
        s.format = 99
        try store.save(s, to: url)
        #expect(throws: ImportError.self) { try store.load(url) }
    }
}
