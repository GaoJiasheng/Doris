# Doris — Changelog

Versions follow [semver](https://semver.org). `MARKETING_VERSION` in
`project.yml` is the single source of truth; bump it before running
`scripts/release.sh` to cut a release.

---

## 1.17.0 — 2027-01-02

macOS and iOS together, both 1.17.0 (57): the build numbers match from here.
No CloudKit schema change.

### New

- **One press to a to-do (一键记待办), iPhone and iPad.** A 记待办 control for
  the Action button, Lock Screen and Control Center, also listed in Shortcuts.
  It opens Doris straight on an empty page with the keyboard up, above
  whatever Doris had open. It doesn't use the system's floating prompt, which
  only offers Apple's keyboards. The draft is kept until saved or cancelled.
  A long dictated paragraph gets its first sentence as the title and keeps the
  full text as content. No due date unless one is picked. 设置 › 一键记待办
  has the setup steps.

### Fixed

- **Mac: notification banners no longer pile up windows.** Each banner built a
  new panel and closed it, and AppKit could keep closed panels alive; a Mac
  left running for days collected about 280. One panel is now reused, and it
  is fully transparent while hidden. Why the old ones stayed on screen was
  not reproduced.

---

## 1.16.0 — 2027-01-01

macOS and iOS together, both 1.16.0 (Mac 55, iOS 56). New CloudKit record
type `CD_HistoryEvent`, deployed to Production before release.

### New

- **History (操作记录).** Every operation on a to-do, habit or project is kept
  for good with its time, device and who did it (the user, an agent by name,
  or Doris itself): create, retitle, edit, schedule, complete, reopen, tick,
  move, pin, archive, restore, trash, purge. `HistoryRecorder` compares each
  save with the store, so no button has to remember to log; typing within
  five minutes is one line. History outlives the item. Older items show the
  times they already carried; a missing archive time falls back to the last
  change, marked 估计值. Nothing is written for them until such a time would
  be overwritten, so devices can't each add a copy.
- **Archive page (已归档)**, same on Mac, iPhone and iPad: to-dos and projects
  together, search in titles and content, time filter, full read-only
  content with the timeline, and a tab with the log of everything. Archived
  projects open. A clock button in the editors and project settings shows
  one item's history.
- **MCP:** `get_history`; `list_tasks` view `archived`; `get_task` includes
  the history; projects carry created / archived times.
- **Project groups (分组), finished.** An empty group now shows on the project
  page (it used to stay invisible until something was in it, with no way on
  the Mac to put anything there). Create, rename, reorder and delete groups
  on the page; move items by menu or, on the Mac, by dragging.

### Fixed

- Archiving from the iPhone or the Mac editor didn't record the time.
- 「全部删除」 in the archive is gone; deleting one archived item asks first.
- A deleted project can be restored, with what went to the trash with it.
- An agent's `update_task` with one bad argument could leave the task
  half-changed; completing or archiving again overwrote the first time.
- Mac project settings: group names couldn't contain a space while typing,
  and renaming onto another group's name merged the two.

---

## 1.15.1 — 2026-12-23

macOS and iOS together, both 1.15.1 (Mac 54, iOS 55). No CloudKit schema change.

### New

- **今日 → 项目进展.** One snapshot per project below today's tasks (Mac main
  window: cards; iPhone: rows; iPad: cards). Each leads with the project's
  main module — the first of 待办 / 习惯 / 复盘 / 原则 that has content:
  to-dos show % done and a bar split by section, habits the best streak and
  a seven-day strip, review the latest score (out of 10) and seven days of
  score bars, principles today's line. One "today" line sums up what the
  project still asks for today (overdue / due today / next step, habits
  left, review time); when it's all done the card dims. Projects with
  something open today come first; at most four, the rest behind "还有 N
  个项目". The block folds to one line (remembered per device) and hides
  with the other project blocks during meetings on the Mac. Logic lives in
  `ProjectSnapshot` (DorisCore), views in DorisUI.
- **MCP: projects.** New `list_projects` and `create_project` (modules,
  sections, principles); `create_task` / `update_task` take `project` and
  `section` (`project: "none"` takes a to-do out); `list_tasks` takes a
  `project` filter that includes undated to-dos. The notch announces a new
  project. The CLAUDE.md / AGENTS.md hint now mentions projects.
- **Connection guide.** A new page on the site, `/guide`: one-click setup,
  what to say to an agent for to-dos and projects, manual config for other
  clients, notifications, where stats come from, FAQ. Every page in the
  apps carries a quiet one-line hint linking to it (dismissable); on the
  Mac it has a 「去接入」 button that opens Settings scrolled to the right
  section. The Events empty state gets a one-click button.
- `doris://settings/agents` and `doris://settings/integrations` open those
  Settings sections (used by the guide).

## 1.15.0 — 2026-12-17

macOS and iOS together, both 1.15.0 (Mac 53, iOS 54).

### New

- **项目.** A project groups up to four modules, each optional (at least
  one stays on): 待办, 习惯, 复盘 and 原则. Mac: a 项目 tab in the main
  window plus blocks in 今日 / the notch popup. iPhone: a new 项目 tab
  (third), plus blocks on 今日.
  - **待办**: a project's to-dos, in sections, with sub-tasks exactly like
    a normal task. An undated one stays inside the project; give it a date
    (排期) and it joins the 待办 list carrying a project tag that opens the
    project. The 待办 list gets a 「项目 · N 条未排期」 entry that lists the
    undated ones per project.
  - **习惯**: per-day items, kept apart from to-dos (they never show in the
    待办 list). Four kinds: 每天 (streak), 每周 N 次, 遇到时 (did / didn't
    when it came up) and 守住 (days kept). Today shows 「今日习惯」 with a
    ring per habit and the 遇到时 ones as chips; each habit has a detail page
    with its history.
  - **复盘**: a short evening form per project — check questions, 1–5 score
    questions and a free-text box, all editable. Today shows 「今晚复盘」
    from the reminder time; an optional local notification reminds you.
  - **原则**: a list of principles; one per day rotates on Today. A daily
    push is available and off by default.
  - Mac: project blocks can hide during meetings and screen sharing (设置 → 项目).
  - Sync: projects reuse the synced `Folder` model (new optional fields);
    habit marks and reviews are two new synced models, `HabitCheck` and
    `ReviewEntry`. MCP `list_tasks` follows the same listing rule as the
    apps (no habits, no undated project to-dos).
- **iPad landscape.** All orientations; 待办 becomes a split view on wide
  screens, and Today, the note detail, Stats, Events, Settings and the
  calendar keep a readable column instead of stretching edge to edge.

### Fixed

- **Mac: right-clicking a task's title opens Doris's own menu** again,
  not the text field's Cut/Copy/Paste menu.
- **Taps above the pinned cards on Today could be swallowed.** The pinned
  grid's drop catcher reaches 600pt past the grid; it now only takes
  touches while a card is being dragged.

---

## 1.14.6 — 2026-12-01

macOS and iOS together, both 1.14.6 (Mac 52, iOS 53).

### New

