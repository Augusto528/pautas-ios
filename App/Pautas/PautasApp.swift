import PautasCore
import SwiftUI

@main
struct PautasApp: App {
    var body: some Scene {
        WindowGroup {
            // Aqui e não no init: antes de o app subir, o sistema perderia a cor de destaque.
            let _ = Style.apply()
            LibraryView(store: ProjectStore(root: .documentsDirectory)).tint(Color("AccentColor"))
        }
    }
}
