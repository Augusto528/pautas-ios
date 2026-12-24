import PautasCore
import SwiftUI

@main
struct PautasApp: App {
    init() { Style.apply() }

    var body: some Scene {
        WindowGroup { LibraryView(store: ProjectStore(root: .documentsDirectory)) }
    }
}