- **The to-do list has sections: 置顶 → 长期 → 日常**, on the Mac (main
  window and popup) and the iPhone. Each non-empty section gets a one-line
  header (icon, name, open count) that folds it; the fold is remembered
  per device. With nothing pinned or long-term there are no headers and
  the list looks as before. A row shows its kind (pin / ∞ / nothing).
  - Mac: clicking the leading icon pins a 日常 row and sends a 置顶 or 长期
    row back to 日常; dragging a row into another section, or onto its
    header, changes its kind; Return creates the new task in the same
    section.
  - iPhone: the leading swipe and the long-press menu offer 置顶 and 长期
    (it only had 置顶). The list now uses the Mac's order (open before
    done, then the manual order) instead of most recently edited, so both
    devices show the same list. Search results stay one flat list.
  - Editors on both have a 长期 chip beside 置顶 (mutually exclusive).
  Sections are derived from the existing `pinned` / `longTerm` flags
  (`TodoGroup`, `TodoListLayout`, one `Note.toggleTodoGroup` rule for every
  menu and swipe), so nothing changes in sync.

### Changed

- **The trash keeps tasks for 30 days**, not 24 hours
  (`SyncTimer.trashRetention`). 24 hours was a sync-safety minimum from
  when the trash flag didn't sync; with the trash in `deletedAt` a longer
  window is safe. 「清空回收站」 and 「彻底删除」 still delete right away,
  and archived tasks are still kept for good.

### Fixed

- **Unpinning could leave a hidden long-term mark.** The editors' 置顶
  toggle and the iPhone's swipe wrote `pinned` alone, so unpinning a 长期
  task left `longTerm` set and pinning it again silently made it 长期.
  Every control now writes through `Note.todoGroup`.
- **The one-time trash repair missed notes carrying only the old flag.**
  `Note.deleted` read in Swift is `NSManagedObject.isDeleted` once the
  note is saved (which is also why a trashed note used to come back after
  the next save); `TrashRepair` now finds those notes with a query.
  `TrashPurgeTests` had been failing since 1.14.5 because it still built
  its data with that flag and a 24-hour window; it now covers the
  `deletedAt` rule, the 30 days, and repair-before-purge.

## 1.14.5 — 2026-11-13

macOS and iOS together, both 1.14.5 (Mac 51, iOS 52) — the iPhone's first
update since 1.14.0, so it also picks up what 1.14.1–1.14.4 changed in the
shared stats (more meeting apps and typing counts recorded by the Macs).

### Fixed

- **Trashed notes came back.** The trash was the `Note.deleted` flag,
  whose name collides with `NSManagedObject.isDeleted` (KVC key
  `deleted`): CloudKit mirroring read that and always uploaded `false`.
  A trashed note never left the other devices, and returned on this one
  at the next import of its record. The trash is now `deletedAt != nil`
  (that field syncs); every read goes through `Note.isTrashed` or a
  `deletedAt` predicate, and `deleted` is still written for older clients.
  `TrashRepair` runs once per device at launch, before any purge: a note
  edited after its trash stamp stays (stamp cleared); one untouched since
  goes back to the trash with a fresh 24 hours.
- **Checklist rows lost the first pinyin letter** in a new list's first
  row: the row published the input method's marked text, the write
  re-rendered and refocused the field, and its select-all let the next
  key replace it. Marked text is no longer published, the field isn't
  reset mid-composition, and refocus puts the caret at the end.

## 1.14.4 — 2026-11-13

macOS only. The iPhone stays on 1.14.0.

### Fixed

- **Pasting text into a note did nothing** (since 1.13.0). The body
  editor narrows `readablePasteboardTypes` to plain text, and with that
  `pasteAsPlainText` silently inserts nothing, so every paste copied from
  outside Doris was lost; images and copies from another note took other
  paths and still worked. `paste(_:)` now reads the pasteboard's string
  and inserts it itself, still as plain text in the note's own style.

## 1.14.3 — 2026-11-12

macOS only. The iPhone stays on 1.14.0.

### Improved

- **The Today card's token number covers every Mac.** 「TOKEN 用量 · 今日」
  read only this Mac's `TokenStore`; it now sums the synced `ActivityDay`
  rows, the same numbers as the Stats page and the notch.
- **Reset today's typing.** Settings → typing has 「清零今天…」 (with a
  confirmation): this Mac's words for today go back to zero, in every row
  it wrote today. Other Macs and earlier days are untouched.
- **Words per app, for diagnosis.** The typing helper keeps today's words
  per app in `~/.doris/ipc/typing/apps.json`: bundle IDs and numbers
  only, never text, local to the Mac.

### Fixed

- **Typing counted far more than was typed** (35k words in a day of
  little typing on one Mac). Two holes in `TypingCounter`:
  - Any key counted as typing, arrows, Page Down and shortcuts like ⌘K
    included, and after one, everything new in the field was credited: a
    chat's draft, a document loading as it scrolls, another file. Now only
    keys that produce or edit text count (`TypingRules.isTypingKey`), and
    one settle credits at most `keys × 4 + 2` words.
  - With no key at all, any pure insertion counted (meant for
    dictation), which also caught content loading into a field. Now the
    caret must sit right after the insertion, as it does after dictation
    or a voice input method, and one insertion credits at most 300 words.
  Input posted by software still counts in full: Typeless and other voice
  tools paste with a posted ⌘V or type with posted keys.

## 1.14.2 — 2026-11-10

macOS only. The iPhone stays on 1.14.0.

### New

- **Meeting time counts more apps.** Besides Feishu, international Lark
  (`com.larksuite.larkApp.iron`, which wasn't recognised, so a Lark
  meeting counted 0), Zoom, Tencent Meeting (腾讯会议) and DingTalk (钉钉).
  Each app has its own rule in `MeetingDetector`: Feishu / Lark count
  only their separate meeting process (mic or speakers); Zoom and Tencent
  Meeting count while they use the mic or speakers; DingTalk, which also
  plays message sounds and videos, counts only while it holds the mic.
  Bundle IDs match by prefix, so a helper process carrying the audio
  counts as its app.

### Improved

- **Each notch icon opens its own page.** In the popup, the typing
  number opens Stats on Typing, the meeting number on Meetings, the
  Token number on Token, and the cat opens the tasks (待办) tab.
  Clicking the same icon again closes the popup; clicking another
  switches pages. The icon under the pointer is found from each cell's
  on-screen frame, so the gaps between them still count.
- **The numbers' right-click menu is the cat's.** 打开主窗口 / 立即同步 /
  设置… / 退出 Doris, item for item; on a number, 打开主窗口 lands on that
  number's Stats tab.

### Fixed

- **High CPU use (around 80%).** Every token collection pass fetched
  every stored `TokenUsageEvent` (1.85M rows on one Mac, ~84 s per pass)
  just to check for duplicates, and each log append triggered another
  pass. The pass now looks up only the new samples' dedup keys (in
  batches of 500, against the unique index), and log changes start at
  most one pass every 10 seconds. A manual Rescan is not throttled.
- **The hover card no longer wraps or clips.** The tip window measured
  its content right after swapping it, before SwiftUI had laid out the
  new card, so it was sized for the previous one: big numbers wrapped
  ("13.6 / M") and the footer line was cut off. Each tip now gets a fresh
  hosting view, measured before it's shown.

---

## 1.14.1 — 2026-11-09

macOS only. The iPhone stays on 1.14.0.

### Improved

- **Clicking the notch numbers works like clicking the cat.** A left
  click opens the popup on its Stats page and a second click closes it.
  A right click opens the main window on Stats; the numbers no longer
  have a context menu (their settings are in Settings → 统计与刘海数字).

---

## 1.14.0 — 2026-11-07

Stats: how many tokens your AI tools used, how long you spent in Feishu
meetings, and how much you typed — on a new Stats page, as numbers
beside the notch, and on the iPhone's Today screen. Every Mac on the
same iCloud account adds to the same totals.

### New

