import UIKit

extension DraftSyncPreferences {
    /// What the desk calls this iPhone in "Draft changed on …": the device's
    /// name as iOS gives it to apps ("iPhone", "iPad").
    @MainActor
    static func deviceName() -> String {
        UIDevice.current.name
    }
}
