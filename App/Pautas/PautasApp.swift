import PautasCore
import SwiftUI

@main
struct PautasApp: App {
    var body: some Scene {
        WindowGroup { LibraryView(store: ProjectStore(root: .documentsDirectory)) }
    }
}
