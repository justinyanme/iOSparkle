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
        static func live(requestTimeout: TimeInterval, windowScenesOnly: Bool) -> Self {
            let session = makeFeedSession(requestTimeout: requestTimeout)
            let redirectDelegate = FeedRedirectDelegate()
            return Self(
                clock: .continuous,
                fetcher: { try await session.data(for: $0, delegate: redirectDelegate) },
                urlOpener: { url in
                    #if canImport(UIKit)
                    await UIApplication.shared.open(url)
                    #else
                    false
                    #endif
                },
                sceneLifecycle: .live(windowScenesOnly: windowScenesOnly),
                bundleInfo: .init(bundle: .main),
                runtimeEnvironment: .current,
                dismissedStore: .userDefaults(.standard),
                exitProcess: { Darwin.exit($0) }
            )
        }

        @MainActor
        static func preview(bundleId: String, version: String, build: Int, dismissedBuild: Int?) -> Self {
            var dismissedBuild = dismissedBuild
            return Self(
                clock: .continuous,
                fetcher: { _ in throw URLError(.cancelled) },
                urlOpener: { _ in false },
                sceneLifecycle: .init(
                    observe: { _ in AnyCancellable {} },
                    hasActiveWindowScene: { false },
                    saveRestorationActivities: {}
                ),
                bundleInfo: .init(id: bundleId, version: version, build: build),
                runtimeEnvironment: .current,
                dismissedStore: .init(read: { _ in dismissedBuild }, write: { build, _ in dismissedBuild = build }),
                exitProcess: { _ in }
            )
        }

        static func makeFeedSession(requestTimeout: TimeInterval) -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.timeoutIntervalForRequest = requestTimeout
            return URLSession(configuration: configuration)
        }

        final class FeedRedirectDelegate: NSObject, URLSessionTaskDelegate {
            func urlSession(
                _ session: URLSession,
                task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping @Sendable (URLRequest?) -> Void
            ) {
                guard let url = request.url, IOSparkleUpdater.isHTTPS(url) else {
                    completionHandler(nil)
                    return
                }
                completionHandler(request)
            }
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
            enum Event: Equatable, Sendable {
                case activated
                case deactivated
                case enteredBackground
            }

            var observe: @MainActor (@escaping @MainActor (Event) -> Void) -> AnyCancellable
            var hasActiveWindowScene: @MainActor () -> Bool
            var saveRestorationActivities: @MainActor () -> Void

            static func live(windowScenesOnly: Bool) -> Self {
                Self(
                    observe: { receive in
                        #if canImport(UIKit)
                        observeNotifications(
                            center: .default,
                            names: [
                                (UIScene.didActivateNotification, .activated),
                                (UIScene.willDeactivateNotification, .deactivated),
                                (UIScene.didEnterBackgroundNotification, .enteredBackground),
                            ],
                            windowScenesOnly: windowScenesOnly,
                            isWindowScene: { $0 is UIWindowScene },
                            otherActiveSceneExists: { activeSceneExists(windowScenesOnly: windowScenesOnly, excluding: $0) },
                            receive: receive
                        )
                        #else
                        AnyCancellable {}
                        #endif
                    },
                    hasActiveWindowScene: {
                        #if canImport(UIKit)
                        activeSceneExists(windowScenesOnly: windowScenesOnly)
                        #else
                        false
                        #endif
                    },
                    saveRestorationActivities: {
                        #if canImport(UIKit)
                        for session in UIApplication.shared.openSessions {
                            saveRestorationActivity(
                                from: session.scene,
                                delegateActivity: { $0.delegate?.stateRestorationActivity?(for: $0) },
                                userActivity: \.userActivity,
                                save: { session.stateRestorationActivity = $0 }
                            )
                        }
                        #endif
                    }
                )
            }

            static func observeNotifications<Scene: AnyObject & Sendable>(
                center: NotificationCenter,
                names: [(Notification.Name, Event)],
                windowScenesOnly: Bool,
                isWindowScene: @escaping @MainActor (Scene) -> Bool,
                otherActiveSceneExists: @escaping @MainActor (Scene) -> Bool,
                receive: @escaping @MainActor (Event) -> Void
            ) -> AnyCancellable {
                let observers = names.map { name, event in
                    center.addObserver(forName: name, object: nil, queue: .main) { notification in
                        guard let scene = notification.object as? Scene else { return }
                        MainActor.assumeIsolated {
                            guard !windowScenesOnly || isWindowScene(scene) else { return }
                            // willDeactivate can arrive before activationState changes.
                            if event == .activated || !otherActiveSceneExists(scene) {
                                receive(event)
                            }
                        }
                    }
                }
                return removal(of: observers, from: center)
            }

            static func saveRestorationActivity<Scene>(
                from scene: Scene?,
                delegateActivity: (Scene) -> NSUserActivity?,
                userActivity: (Scene) -> NSUserActivity?,
                save: (NSUserActivity) -> Void
            ) {
                guard let scene, let activity = delegateActivity(scene) ?? userActivity(scene) else { return }
                save(activity)
            }

            #if canImport(UIKit)
            @MainActor
            private static func activeSceneExists(windowScenesOnly: Bool, excluding leavingScene: UIScene? = nil) -> Bool {
                UIApplication.shared.connectedScenes.contains { scene in
                    scene !== leavingScene && scene.activationState == .foregroundActive
                        && (!windowScenesOnly || scene is UIWindowScene)
                }
            }
            #endif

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
            var isRunningTests: @MainActor () -> Bool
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
                    isRunningTests: {
                        detectsTests(environment: ProcessInfo.processInfo.environment) { NSClassFromString($0) != nil }
                    },
                    operatingSystemVersion: process.operatingSystemVersion
                )
            }

            static func detectsTests(environment: [String: String], classExists: (String) -> Bool) -> Bool {
                environment["XCTestConfigurationFilePath"] != nil
                    || environment["XCTestSessionIdentifier"] != nil
                    || environment["XCTestBundlePath"] != nil
                    || environment["DYLD_INSERT_LIBRARIES"]?.contains("XCT") == true
                    || classExists("XCTestCase")
                    || classExists("XCTAutomationSession")
                    || classExists("XCTTargetBootstrap")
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