- **A Stats page on the Mac** (the old Tokens tab). Pick Token, 会议 /
  Meetings or 打字 / Typing; each has today, 7 days, 30 days and all
  time, a bar chart with the daily average (hover a bar for its day),
  and, when more than one Mac reports, a per-device breakdown and a
  device filter. Token adds a by-tool ring and a by-model list. The
  token sources and Rescan sit below it.
- **Numbers beside the notch.** Choose up to three (Token, meetings,
  typing) in Settings → 统计与刘海数字, their order, whether the cat sits
  left, right or between them, and whether they show today or the last
  7 days. Beside a MacBook notch two numbers stack in one column and
  each side takes only the room it needs; on an external screen or a
  screen edge the cat and its numbers stay centred as one shape. Hover
  them for a card with all three — today, 7 days and the daily average,
  with the week's bars; click to open Stats.
- **Meeting time.** Doris notices when Feishu (飞书) is using the
  microphone or speakers and counts that time, muted or not. Only
  totals per day are kept, not individual meetings.
- **Typing.** A small helper, DorisTyping, counts the words you end up
  with in other apps — typed, dictated or pasted, Typeless and other
  voice tools included — and hands Doris only the count; the text
  itself is never kept or logged. It needs its own Accessibility switch
  (turn it on in Settings → 统计与刘海数字; if it isn't in the
  Accessibility list, drag it in from the Finder window that opens). Terminals aren't counted.
- **The iPhone shows them too.** A Stats card on the Today screen shows
  today's three numbers and the week's bars; tap it for the same Stats
  page as the Mac. The iPhone records nothing itself.

### How the totals merge

- Each Mac writes its own rows (one per launch per day), so devices
  never overwrite each other. Words add up; tokens are taken per Mac
  (and per tool and model) before adding, so rescanning the same logs
  never counts twice; meeting time is the union of 30-second slots, so
  two Macs in the same meeting count it once.

---

## 1.13.1 — 2026-11-01

Fixes the Mac's two-column window, names the highlight menu, and tidies
the wording across both apps. The iPhone app ships here for the first
time since 1.12.0, so it also brings 1.13.0's bold, underline and
highlight.

### Fixed

- **The Mac app no longer crashes in two-column mode, and the right
  column can be edited at any zoom.** The columns were an AppKit
  `HSplitView`; under the zoom's scale effect it drew in one place and
  took clicks in another, and its nested hosting views could loop on
  layout until AppKit killed the app. They're plain SwiftUI columns now,
  with a divider you drag to resize the list (the width is remembered).
- **One click selects a task in the left column.** Clicking into a
  row's title or a checklist item also shows that task on the right.

### New

- **Turn two columns off.** A button at the right of the filter bar
  (shown only when the window is wide enough) switches between one and
  two columns; the choice is remembered.
- **A named 高亮 / Highlight menu.** On the Mac the format bar reads
  B · U · pen · 高亮 ⌄: the pen highlights yellow (⌘⇧H), and 高亮 ⌄
  opens the colour list (yellow, green, red, clear) with real coloured
  dots instead of black ones. The iPhone keyboard bar gets the same
  高亮 ⌄ button.

### Improved

- **Wording review across both apps and both languages.** A to-do is
  「任务」 everywhere and the main tab is 「待办」 / "To-dos"; the same
  action now has the same words (恢复, 取消归档, 添加, 标为已完成 /
  标为未完成); Chinese punctuation is full-width. Text that described
  the wrong behaviour is fixed: the trash says tasks are cleared after
  24 hours, and the Mac editor's button is 「归档」 (it always archived,
  but said it would delete). The full list, with a glossary, is in
  `docs/copy.md`; `scripts/copy-inventory.py` regenerates it.
- **The iPhone widget follows the app's language**, dates included.
  The language choice is mirrored into the App Group so the widget can
  read it.

---

## 1.13.0 — 2026-10-30

Bold, underline and highlighting in notes, on both the Mac and the
iPhone; a two-column Mac window; and a main window that stays put.
Both apps are on 1.13.0 again.

### New

- **Bold, underline and highlight in note text.** Highlights come in
  red, green and yellow. On the Mac: the format bar above the note,
  the right-click Format menu, or ⌘B / ⌘U / ⌘⇧H (yellow). On the
  iPhone: the bar above the keyboard, or Format in the selection menu.
  Formatting shows the same on both devices; marks are stored as
  `**bold**`, `<u>…</u>` and `<mark red|green|yellow>…</mark>` inside
  the note's text, so older clients still show the words.
- **Two columns on a wide Mac window.** At 860 pt and up, the TODO tab
  shows the list on the left and the selected note on the right (like
  Evernote). The notch popup and narrow windows keep the single column.

### Fixed

- **Clicking the notch logo no longer closes the main window.** The
  logo now only opens and closes its popup; the main window (from the
  menu bar or the Dock) is independent and closes only when you close
  it.
- **The popup is never clipped.** The window has a minimum size that
  follows the zoom level (⌘+ / ⌘−) and is kept on screen; when space
  runs short the header drops the date, then the tab labels, then the
  wordmark, instead of cutting buttons off.

---

## 1.12.2 — 2026-10-21 (macOS)

Checklist dragging that actually works on the Mac, and a leaner app: the
animated character pane is gone, the character lives on in the notch
logo and the desktop pet. iPhone stays on 1.12.0.

### Fixed

- **Dragging a checklist item works.** The grip used the system
  drag-and-drop, which on the Mac showed the item's preview but never
  dropped it, and its blocking slide-back animation could wedge the app.
  The grip now tracks the mouse itself: the item rides under the
  pointer, the others slide aside, and it lands where you let go — with
  its images.

### Removed

- **The animated character pane** — the left column of the window the
  notch and pet open, and its toggle in the header and in Settings
  ("显示卡通助手"). Dragging items sideways kept setting off its
  animations. The weather it showed is still on the Today tab's summary
  card (without the wind / UV detail).
- **About 90 MB of unused character art** — the "walking" and "confused"
  clips (never played since the pane went) and a legacy copy of the
  girl's animation. The app is about 100 MB smaller (DMG 274 → 177 MB).

### Changed

- The desktop pet no longer piles up unseen "Z" sleep particles while it
  dozes (they were only drawn in the pane).
- Releases no longer leave a runnable copy of Doris in `build/`: macOS
  could launch one of those old copies instead of the installed app
  (it once started 1.8.3).

---

## 1.12.1 — 2026-10-20 (macOS)

### Fixed

- **The checklist drag grip can be grabbed.** It showed when the pointer
  was over an item, but it sat in the margin outside the item's own
  area — so moving toward it counted as leaving the item, and it
  vanished before the pointer got there. The margin is now part of the
  item, and the grip stays put until you grab it.

iPhone stays on 1.12.0 (no change there).

---

## 1.12.0 — 2026-10-20

Put a checklist in the order you'll do it — drag its items around on
the Mac and the iPhone. Both apps are on 1.12.0 again.

### Added

- **Drag checklist items to reorder them.** On the Mac, hover an item
  and drag the grip that appears at its left; on the iPhone, long-press
  anywhere on an item and drag. The other items slide aside as you go,
  and images under an item move with it. Ticked items stay where you
  put them — a checklist is an order of steps, so nothing sinks to the
  bottom. (The item you're typing in keeps its long press for selecting
  text.)
