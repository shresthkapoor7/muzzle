import AppKit
import Combine

@MainActor
final class StatusItemController: NSObject {
    private let blocker: BlockerController
    private let isDebugMode: Bool
    private let onManage: () -> Void
    private let onEndSession: () -> Void
    private let onBypass: () -> Void
    private let onRequestBypass: () -> Void
    private let onRedeemBypass: () -> Void
    private let onRetrySystemUpdate: () -> Void
    private let onAskMuse: () -> Void
    private let onQuit: () -> Void
    private let onCheckForUpdates: () -> Void
    private let onControlClick: () -> Void
    private let controlClickEnabled: () -> Bool
    private let statusItem: NSStatusItem
    private lazy var menuActivation = StatusMenuActivation(
        isEnabled: controlClickEnabled, activate: onControlClick
    )
    private var blockerObservation: AnyCancellable?

    init(
        blocker: BlockerController,
        isDebugMode: Bool,
        onManage: @escaping () -> Void,
        onEndSession: @escaping () -> Void,
        onBypass: @escaping () -> Void,
        onRequestBypass: @escaping () -> Void,
        onRedeemBypass: @escaping () -> Void,
        onRetrySystemUpdate: @escaping () -> Void,
        onAskMuse: @escaping () -> Void,
        onQuit: @escaping () -> Void,
        onCheckForUpdates: @escaping () -> Void,
        controlClickEnabled: @escaping () -> Bool = { false },
        onControlClick: @escaping () -> Void = {}
    ) {
        self.blocker = blocker
        self.isDebugMode = isDebugMode
        self.onManage = onManage
        self.onEndSession = onEndSession
        self.onBypass = onBypass
        self.onRequestBypass = onRequestBypass
        self.onRedeemBypass = onRedeemBypass
        self.onRetrySystemUpdate = onRetrySystemUpdate
        self.onAskMuse = onAskMuse
        self.onQuit = onQuit
        self.onCheckForUpdates = onCheckForUpdates
        self.controlClickEnabled = controlClickEnabled
        self.onControlClick = onControlClick
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        // Keep the user's menu-bar placement across launches, separately for debug builds.
        statusItem.autosaveName = isDebugMode ? "MuzzleDebugStatusItem" : "MuzzleStatusItem"
        updateStatusButton()
        statusItem.menu = makeMenu()
        observeBlocker()
    }

    private func observeBlocker() {
        blockerObservation = blocker.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.updateStatusButton()
                self?.statusItem.menu = self?.makeMenu()
            }
        }
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }

        let isBlocking = blocker.isProtectionEnforced
        let isBypassCountdown = blocker.isBypassActive && blocker.bypassSessionStartDate != nil
        button.image = MuzzleIcon.statusImage(
            isActive: isBlocking || isBypassCountdown,
            fillFraction: isBypassCountdown ? blocker.bypassProgress : 1
        )
        button.image?.accessibilityDescription = isBlocking
            ? "Muzzle is active"
            : blocker.isBypassActive ? "Muzzle bypass is active" : "Muzzle is inactive"
        button.image?.isTemplate = true
        button.imagePosition = .imageOnly
        button.title = ""
        button.toolTip = isBlocking ? "Muzzle: active" : blocker.isBypassActive ? "Muzzle: bypass active" : "Muzzle: inactive"
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = menuActivation
        let presentation = StatusMenuPresentation(usesPrivilegedService: blocker.usesPrivilegedService,
                                                  serviceConnected: blocker.serviceConnected, canQuit: blocker.canQuit,
                                                  approver: blocker.sessionApprover, isDebugMode: isDebugMode)

        let title = NSMenuItem(title: isDebugMode ? "Muzzle (Debug Mode)" : "Muzzle", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let status = NSMenuItem(title: blocker.statusMessage, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if let date = blocker.bypassRenewalDate {
            let renewal = NSMenuItem(title: "Bypasses renew \(date.formatted(date: .abbreviated, time: .shortened))", action: nil, keyEquivalent: "")
            renewal.isEnabled = false
            menu.addItem(renewal)
        }
        menu.addItem(.separator())

        let manageTitle = blocker.blockedDomains.isEmpty ? "Start blocking…" : "Manage protected websites…"
        menu.addItem(makeItem(manageTitle, action: #selector(manage)))
        if blocker.canRetrySystemUpdate {
            menu.addItem(.separator())
            menu.addItem(makeItem(blocker.usesPrivilegedService ? "Retry service update…" : "Retry macOS permission…", action: #selector(retrySystemUpdate)))
        }
        if presentation.showsQuit {
            menu.addItem(.separator())
            menu.addItem(makeItem("Quit Muzzle", action: #selector(quit)))
        } else {
            if presentation.showsMuseHelp {
                menu.addItem(.separator())
                menu.addItem(makeItem("Ask Muse for access…", action: #selector(askMuse)))
            }
            if presentation.showsPokeCodes {
                menu.addItem(.separator())
                menu.addItem(makeItem("Request extra bypass from Poke…", action: #selector(requestBypass)))
                menu.addItem(makeItem("Enter bypass approval code…", action: #selector(redeemBypass)))
            }
            if blocker.canStartBypass {
                menu.addItem(.separator())
                menu.addItem(makeItem("Bypass… (\(blocker.remainingBypasses) left)", action: #selector(bypass)))
            }
            if isDebugMode || (presentation.showsPokeCodes && !blocker.isTimedSession) {
                menu.addItem(.separator())
                let endSessionTitle = isDebugMode ? "End protection" : "End protection with key…"
                menu.addItem(makeItem(endSessionTitle, action: #selector(endSession)))
            }
        }

        menu.addItem(.separator())
        if let title = presentation.serviceStatusTitle {
            let serviceStatus = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            serviceStatus.isEnabled = false
            menu.addItem(serviceStatus)
        }
        menu.addItem(makeItem("Check for Updates…", action: #selector(checkForUpdates)))
        return menu
    }

    private func makeItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func manage() { onManage() }
    @objc private func endSession() { onEndSession() }
    @objc private func bypass() { onBypass() }
    @objc private func requestBypass() { onRequestBypass() }
    @objc private func redeemBypass() { onRedeemBypass() }
    @objc private func retrySystemUpdate() { onRetrySystemUpdate() }
    @objc private func askMuse() { onAskMuse() }
    @objc private func quit() { onQuit() }
    @objc private func checkForUpdates() { onCheckForUpdates() }
}
