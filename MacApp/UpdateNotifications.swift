import AppKit
import UserNotifications
import os

/// The menu-bar app observes completed provider snapshots, including while its
/// dashboard is closed. These are local macOS notifications, with no push server.
final class UpdateNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var statusText = "Checking update notifications…"
    @Published private(set) var allowed = false
    @Published private(set) var lastSubmitted: Date?
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private let revisionKey = "lastFeedNotificationRevision.v1"
    private let dateKey = "lastFeedNotificationDate.v1"
    private var pendingRevision: String?
    private let logger = Logger(subsystem: "dev.puritywatch.mac", category: "notifications")

    override init() {
        super.init()
        lastSubmitted = defaults.object(forKey: dateKey) as? Date
        center.delegate = self
    }
    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error { self?.statusText = "Notification permission failed: \(error.localizedDescription)" }
                else { self?.refreshPermission() }
            }
        }
    }
    func refreshPermission() {
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self else { return }
                self.allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                self.statusText = self.allowed
                    ? "Update notifications are on"
                    : "Allow Purity Watch in System Settings → Notifications for update alerts."
            }
        }
    }
    func protectionInterrupted() {
        guard allowed else { return }
        let content = UNMutableNotificationContent()
        content.title = "Purity Watch protection needs attention"
        content.body = "macOS reports that the filter or its extension is disabled. Open Purity Watch to restore protection."
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "protection-interrupted", content: content, trigger: nil)) { [weak self] error in
            if error != nil { self?.logger.error("Could not submit protection health alert") }
        }
    }
    func observe(_ status: FeedStatus) {
        guard let notice = UpdateNotice.completed(status) else { return }
        // First installation establishes a baseline instead of announcing an old
        // cached refresh. Subsequent launches retain the last observed revision.
        guard let previous = defaults.string(forKey: revisionKey) else {
            defaults.set(notice.revision, forKey: revisionKey)
            return
        }
        guard previous != notice.revision, pendingRevision == nil else { return }
        guard allowed else {
            // Do not queue a backlog of historical messages while permission is off.
            defaults.set(notice.revision, forKey: revisionKey)
            return
        }
        pendingRevision = notice.revision
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        content.threadIdentifier = "puritywatch-feed-updates"
        let request = UNNotificationRequest(identifier: "feed-update-\(notice.revision)", content: content, trigger: nil)
        center.add(request) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingRevision = nil
                if let error {
                    self.statusText = "Update alert could not be sent: \(error.localizedDescription)"
                    self.logger.error("Update notification failed: \(error.localizedDescription, privacy: .public)")
                } else {
                    self.defaults.set(notice.revision, forKey: self.revisionKey)
                    let now = Date()
                    self.defaults.set(now, forKey: self.dateKey)
                    self.lastSubmitted = now
                    self.logger.notice("Submitted completed feed update notification")
                }
            }
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        // Opening the app is handled through the same menu-bar dashboard path.
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            DispatchQueue.main.async { FilterController.shared.openDashboard?() }
        }
        completionHandler()
    }
}
