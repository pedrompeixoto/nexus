import Foundation
import Observation

nonisolated enum AlertStyle: String, CaseIterable, Identifiable, Sendable {
    case beep, speak, silent

    var id: Self { self }

    var title: String {
        switch self {
        case .beep: "Beep"
        case .speak: "Speak"
        case .silent: "Silent"
        }
    }

    var explanation: String {
        switch self {
        case .beep: "A banner and a short sound."
        case .speak: "A banner, read aloud."
        case .silent: "A banner only."
        }
    }
}

nonisolated protocol SettingsStore: AnyObject {
    func string(forKey key: String) -> String?
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: SettingsStore {}

@Observable
final class AlertSettings {
    static let styleKey = "alertStyle"

    var style: AlertStyle {
        didSet { store.set(style.rawValue, forKey: Self.styleKey) }
    }

    @ObservationIgnored private let store: any SettingsStore

    init(store: any SettingsStore = UserDefaults.standard) {
        self.store = store
        style = store.string(forKey: Self.styleKey).flatMap(AlertStyle.init(rawValue:)) ?? .beep
    }
}
