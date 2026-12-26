import SwiftUI

@main
struct HudGolfWorldApp: App {
    var body: some Scene {
        WindowGroup {
            HoleView()
                .preferredColorScheme(.light)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}
