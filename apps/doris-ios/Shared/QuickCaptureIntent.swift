import AppIntents
import Foundation
import DorisIPC

/// 记待办: one press to the capture page, from the Action button, Control
/// Center, the Lock Screen, Spotlight, Back Tap or a shortcut.
///
/// Compiled into BOTH the app and the widget extension. The control lives in
/// the extension, and the system only opens the app for a control whose
/// intent the app has too.
///
/// It opens Doris instead of asking in the system's floating prompt because
/// that prompt only offers Apple's keyboards, and the text here often comes
/// from a third-party dictation keyboard.
struct QuickCaptureIntent: AppIntent {
    // Both languages in one string: these names are baked in at build time,
    // so they can't follow the app's own language switch.
    static let title: LocalizedStringResource = "记待办 Add To-Do"
    static let description = IntentDescription("打开 Doris 并直接开始输入一条待办。Opens Doris ready to type a to-do.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickCaptureRequest.raise()
        return .result()
    }
}

/// "Show the capture page", left where the app finds it whichever comes
/// first: the intent running or the app becoming active (on a cold launch
/// there is no window yet when the intent runs).
enum QuickCaptureRequest {
    static let raised = Notification.Name("doris.quickCapture.raised")
    private static let key = "doris.quickCapture.requestedAt"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: DorisIdentifiers.appGroup) }

    static func raise() {
        defaults?.set(Date().timeIntervalSince1970, forKey: key)
        NotificationCenter.default.post(name: raised, object: nil)
    }

    /// True once per request. One the app never got to (it crashed, say) goes
    /// stale, so it can't pop the page up hours later.
    static func take() -> Bool {
        guard let at = defaults?.object(forKey: key) as? Double else { return false }
        defaults?.removeObject(forKey: key)
        return Date().timeIntervalSince1970 - at < 30
    }
}
