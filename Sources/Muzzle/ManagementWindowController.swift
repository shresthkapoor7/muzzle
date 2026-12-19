import AppKit
import SwiftUI
import MuzzleService

@MainActor
final class ManagementWindowController: NSWindowController {
    init(
        blocker: BlockerController,
        isDebugMode: Bool,
        pokeAPIKeyStore: PokeAPIKeyStore,
        onProtectionStarted: @escaping () -> Void,
        onTestPoke: @escaping (@escaping (Result<Void, Error>) -> Void) -> Void,
        onRetrySystemUpdate: @escaping () -> Void,
        onInstallService: @escaping () -> Void
    ) {
        let rootView = ManagementView(
            blocker: blocker,
            isDebugMode: isDebugMode,
            pokeAPIKeyStore: pokeAPIKeyStore,
            onProtectionStarted: onProtectionStarted,
            onTestPoke: onTestPoke,
            onRetrySystemUpdate: onRetrySystemUpdate,
            onInstallService: onInstallService
        )
        let hostingController = ManagementHostingController(rootView: rootView)
        // Window size is user-controlled; changing form content must not resize it.
        hostingController.sizingOptions = []
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Muzzle"
        window.setContentSize(NSSize(width: 560, height: 720))
        window.minSize = NSSize(width: 500, height: 600)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("Muzzle windows are created in code.")
    }
}

/// Keep text editing and keyboard focus, without AppKit's colored outer focus ring.
private final class ManagementHostingController<Content: View>: NSHostingController<Content> {
    override func viewDidLayout() {
        super.viewDidLayout()
        removeTextFieldFocusRings(in: view)
    }

    private func removeTextFieldFocusRings(in view: NSView) {
        if let field = view as? NSTextField { field.focusRingType = .none }
        for child in view.subviews { removeTextFieldFocusRings(in: child) }
    }
}

