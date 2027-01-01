import SwiftUI
import SwiftData
import PhotosUI
import DorisCore
import DorisUI

/// Pushed (NavigationLink) note editor — mirrors macOS `InlineNoteEditor`
/// but uses the iOS NavigationStack chrome (system back button, toolbar
/// trash) instead of a custom header strip.
///
/// Autosave: SwiftData @Bindable auto-persists on every keystroke; we
/// stamp `note.touch()` via `.onChange` so `updatedAt` stays current for
/// CloudKit sync disambiguation.
///
/// Features in this editor:
///   · Title + Pinned/Long-term/Checklist/DueDate meta row
///   · Markdown body editor OR ChecklistEditorView
///   · Markdown preview toggle (toolbar book icon)
///   · Read-only tag chip row
///   · Due-date chip: tap → date picker sheet; color-coded by urgency
///   · Trash button → confirmation → soft-delete (archive)
struct NoteDetailScreen: View {
    @Bindable var note: Note
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingArchive = false
    @State private var showingDatePicker = false
    @State private var showingMarkdownPreview = false
    /// In-flight debounced `updatedAt` stamp — see `scheduleTouch()`.
    @State private var touchTask: Task<Void, Never>?
    @State private var pickedPhotos: [PhotosPickerItem] = []

    var onDelete: () -> Void

