import Foundation
import SwiftData
import UserNotifications
import DorisCore

/// Local reminders for projects: the evening review and the optional daily
/// principle. Rebuilt wholesale from the current projects — call `sync`
/// at launch, when the app comes forward and after project settings or a
/// review change. Each covers the next 7 days as one-shot requests, so a
/// principle notification carries that day's principle and a review already
/// done today doesn't ring.
@MainActor
public enum ProjectNotifier {
    private nonisolated static let prefixes = ["doris.review.", "doris.principle."]

    public static func sync(in context: ModelContext, now: Date = Date()) {
        let projects = ((try? context.fetch(FetchDescriptor<Folder>(
            predicate: #Predicate { $0.isProject }))) ?? []).filter(\.isLiveProject)

        var requests: [UNNotificationRequest] = []
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)

        for p in projects {
            for offset in 0..<7 {
                guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
                let key = DayKey.of(day)

                if p.reviewEnabled, p.reviewReminderMinute >= 0,
                   let fire = cal.date(bySettingHour: p.reviewReminderMinute / 60,
                                       minute: p.reviewReminderMinute % 60, second: 0, of: day),
                   fire > now,
                   ReviewStore.entry(project: p.id, day: key, in: context) == nil {
                    let c = UNMutableNotificationContent()
                    c.title = "今晚复盘"
                    c.body = "\(p.name) · 花两分钟回顾一下今天"
                    c.sound = .default
                    requests.append(request("doris.review.\(p.id.uuidString).\(key)", c, fire))
                }

                if p.principlesEnabled, p.principlesPush,
                   let text = p.principle(on: day),
                   let fire = cal.date(bySettingHour: 9, minute: 0, second: 0, of: day),
                   fire > now {
                    let c = UNMutableNotificationContent()
                    c.title = p.name
                    c.body = text
                    requests.append(request("doris.principle.\(p.id.uuidString).\(key)", c, fire))
                }
            }
        }

        Task { await replace(with: requests) }
    }

    private nonisolated static func replace(with requests: [UNNotificationRequest]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { id in prefixes.contains { id.hasPrefix($0) } }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for r in requests { try? await center.add(r) }
    }

    private static func request(_ id: String, _ content: UNNotificationContent, _ fire: Date) -> UNNotificationRequest {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
    }
}