- **⌃⌘↑ / ⌃⌘↓ on the Mac** move the item you're typing in up or down.
- **Drag to resize images on the Mac** (from 1.11.1's Mac work): hover
  an image in a note's body or a checklist and drag the handle at its
  bottom-right corner; it steps through 小 / 中 / 大 / 全宽.

### Changed

- On the Mac, a checklist leaves a narrow margin on its left for the
  drag grip.

---

## 1.11.1 — 2026-10-14 (iOS)

Images in the iPhone note editor behave the way you'd expect. iPhone
only; the Mac side of this work (drag to resize) ships with the next
Mac release.

### Improved

- **Tap an image to see it full size; long-press it for the options**
  (小 / 中 / 大 / 全宽, view full size, delete). Before, a tap opened the
  menu.
- **Pull down to close the full-size view**, as in Photos (at normal
  zoom; zoomed in, a drag still pans).

### Fixed

- **✕ closes the full-size view again.** In the editor the viewer is
  presented from UIKit, where SwiftUI's dismiss does nothing; it now
  closes itself explicitly.

### Mac (released in 1.12.0)

- **Drag to resize images** in the note body and in a checklist's image
  rows: hover an image and drag the handle at its bottom-right corner;
  the width steps through the four sizes a note stores. Clicking still
  opens the size menu.

---

## 1.11.0 — 2026-10-12

Quick actions where you look first — the big iPhone widget and the Mac's
desktop card — and a fix for tasks that wouldn't stay reopened. The
iPhone app jumps from 1.9.0 to 1.11.0 to match the Mac.

### Added

- **Buttons on the large iPhone widget: 添加 · 专注 · 拍照.** Add opens a
  one-line sheet (due today by default). Focus opens a picker — today's
  tasks first, 15 / 25 / 45 minutes, or a focus on nothing in
  particular — and goes straight to the dial. Photo opens the camera
  and turns the shot into a task with the photo in its body. The list
  makes room for the bar, so no row gets cut off.
- **Add and focus from the Mac's desktop card.** 添加任务 opens a field
  right in the card: type, Enter, and it's on today's list (the field
  stays open for the next one). 专注 is a menu of today's tasks and
  lengths. While a focus runs, the card shows its countdown and Stop.

### Fixed

- **A reopened task stays open.** A checklist with every item ticked
  counted as done no matter what, so marking it not done changed the
  editor but every card still showed it completed. A task is now done
  only when it's marked done; ticking the last item still marks it done
  for you, and the focus timer now does that too.

---

## 1.10.0 — 2026-10-03 (macOS only)

AI agents on your Mac can work with your tasks. Ask Claude Code or Codex
to "add a to-do for tomorrow", "what's left today", or to break a task
into steps — and watch them tick the steps off as they go.

The iPhone app is unchanged and stays at 1.9.0; its next release takes
the same version number as the Mac.

### Added

- **Doris as an MCP server.** `doris mcp` lets agents list, read,
  create and update your tasks, tick off checklist items, complete and
  archive tasks. Nothing can be deleted — archive is the strongest
  action, and you can undo it. Changes sync to your iPhone like any edit.
- **One-click setup** in Settings → Agents (MCP) for Claude Code and
  Codex, plus a config to copy for other local clients (Claude Desktop,
  Cursor, LM Studio). ChatGPT itself can't connect: it only reaches MCP
  servers on the internet, not on your Mac.
- **You see what agents do.** Every change shows as a banner in the
  notch ("Codex 更新了「…」"); click it to open the task.
- **Control.** A switch makes agents read-only. An optional, clearly
  marked note in CLAUDE.md / AGENTS.md tells agents to use Doris for
  to-dos.
- **Built for agents to learn quickly:** short instructions, tool
  descriptions that carry the rules, today's date in every answer,
  errors that say how to fix the call, and three ready-made prompts
  (`today`, `plan`, `wrapup`).

### Fixed

- Clicking a banner that points at a task now opens it in the main
  window.
- `doris --version` reports the app's version.

---

## 1.9.0 — 2026-10-01

Pictures in notes. Put an image anywhere in a note's text — a screenshot,
a photo, a diagram — and write around it.

### Added

- **Images in the note body.** On the Mac, paste an image (⌘V), drag one
  in from Finder or a browser, or use the new image button above the
  note. On iPhone, tap the photo button in a note's toolbar, or paste.
  Each image sits on its own line between your text, and syncs to your
  other devices with the note.
- **Four sizes.** Click (or tap) an image to make it small, medium,
  large or full width, view it full size, or delete it. Full size opens
  in Preview on the Mac; on iPhone you can pinch, double-tap to zoom and
  share or save it.
- **Checklists too.** In a checklist an image is its own row under the
  item it illustrates. Paste one while typing an item and it goes right
  below it.

### Changed

- Images are stored at up to 2048 px on the long side, as JPEG unless
  they have transparency, so a full-resolution screenshot or photo
  doesn't weigh down sync. Lists and search show 「[图片]」 in place of
  an image.
- The 今日 widget leaves more room around the "之后" divider when
  there's space for it.

Update every device to see images everywhere: 1.8.x shows an image as a
line of text (`![](doris-image:…)`) and keeps it intact.

---

## 1.8.4 — 2026-09-30

Archived tasks are kept for good. Until now Doris deleted them a month
after you last touched them, on every device.

### Fixed

- **Archived tasks are no longer deleted.** Every sync, each device
  permanently removed archived tasks that hadn't been edited for 30 days —
  a rule left over from when "archive" meant "recently deleted", which it
  hasn't since 1.0. The deletions synced, so they were gone everywhere.
  Archived tasks now stay until you delete them; only the trash is
  emptied, 24 hours after something goes in it.

- **The iPhone's "Delete" button on a task was really Archive.** It is now
  labelled Archive, and says the task is kept and can be restored. To
  delete, swipe the task in the list. On the Mac, the Settings tab that
  lists archived tasks is called "Archived" instead of "Recently Deleted".

### Changed

- **The 今日 widget shows the week ahead when there's room.** On a light
  day, medium and large widgets list the next seven days' tasks below a
  "之后" divider, in smaller rows with the weekday. Today always comes
  first — upcoming tasks only fill the space left over. The widget now
  lays itself out by its actual height, so rows no longer get cut off at
  the bottom of the medium size without being counted.

---

## 1.8.3 — 2026-09-25

Claude Code and Codex task-done notifications work again — they had been
failing silently since early August. The light themes are rebuilt, the
今日 card and widget now mean "today", and the iPhone gets its colours back.

### Fixed

- **Claude Code and Codex notifications arrive again, and stay working.**
  Both hooks called the CLI at a fixed path inside `/Applications/Doris.app`;
  when the app was no longer there, every notification failed and nothing
  said so — Settings still showed "Registered", because it only checked
  that *a* CLI existed. Doris now keeps `~/.doris/bin/doris` pointed at
  whichever copy of itself is running and rewrites registered hooks to call
  it at launch, so moving or reinstalling the app no longer breaks them.
  Settings flags a hook that can't run, with a Repair button.

- **Registering Codex from the app now actually works.** The Codex hook was
  a shell script the app wrote, and macOS refuses to run scripts written by
  a sandboxed app. It is now a link to the Doris CLI, which the system does
  run. Existing setups are converted at launch; `config.toml` is untouched.

- **The iPhone app uses the default theme again.** Since 1.8.2 moved the
  character art to the Mac, the iPhone couldn't read its theme and fell
  back to an old pink-and-cyan palette. The home-screen widget now matches
  the app too.

- **Typing Chinese with the pinyin input method on the Mac.** Pressing ↓ in
  the candidate list moved to the next task instead, and dropped what you
  were typing. The arrows now go to the input method while it's composing.

### Changed

- **Light themes, all three packs.** Cards are white sheets with a soft
  shadow instead of glass that melted into the page; accent colours are
  deepened so text on them is readable (they were tuned for black
  backgrounds); "due today" is amber instead of a yellow you couldn't see;
  the scanlines and heavy colour halos are gone from light mode. On
  iPhone, the title bar no longer goes blank in light mode. Dark mode is
  unchanged, except that critical events are always pink — in some packs
  they had been the same colour as ordinary ones.

- **The 今日 desktop card and iOS widget show today.** They list what is
  due today or overdue; anything later folds into a "later" row (on the
  Mac, click to expand). Dates and sub-task progress no longer compete for
  the same spot, so a task with sub-tasks shows its date. The card's
  options moved to a right-click menu.

- **A settings button in the Mac main window,** next to the theme toggle.

---

## 1.8.2 — 2026-08-22

A dragged card no longer blinks out of existence, and the iPhone app is a
fiftieth of the size it used to be.

### Fixed

- **Dragging a pinned card no longer leaves an empty dashed slot behind.**
  Releasing a card left a hole where it used to be for two or three seconds
  before it reappeared. Three separate things were stacked underneath that:
  the drop action never ran at all (SwiftUI's default drop proposal refuses
  the drop unless you state one, so the release was silently declined and a
  2.5s timeout was quietly ending every drag); releases that landed outside
  the grid — on the weather card, a section header, the space below — had no
  drop target to land on; and once a drop did finally register, the card
  faded back in over another third of a second on top of the system's own
  drop animation. Live reordering worked throughout, which is exactly why
  this took so long to see. All three paths now settle in well under a
  second, and the card itself snaps back in a single frame.

### Changed

- **The iPhone and iPad app is now about 6 MB, down from 528 MB.** The
  menu-bar character and desktop pet are macOS features, but their artwork —
  roughly 2,990 frame-by-frame PNGs — was declared on a target that iOS also
  links, and SwiftPM copies a target's resources into every product that
  links it. So the art shipped inside the iPhone app, then again inside the
  widget extension. It now lives in a macOS-only package. Nothing about the
  macOS app changes; it draws exactly the same artwork as before.

---

## 1.8.1 — 2026-08-21

Three fixes, no new features. The first one is why one Mac quietly held a
different set of notes from the iPhone for three months.

### Fixed

- **Local builds now use the live iCloud database.** CloudKit picks its
  environment from the signature, so a Mac build signed for development
  mirrored into the *Development* database — one no other device reads.
  Nothing looked wrong: syncing reported success and the pending-upload
  count still drained to zero; the records just went somewhere else. The
  entitlements now pin every build to Production, and Settings names the
  database it is actually talking to, in orange when that isn't
  Production. Editing the push environment cannot fix this — Xcode
  rewrites that key during signing — which is why it went unnoticed.

- **A dragged pinned card no longer leaves an empty dashed hole.**
  Releasing a card anywhere outside a drop region — the weather card, a
  section header, off the edge — left the gap sitting there for a full
  20 seconds. The system drag reports no cancellation, so a watchdog was
  the only way back, and it was timing the drag from its start; it now
  measures time since the drag last moved, and recovers in 2.5s without
  ever cutting a slow deliberate drag short.

- **The caret in a new sub-task starts where it belongs.** It sat well
  below the checkbox and only snapped into place once you typed the first
  character: the text field published no baseline, so the row aligned the
  checkbox against the field's bottom edge, which moves with the reported
  height. Measured on device, the gap went from 16.2 pt to 0.5 pt.

---

## 1.8.0 — 2026-08-04

The first release with a website: <https://doris.gavin.pub>. Everything
below shipped in 1.7.x builds that were never published as releases, so
this is where they actually reach you.

### Added

- **A visible focus button on every task row.** Starting a pomodoro was
  buried in the right-click menu, while sub-tasks had a ▷ button all along.
  Idle it offers 15 / 25 / 45; running on that task it becomes a stop
  button, and it stays visible (unlike the hover-only archive/delete pair)
  because it doubles as the "which task am I on" indicator.
- **Double-click a task row — or press ⌘↩ — to open it.** The toolbar
  button stays. Costs in-row double-click-to-select-word.

### Changed

- **macOS task rows are easier to hit.** The title was 11pt (`.subheadline`
  resolves to 11 on macOS, 15 on iOS); it's now 14pt, which also gives a
  taller caret to aim with. And because an `NSTextField` is exactly
  text-high, the row's padding used to be dead space — clicking just above
  the glyphs did nothing. The field now owns that padding, roughly doubling
  the editable area without making rows much taller.
- **A rebuilt due-date picker.** Presets first (today / tomorrow / weekend /
  next week), then a calendar drawn in-app. macOS's `.graphical` DatePicker
  keeps its own intrinsic size, draws a blue system bezel that reads as an
  error box on a dark panel, and gives ~11pt day cells — none of it
  reachable from SwiftUI.

### Fixed

- **Pinyin (and any marked-text IME) input on iOS.** Composition kept
  collapsing to raw letters mid-word, as if Return had been pressed. Three
  causes, all "a view rebuild commits the input method's buffer": the
  checklist field assigned its text on every update pass, its coordinator
  published half-composed text upward, and every keystroke in a title
  re-sorted the notes query that the open editor was resolved from.
- **A long-press could leave a pinned card as an empty dashed outline** for
  the rest of the session — the drag state cleared only when a card was
  dropped *onto another card*, and on iOS a long-press alone starts a drag.
- **Due dates picked in the popover never scheduled a reminder.** They set
  the date without telling `DueDateNotifier`; only the right-click menu did.

## 1.7.1 — 2026-07-28

### Fixed

- **A long-press could turn a pinned card into an empty dashed outline for
  the rest of the session.** Starting a drag hid the card (its snapshot is
  what follows your finger, so the slot becomes a gap), but the state that
  hid it was only cleared when the card was dropped *onto another card*.
  Release anywhere else — in the space between cards, outside the grid, or
  without moving at all — and the card stayed invisible until the app was
  restarted. On iOS a long-press alone begins a system drag, so simply
  pressing and letting go was enough to trigger it. Drops that miss a card
  are now caught by a backstop behind the grid, and a drag that never
  reports a drop (cancelled, or released outside the app — the system gives
  no callback for either) times out and restores the card.

## 1.7.0 — 2026-07-28

Token stats now count your local LM Studio models.

### Added

- **LM Studio token usage.** Both the GUI chats and — more usefully — every
  request served by LM Studio's local server. The server is the layer
  everything funnels through, so this counts your own code, the `lms` CLI,
  and any agent pointed at `localhost:1234`, not just the app's own chat
  window. Cost is 0 (they run on your Mac); the point is volume.
  - GUI chats come from `~/.lmstudio/conversations/`. There's no per-message
    date in that file, but each step's id is `<epochMillis>-<random>`, so
    generations land on the day they actually happened rather than being
    smeared onto the conversation's last-modified date.
  - Local-server usage comes from `~/.lmstudio/server-logs/`, where each
    answered request is logged with an OpenAI-shaped `usage` block. This
    requires LM Studio's **File Logging Mode set to `full`** — on the default
    `succinct` the response bodies are never written. Doris says so in the
    source's status row instead of quietly counting nothing.
  - The two can't double-count: GUI chats don't travel over the HTTP server.

### Fixed

- **A source added in a later version stayed invisible.** The set of enabled
  token sources is persisted, so an install that predated a new adapter never
  had it in its set — you'd upgrade and simply see no data, with nothing
  explaining why. Zero-config sources are now switched on the first time an
  install sees them; a source you deliberately turned off is never
  re-enabled.

## 1.6.2 — 2026-07-27

iCloud sync fixes. If you have both a Mac and an iPhone, this is the
important one — inbound sync on iOS never worked, and the app said it did.

(1.6.1 was cut for the first fix below but superseded before release.)

### Fixed

- **iOS never received changes from other devices.** SwiftData's CloudKit
  mirror imports remote changes only when a subscription push wakes it, and
  the iOS app had none of what that requires: no `aps-environment`
  entitlement (so APNs could not deliver to it at all), no
  `remote-notification` background mode, and no registration call. Notes
  archived, unpinned, or created on the Mac simply never arrived — one
  unpinned note was a month stale — and neither waiting nor relaunching
  helped, because there was no inbound path to wait for. macOS had all of
  this from the start, which is why only the phone drifted.
- **"Sync succeeded" was reported without checking whether syncing worked.**
  Success meant "the local save worked and the iCloud account is reachable"
  — never that anything was exchanged. So the phone showed a healthy green
  status the entire time it was silently ignoring the cloud. Now a poke
  fails loudly when iCloud is on but the store isn't actually mirroring, or
  when this device can't receive pushes (so remote edits can't arrive), and
  with sync off it no longer stamps a "last synced" time for what was only
  a local save.
