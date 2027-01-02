import AppIntents

/// Lists 记待办 under Doris in Shortcuts, Spotlight, Back Tap and the Action
/// button's 快捷指令 picker, with nothing for the user to build.
struct DorisAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickCaptureIntent(),
            phrases: [
                "Add a to-do in \(.applicationName)",
                "用\(.applicationName)记待办"
            ],
            shortTitle: "记待办 Add To-Do",
            systemImageName: "square.and.pencil"
        )
    }
}
