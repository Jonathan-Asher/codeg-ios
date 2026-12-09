import SwiftUI

/// What a list offers when the selected server doesn't answer: the other
/// saved servers that do, one tap each. The app never switches by itself.
struct ServerFallback {
    /// The selected server's name, for "Can't reach Mac".
    let serverName: String
    /// Saved servers that answered a health check, in saved order.
    let alternatives: [ServerProfile]
    let switchTo: (ServerProfile.ID) -> Void
}

/// The selected server didn't answer and there is nothing of it to show:
/// said within seconds, in place of a spinner that would wait for the reads
/// to give up, with a switch to each server that answers.
struct ServerUnreachableView: View {
    let fallback: ServerFallback
    /// Asks again; nil while a load is still on its way.
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "bolt.horizontal.circle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("Can’t reach \(fallback.serverName)")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            Text("It didn’t answer. It may be asleep or offline; this updates by itself when it answers.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            ForEach(fallback.alternatives) { server in
                Button("Switch to \(server.name)") { fallback.switchTo(server.id) }
                    .buttonStyle(.glass)
                    .tint(Theme.accent)
            }
            .padding(.top, 4)
            if let retry {
                Button("Try Again", action: retry)
                    .font(.subheadline)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: 340)
        .padding(28)
    }
}

/// The same above lists that are shown (the saved copy, or the last load):
/// a strip saying the server doesn't answer, with a switch to the first
/// server that does.
struct ServerUnreachableBanner: View {
    let fallback: ServerFallback

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "bolt.horizontal.circle")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            Text("Can’t reach \(fallback.serverName).")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let first = fallback.alternatives.first {
                Button("Switch to \(first.name)") { fallback.switchTo(first.id) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }
}
