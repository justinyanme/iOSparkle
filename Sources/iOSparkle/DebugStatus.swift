enum DebugStatus: Equatable {
    case checking, updateAvailable, upToDate, incompatibleOS(minimumVersion: String), simulator
    case unavailable(notYetLoaded: Bool)

    enum Action: Equatable {
        case check, install(Strings.Key), progress, disabled
    }

    init(_ state: IOSparkleUpdater.State) {
        switch state {
        case .idle: self = .unavailable(notYetLoaded: true)
        case .checking: self = .checking
        case .updateAvailable(_, .installable): self = .updateAvailable
        case .upToDate(.some, .installable): self = .upToDate
        case .updateAvailable(_, .incompatibleOS(let minimum)), .upToDate(_, .incompatibleOS(let minimum)):
            self = .incompatibleOS(minimumVersion: minimum)
        case .updateAvailable(_, .simulatorUnsupported), .upToDate(_, .simulatorUnsupported): self = .simulator
        case .unavailable, .upToDate(nil, .installable): self = .unavailable(notYetLoaded: false)
        }
    }

    var title: Strings.Key {
        switch self {
        case .checking: .checking
        case .updateAvailable: .updateAvailable
        case .upToDate: .upToDate
        case .incompatibleOS: .incompatibleOS
        case .simulator: .simulator
        case .unavailable: .unavailable
        }
    }

    var action: Action {
        switch self {
        case .checking: .progress
        case .updateAvailable: .install(.update)
        case .upToDate: .install(.reinstall)
        case .incompatibleOS, .simulator: .disabled
        case .unavailable: .check
        }
    }

    func detail(in strings: Strings) -> String {
        switch self {
        case .checking: strings[.checkingDescription]
        case .updateAvailable: strings[.updateDescription]
        case .upToDate: strings[.upToDateDescription]
        case let .incompatibleOS(minimumVersion): strings.requiresOS(minimumVersion)
        case .simulator: strings[.simulatorDescription]
        case let .unavailable(notYetLoaded): strings[notYetLoaded ? .idleDescription : .unavailableDescription]
        }
    }
}