- **iCloud sync now defaults to ON.** It defaulted to OFF and the only
  automatic way to enable it was a *shell* environment variable
  (`DORIS_USE_CLOUDKIT=1`) — which cannot exist for an app launched from the
  home screen or Finder. A fresh install therefore had sync silently off.
  Existing choices are respected: only installs that never touched the
  toggle change. `DORIS_USE_CLOUDKIT=0` still forces it off for development.

### Notes

- A degraded container is now distinguishable from user intent:
  `SyncSettings.cloudKitEnabled` is what you asked for,
  `DorisRuntime.cloudKitActive` is what you actually got. Every sync
  indicator used to read the former, which is how "iCloud on" could display
  over a local-only store.

## 1.6.0 — 2026-07-26

Focus (pomodoro) on both platforms — highlight what you're doing right now.

### Added

- **Focus timer.** Start a 15 / 25 / 45-minute focus on any task *or*
  sub-task (right-click a task, or the ▷ button on a checklist row). One
  session at a time — this is a "what am I on right now" highlighter, not a
  stats tool. No history, no charts, no schema change: the session lives in
  memory + UserDefaults and survives a relaunch.
- **macOS: a countdown ring in the notch.** On a notched display the ring
  sits opposite the avatar, symmetric across the camera cutout; on any other
  screen edge it shares the avatar's tab, so the pair drags as one panel with
  one background and one opacity. Hover for the task name, click to jump
  straight to the task (a sub-task focus also drops the caret on that
  checklist line), right-click for duration / pause / stop. Clicking the
  avatar itself is unchanged.
