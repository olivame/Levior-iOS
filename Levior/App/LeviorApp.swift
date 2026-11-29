import SwiftUI

@main
struct LeviorApp: App {
    @StateObject private var viewModel = MapViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainMapScreen(viewModel: viewModel)
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "gpx" {
                        viewModel.importGpxFile(from: url)
                        viewModel.showRouteSheet = true
                    }
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        viewModel.checkClipboardOnForeground()
                    }
                }
        }
    }
}
