import UserNotifications

enum Reminder {
    static func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func plan(_ subscriptions: [Subscription]) {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        guard UserDefaults.standard.bool(forKey: Key.reminds) else { return }
        for item in subscriptions {
            guard let end = item.expires else { continue }
            for days in [3, 1] {
                let time = end.addingTimeInterval(-Double(days) * 86_400)
                guard time > Date(), time.timeIntervalSinceNow < 86_400 * 365 else { continue }
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = "Подписка закончится через \(Subscription.days(days))"
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: time)
                center.add(UNNotificationRequest(identifier: "\(item.id) \(days)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }
    }
}
