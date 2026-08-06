import SwiftUI

@main
struct FerienUndEssenApp: App {
    @State private var location = LocationService()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(location)
                .preferredColorScheme(.dark)
                .tint(Theme.akzent)
        }
    }
}
