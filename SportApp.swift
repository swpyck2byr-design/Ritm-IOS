import SwiftUI

@main
struct SportApp: App {
    @State private var incomingURL: URL? = nil

    var body: some Scene {
        WindowGroup {
            MainTabView(incomingDeepLink: $incomingURL)
                .onOpenURL { url in
                    incomingURL = url
                }
        }
    }
}
