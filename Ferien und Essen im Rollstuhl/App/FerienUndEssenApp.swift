import SwiftUI

@main
struct FerienUndEssenApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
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
