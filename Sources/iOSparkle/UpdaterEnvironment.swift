import Combine
import Darwin
import Foundation
#if canImport(UIKit)
import UIKit
#endif

extension IOSparkleUpdater {
    struct Environment {
        typealias Fetcher = @MainActor (URLRequest) async throws -> (Data, URLResponse)

        var clock: Clock
        var fetcher: Fetcher
        var urlOpener: @MainActor (URL) async -> Bool
        var sceneLifecycle: SceneLifecycle
        var bundleInfo: BundleInfo
        var runtimeEnvironment: RuntimeEnvironment
        var dismissedStore: DismissedStore
        var exitProcess: @MainActor (Int32) -> Void

        @MainActor
        static func live(requestTimeout: TimeInterval) -> Self {
            let session = makeFeedSession(requestTimeout: requestTimeout)
            return Self(
                clock: .continuous,
                fetcher: { try await session.data(for: $0) },
                urlOpener: { url in
                    #if canImport(UIKit)
                    await UIApplication.shared.open(url)
                    #else
                    false
                    #endif
                },
                sceneLifecycle: .live,
                bundleInfo: .init(bundle: .main),
                runtimeEnvironment: .current,
                dismissedStore: .userDefaults(.standard),
                exitProcess: { Darwin.exit($0) }
            )
        }

        static func makeFeedSession(requestTimeout: TimeInterval) -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.timeoutIntervalForRequest = requestTimeout
            return URLSession(configuration: configuration)
        }

        struct Clock {
            var now: @MainActor () -> ContinuousClock.Instant
            var sleepUntil: @MainActor (ContinuousClock.Instant) async throws -> Void

            static var continuous: Self {
                let clock = ContinuousClock()
                return Self(now: { clock.now }, sleepUntil: { try await clock.sleep(until: $0, tolerance: .zero) })
            }
        }

        struct SceneLifecycle {
            enum Event {
                case activated
                case deactivated
                case enteredBackground
            }

            var observe: @MainActor (@escaping @MainActor (Event) -> Void) -> AnyCancellable
            var saveRestorationActivities: @MainActor () -> Void

            static var live: Self {
                Self(
                    observe: { receive in
                        #if canImport(UIKit)
                        let center = NotificationCenter.default
                        let events: [(Notification.Name, Event)] = [
                            (UIScene.didActivateNotification, .activated),
                            (UIScene.willDeactivateNotification, .deactivated),
                            (UIScene.didEnterBackgroundNotification, .enteredBackground),
                        ]
                        let observers = events.map { name, event in
                            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                                MainActor.assumeIsolated { receive(event) }
                            }
                        }
                        return removal(of: observers, from: center)
                        #else
                        return AnyCancellable {}
                        #endif
                    },
                    saveRestorationActivities: {
                        #if canImport(UIKit)
                        for session in UIApplication.shared.openSessions {
                            session.stateRestorationActivity = session.scene?.userActivity
                        }
                        #endif
                    }
                )
            }

            private static func removal(of observers: [NSObjectProtocol], from center: NotificationCenter) -> AnyCancellable {
                AnyCancellable { observers.forEach(center.removeObserver) }
            }
        }

        struct BundleInfo {
            var id: String?
            var version: String?
            var build: Int?

            init(id: String?, version: String?, build: Int?) {
                self.id = id
                self.version = version
                self.build = build
            }

            init(bundle: Bundle) {
                id = bundle.bundleIdentifier
                version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                build = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)
            }
        }

        struct RuntimeEnvironment {
            var isDebugBuild: Bool
            var isSimulator: Bool
            var isRunningTests: Bool
            var operatingSystemVersion: OperatingSystemVersion

            static var current: Self {
                let process = ProcessInfo.processInfo
                #if DEBUG
                let isDebugBuild = true
                #else
                let isDebugBuild = false
                #endif
                #if targetEnvironment(simulator)
                let isSimulator = true
                #else
                let isSimulator = false
                #endif
                return Self(
                    isDebugBuild: isDebugBuild,
                    isSimulator: isSimulator,
                    isRunningTests: detectsTests(environment: process.environment, hasXCTestCase: NSClassFromString("XCTestCase") != nil),
                    operatingSystemVersion: process.operatingSystemVersion
                )
            }

            static func detectsTests(environment: [String: String], hasXCTestCase: Bool) -> Bool {
                environment["XCTestConfigurationFilePath"] != nil || hasXCTestCase
            }
        }

        struct DismissedStore {
            var read: @MainActor (String) -> Int?
            var write: @MainActor (Int?, String) -> Void

            @MainActor
            static func userDefaults(_ defaults: UserDefaults) -> Self {
                Self(
                    read: { defaults.object(forKey: $0) as? Int },
                    write: { build, key in
                        if let build {
                            defaults.set(build, forKey: key)
                        } else {
                            defaults.removeObject(forKey: key)
                        }
                    }
                )
            }
        }
    }
}
