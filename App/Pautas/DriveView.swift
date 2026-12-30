import AuthenticationServices
import SwiftUI

struct DriveView: View {
    @Bindable var drive: DriveSync
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var web
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if drive.connected {
                    Section {
                        Button("Sincronizar agora", systemImage: "arrow.triangle.2.circlepath") { Task { await drive.sync() } }.disabled(drive.busy)
                        if drive.busy { ProgressView("Sincronizando…") } else if !drive.report.isEmpty { Text(drive.report).font(.callout).foregroundStyle(.secondary) }
                    } footer: {
                        Text("Também acontece sozinha quando você abre o Pautas. As partituras ficam na pasta Pautas do seu Drive. Apagar em um aparelho não apaga nos outros. Se a mesma música mudar em dois, ficam as duas. Repertórios e anotações à mão não vão para o Drive: use o Backup completo.")
                    }
                    Section { Button("Sair desta conta", role: .destructive, action: drive.disconnect).disabled(drive.busy) }
                } else {
                    Section {
                        TextField("ID do cliente", text: $drive.client, prompt: Text("….apps.googleusercontent.com")).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button("Entrar no Google", systemImage: "person.badge.key", action: enter).disabled(!drive.validClient)
                    } header: { Text("Conta") } footer: {
                        Text("O ID é criado uma vez só, de graça, no Google Cloud:")
                    }
                    Section("Como criar o ID") {
                        step(1, "Em console.cloud.google.com, crie um projeto e ative a Google Drive API.")
                        step(2, "Na tela de consentimento, escolha Externo e publique o app em produção. Em teste, a entrada vence a cada 7 dias.")
                        step(3, "Em Credenciais, crie um ID do cliente OAuth do tipo iOS, com o ID do pacote app.pautas.ipad.")
                        step(4, "Copie o ID do cliente e cole aqui em cima.")
                    }
                }
            }
            .onDesk()
            .navigationTitle("Google Drive")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
            .alert("Não foi possível entrar", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.system(.headline, design: .serif)).foregroundStyle(.secondary)
            Text(text).font(.callout).textSelection(.enabled)
        }
    }

    private func enter() {
        Task {
            do {
                try await drive.finishLogin(web.authenticate(using: drive.loginURL(), callbackURLScheme: drive.scheme))
                await drive.sync()
            } catch ASWebAuthenticationSessionError.canceledLogin {} catch { problem = error.localizedDescription }
        }
    }
}
