import SwiftUI

/// Keep management cards distinct across SDK-dependent AppKit appearances.
private struct ManagementCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(colorScheme == .dark ? Color(white: 0.16) : .white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

struct ManagementBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        (colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.95))
    }
}

extension View {
    func managementCard() -> some View { modifier(ManagementCard()) }
}
