import SwiftUI

@main
struct iCloudGUIApp: App {
    @AppStorage(Updates.autoCheckKey) private var checkUpdatesAtLaunch = false

    init() {
        if CommandLine.arguments.contains("--self-check") { SelfCheck.run() }
        if CommandLine.arguments.contains("--probe") { Probe.run() }
        if CommandLine.arguments.contains("--status") { Probe.status() }
        if CommandLine.arguments.contains("--power") { Probe.power() }
        if CommandLine.arguments.contains("--albums") { Probe.albums() }
        if CommandLine.arguments.contains("--hidden") { Probe.hidden() }
        if CommandLine.arguments.contains("--extras") { Probe.extras() }
        if CommandLine.arguments.contains("--size") { Probe.size() }
        if CommandLine.arguments.contains("--tags") { Probe.tags() }
        if CommandLine.arguments.contains("--bench") { Probe.bench() }
        if CommandLine.arguments.contains("--updates") { Updates.probe() }
        Log.armLifecycle()
        Shot.arm()
    }

    var body: some Scene {
        WindowGroup("iCloud GUI") {
            ContentView()
                .task { Updates.checkIfDue() }
        }
        // Comfortably above ContentView's 1240pt minimum, which is itself set by what
        // the toolbar needs: narrower than that and SwiftUI folds trailing items into
        // the "»" overflow menu, Download first. This is the size the window opens at
        // the first time; after that macOS restores whatever the user left.
        .defaultSize(width: 1340, height: 840)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About iCloud GUI") { About.show() }
                // The one place the app touches the network: when clicked, or weekly at
                // launch if this toggle is on (off by default) -- see Updates.swift.
                Button("Check for Updates…") { Updates.check() }
                Toggle("Check for Updates Automatically", isOn: $checkUpdatesAtLaunch)
            }
            // Replaces the default Help item so the guide is where people look for it.
            CommandGroup(replacing: .help) {
                Button("iCloud GUI Guide") {
                    NotificationCenter.default.post(name: .showGuide, object: nil)
                }
                .keyboardShortcut("?", modifiers: .command)
            }
        }
    }
}
