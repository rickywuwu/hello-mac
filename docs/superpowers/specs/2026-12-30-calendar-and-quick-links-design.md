# Native macOS Calendar and Quick Links Design

## Intent

Hello macOS is being redesigned as a native SwiftUI/AppKit application. The app needs a local-first calendar and a fast launcher for frequently used browser monitoring pages, while keeping the rich note editor that already exists. The native shell should feel like a Mac workbench; only the note body editor remains in a local WKWebView so wangEditor can continue to provide tables, code blocks, lists, images, and selection formatting.

## Goals

- Replace the Tauri shell completely with a native macOS application.
- Use SwiftUI/AppKit for the window, navigation, calendar, Todo, quick links, settings, menu bar item, and keyboard shortcuts.
- Use one local WKWebView only for the rich note editor.
- Use SQLite through a small native repository layer; no cloud service and no network sync.
- Add a top-level `日历` view that aggregates Todo items and non-completable calendar events.
- Support start/end date and time, reminder offset, and common recurrence rules.
- Add a top-level `快捷链接` view and settings editor for many named browser monitoring links.
- Open a command-palette overlay with foreground double-Command and a reliable global `⌘⇧K` shortcut while Hello is running in the background.
- Open validated HTTP(S) links in the system default browser.
- Preserve existing logs, notes, Todo, deferred-tab, and settings data during migration.
- Produce a signed-ready `.app` and DMG build without Tauri.

## Non-goals

- No iCloud, Google Calendar, CalDAV, team sync, or cloud account.
- No reminders after the Hello process has exited. While Hello is running but hidden or behind another app, reminders and global quick links remain available.
- No global double-Command event tap in V0.1. Double-Command is foreground-only; `⌘⇧K` is the reliable background path.
- No full week/time-grid editor in V0.1. Use a month grid plus selected-day agenda first.
- No additional UI framework or third-party database abstraction unless the native SQLite wrapper proves insufficient.

## Constraints

- Existing Chrome extension repositories must not be modified.
- Tauri source, Rust code, Tauri plugins, Vite production entry, and Tauri build scripts are removed from the Mac app after native migration.
- Existing data must remain readable. The native app reads the current SQLite file at the existing app data location and performs an explicit schema migration.
- Existing backups without new stores must restore successfully with empty new stores. New backups include the new stores.
- All user data remains local. Opening a user-configured browser URL is the only intentional network action.
- The red window close action hides the main window and keeps the app process alive. The menu bar item provides `显示 Hello` and `退出 Hello`.
- Reminders use `UNUserNotificationCenter` for immediate local notifications while the process is alive. The scheduler is owned by the app process and deduplicates each occurrence.
- Deployment target: macOS 13.0 or newer, using `ObservableObject`/`@StateObject` where macOS 14 Observation APIs are unavailable.

## Approaches

### A. Keep Tauri and only restyle the HTML shell

This is the smallest code change but fails the native Mac quality goal: navigation, window behavior, global shortcuts, calendar, settings, and modals remain Web UI. Rejected.

### B. SwiftUI/AppKit shell + local WKWebView editor — chosen

Native SwiftUI owns the app shell, state, calendar, Todo, quick links, settings, menus, and lifecycle. A single `WKWebView` is used only in the note editor screen. SQLite is accessed through a native repository layer, and the existing data is migrated without passing through a web database.

### C. Fully native rich text editor

This would remove WKWebView but requires rebuilding HTML editing, images, tables, code blocks, lists, find/replace, and selection toolbar behavior with TextKit 2. It is too large for the current phase and risks data-format incompatibility. Reconsider only after the native shell is stable.

## Native application structure

```text
HelloMac/
├── App/
│   ├── HelloMacApp.swift
│   ├── AppModel.swift
│   └── AppCommands.swift
├── Models/
│   ├── Log.swift
│   ├── Note.swift
│   ├── Todo.swift
│   ├── CalendarEvent.swift
│   └── QuickLink.swift
├── Data/
│   ├── SQLiteDatabase.swift
│   ├── Repository.swift
│   ├── Migrations.swift
│   └── BackupService.swift
├── Features/
│   ├── Workspace/
│   ├── Calendar/
│   ├── Notes/
│   ├── Todos/
│   ├── QuickLinks/
│   └── Settings/
├── Services/
│   ├── ReminderScheduler.swift
│   ├── GlobalShortcutService.swift
│   ├── ExternalLinkOpener.swift
│   └── EditorBridge.swift
└── Resources/
    └── Editor/
```

The project uses a Swift Package executable target plus a small packaging script to create the `.app` bundle and DMG. This avoids introducing Xcode project-generation dependencies while retaining a native SwiftUI application binary.

## Data design

The native repository reads the existing SQLite `hello_records` and `hello_note_images` tables. Existing JSON records remain compatible. New records use the same `hello_records` table with new store names.

### Existing Todo extensions

Existing fields remain unchanged. New optional fields are added for calendar display and reminders:

```text
startDate: YYYY-MM-DD | ''
startTime: HH:mm | ''
endDate: YYYY-MM-DD | ''
endTime: HH:mm | ''
reminderMinutes: null | 0 | 5 | 15 | 30 | 60
recurrence: { frequency: none|daily|weekly|monthly|weekdays, interval: 1, until: YYYY-MM-DD|'' }
reminderNotifiedKey: string | ''
```

