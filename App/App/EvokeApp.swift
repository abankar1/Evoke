import SwiftData
import SwiftUI
import TipKit

@main
struct EvokeApp: App {
    @Environment(\.scenePhase) private var scenePhase

    private let services: AppServices

    init() {
        #if DEBUG
        LabLog.record("process", "started pid=\(ProcessInfo.processInfo.processIdentifier)")
        #endif
        services = .shared
        if CommandLine.arguments.contains("-showTips") {
            try? Tips.resetDatastore()
            Tips.showAllTipsForTesting()
        } else if CommandLine.arguments.contains("-uiTesting") {
            Tips.hideAllTipsForTesting()
        }
        try? Tips.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services.store)
                .environment(services.settings)
                .environment(services.coordinator)
                .environment(services.timers)
                .environment(services.backups)
        }
        .modelContainer(services.container)
        .onChange(of: scenePhase) { _, phase in
            #if DEBUG
            // A launch with no "scene active" after it means iOS started the app in the background.
            LabLog.record("scene", "\(phase)")
            #endif
            if phase == .active {
                services.timers.sync()
                services.coordinator.requestReplan()
                services.backUpIfDue()
            }
        }
        .backgroundTask(.appRefresh(AlertCoordinator.refreshTaskIdentifier)) {
            await MainActor.run { AppServices.shared.coordinator.requestReplan() }
            await AppServices.shared.coordinator.settle()
            await MainActor.run { AppServices.shared.backUpIfDue() }
        }
    }
}
