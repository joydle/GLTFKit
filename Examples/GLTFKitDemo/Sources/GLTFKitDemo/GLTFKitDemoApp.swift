import DemoUI
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct GLTFKitDemoApp: App {
    init() {
        #if os(macOS)
        // Launched by `swift run` there is no app bundle: make it a regular, frontmost app.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
        #endif
    }

    var body: some Scene {
        WindowGroup("GLTFKit") {
            DemoView()
                #if os(macOS)
                .frame(minWidth: 820, minHeight: 520)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 800)
        .windowToolbarStyle(.unified)
        #endif
    }
}