Legacy `dueDate`/`dueTime` continue to work. If a Todo has no `endDate`, `dueDate` is used as its calendar date. New explicit date fields take precedence. Completed Todo items remain visible in the selected-day agenda as history but do not trigger reminders.

### `calendarEvents` store

```text
{
  id,
  title,
  startDate,
  startTime,
  endDate,
  endTime,
  allDay,
  reminderMinutes,
  recurrence,
  notes,
  createdAt,
  updatedAt,
  reminderNotifiedKey
}
```

`startDate` is required. Empty `endDate` uses `startDate`. Empty `endTime` is valid for all-day/open-ended entries. V0.1 editing changes the whole recurrence series; single-occurrence exceptions are deferred.

### `quickLinks` store

```text
{
  id,
  name,
  url,
  group,
  sortOrder,
  lastOpenedAt,
  createdAt,
  updatedAt
}
```

Groups are free-text values, not a separate table. Only `http` and `https` URLs are accepted. `javascript:`, `file:`, `data:`, and shell commands are rejected before persistence and before opening.

## Calendar behavior

Top navigation becomes:

```text
工作日志 | 日历 | 工作笔记 | 待办 | 快捷链接
```

The native calendar view contains a month grid, selected-day agenda, and one primary `新建事项` action. Clicking a date selects it. The agenda shows:

- Work log marker; clicking it opens that date's log.
- Todo rows with completion state, priority, and time.
- Calendar event rows with time range, reminder, and recurrence summary.

`新建事项` offers `待办事项` and `日程事件`. Todo creation writes to `todos`; event creation writes to `calendarEvents`.

V0.1 recurrence choices are none, every day, every week, every month, and weekdays. Weekly recurrence uses the start date's weekday. Monthly recurrence clamps an invalid day to the last day of that month. `until` includes the final day. The UI keeps interval at 1 in V0.1. Editing a recurring source changes the whole series; no exception records are created.

The reminder scheduler checks eligible occurrences every 30 seconds while the process is alive and calls `UNUserNotificationCenter`. An all-day item with a reminder uses 09:00 local time. A denied notification permission leaves calendar data usable and shows an actionable settings message.

## Quick links behavior

The native `快捷链接` page manages groups and links with name, URL, and ordering. It supports add, edit, delete, search, and “打开” testing. The launcher overlay shows a search field, grouped results, and recently opened links. Enter opens the highlighted item; arrow keys move through results; Escape closes the overlay.

Shortcut behavior:

- Foreground Hello: detect two Command key presses within 350ms with a local event monitor and open the overlay.
- Background Hello: register `⌘⇧K` with a native macOS global hot-key service and show/focus the main window before opening the overlay.
- If the global shortcut cannot be registered, show a settings warning and keep foreground double-Command behavior.
- Opening a link uses `NSWorkspace.shared.open` with the system default browser, not an embedded webview.

The red window close action hides the main window. A `MenuBarExtra` item provides `显示 Hello` and `退出 Hello`; quitting fully terminates the process and disables global shortcuts.

## WKWebView editor boundary

The editor is a single local `WKWebView` loaded from bundled resources. It receives the selected note HTML and sends debounced content/title changes back through `WKScriptMessageHandler`. The SwiftUI shell owns the note identity, save state, and SQLite writes; the web editor owns only rich-text editing state. No remote editor assets are loaded.

## Backup and migration

- Add `calendarEvents` and `quickLinks` to new backup exports.
- Treat both stores as optional when restoring older backups; missing stores become empty.
- Extend Todo JSON without requiring new fields in legacy records.
- Clear both new stores when the user resets work data.
- Include calendar event and quick-link counts in settings data statistics.
- Keep the existing Markdown export behavior and directory configuration.
- No migration deletes or rewrites existing Todo, log, note, or deferred records.

## Acceptance criteria

- The native SwiftUI app launches without Tauri or Vite at runtime.
- The top-level calendar view opens from native navigation and renders existing Todo due dates and logs.
- A user can create and edit a Todo or event on a selected date with start/end time, reminder offset, and recurrence.
- A recurring item appears on the correct visible dates without duplicate rows.
- A running but background Hello process responds to `⌘⇧K`; foreground double-Command opens the same overlay.
- Selecting a quick link opens only its validated HTTP(S) URL in the system browser.
- Closing the window hides it without stopping global shortcuts; the menu bar can show or quit Hello.
- Old backups restore without error; new backups round-trip calendar events and quick links.
- `swift test`, `swift build`, app bundle packaging, and DMG creation pass.

## Implementation calls left to the builder

- Keep calendar recurrence and date-range utilities pure and unit-testable.
- Keep SQLite access behind `Repository`; SwiftUI views do not execute SQL.
- Use explicit initializer injection for feature-local models and `@StateObject` for the root app model.
- Use enum-driven sheets for event/Todo forms and settings.
- Keep the editor as one WKWebView and avoid per-note web views.

## References

- [SwiftUI UI Patterns skill](../../../../.codex/skills/swiftui-ui-patterns/SKILL.md)
- [Apple SwiftUI documentation](https://developer.apple.com/documentation/swiftui)
- [Apple WebKit documentation](https://developer.apple.com/documentation/webkit)
- [Apple UserNotifications documentation](https://developer.apple.com/documentation/usernotifications)
