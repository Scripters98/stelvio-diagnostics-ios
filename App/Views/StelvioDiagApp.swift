import SwiftUI

@main
struct StelvioDiagApp: App {
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
                .environment(\.locale, Locale(identifier: "it_IT"))
        }
    }
}
