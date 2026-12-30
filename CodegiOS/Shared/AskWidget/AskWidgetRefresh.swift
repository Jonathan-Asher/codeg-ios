import Foundation
import WidgetKit

/// Tells iOS to draw the "Waiting for you" widget again. Without a widget on
/// the Home Screen it does nothing.
///
/// The app calls it when its own waiting list changed, and the notification
/// service extension on every question push, which is how a new question
/// reaches the widget while the app is closed.
enum AskWidgetRefresh {
    static let kind = "io.ashurov.codeg.waiting"

    static func now() {
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
