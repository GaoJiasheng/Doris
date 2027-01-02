import SwiftUI
import SwiftData
import UIKit
import DorisCore
import DorisUI

// MARK: - Window

/// Puts the capture page in a window of its own, above everything Doris has
/// open. As a sheet it couldn't appear while another sheet or the focus dial
/// was up, and the button has to work every time.
@MainActor
final class QuickCapturePresenter {
    static let shared = QuickCapturePresenter()

    private var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?
    private var observers: [NSObjectProtocol] = []

    /// Called once at launch.
    func start() {
        guard observers.isEmpty else { return }
        for name in [QuickCaptureRequest.raised, UIScene.didActivateNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { QuickCapturePresenter.shared.showIfRequested() }
            })
        }
    }

    private func showIfRequested() {
        // No active window yet: leave the request for `didActivate`.
        guard let scene = activeScene, QuickCaptureRequest.take() else { return }
        show(in: scene)
    }

    /// From the guide's 试一下.
    func show() {
        if let scene = activeScene { show(in: scene) }
    }

    private var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }

    private func show(in scene: UIWindowScene) {
        // Already up: a second press keeps what has been written.
        if let window, window.windowScene === scene {
            window.makeKeyAndVisible()
            return
        }
        previousKeyWindow = scene.keyWindow
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .normal + 1
        w.rootViewController = UIHostingController(rootView:
            QuickCaptureView { [weak self] in self?.close() }
                .modelContainer(DorisRuntime.shared.container)
        )
        w.makeKeyAndVisible()
        window = w
    }

    private func close() {
        guard let w = window else { return }
        window = nil
        w.endEditing(true)
        previousKeyWindow?.makeKey()
        UIView.animate(withDuration: 0.22) { w.alpha = 0 } completion: { _ in
            w.isHidden = true
        }
    }
}

// MARK: - Page

/// An empty page with the keyboard up. Type or dictate, tap 保存.
struct QuickCaptureView: View {
    var onClose: () -> Void

    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared
    @ObservedObject private var theme = ThemeSettings.shared
    /// Kept until saved or cancelled: a dictation keyboard may hop to its own
    /// app to record, and iOS can end Doris meanwhile.
    @AppStorage("doris.quickCapture.draft") private var text = ""
    /// No date by default. An idea isn't due today, and dating each one would
    /// fill Today with overdue items.
    @State private var due: QuickAddSheet.Due = .none
    @State private var saved = false

    private var canSave: Bool {
        !saved && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    CaptureTextView(text: $text)
                    if text.isEmpty {
                        Text(L("What's on your mind?", "想到什么，记下来"))
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                bottomBar
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .background { CyberBackground().ignoresSafeArea() }
            .overlay { if saved { savedBadge } }
            .navigationTitle(L("New to-do", "记待办"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "取消")) {
                        text = ""
                        onClose()
                    }
                    .disabled(saved)
                }
            }
        }
        .preferredColorScheme(theme.mode.colorScheme)
    }

    /// Right above the keyboard, by the thumb.
    private var bottomBar: some View {
        HStack(spacing: 12) {
            Picker(L("Due", "截止"), selection: $due) {
                ForEach([QuickAddSheet.Due.none, .today, .tomorrow], id: \.self) {
                    Text($0.label).tag($0)
                }
            }
            .pickerStyle(.segmented)
            Button(action: save) {
                Text(L("Save", "保存"))
                    .fontWeight(.semibold)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSave)
        }
        .tint(CyberPalette.neonCyan)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var savedBadge: some View {
        Label(L("Saved", "已记下"), systemImage: "checkmark.circle.fill")
            .font(.headline)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(.regularMaterial, in: Capsule())
            .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private func save() {
        guard canSave else { return }
        let parts = QuickCaptureText.split(text)
        let note = Note(title: parts.title, bodyMarkdown: parts.body, dueDate: due.date)
        ctx.insert(note)
        do {
            try ctx.save()
        } catch {
            // Keep the page and the words; the user can try again.
            ctx.delete(note)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        QuickAddSheet.announce(note, in: ctx)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.snappy(duration: 0.2)) { saved = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            text = ""
            onClose()
        }
    }
}

/// UIKit's text view, for two things SwiftUI's fields don't offer: the
/// keyboard comes up with the window instead of a beat later, and the
/// identifier asks iOS to remember which keyboard was last used *here*.
private struct CaptureTextView: UIViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let v = FocusingTextView()
        v.delegate = context.coordinator
        v.text = text
        v.font = .preferredFont(forTextStyle: .title3)
        v.adjustsFontForContentSizeCategory = true
        v.backgroundColor = .clear
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.alwaysBounceVertical = true
        v.accessibilityLabel = L("To-do", "待办内容")
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        // Not while an input method is composing (pinyin), which resetting
        // the text would break off.
        if v.text != text, v.markedTextRange == nil { v.text = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String
        init(text: Binding<String>) { _text = text }
        func textViewDidChange(_ v: UITextView) { text = v.text }
    }

    private final class FocusingTextView: UITextView {
        override var textInputContextIdentifier: String? { "doris.quickCapture" }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() }
        }
    }
}

// MARK: - Guide

/// Where to put the button. iOS has no link into these settings, so the
/// steps are spelled out.
struct QuickCaptureGuide: View {
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        Form {
            Section {
                Button {
                    QuickCapturePresenter.shared.show()
                } label: {
                    Label(L("Try it", "试一下"), systemImage: "square.and.pencil")
                }
            } footer: {
                Text(L("This is the page the button opens. Saved items go to To-dos.",
                       "按下按钮打开的就是这一页，保存后进「待办」。"))
            }
            .listRowBackground(CyberPalette.listRowFill)
            if UIDevice.current.userInterfaceIdiom == .phone {
                steps(L("Action button", "操作按钮"), icon: "button.horizontal.top.press", [
                    L("Open the iPhone's Settings › Action Button", "打开 iPhone 的「设置」›「操作按钮」"),
                    L("Swipe to Controls and tap Choose a Control", "左右滑到「控制」，点「选取控制」"),
                    L("Search for Doris and pick Add To-Do", "搜索 Doris，选「记待办」"),
                    L("From then on, press and hold the button in any app", "以后在任何界面长按这个按钮即可")
                ], footer: L("On iPhone 15 Pro, iPhone 16 and later. On other models use one of the ways below.",
                             "iPhone 15 Pro、iPhone 16 及之后的机型有这个按钮。其他机型用下面的方式。"))
                steps(L("Lock Screen", "锁屏"), icon: "lock.iphone", [
                    L("Touch and hold the Lock Screen, then tap Customize", "长按锁屏，点「自定义」"),
                    L("Remove a button in a bottom corner, tap + and pick Doris", "移除底部角落的一个按钮，点 + 选 Doris")
                ])
            }
            steps(L("Control Center", "控制中心"), icon: "switch.2", [
                L("Open Control Center and tap + in the top-left corner", "打开控制中心，点左上角的 +"),
                L("Tap Add a Control, search for Doris", "点「添加控制」，搜索 Doris")
            ])
        }
        .readableContentWidth(700)
        .scrollContentBackground(.hidden)
        .background { CyberBackground().ignoresSafeArea() }
        .navigationTitle(L("One-press to-do", "一键记待办"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func steps(_ title: String, icon: String, _ lines: [String], footer: String? = nil) -> some View {
        Section {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(CyberPalette.neonCyan)
                    Text(line)
                }
            }
        } header: {
            Label(title, systemImage: icon)
        } footer: {
            if let footer { Text(footer) }
        }
        .listRowBackground(CyberPalette.listRowFill)
    }
}
