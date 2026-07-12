import SwiftUI

@main
struct FolderFlowApp: App {
    var body: some Scene {
        WindowGroup("FolderFlow") {
            ContentView()
                .frame(minWidth: 900, minHeight: 620)
                .background(WindowConfigurationView())
        }
        .defaultSize(width: 1040, height: 700)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
