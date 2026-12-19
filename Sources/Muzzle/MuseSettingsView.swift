import AppKit
import SwiftUI
import MuzzleService

/// Links Muse and chooses which assistant decides for future sessions.
struct MuseSettingsView: View {
    static let message = "Connect to my Muzzle website blocker. Follow the instructions at \(MuseLink.instructions) "
        + "and give me only the pairing code. Keep the credential private, even from me."

    @ObservedObject var blocker: BlockerController
    @Binding var preference: ApproverPreference
    @State private var expanded = false
    @State private var code = ""
    @State private var didCopy = false
    @State private var isLinking = false

    private var isLocked: Bool { !blocker.blockedDomains.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsPanelHeader(title: "Muse", isExpanded: expanded, toggle: { expanded.toggle() }) {
                if blocker.isMuseLinked {
                    Label(blocker.museError == nil ? "Linked" : "Can’t reach relay",
                          systemImage: blocker.museError == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(blocker.museError == nil ? .green : .orange)
                } else {
                    Text("Not linked").foregroundStyle(.secondary)
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Who decides", selection: $preference) {
                        ForEach(ApproverPreference.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                    .disabled(isLocked)
                    if blocker.isMuseLinked { linkedControls } else { pairingControls }
                    caption("Muse sees session times, bypass counts and your work note, but not your websites. They pass through Muzzle’s relay.")
                }
            }
        }
        .padding(16)
        .managementCard()
    }

    private var pairingControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            caption("1. Send this message to Muse. 2. Enter the pairing code Muse gives you. The code only links Muse; it can’t unlock anything.")
            Button(didCopy ? "Copied" : "Copy message for Muse") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Self.message, forType: .string)
                didCopy = true
            }
            HStack(spacing: 8) {
                TextField("ABCD-2345", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 160)
                    .accessibilityLabel("Pairing code from Muse")
                    .onSubmit(link)
                Button(isLinking ? "Linking…" : "Link", action: link)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canLink)
            }
        }
    }

    private var linkedControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = blocker.museError { caption(error) }
            Button("Unlink Muse", role: .destructive) {
                Task { @MainActor in
                    do {
                        try await blocker.serviceCommand(.unlinkMuse)
                        preference = .poke
                        didCopy = false
                    } catch { blocker.present(error: error) }
                }
            }
            .disabled(isLocked || blocker.isApplying)
            if isLocked { caption("The link can’t change during a session.") }
        }
    }

    private var canLink: Bool {
        !isLocked && !isLinking && blocker.serviceConnected && (try? MuseLink.pairingCode(code)) != nil
    }

    private func link() {
        guard canLink else { return }
        isLinking = true
        Task { @MainActor in
            defer { isLinking = false }
            do {
                try await blocker.serviceCommand(.pairMuse(code: code))
                preference = .muse
                code = ""
            } catch { blocker.present(error: error) }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
