import Foundation

/// The widget's wording, from the app's string catalog (``Bundle/codegApp``:
/// the extension has none of its own).
enum AskText {
    /// The app's name on the Home Screen.
    private static let app = Bundle.codegApp.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Codeg"

    static var widgetName: String { String(localized: "Waiting for you", bundle: .codegApp) }
    static var widgetDescription: String {
        String(localized: "The questions your sessions ask, with their answers. An answer takes two taps.",
               bundle: .codegApp)
    }

    /// "2 of 3", or what kind of thing waits when it is the only one.
    static func position(_ ask: AskPage.Ask) -> String {
        let place = ask.total > 1
            ? String(localized: "\(ask.position) of \(ask.total)", bundle: .codegApp)
            : self.kind(ask.item.kind)
        // "Can't reach Box" names it already.
        if case .unreachable = ask.warning { return place }
        return named(place, ask.serverName)
    }

    static func left(_ count: Int) -> String { String(localized: "\(count) left", bundle: .codegApp) }

    /// "3 of 3 · Box": the server is named only when there are several.
    static func named(_ text: String, _ server: String?) -> String {
        guard let server else { return text }
        return "\(text) · \(server)"
    }

    static func warning(_ warning: AskPage.Warning) -> String {
        switch warning {
        case .unreachable(let server): return cannotReach(server)
        case .old(let since): return checked(since)
        }
    }

    static func cannotReach(_ server: String) -> String {
        String(localized: "Can’t reach \(server)", bundle: .codegApp)
    }

    static func checked(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return String(localized: "Checked at \(time)", bundle: .codegApp)
    }

    static func outcome(_ outcome: AskMemory.Outcome) -> String {
        switch outcome {
        case .answered(let title): return String(localized: "Answered: \(title)", bundle: .codegApp)
        case .handledElsewhere: return String(localized: "Handled elsewhere", bundle: .codegApp)
        case .notSent(.unreachable): return String(localized: "Not sent: no connection", bundle: .codegApp)
        case .notSent(.signedOut): return String(localized: "Not sent: signed out", bundle: .codegApp)
        case .notSent: return String(localized: "Not sent: try it in the app", bundle: .codegApp)
        case .unsure: return String(localized: "Check your answer in the app", bundle: .codegApp)
        }
    }

    static func isGood(_ outcome: AskMemory.Outcome) -> Bool {
        switch outcome {
        case .answered, .handledElsewhere: return true
        case .notSent, .unsure: return false
        }
    }

    static func kind(_ kind: String) -> String {
        switch kind {
        case "permission": return String(localized: "Permission", bundle: .codegApp)
        case "plan": return String(localized: "Plan", bundle: .codegApp)
        default: return String(localized: "Question", bundle: .codegApp)
        }
    }

    static var confirmHeader: String { String(localized: "Send this answer?", bundle: .codegApp) }
    static var send: String { String(localized: "Send answer", bundle: .codegApp) }
    static var back: String { String(localized: "Back", bundle: .codegApp) }
    static var open: String { String(localized: "Open", bundle: .codegApp) }
    static var next: String { String(localized: "Next question", bundle: .codegApp) }
    static var tryAgain: String { String(localized: "Try again", bundle: .codegApp) }
    static var nothing: String { String(localized: "Nothing needs you", bundle: .codegApp) }

    static var moving: String { String(localized: "Moving", bundle: .codegApp) }
    static var stalled: String { String(localized: "Stalled", bundle: .codegApp) }
    static var liveToday: String { String(localized: "Live today", bundle: .codegApp) }
    static var others: String { String(localized: "Others", bundle: .codegApp) }

    /// "As of 5 hr ago".
    static func asOf(hours: Int) -> String {
        let age = Duration.seconds(hours * 3600)
            .formatted(.units(allowed: [.days, .hours], width: .abbreviated, maximumUnitCount: 1))
        return String(localized: "As of \(age) ago", bundle: .codegApp)
    }

    /// Spoken for the bars.
    static func liveDays(_ counts: [Int]) -> String {
        let list = counts.map { $0.formatted() }.joined(separator: ", ")
        return String(localized: "Went live in the last days: \(list)", bundle: .codegApp)
    }

    /// Spoken for a row.
    static func subject(_ row: AskStatus.Subject) -> String {
        "\(row.name). \(moving): \(row.moving). \(stalled): \(row.stalled). \(liveToday): \(row.liveToday)."
    }

    static func answerLabel(_ option: AskOption) -> String {
        option.recommended
            ? String(localized: "Answer \(option.title), recommended", bundle: .codegApp)
            : String(localized: "Answer \(option.title)", bundle: .codegApp)
    }

    static func problem(_ problem: AskPage.Problem) -> (title: String, detail: String) {
        switch problem {
        case .openApp:
            return (String(localized: "Open \(app) once", bundle: .codegApp),
                    String(localized: "Then your questions show here.", bundle: .codegApp))
        case .noServer:
            return (String(localized: "No server yet", bundle: .codegApp),
                    String(localized: "Add your server in \(app).", bundle: .codegApp))
        case .locked:
            return (String(localized: "Unlock your iPhone", bundle: .codegApp),
                    String(localized: "Your questions show after the first unlock.", bundle: .codegApp))
        case .signedOut(let server):
            return (String(localized: "Signed out of \(server)", bundle: .codegApp),
                    String(localized: "Check the server’s token in \(app).", bundle: .codegApp))
        case .unreachable(let server):
            return (cannotReach(server),
                    String(localized: "Your questions show once it answers.", bundle: .codegApp))
        case .tooOld(let server):
            return (String(localized: "\(server) needs an update", bundle: .codegApp),
                    String(localized: "Its Codeg version has no waiting list.", bundle: .codegApp))
        case .refused(let server):
            return (String(localized: "\(server) had an error", bundle: .codegApp),
                    String(localized: "The waiting list didn’t load.", bundle: .codegApp))
        }
    }
}
