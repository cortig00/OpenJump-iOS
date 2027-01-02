#if os(iOS)
import SwiftUI
import OpenJumpCore

@main
@MainActor
struct OpenJumpAppleApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-openjump-ui-test") {
                ProductUITestRoot(arguments: ProcessInfo.processInfo.arguments)
            } else {
                AppShell()
            }
            #else
            AppShell()
            #endif
        }
    }
}
#endif
