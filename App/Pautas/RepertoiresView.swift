import PautasCore
import SwiftUI

/// Listas em ordem, para uma missa ou uma apresentação.
struct RepertoiresView: View {
    let store: ProjectStore
    @Binding var reading: Reading?
    @Environment(\.dismiss) private var dismiss
    @State private var all: [Repertoire] = []
    @State private var naming = false
    @State private var name = ""
    @State private var path: [UUID] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(all) { r in
                    NavigationLink(value: r.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name).font(.system(.headline, design: .serif))
                            Text(r.items.count == 1 ? "1 partitura" : "\(r.items.count) partituras").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { at in change { $0.remove(atOffsets: at) } }
                .onMove { from, to in change { $0.move(fromOffsets: from, toOffset: to) } }
                Button("Novo repertório", systemImage: "plus") {
                    name = ""
                    naming = true
                }
            }
            .onDesk()
            .navigationTitle("Repertórios")
            .navigationDestination(for: UUID.self) { id in
                if let i = all.firstIndex(where: { $0.id == id }) {
                    RepertoireView(store: store, list: .init(get: { all.indices.contains(i) ? all[i] : Repertoire(name: "") }, set: { new in change { if $0.indices.contains(i) { $0[i] = new } } }), read: read)
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .alert("Novo repertório", isPresented: $naming) {
                TextField("Nome", text: $name)
                Button("Criar") {
                    let r = Repertoire(name: name.isEmpty ? "Repertório" : name)
                    change { $0.append(r) }
                    path = [r.id]
                }
                Button("Cancelar", role: .cancel) {}
            }
        }
        .presentationSizing(.page)
        .fullScreenCover(item: $reading) { ReaderView(reading: $0) }
        .alert("Algo deu errado", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
        .onAppear { attempt { all = try store.repertoires() } }
    }

    /// Um arquivo que não abriu não pode ser gravado por cima.
    private func change(_ edit: (inout [Repertoire]) -> Void) {
        attempt {
            var new = try store.repertoires()
            edit(&new)
            try store.save(new)
            all = new
        }
    }

    private func read(_ list: Repertoire, _ item: Repertoire.Item) {
        attempt {
            let found = list.items.compactMap { i in store.url(of: i).map { (i.id, $0) } }
            guard let at = found.firstIndex(where: { $0.0 == item.id }) else { return problem = "\"\(item.name)\" não está mais na biblioteca." }
            reading = try Reading(found.map(\.1), at: at, store: store)
        }
    }

    private func attempt(_ action: () throws -> Void) { do { try action() } catch { problem = error.localizedDescription } }
}

private struct RepertoireView: View {
    let store: ProjectStore
    @Binding var list: Repertoire
    let read: (Repertoire, Repertoire.Item) -> Void
    @State private var adding = false
    /// As que ainda existem, com o nome de agora.
    @State private var names: [UUID: String] = [:]
    @State private var name = ""

    var body: some View {
        List {
            Section { TextField("Nome", text: $name).onSubmit(rename) }
            Section {
                ForEach(Array(list.items.enumerated()), id: \.element.id) { i, item in
                    Button { read(list, item) } label: {
                        HStack(spacing: 14) {
                            Text("\(i + 1)").font(.system(.title3, design: .serif)).foregroundStyle(.secondary).frame(width: 30)
                            VStack(alignment: .leading) {
                                Text(names[item.id] ?? item.name).font(.system(.headline, design: .serif))
                                if names[item.id] == nil { Text("Não está mais na biblioteca").font(.caption).foregroundStyle(.red) }
                            }
                            Spacer()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { list.items.remove(atOffsets: $0) }
                .onMove { list.items.move(fromOffsets: $0, toOffset: $1) }
                Button("Acrescentar partituras", systemImage: "plus") { adding = true }
            } footer: { Text("Toque em uma para ler a partir dela. No fim de cada música, a próxima página já é a música seguinte.") }
        }
        .onDesk()
        .navigationTitle(list.name)
        .toolbar {
            ToolbarItem { EditButton() }
            ToolbarItem { Button("Ler do começo", systemImage: "book") { if let item = list.items.first(where: { names[$0.id] != nil }) { read(list, item) } }.labelStyle(.titleAndIcon).disabled(names.isEmpty) }
        }
        .sheet(isPresented: $adding) { ScorePicker(store: store, skip: Set(list.items.map(\.id))) { list.items += $0 } }
        .task(id: list.items) {
            names = await Task.detached { [store, items = list.items] in
                Dictionary(items.compactMap { i in store.url(of: i).map { (i.id, $0.deletingPathExtension().lastPathComponent) } }, uniquingKeysWith: { a, _ in a })
            }.value
        }
        .onAppear { name = list.name }
        .onDisappear(perform: rename)
    }

    private func rename() { if !name.isEmpty, name != list.name { list.name = name } }
}

/// Escolhe na ordem dos toques.
private struct ScorePicker: View {
    let store: ProjectStore
    let skip: Set<UUID>
    let done: ([Repertoire.Item]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ProjectStore.Entry]?
    @State private var chosen: [ProjectStore.Entry] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List(entries ?? []) { e in
                let place = chosen.firstIndex(of: e)
                Button { if let place { chosen.remove(at: place) } else { chosen.append(e) } } label: {
                    HStack(spacing: 14) {
                        Image(systemName: place.map { "\($0 + 1).circle.fill" } ?? "circle").font(.title3).foregroundStyle(place == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                        Text(e.name).font(.system(.headline, design: .serif))
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(place == nil ? [] : .isSelected)
            }
            .overlay { if entries == nil { ProgressView() } }
            .onDesk()
            .navigationTitle("Escolher partituras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Acrescentar") {
                        do {
                            done(try chosen.map { try store.item(for: $0.url) }.filter { !skip.contains($0.id) })
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .alert("Algo deu errado", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
        }
        .task {
            entries = await Task.detached { [store] in store.index().map(\.entry) }.value.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}