private struct ManagementView: View {
    @ObservedObject var blocker: BlockerController
    let isDebugMode: Bool
    @ObservedObject var pokeAPIKeyStore: PokeAPIKeyStore
    let onProtectionStarted: () -> Void
    let onTestPoke: (@escaping (Result<Void, Error>) -> Void) -> Void
    let onRetrySystemUpdate: () -> Void
    let onInstallService: () -> Void
    @AppStorage(ApproverPreference.key) private var approverPreference = ApproverPreference.poke
    @StateObject private var savedWebsites = SavedWebsites()
    @State private var savedWebsiteInput = ""
    @State private var savedWebsitesExpanded = false
    @AppStorage(BypassWarningController.soundPreference) private var bypassWarningSound = false
    @State private var domainInput = ""
    @State private var blockMode = BlockMode.timed
    @State private var timedMinutesInput = "30"
    @State private var allowedBypasses = 1
    @State private var pokeAPIKeyInput = ""
    @State private var pokeAPIKeyError: String?
    @State private var startRequirement: String?
    @State private var isTestingPoke = false
    @State private var didSendPokeTest = false
    @State private var pokeKeyDisclosure = PokeKeyDisclosureState()
    @FocusState private var isWebsiteFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if blocker.usesPrivilegedService && !blocker.serviceConnected {
                        serviceSetupPanel
                    }
                    if !isDebugMode {
                        pokeAPIKeyPanel
                        MuseSettingsView(blocker: blocker, preference: $approverPreference)
                    }
                    ActivationSettingsView()
                    savedWebsitesPanel
                    setupPanel
                    blockedList
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Play a sound with the 2-minute bypass reminder", isOn: $bypassWarningSound)
                    .font(.system(size: 12))
                footer
            }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 24)
        }
        .background(ManagementBackground())
        .frame(minWidth: 460, minHeight: 460)
        .defaultFocus($isWebsiteFocused, true)
        .onAppear {
            // Wait for the hosting window to attach before choosing its first field.
            DispatchQueue.main.async { isWebsiteFocused = true }
        }
        .alert(
            "Couldn’t update website blocking",
            isPresented: Binding(
                get: { blocker.lastErrorMessage != nil },
                set: { if !$0 { blocker.clearError() } }
            )
        ) {
            if blocker.canRetrySystemUpdate {
                Button("Try Again") { onRetrySystemUpdate() }
            }
            Button("OK", role: .cancel) { blocker.clearError() }
        } message: {
            Text(blocker.lastErrorMessage ?? "Unknown error")
        }
        .alert(
            "Finish setup to start an untimed lock",
            isPresented: Binding(
                get: { startRequirement != nil },
                set: { if !$0 { startRequirement = nil } }
            )
        ) {
            Button("OK", role: .cancel) { startRequirement = nil }
        } message: {
            Text(startRequirement ?? "")
        }
        .alert(
            "Couldn’t update Poke API key",
            isPresented: Binding(
                get: { pokeAPIKeyError != nil },
                set: { if !$0 { pokeAPIKeyError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { pokeAPIKeyError = nil }
        } message: {
            Text(pokeAPIKeyError ?? "Unknown error")
        }
    }

    private var savedWebsitesPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsPanelHeader(title: "Saved websites", isExpanded: savedWebsitesExpanded,
                                toggle: { savedWebsitesExpanded.toggle() }) {
                Text("\(savedWebsites.domains.count) saved").foregroundStyle(.secondary)
            }
            if savedWebsitesExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Included every time you start protection, manually or with a shortcut. Changes here apply to future sessions.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        TextField("example.com", text: $savedWebsiteInput)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Website to save")
                            .onSubmit(saveWebsite)
                        Button("Save", action: saveWebsite)
                            .disabled(savedWebsiteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    ForEach(savedWebsites.domains, id: \.self) { domain in
                        HStack {
                            Text(domain)
                            Spacer()
                            Button("Remove") { savedWebsites.remove(domain) }
                                .accessibilityLabel("Remove \(domain) from saved websites")
                        }
                    }
                    Text("Saved locally on this Mac.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .managementCard()
    }

    private func saveWebsite() {
        do {
            try savedWebsites.add(savedWebsiteInput)
            savedWebsiteInput = ""
        } catch { blocker.present(error: error) }
    }

    private var pokeAPIKeyPanel: some View {
        let expanded = pokeKeyDisclosure.isExpanded(isConfigured: pokeAPIKeyStore.isConfigured)
        return VStack(alignment: .leading, spacing: 12) {
            SettingsPanelHeader(title: "Poke API key", isExpanded: expanded, toggle: {
                pokeKeyDisclosure.toggle(isConfigured: pokeAPIKeyStore.isConfigured)
            }) {
                Label(
                    pokeAPIKeyStore.isConfigured ? "Saved in Keychain" : approverPreference == .muse ? "Not used while Muse decides" : "Required for untimed locks",
                    systemImage: pokeAPIKeyStore.isConfigured ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .foregroundStyle(pokeAPIKeyStore.isConfigured ? .green : .orange)
            }

            if expanded {
                pokeAPIKeyControls
            }
        }
        .onChange(of: pokeAPIKeyStore.isConfigured) { configured in
            pokeKeyDisclosure.configurationChanged(isConfigured: configured)
        }
        .padding(16)
        .managementCard()
    }

    private var pokeAPIKeyControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SecureField(
                    pokeAPIKeyStore.isConfigured ? "Replace saved API key" : "Paste your Poke API key",
                    text: $pokeAPIKeyInput
                )
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Poke API key")
                .disabled(isEditingPokeAPIKeyDisabled)

                Button("Paste key", action: pastePokeAPIKey)
                    .disabled(isEditingPokeAPIKeyDisabled)
                    .accessibilityHint("Pastes the Poke API key from the clipboard")

                Button(pokeAPIKeyStore.isConfigured ? "Replace" : "Save", action: savePokeAPIKey)
                    .buttonStyle(.borderedProminent)
                    .disabled(pokeAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isEditingPokeAPIKeyDisabled)

                if pokeAPIKeyStore.isConfigured {
                    Button("Remove", role: .destructive, action: removePokeAPIKey)
                        .disabled(isEditingPokeAPIKeyDisabled)
                }
            }

            HStack(spacing: 8) {
                Button(isTestingPoke ? "Sending…" : "Test Poke", action: testPoke)
                    .disabled(isTestingPoke || isEditingPokeAPIKeyDisabled || !canTestPoke)
                    .accessibilityHint("Sends a test message to Poke using this API key")

                if didSendPokeTest {
                    Label("Test message sent", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.green)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(nsImage: MuzzleIcon.alertImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)

                Text("Muzzle")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            Text(blocker.statusMessage)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            if isDebugMode {
                Text("Debug mode uses separate website rules. Poke notifications are disabled.")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var serviceSetupPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Set up background blocking")
                .font(.system(size: 15, weight: .semibold))
            Text("Administrator approval installs or repairs Muzzle’s background service. It keeps protection and bypass deadlines working when the app is closed.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Set Up Blocking Service…", action: onInstallService)
                .buttonStyle(.borderedProminent)
                .disabled(blocker.isApplying)
        }
        .padding(16)
        .managementCard()
    }

    private var setupPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(blocker.blockedDomains.isEmpty ? "Start protection" : "Add a protected website")
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    formLabel("Website")
                    HStack(spacing: 8) {
                        TextField("example.com", text: $domainInput)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Website domain")
                            .focused($isWebsiteFocused)
                            .onSubmit(addDomain)
                        Button(blocker.blockedDomains.isEmpty ? "Start" : "Block", action: addDomain)
                            .buttonStyle(.borderedProminent)
                            .disabled(isBlockDisabled)
                            .accessibilityHint("Adds this website to the hosts-file block list")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if blocker.blockedDomains.isEmpty {
                    HStack(alignment: .center, spacing: 12) {
                        formLabel("Session")
                        HStack(spacing: 10) {
                            Picker("Block duration", selection: $blockMode) {
                                ForEach(BlockMode.allCases) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 220, alignment: .leading)

                            HStack(spacing: 6) {
                                TextField("30", text: $timedMinutesInput)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 56)
                                    .multilineTextAlignment(.trailing)
                                    .accessibilityLabel("Block duration in minutes")
                                    .help("Enter a positive whole number of minutes")
                                Text("min")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            // Preserve row width and height when the duration is irrelevant.
                            .opacity(blockMode == .timed ? 1 : 0)
                            .disabled(blockMode != .timed)
                            .allowsHitTesting(blockMode == .timed)
                            .accessibilityHidden(blockMode != .timed)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(alignment: .center, spacing: 12) {
                        formLabel("Bypasses")
                        HStack(spacing: 10) {
                            Picker("Bypasses allowed", selection: $allowedBypasses) {
                                ForEach(0...3, id: \.self) { count in
                                    Text("\(count)").tag(count)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 152, alignment: .leading)
                            Text("allowed")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            if blocker.blockedDomains.isEmpty {
                Text(
                    isDebugMode
                        ? "Debug mode blocks websites with separate local rules and never notifies Poke."
                        : blockMode == .timed
                        ? "Timed sessions end on their own. Bypasses temporarily restore access."
                        : approverPreference == .muse
                        ? (blocker.isMuseLinked
                            ? "Only Muse can end this session. Bypasses temporarily restore access."
                            : "Link Muse above before starting an untimed lock.")
                        : pokeAPIKeyStore.isConfigured
                        ? "Muzzle asks for an optional Poke note after locking. Bypasses temporarily restore access."
                        : "Save a Poke API key above before starting an untimed lock."
                )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Use a domain such as youtube.com; its www version is included too.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .managementCard()
    }

    private func formLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 72, alignment: .leading)
    }

    private var blockedList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Protected websites")
                .font(.system(size: 13, weight: .semibold))

            if blocker.blockedDomains.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("Nothing blocked yet")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Add a domain above to block it across this Mac.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 150)
                .managementCard()
            } else {
                List {
                    ForEach(blocker.blockedDomains, id: \.self) { domain in
                        HStack {
                            Text(domain)
                                .font(.system(size: 14))
                            Spacer()
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(protectionAccessibilityLabel)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 170)
                .managementCard()
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if blocker.isApplying {
                ProgressView()
                    .controlSize(.small)
                Text("Updating website protection…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if blocker.isBypassActive {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                Text("Bypass is active. New websites will block when it ends.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if blocker.isTimedSession {
                Image(systemName: "clock.fill")
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                Text("This timed session ends automatically.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                Text(isDebugMode
                    ? "Debug mode protection can be ended at any time."
                    : blocker.sessionApprover == .muse && !blocker.blockedDomains.isEmpty
                    ? "Muse decides when this protection ends."
                    : "The session key is required to end protection or remove sites.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func addDomain() {
        let wasInactive = blocker.blockedDomains.isEmpty
        guard !wasInactive || blockMode == .untilEnded || timedMinutes != nil else { return }
        guard isDebugMode || !wasInactive || blockMode != .untilEnded || isApproverReady else {
            startRequirement = approverPreference == .muse
                ? "Link Muse in the Muse section before starting an untimed lock, so Muse can end it."
                : "Save a Poke API key before starting an untimed lock, so Muzzle can send the unlock key to Poke."
            return
        }
        let domain = domainInput
        let minutes = wasInactive && blockMode == .timed ? timedMinutes : nil
        let limit = wasInactive ? allowedBypasses : 1
        let isUntimed = blockMode == .untilEnded
        Task { @MainActor in
            let inputs = (wasInactive ? savedWebsites.domains : []) + (domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [domain])
            await blocker.addWebsites(inputs, timedDurationMinutes: minutes, allowedBypasses: limit,
                                      approver: approverPreference.sessionApprover(isMuseLinked: blocker.isMuseLinked))
            if wasInactive, !blocker.blockedDomains.isEmpty {
                if isUntimed {
                    onProtectionStarted()
                }
            }
            if domainInput == domain { domainInput = "" }
        }
    }

    private var timedMinutes: Int? {
        let value = timedMinutesInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let minutes = Int(value), DurationValidator.seconds(for: minutes) != nil else { return nil }
        return minutes
    }

    private var protectionAccessibilityLabel: String {
        isDebugMode
            ? "Protected in debug mode. End protection at any time."
            : blocker.sessionApprover == .muse
            ? "Protected until Muse ends the session or its time is up"
            : "Protected until the session unlock key is used"
    }

    private var isBlockDisabled: Bool {
        (domainInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!blocker.blockedDomains.isEmpty || savedWebsites.domains.isEmpty))
            || blocker.isApplying
            || (blocker.usesPrivilegedService && !blocker.serviceConnected)
            || (blocker.blockedDomains.isEmpty && blockMode == .timed && timedMinutes == nil)
            || (blocker.blockedDomains.isEmpty && blockMode == .untilEnded && !isDebugMode && !isApproverReady)
    }

    private var isApproverReady: Bool {
        approverPreference.isReady(isMuseLinked: blocker.isMuseLinked, isPokeConfigured: pokeAPIKeyStore.isConfigured)
    }

    private var isEditingPokeAPIKeyDisabled: Bool {
        !blocker.blockedDomains.isEmpty && !blocker.isTimedSession
    }

    private var canTestPoke: Bool {
        pokeAPIKeyStore.isConfigured || !pokeAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func savePokeAPIKey() {
        do {
            try pokeAPIKeyStore.save(pokeAPIKeyInput)
            pokeAPIKeyInput = ""
        } catch {
            pokeAPIKeyError = error.localizedDescription
        }
    }

    private func pastePokeAPIKey() {
        guard let key = NSPasteboard.general.string(forType: .string) else {
            pokeAPIKeyError = "Copy your Poke API key, then choose Paste key."
            return
        }
        pokeAPIKeyInput = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func testPoke() {
        let enteredKey = pokeAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !enteredKey.isEmpty {
            do {
                try pokeAPIKeyStore.save(enteredKey)
                pokeAPIKeyInput = ""
            } catch {
                pokeAPIKeyError = error.localizedDescription
                return
            }
        }

        guard pokeAPIKeyStore.isConfigured else {
            pokeAPIKeyError = "Paste or enter a Poke API key before testing it."
            return
        }

        didSendPokeTest = false
        isTestingPoke = true
        onTestPoke { result in
            DispatchQueue.main.async {
                isTestingPoke = false
                switch result {
                case .success:
                    didSendPokeTest = true
                case let .failure(error):
                    pokeAPIKeyError = error.localizedDescription
                }
            }
        }
    }

    private func removePokeAPIKey() {
        do {
            try pokeAPIKeyStore.remove()
        } catch {
            pokeAPIKeyError = error.localizedDescription
        }
    }
}

private enum BlockMode: String, CaseIterable, Identifiable {
    case timed
    case untilEnded

    var id: Self { self }

    var title: String {
        switch self {
        case .timed: "For a set time"
        case .untilEnded: "Until I end it"
        }
    }
}
