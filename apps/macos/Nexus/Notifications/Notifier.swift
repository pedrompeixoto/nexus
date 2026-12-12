import AppKit
import AVFoundation
import Observation
import UserNotifications

nonisolated struct Alert: Equatable, Sendable {
    static let urlKey = "url"

    /// Also the banner's request identifier, so posting the same alert twice
    /// replaces the first banner instead of adding a second one.
    var id: String
    var title: String
    var subtitle = ""
    var body: String
    var spokenText: String
    var url: URL
    var group: String?
}

nonisolated enum NotificationPermission: Equatable, Sendable {
    case notDetermined
    case allowed
    /// Allowed, but the banner style is None in System Settings.
    case bannersOff
    case denied
}

nonisolated struct BannerSettings: Equatable, Sendable {
    var permission: NotificationPermission
    var playsSound: Bool
}

protocol BannerCenter {
    func settings() async -> BannerSettings
    func requestPermission() async
    func post(_ alert: Alert, withSound: Bool) async throws
}

protocol Speaking {
    func speak(_ text: String)
}

protocol AlertDelivering: AnyObject {
    func deliver(_ alerts: [Alert]) async
}

@Observable
final class Notifier: AlertDelivering {
    private(set) var permission: NotificationPermission?

    @ObservationIgnored let settings: AlertSettings
    @ObservationIgnored private let center: any BannerCenter
    @ObservationIgnored private let speaker: any Speaking
    @ObservationIgnored private let beep: () -> Void

    init(
        settings: AlertSettings,
        center: any BannerCenter = SystemBannerCenter(),
        speaker: any Speaking = SystemSpeaker(),
        beep: @escaping () -> Void = { NSSound.beep() }
    ) {
        self.settings = settings
        self.center = center
        self.speaker = speaker
        self.beep = beep
    }

    func refreshPermission() async {
        permission = await center.settings().permission
    }

    func requestPermission() async {
        await center.requestPermission()
        await refreshPermission()
    }

    func deliver(_ alerts: [Alert]) async {
        guard !alerts.isEmpty else { return }
        var banners = await center.settings()
        if banners.permission == .notDetermined {
            await center.requestPermission()
            banners = await center.settings()
        }
        permission = banners.permission

        let style = settings.style
        let soundOnBanner = style == .beep && banners.permission == .allowed && banners.playsSound
        var posted = false
        if banners.permission == .allowed || banners.permission == .bannersOff {
            for alert in alerts {
                do {
                    try await center.post(alert, withSound: soundOnBanner)
                    posted = true
                } catch {
                    // macOS can refuse to deliver, for example for an app it
                    // won't trust with notifications. The sound below still
                    // tells the user something happened.
                }
            }
        }
        if style == .beep, !(soundOnBanner && posted) {
            beep()
        }
        if style == .speak {
            for alert in alerts {
                speaker.speak(alert.spokenText)
            }
        }
    }

    static func systemSettingsURL(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> URL {
        var components = URLComponents(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        if let bundleIdentifier {
            components.queryItems = [URLQueryItem(name: "id", value: bundleIdentifier)]
        }
        return components.url!
    }
}

final class SystemBannerCenter: BannerCenter {
    private var center: UNUserNotificationCenter { .current() }

    func settings() async -> BannerSettings {
        let settings = await center.notificationSettings()
        let permission: NotificationPermission = switch settings.authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: settings.alertStyle == .none || settings.alertSetting == .disabled ? .bannersOff : .allowed
        }
        return BannerSettings(permission: permission, playsSound: settings.soundSetting == .enabled)
    }

    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    func post(_ alert: Alert, withSound: Bool) async throws {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.subtitle = alert.subtitle
        content.body = alert.body
        content.sound = withSound ? .default : nil
        content.userInfo = [Alert.urlKey: alert.url.absoluteString]
        if let group = alert.group {
            content.threadIdentifier = group
        }
        try await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil))
    }
}

/// Owns its synthesizer for as long as it lives: a synthesizer that's
/// released stops speaking mid-sentence.
final class SystemSpeaker: Speaking {
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        // Use the voice and rate from System Settings › Accessibility › Spoken Content.
        utterance.prefersAssistiveTechnologySettings = true
        synthesizer.speak(utterance)
    }
}
