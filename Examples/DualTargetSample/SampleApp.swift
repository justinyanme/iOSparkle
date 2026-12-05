import Foundation
import SwiftUI

#if IOSPARKLE_ENABLED
import iOSparkle
#endif

@main
@MainActor
struct SampleApp: App {
    #if IOSPARKLE_ENABLED
    @StateObject private var updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/dual-sample-dev/")!
    )
    #endif

    var body: some Scene {
        WindowGroup {
            #if IOSPARKLE_ENABLED
            settings.iOSparkleUpdater(updater)
            #else
            settings
            #endif
        }
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section("Installed Build") {
                    LabeledContent(
                        "Version",
                        value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
                    )
                    LabeledContent(
                        "Build",
                        value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
                    )
                }
                #if IOSPARKLE_ENABLED
                IOSparkleDebugSection(updater: updater)
                #endif
            }
            .navigationTitle("Settings")
        }
    }
}
