import WidgetKit
import SwiftUI
import DorisUI

/// The 记待办 button for Control Center, the Lock Screen's corners and the
/// Action button (设置 › 操作按钮 › 控制).
struct QuickCaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.gavin.doris.control.quick-capture") {
            ControlWidgetButton(action: QuickCaptureIntent()) {
                Label(L("Add To-Do", "记待办"), systemImage: "square.and.pencil")
            }
        }
        .displayName("记待办 Add To-Do")
        .description("一键打开输入框，记一条待办。One press to a new to-do.")
    }
}