- **macOS: the focus overlay follows the character.** Pull the avatar out to
  the desktop and the task name + countdown layer over the animation.
- **iOS: a full-screen dial.** Starting a focus opens one big ring with the
  clock inside it and a small ✕ to close. Closing leaves the clock running —
  a compact chip brings you back.
- **Ring states.** Running shows the remaining minutes inside the ring,
  paused dims it and shows `II`, finished turns it into a green check.
- **When a session ends** you're offered: keep going for another 5 / 15 / 25
  minutes, exit, or complete the task (which marks the task done, or ticks
  the focused checklist line).
- **Pause / resume.** Holding the clock freezes the remaining time rather
  than trusting the wall clock, so a paused session stays paused across a
  relaunch.

### Fixed

- **iOS showed trashed notes.** Today, the notes list, and the calendar
  timeline filtered out archived notes but not *trashed* ones — and since
  delete is a soft-delete (recoverable from Trash), anything you deleted kept
  showing up. Most visible as a pinned count that disagreed with macOS
  (which has always filtered both), which looked like a broken iCloud sync
  but wasn't: the data was in sync the whole time, iOS was just drawing rows
  it should have hidden.
- **macOS: an exit from the "focus done" prompt.** A completable task offered
  only Again / Break / Done — there was no way to dismiss the prompt without
  marking the task complete.

### Notes

- On iOS the end-of-session alert is a scheduled local notification, not an
  in-app timer callback: the 1 Hz countdown stops as soon as iOS suspends the
  app, so a phone locked to help you focus would otherwise never be told the
  session was over.

## 1.5.1 — 2026-07-14

A large CPU / energy fix, plus iOS checklist keys matching macOS.

### Fixed

- **Big CPU / energy drop.** The animated avatar and the shared window
  backdrop were redrawing every display frame even when idle or hidden —
  pinning a CPU core near 100% and tripping the macOS "using significant
  energy" warning. Now: the avatar pauses when its window is hidden or
  occluded and skips its particle effects in the compact sidebar, and the
  backdrop's halo + scanlines are static instead of animating continuously.
- **iOS checklist keys.** In a checklist note, **Return** adds a new item and
  **Backspace on an empty item** deletes it / merges into the previous row —
  matching macOS. Long items wrap; multi-line paste stays in one item.

## 1.5.0 — 2026-07-02

A hands-on desktop panel, plus the fixes that landed after 1.4.0.

### Added

- **The desktop panel is now interactive.** Tap a task's title to open it in
  place and edit its sub-tasks and text (the row was previously read-only
  apart from the done circle). A new control in the panel header adds an
  **opacity** slider (fades just the background, so tasks stay readable) and
  an **always-on-top** toggle. With always-on-top off, clicking the panel
  "peeks" it above other windows and it recedes when you click away.

### Fixed

- **Desktop panel no longer disappears** after the app relaunches or updates
  (closing it on quit was wrongly treated as "hidden by the user").
- **App icon** is always the default Cyber Cat on macOS (Dock) and iOS,
  regardless of the selected character pack.
- **Cross-mood avatar alignment** calibrated for every character pack, so the
  avatar no longer shifts position when it switches moods.
- **Codex token usage** no longer under-counts long sessions — the dedup key
  is now content-stable, with a one-time re-scan to recover lost history.
- **Tokens dashboard** keeps the cost column on a single line.
- Removed the recurring macOS "Doris wants to access data from other apps"
  prompt on Claude / Codex task completion (the CLI↔app inbox moved out of
  the App-Group container to `~/.doris`).

## 1.4.0 — 2026-06-22

Swappable characters, a lighter Today, and a trimmer token monitor.

### Added

- **Swappable characters.** Three full character packs — **赛博猫 / Cyber Cat**
  (the new default), **赛博·女孩 / Cyber Girl**, and **回形针 / Clip** — each ships a
  seven-mood animated avatar, a menu-bar / notch mark, an app icon, and its own
  light/dark color theme. Switch in Settings → Appearance → Character; the
  avatar, notch mark, Dock icon, and theme all change together.

### Changed

- **Today token-usage glance** is now a borderless gradient headline instead of
  a boxed card, with the local weather — condition, temperature, location —
  filling the right side.
- **Main window:** the avatar / detail split divider is draggable to resize the
  panes, and window-dragging is scoped to the header strip.
- **App icons** (macOS + iOS) now show the default Cyber Cat.

### Removed

- **Subscription-quota estimate.** The remaining-% / 5-hour-cap estimate and the
  Claude Code status-line capture are gone — they were never reliable. Token
  *usage* tracking (consumption + cost, by tool and model) is unchanged.

---

## 1.3.0 — 2026-06-21

Token usage monitor + a unified, borderless main window.

### Added

- **Token usage monitor (macOS).** Tracks token consumption across local AI
  CLIs (Claude Code, Codex) by parsing their on-disk logs — a home summary
  card (today's tokens + cost) and a full **Token** dashboard tab (today /
  7-day / 30-day / all-time totals + a per-day trend). Parsing follows
  ccusage's model: dedup on the `message.id`+`requestId` composite and scans
  both `~/.claude` and `~/.config/claude`. Cost is computed from per-model
  rates.
