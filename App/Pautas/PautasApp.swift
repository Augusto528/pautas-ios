import PautasCore
import SwiftUI

@main
struct PautasApp: App {
    var body: some Scene {
        WindowGroup {
            // Aqui e não no init: antes de o app subir, o sistema perderia a cor de destaque.
            let _ = Style.apply()
            LibraryView(store: ProjectStore(root: .documentsDirectory)).tint(Color("AccentColor"))
                #if DEBUG
                    // A aparência pedida pelo teste de interface não chega ao simulador.
                    .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-escuro") ? .dark : nil)
                #endif
        }
    }
}
