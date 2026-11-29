import SwiftUI

@main
struct LeviorApp: App {
    @StateObject private var viewModel = MapViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainMapScreen(viewModel: viewModel)
                .onOpenURL { url in
                    LeviorUrlRouter.handle(url, viewModel: viewModel)
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        viewModel.checkClipboardOnForeground()
                    }
                }
        }
    }
}
