import SwiftUI

/// "Draft changed on <device>", above the message bar: another client of
/// this server changed the session's draft while the bar has edits the server
/// hasn't seen (``DraftSyncController``). Nothing is overwritten until the
/// user picks: Use It takes the other device's draft, Keep Mine saves the
/// bar's text over it.
struct DraftChangedBanner: View {
    let notice: DraftSyncController.Notice
    let onUseIt: () -> Void
    let onKeepMine: () -> Void

    /// How the banner names the device: its own name, else what kind it is.
    static func deviceLabel(_ notice: DraftSyncController.Notice) -> String {
        if let name = notice.deviceName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        switch notice.deviceKind {
        case "web": return String(localized: "a browser")
        case "ios": return String(localized: "another iPhone")
        default: return String(localized: "another device")
        }
    }

    static func title(_ notice: DraftSyncController.Notice) -> String {
        let device = deviceLabel(notice)
        return notice.cleared
            ? String(localized: "Draft cleared on \(device)")
            : String(localized: "Draft changed on \(device)")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: notice.cleared ? "tray" : "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            Text(Self.title(notice))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onUseIt) {
                Text("Use It")
            }
            .accessibilityHint(Text("Put the other device’s draft in the message bar"))
            .accessibilityIdentifier("draft-sync-use-it")
            Button(action: onKeepMine) {
                Text("Keep Mine")
            }
            .accessibilityHint(Text("Keep what you typed here and share it instead"))
            .accessibilityIdentifier("draft-sync-keep-mine")
        }
        .font(.caption.weight(.semibold))
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .hairlineBorder(Theme.Radius.md)
        .padding(.bottom, 6)
        .accessibilityIdentifier("draft-sync-banner")
    }
}