    init(note: Note, onDelete: @escaping () -> Void = {}) {
        self.note = note
        self.onDelete = onDelete
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Title
                TextField(
                    L("Title", "标题"),
                    text: $note.title,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.title.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1...3)

                metaRow

                // Tag chips (read-only)
                if let tags = note.tags, !tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(tags) { tag in
                                TagChipView(name: tag.name, colorHex: tag.colorHex)
                            }
                        }
                    }
                }

                if note.isChecklist {
                    // Don't force a minimum height on the checklist —
                    // when the user has only a couple of items, the
                    // 240pt minimum left a big blank below the list
                    // that looked like a broken layout. The parent
                    // ScrollView handles overflow when the list grows.
                    ChecklistEditorView(note: note)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                } else if showingMarkdownPreview {
                    // The reading view: the body as it looks — bold,
                    // underline, highlight, images — with links tappable.
                    NoteBodyEditor(note: note, minHeight: 320, readOnly: true)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(.primary.opacity(0.07), lineWidth: 0.5)
                        )
                } else {
                    // Text with images in place; grows with its content.
                    NoteBodyEditor(note: note, minHeight: 320)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(.primary.opacity(0.07), lineWidth: 0.5)
                        )
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        // A task's text in one readable column, not one line across a
        // 13-inch iPad.
        .readableContentWidth(700)
        .scrollContentBackground(.hidden)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Prominent Complete toggle in the nav bar — the
            // Done switch in metaRow was too easy to miss next to
            // Pin / Checklist / Due. A standalone toolbar button
            // keeps the "I finished this" gesture one-tap accessible
            // and reuses the same `doneBinding` mutation path so
            // `completedAt` + `updatedAt` stay consistent.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    doneBinding.wrappedValue.toggle()
                    try? ctx.save()
                } label: {
                    Image(systemName: note.done
                          ? "checkmark.circle.fill"
                          : "checkmark.circle")
                        .foregroundStyle(note.done
                                         ? CyberPalette.doneAccent
                                         : .primary.opacity(0.65))
                }
                .accessibilityLabel(note.done
                                    ? L("Mark as not done", "标为未完成")
                                    : L("Mark as done", "标为已完成"))
            }
            // Photos into the body: at the cursor in a text note, at the end
            // of a checklist.
            ToolbarItem(placement: .topBarTrailing) {
                PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 9, matching: .images) {
                    Image(systemName: "photo.badge.plus")
                        .foregroundStyle(.primary.opacity(0.6))
                }
                .accessibilityLabel(L("Insert Image", "插入图片"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                // Markdown preview toggle (only for non-checklist notes)
                if !note.isChecklist {
                    Button {
                        showingMarkdownPreview.toggle()
                    } label: {
                        Image(systemName: showingMarkdownPreview ? "book.fill" : "book")
                            .foregroundStyle(showingMarkdownPreview
                                             ? CyberPalette.neonCyan
                                             : .primary.opacity(0.6))
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HistoryButton(id: note.id) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.primary.opacity(0.6))
                }
            }
            // Archive, not delete. This was a trash-can "Delete" that
            // actually archived — harmless while archives expired after 30
            // days, misleading once they're kept for good. Deleting for real
            // is a swipe on the notes list.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    confirmingArchive = true
                } label: {
                    Image(systemName: "archivebox")
                        .foregroundStyle(CyberPalette.neonCyan.opacity(0.9))
                }
                .accessibilityLabel(L("Archive", "归档"))
            }
        }
        .alert(
            L("Archive this task?", "归档这个任务？"),
            isPresented: $confirmingArchive
        ) {
            Button(L("Archive", "归档")) {
                note.archive()
                try? ctx.save()
                onDelete()
                dismiss()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("It moves to Archived and stays there until you delete it. You can restore it any time.",
                   "任务会移到「已归档」，一直保留到你手动删除，随时可以恢复。"))
        }
        .sheet(isPresented: $showingDatePicker) {
            dueDatePickerSheet
        }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            pickedPhotos = []
            showingMarkdownPreview = false   // the editor takes the insert
            Task { await insertPhotos(items) }
        }
        // Text edits stamp `updatedAt` on a DEBOUNCE, not per keystroke.
        //
        // Per-keystroke was breaking Pinyin (and any marked-text IME) input:
        // the notes list is a @Query sorted by `updatedAt`, and this screen is
        // resolved out of that array by `navigationDestination`. So every
        // letter re-sorted the query, re-evaluated the destination, and
        // rebuilt this view's TextField — which force-commits whatever the
        // input method was still composing. Mid-word, the raw pinyin dropped
        // in as if Return had been pressed.
        //
        // It also meant one CloudKit-syncable mutation per character.
        .onChange(of: note.bodyMarkdown) { _, _ in scheduleTouch() }
        .onChange(of: note.title)        { _, _ in scheduleTouch() }
        // Typing may end without the view going away (tab away, background);
        // flush so `updatedAt` can't lag behind the text.
        .onDisappear { flushTouch() }
    }

    /// Loads the picked photos (in picking order) and adds them — at the
    /// cursor in a text note, see `NoteImageInsertion`.
    private func insertPhotos(_ items: [PhotosPickerItem]) async {
        var datas: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { datas.append(data) }
        }
        guard !datas.isEmpty else { return }
        // A moment for the editor to be back on screen if the preview was up.
        try? await Task.sleep(for: .milliseconds(50))
        NoteImageInsertion.insert(datas, into: note, context: ctx)
    }

    /// Coalesces a burst of typing into a single `updatedAt` stamp, applied
    /// once the user pauses. Cancelling the in-flight task on each keystroke
    /// is what keeps the query — and therefore this view — stable while a
    /// word is being composed.
    private func scheduleTouch() {
        touchTask?.cancel()
        touchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            note.touch()
        }
    }

    private func flushTouch() {
        touchTask?.cancel()
        touchTask = nil
        note.touch()
    }

    // MARK: - Meta row

    private var metaRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Five chips don't fit a phone's width in every language, so
            // the row scrolls sideways rather than wrapping or truncating.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // Same pair of 置顶 / 长期 chips as the Mac editor; they
                    // stamp `updatedAt` themselves.
                    TodoGroupChip(note: note, group: .pinned)
                        .controlSize(.small)
                    TodoGroupChip(note: note, group: .longTerm)
                        .controlSize(.small)

                    Toggle(isOn: $note.isChecklist) {
                        Label(L("Checklist", "清单"), systemImage: "checklist")
                            .font(.caption)
                    }
                    .toggleStyle(.button)
                    .tint(CyberPalette.neonCyan)
                    .controlSize(.small)
                    .onChange(of: note.isChecklist) { _, _ in note.touch() }

                    // Due date chip
                    Button {
                        showingDatePicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar")
                                .font(.system(size: 10, weight: .semibold))
                            if let due = note.dueDate {
                                Text(due, format: .dateTime.month(.abbreviated).day())
                                    .font(.caption.monospacedDigit())
                            } else {
                                Text(L("Due", "截止"))
                                    .font(.caption)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(dueDateColor.opacity(0.15)))
                        .overlay(Capsule().stroke(dueDateColor.opacity(0.45), lineWidth: 0.6))
                        .foregroundStyle(note.dueDate == nil ? .primary.opacity(0.5) : dueDateColor)
                    }
                    .buttonStyle(.plain)

                    // Which project it's in (to-dos only — habits have
                    // their own screen).
                    if !note.isHabit {
                        NoteProjectChip(note: note)
                    }

                    // Mark-whole-note-as-done toggle. Same recipe as the
                    // editor sheets — sets `completedAt` so Today-tab
                    // completed-state visuals (strikethrough, DONE pill,
                    // dimmed card) light up immediately on save.
                    Toggle(isOn: doneBinding) {
                        Label(
                            L("Done", "已完成"),
                            systemImage: note.done ? "checkmark.seal.fill" : "checkmark.seal"
                        )
                        .font(.caption)
                    }
                    .toggleStyle(.button)
                    .tint(CyberPalette.doneAccent)
                    .controlSize(.small)
                }
            }

            // Creation time, to the minute (no live ticking) — the list
            // rows stay clean; the timestamp lives here.
            Text(L("Created ", "创建于 ") + note.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.primary.opacity(0.45))
                .monospacedDigit()
        }
    }

    /// Mirror of the binding in `NoteEditorSheet` / `InlineNoteEditor` —
    /// flipping the Done toggle also stamps (or clears) `completedAt`
    /// so the Today tab's completed-card visuals key off a real value
    /// instead of inferring from `done` alone.
    private var doneBinding: Binding<Bool> {
        Binding(
            get: { note.done },
            set: { newValue in
                note.done = newValue
                note.completedAt = newValue ? Date() : nil
                note.touch()
            }
        )
    }

    private var dueDateColor: Color {
        guard let due = note.dueDate else { return CyberPalette.neonCyan }
        let cal = Calendar.current
        if due < Date() { return CyberPalette.overdueAccent }
        if cal.isDateInToday(due) { return CyberPalette.todayAccent }
        return CyberPalette.neonCyan
    }

    // MARK: - Due date picker sheet

    private var dueDatePickerSheet: some View {
        NavigationStack {
            VStack(spacing: 20) {
                DatePicker(
                    L("Due date", "截止日期"),
                    selection: Binding(
                        get: { note.dueDate ?? Date() },
                        set: { note.dueDate = $0; note.touch() }
                    ),
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .tint(CyberPalette.neonCyan)

                if note.dueDate != nil {
                    Button(role: .destructive) {
                        note.dueDate = nil
                        note.touch()
                        showingDatePicker = false
                    } label: {
                        Label(L("Clear due date", "清除截止日期"),
                              systemImage: "xmark.circle")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
            .navigationTitle(L("Set due date", "设置截止日期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done", "完成")) {
                        showingDatePicker = false
                    }
                    .foregroundStyle(CyberPalette.neonCyan)
                }
            }
            .background { CyberBackground().ignoresSafeArea() }
        }
        .presentationDetents([.medium])
    }
}