- **Subscription quota.** The Token dashboard shows the rolling 5-hour
  window. Opt into the **status-line capture** (Settings → Token) to surface
  Claude Code's real 5h + weekly remaining-% — the only supported source;
  otherwise it shows a usage estimate.

### Changed

- **Unified, borderless main window.** The main window and the expanded
  notch/pet dropdown are now one surface (avatar sidebar + tabs + Token),
  with mode-specific behavior: summoned from the notch/pet it opens beside
  the pet and dismisses on focus-loss; opened via "Open Main Window" it
  centers and stays until closed. Each mode remembers its own size. The
  window is borderless — a custom close button replaces the traffic lights,
  and Cmd-W closes it.
- **Long task / sub-task titles wrap** to show their full text instead of
  truncating to a single line.

### Fixed

- Main-window header tabs (and the sync / theme controls) were unclickable
  on macOS 26 (Tahoe); the header is reworked so they register clicks again,
  with no empty band above it.
- No more flash of the old dropdown at every launch.

## 1.2.2 — 2026-06-20

Faster iOS widget refresh + groundwork for swappable characters.

### Fixed

- **iOS widget refreshes closer to real-time after an edit.** 1.2.1 only
  asked WidgetKit to reload on the 60-second sync tick, on foreground, or
  at background-time — and a reload requested *as the app suspends* is the
  one iOS defers most, so an edit-then-leave still updated the widget only
  "a while later." The app now front-loads a (debounced) reload the instant
  data is saved, while it's still foreground — WidgetKit honors
  foreground-initiated requests far sooner. (iOS still ultimately schedules
  widget refreshes; this minimizes the part the app controls.)

### Internal

- **Character-pack framework (dormant).** Groundwork for swappable visual
  identities — animated character, portrait, pixel notch mark, and per-pack
  app icon (macOS Dock + iOS alternate icons). No user-facing change yet:
  only the built-in "小姑娘" ships, and the picker stays hidden until a
  second pack is added.

---

## 1.2.1 — 2026-06-13

Bug-fix release: the iOS home-screen widget now actually keeps up.

### Fixed

- **iOS widget no longer goes stale after an in-app sync.** Two causes:
  (1) the app asked WidgetKit to reload on *every* 60-second sync tick
  (plus every foreground/background) regardless of whether anything
  changed — exhausting WidgetKit's limited daily reload budget, so the
  one reload that mattered (right after you edit/sync) got throttled
  away; (2) the sync path saved a throwaway empty `ModelContext` instead
  of the live one, so edits reached the shared store only via autosave.
  Now a `WidgetReloadCoordinator` reloads **only when the widget-visible
  data actually changed** (a deterministic signature over pinned + dated
  notes), the sync path saves the live context, and a manual **"Sync
  Now" / pull-to-refresh forces an immediate widget reload**.

---

## 1.2.0 — 2026-06-11

Doris gets a personality — she reacts to your work, runs a little daily
ritual, and the desktop surfaces gain day/night moods.

### Added

- **The avatar reacts to your tasks.** She **celebrates** when you
  complete a task (or finish the last item of a checklist), **greets you
  once per day** the first time you open the app (morning ritual), and
  **looks alerted** when an agent banner appears. All reactions are
  gated by a new **Avatar activity** setting — **安静 / 标准 / 活泼**
  (quiet silences reactions; lively lets the small ones through too).
- **Due-date reminders.** Notes with a due date schedule a local
  notification at 09:00 on the day they're due — Doris "递纸条" so a
  deadline doesn't slip by. Cleared automatically when you complete or
  un-set the date. (macOS + iOS.)
- **Arrow-key row navigation in the macOS task list.** Press **↑ / ↓**
  while editing a task title to move the cursor between rows.
- **Open the main window from the desktop panel.** Click the panel's
  "Doris · 今日" title or the new window button in its header.

### Changed

- **Day/night avatar backdrop.** The cartoon's backdrop now follows the
  白天/夜间 (light/dark) theme: a daytime sky (sky-blue → pale horizon
  with a soft sun glow, starfield faded to faint dust motes) in light
  mode; the original deep-space night + full starfield in dark mode.
- **Light-mode contrast pass.** Neon pink/cyan are deepened in light
  mode for legibility, and the glow is made scarce — secondary panels
  (sticky notes, desktop panel) now use a dimmer stroke so the
  full-brightness glow reads as meaningful, not decorative.
- **Settings decluttered.** Removed dead toggles that no longer did
  anything (hex color preview, auto-backup daily, hot side, open bar).
- **iOS reloads widgets on backgrounding** so leaving the app after an
  edit gives a fresh widget immediately.

### Fixed

- **macOS Enter no longer creates a duplicate row.** A stale Return
  keypress could land on the freshly-focused new row and spawn a second
  empty task; a short debounce on row creation closes that race.

---

## 1.1.2 — 2026-06-08

Tactile Today cards, a more elegant widget, and sturdier task editing.

### Added

- **Live drag-reorder for pinned cards** (iOS + macOS, shared
  `ReorderableNoteGrid`). Drag a 置顶 / 长期 card and its neighbours
  **slide out of the way under your cursor** (spring-animated, reorder on
  hover); the dragged card leaves a dashed gap and the order persists on
  release. Replaces the old reorder-only-on-drop behavior.

### Changed

- **iOS Tasks widget redesign ("Calm Focus")** — hero count/date ledger
  header, a calm hairline-divided list with quiet accent dots, a 16pt
  checklist progress ring, LED section dots, and a rebuilt
  vibrancy-safe lock-screen layout. Tap-to-complete + all families kept.
- **macOS task & checklist editing** now uses AppKit-backed fields so
  the field editor's keys are interceptable: **Return** adds a new row
  directly below (cursor at its start); **Backspace on an empty row**
  deletes it and lands the cursor at the end of the previous row. New
  top-level tasks position by `order` so Enter always inserts below the
  current row, even after a drag.
- **iOS notes list decluttered** — sync status shows minute granularity
  (no live-ticking "X sec ago"); rows drop the running relative time;
  the note's creation time (to the minute) moves to the detail page.

### Fixed

- **iOS widgets read the local App-Group store directly**
  (`useCloudKit: false`). Standing up CloudKit inside a widget extension
  overran the CPU budget, couldn't finish a fetch before suspension,
  trapped on unsigned builds, and left the widget stale. The app owns
  the CloudKit mirror and now reloads the widgets on every sync tick and
  on app foreground.

### Known issues

- A macOS-only "Enter creates two rows" in the TODO list is under
  investigation (does not affect iOS).

---

## 1.1.0 — 2026-06-03

Desktop surfaces everywhere — float your tasks onto the Mac desktop and
onto the iPhone home/lock screen — plus a richer Today and a sturdier
agent-integration layer.

### Added

- **macOS desktop sticky notes** — right-click any note → **贴到桌面 /
  Stick to desktop** to float an editable mini-window above your desktop
  (`StickyPanel`, borderless non-activating `NSPanel`). It remembers the
  size you drag it to; closing and re-sticking resets to the default
  300×300. Stickies are device-local (not synced).
- **macOS always-on-desktop dashboard panel** — a compact, live
  (`@Query`) list of 置顶 / 长期 / 日程 tasks with inline tap-to-complete.
  Toggle it in Settings → 窗口 / 外观.
