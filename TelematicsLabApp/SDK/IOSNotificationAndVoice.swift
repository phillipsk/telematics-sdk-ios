import Foundation
import UserNotifications
import AVFoundation
import TelematicsEngine

@MainActor
final class IOSNotificationAndVoice {
    private var synthesizer: AVSpeechSynthesizer?
    private(set) var notificationsAuthorized = false

    func refreshStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsAuthorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in
                self.notificationsAuthorized = granted
            }
        }
    }

    func notifyRecordingStarted(label: String, mode: TransportMode, seatRole: SeatRole) {
        post(
            id: "telematics_status",
            title: "Auto-Recording Started • \(label)",
            body: "Mode: \(mode.label) (\(seatRole.label)). Tracking CoreLocation + 50 Hz CoreMotion."
        )
    }

    func notifyTripCompleted(label: String, distanceMi: Float, durationSec: Int, score: Int, eventsCount: Int, synced: Bool) {
        let title = synced ? "Trip Saved & Synced • \(label)" : "Trip Saved Locally • \(label)"
        let body = String(format: "%.2f mi • %dm %ds • Score %d • %d events", distanceMi, durationSec / 60, durationSec % 60, score, eventsCount)
        post(id: "telematics_status", title: title, body: body)
    }

    func speakCue(_ text: String, enabled: Bool) {
        guard enabled else { return }
        if synthesizer == nil {
            synthesizer = AVSpeechSynthesizer()
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.50
        synthesizer?.speak(utterance)
    }

    private func post(id: String, title: String, body: String) {
        guard notificationsAuthorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
