
import SwiftUI

@main
struct AlvrIOSApp: App {
    @StateObject private var settings = AlvrSettings()
    @StateObject private var controller = AlvrClientController()

    var body: some Scene {
        WindowGroup {
            ContentView(settings: settings, controller: controller)
                .onAppear {
                    controller.applySettings(settings)
                }
        }
    }
}
