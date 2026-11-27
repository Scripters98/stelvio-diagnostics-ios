import Foundation
import AVFoundation
import UIKit
import UserNotifications
import StelvioDiagCore

/// Gestore iOS per notifiche push locali DPF (anche in background/schermo bloccato), annunci vocali italiani, schermo attivo e appunti.
@MainActor
final class IOSRegenNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = IOSRegenNotificationManager()
    private let synthesizer = AVSpeechSynthesizer()

    override private init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let isAuthorized = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            center.getNotificationSettings { @Sendable settings in
                let status = settings.authorizationStatus
                continuation.resume(returning: status == .authorized || status == .provisional)
            }
        }
        if isAuthorized {
            return true
        }
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func postRegenNotification(_ event: DPFRegenNotificationEvent, speakVoice: Bool) {
        let content = UNMutableNotificationContent()
        content.title = event.titleIt
        content.body = event.bodyIt
        content.sound = .default
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .timeSensitive
        }

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
        let req = UNNotificationRequest(identifier: "dpf-regen-\(event.id)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req)

        if speakVoice {
            speakItalian(event.voicePromptIt)
        }
    }

    func speakItalian(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "it-IT")
        utterance.rate = 0.5
        synthesizer.speak(utterance)
    }

    func setKeepScreenAwake(_ keepAwake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = keepAwake
    }

    func copyToClipboard(_ text: String) {
        UIPasteboard.general.string = text
    }

    // Mostra il banner di notifica anche quando Stelvio Diagnostica è aperta in primo piano
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
