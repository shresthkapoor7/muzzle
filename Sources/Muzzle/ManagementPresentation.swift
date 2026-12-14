import MuzzleService

/// Presentation state independent of AppKit's window server, also usable in CI.
struct PokeKeyDisclosureState {
    private var userChoice: Bool?

    func isExpanded(isConfigured: Bool) -> Bool {
        userChoice ?? !isConfigured
    }

    mutating func setExpanded(_ expanded: Bool) {
        userChoice = expanded
    }

    mutating func toggle(isConfigured: Bool) {
        userChoice = !isExpanded(isConfigured: isConfigured)
    }

    mutating func configurationChanged(isConfigured: Bool) {
        userChoice = !isConfigured
    }
}

struct StatusMenuPresentation {
    let showsMuseHelp: Bool
    let showsPokeCodes: Bool
    let showsQuit: Bool
    let serviceStatusTitle: String?

    init(usesPrivilegedService: Bool, serviceConnected: Bool, canQuit: Bool,
         approver: Approver = .poke, isDebugMode: Bool = false) {
        showsQuit = canQuit
        showsMuseHelp = !canQuit && !isDebugMode && approver == .muse
        showsPokeCodes = !canQuit && !isDebugMode && approver == .poke
        serviceStatusTitle = usesPrivilegedService
            ? (serviceConnected ? "Blocking service: running" : "Blocking service: unavailable")
            : nil
    }
}