- **iOS Tasks widget** — home-screen + lock-screen widget showing 置顶 +
  日程 with **tap-to-complete** via an interactive `AppIntent`
  (`ToggleTaskIntent`), capability-matched to the macOS desktop panel.
  Joins the existing Events widget in the widget bundle.
- **Today — 长期 / Long-term bucket** — a third pin tier (alongside 置顶)
  for things you keep around indefinitely, with its own violet accent +
  ∞ icon. Right-click toggles 置顶 ⇄ 长期 (mutually exclusive).
- **Drag-to-reorder pinned cards** — pinned/long-term cards drag to
  reorder on both macOS and iOS; the order persists (`Note.order`) and
  syncs via CloudKit.
- **Collapsible cartoon assistant** — the dropdown + main-window avatar
  pane folds away, with a default-visibility setting ("显示卡通助手"). The
  dropdown pane auto-hides when the panel is dragged too narrow so the
  collapse control never clips.
- **Checklist sub-task progress on Today cards** — pinned cards now show
  live `done/total` from the note's markdown checklist.

### Changed

- **Checklist editor UX** — long items wrap instead of scrolling
  (macOS uses an AppKit-backed self-sizing field); Enter creates a new
  item with the cursor already inside it; Backspace on an empty item
  deletes it and merges the cursor into the end of the previous one.
  Completion is a *trigger*, not a forced state: ticking the last item
  completes the note, un-ticking reopens it.
- **Completion model centralized** — note-level done + "all checklist
  items ticked" fold into one `Note.isCompleted` helper, fixing
  surfaces that read the dead legacy `checklistItems` relationship.
- **Notification banners carry the agent's brand logo** — Claude Code /
  Codex completions show the real Claude / Codex icon instead of the
  Doris avatar, and stay on-screen +2s longer so "task done" is
  catchable.
- **Desktop surfaces share one visual language** — sticky notes, the
  desktop panel, and the iOS Tasks widget all use the adaptive cyber
  gradient + pink/cyan corner glow, per-section accent rails, and
  checklist progress pills.

### Fixed

- **Integrations wrote into the sandbox jail** — `register()` for Claude
  Code / Codex resolved `~` to the app's sandbox container
  (`~/Library/Containers/com.gavin.doris/Data/`), so the hook landed in
  a fake `.codex` / `.claude` the real tools never read. Now resolves
  the *real* home via `getpwuid`, gated by a
  `temporary-exception.files.home-relative-path.read-write` entitlement
  scoped to `/.codex/` + `/.claude/`.

### Internal

- New `apps/doris-mac/Doris-macOS/Sticky/` module: `StickyStore`,
  `StickyNoteView`, `StickyWindowManager`, `DesktopPanel*`.
- New `apps/doris-ios/DorisWidget-iOS/TasksWidget.swift` with the
  `ToggleTaskIntent` interactive intent.
- `Note.longTerm` is a new synced field — **redeploy the CloudKit
  Production schema** so it syncs cross-device (see `docs/release.md`
  step 7). Sticky/panel/avatar visibility state is deliberately
  device-local (UserDefaults), not a synced field.

---

## 1.0.0 — 2026-05-31

First stable release. Mac ships as a Developer-ID-signed download; iOS
ships to TestFlight against the same Production iCloud container.

### Added

- **Today + calendar surfaces** ported across all three views (mac main
  window, mac dropdown popup, iOS) from one shared component set, with
  day-collapsible event lists and TODO due-date chips.
- **App integrations registry** (Settings → 应用集成) with one-click
  auto-register for **Claude Code** (`~/.claude/settings.json` Stop
  hook) and **Codex** (native `notify` hook in `~/.codex/config.toml`
  wired to a Doris dispatcher — works for the Codex desktop app *and*
  CLI; the earlier shell-rc-wrapper, terminal-only, was replaced).
- **`doris` CLI embedded + signed inside Doris.app**, with a first-run
  wizard to symlink it into PATH; CLI manual bundled as a PDF in the
  download.

### Changed

- **Notification UX overhaul** — half-height banners, tighter corners,
  `reminder` default level, banner-click opens the source app.
- **Full localization pass** (English ⇄ 中文) across Settings, sidebar,
  wizard, and lists via the shared `L()` helper.
- **Sync feedback parity** between Mac and iOS; CloudKit gated behind a
  code-signing check so unsigned dev builds no longer crash on launch.

### Fixed

- **CloudKit hard-delete race** — soft-delete tombstone pattern
  (`SyncTimer.purgeTombstones`) so deletions converge across devices.
- **Claude Stop hook** emitted `--click` (unknown to the CLI), exiting
  64 every session — now `--click-url`.

---

## 0.2.0 — 2026-05-21

First Developer-ID-signed + notarized release. Ready for distribution
via DMG download.

### Added

- **App integrations** (Settings → 应用集成): pluggable
  `IntegrationProvider` framework so Claude Code / Codex / ChatGPT
  task-completion notifications route through Doris instead of macOS
  Notification Center.
  - Claude Code: full automatic registration via
    `~/.claude/settings.json` Stop hook.
  - Codex / ChatGPT: `.manual` tier with tutorial links until those
    tools expose hook APIs.
- **`doris://notify` URL scheme** for triggering banners from
  `open doris://notify?title=...&source=...&click=...`. Useful for
  Shortcuts / web bookmarklets.
- **CLI man page** at `docs/cli-manual.md`, also bundled as PDF in
  the shipped DMG.
- **Doris CLI embedded inside Doris.app** at
  `Contents/Resources/doris`, signed with the team's Developer ID +
  hardened runtime + cli.entitlements (App Group only, no sandbox).
- **TODO row due-date chip** replaces the modified-at relative time;
  smart labels (今天 / 明天 / 周X / 5月20日), color-coded by urgency,
  click-to-open date picker.
- **Today tab** on mac main window + dropdown popup, mirroring iOS.
  Shared `TodayPinnedCard` / `TodayCalendarRow` across all three
  surfaces.

### Changed

- **Banner cards halved** in height (84pt → 42pt for auto-dismiss,
  108pt → 54pt for fix-mode), corner radius 22 → 10 (overall
  rectangular shape, lightly rounded).
- **Click-to-open** on a banner now opens the source app via its URL
  scheme (`claude://`, `chatgpt://`, etc.) using
  `NSWorkspace.OpenConfiguration.activates = true` — previously
  collapsed Doris's own dropdown instead.
- **Default integration level** raised from `info` (1.5s) to
  `reminder` (4s + orange progress bar) — info disappeared before
  the user could react to "task done".
- **Today tab section colors swapped**: pinned now pink (warm /
  attention), upcoming now cyan (calmer / scheduled).
- **Localization pass**: every Settings tab item, label, button, and
  toggle now flips between English and 中文 via the shared `L()`
  helper.
- **Hook command bug fix**: was emitting `--click` (unknown to the
  CLI), now `--click-url` — Claude Stop hooks were silently exiting
  64 every session before the fix.

### Internal

- Release pipeline: `scripts/release.sh` builds, signs, notarizes,
  and packages the DMG end-to-end via App Store Connect API key
  (`~/.appstoreconnect/private_keys/AuthKey_*.p8`).
- Provisioning: 5 bundle IDs auto-managed via
  `-allowProvisioningUpdates` with the team's Mac device registered
  for the Apple Development cert path.
- `docs/release.md` walks through the one-time signing setup.

---

## 0.1.0 — Initial pre-release

Foundation: SwiftData store, anchor + dropdown UI, IPC inbox/outbox,
CLI scaffold, CloudKit sync (when properly signed), iOS app, share
extension, widget, App Intents.
