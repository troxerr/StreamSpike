import AppKit
import Foundation
import StreamSpikeKit
import UserNotifications

extension Notification.Name {
    /// Posted when a notification is clicked. `userInfo` has the session's "uuid" and the spike's "spike" id.
    static let openSpikeFromNotification = Notification.Name("StreamSpike.openSpike")
}

/// Local notifications for spikes found while monitoring a live stream.
@MainActor
enum SpikeNotifier {
    /// Tests, snapshots and the self-test never ring. APP_NOTIFY=1 lets a run on a /tmp store ring, to see the real banner.
    static var available: Bool {
        (!Store.isOverridden || ProcessInfo.processInfo.environment["APP_NOTIFY"] == "1") && Bundle.main.bundleIdentifier != nil
    }

    /// APP_NOTIFY_DEMO=1 with APP_SEED=1: rings the top spike of the first sample stream, so the banner and its click can be checked by hand.
    static func demoIfRequested(model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard env["APP_NOTIFY_DEMO"] == "1" else { return }
        guard available else { print("NOTIFY DEMO: notifications are not available (APP_NOTIFY=1 and a bundle are needed)"); return }
        requestAuthorization()
        Task {
            try? await Task.sleep(for: .seconds(2))
            let center = await UNUserNotificationCenter.current().notificationSettings()
            print("NOTIFY DEMO authorization \(center.authorizationStatus.rawValue) alert \(center.alertSetting.rawValue) style \(center.alertStyle.rawValue)")
            guard let session = model.allSessions().first(where: { $0.platform == .twitch && $0.mode == .vod }) else { print("NOTIFY DEMO: no sample Twitch stream"); return }
            // The saved spikes are strongest first. Reading them directly keeps this clear of the window's own load.
            let saved = SessionCodec.decode([Spike].self, from: session.spikesData) ?? []
            guard let spike = saved.first else { print("NOTIFY DEMO: the sample stream has no spikes"); return }
            post(spike: spike, session: session)
            print("NOTIFY DEMO posted spike \(spike.id) of \(session.uuid)")
        }
    }

    /// Asks once, when the first live run starts. The system remembers the answer.
    static func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// How many notifications this run decided to send, including the ones tests keep quiet. The self-test reads it.
    private(set) static var posted = 0

    static func post(spike: Spike, session: StreamSession) {
        posted += 1
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = "Chat spike at \(Timecode.string(spike.time)) · z \(String(format: "%.1f", spike.zScore))"
        content.subtitle = session.title.isEmpty ? session.channel : session.title
        var lines: [String] = []
        if !spike.topEmotes.isEmpty { lines.append(spike.topEmotes.map { "\($0.name) ×\($0.count)" }.joined(separator: "  ")) }
        if !spike.transcriptPreview.isEmpty { lines.append(spike.transcriptPreview) }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        content.userInfo = ["uuid": session.uuid.uuidString, "spike": spike.id]
        let request = UNNotificationRequest(identifier: "spike-\(session.uuid.uuidString)-\(Int(spike.runStart))", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { print("NOTIFY add failed: \(error)") } else { print("NOTIFY added") }
        }
    }
}
