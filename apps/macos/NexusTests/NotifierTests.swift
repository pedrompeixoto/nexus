import Foundation
import Testing
@testable import Nexus

@MainActor
struct AlertSettingsTests {
    @Test func defaultsToBeep() {
        #expect(AlertSettings(store: MemoryStore()).style == .beep)
    }

    @Test func keepsTheChoiceForTheNextLaunch() {
        let store = MemoryStore()
        AlertSettings(store: store).style = .speak
        #expect(AlertSettings(store: store).style == .speak)
        AlertSettings(store: store).style = .silent
        #expect(AlertSettings(store: store).style == .silent)
    }

    @Test func unknownStoredValueFallsBackToBeep() {
        let store = MemoryStore()
        store.set("shout", forKey: AlertSettings.styleKey)
        #expect(AlertSettings(store: store).style == .beep)
    }
}

@MainActor
struct NotifierTests {
    private let alert = Alert(
        id: "a1", title: "ana-example replied on Fix login redirect", subtitle: "acme/widgets #12",
        body: "Looks good to me.", spokenText: "ana-example replied on Fix login redirect in widgets",
        url: URL(string: "https://github.com/acme/widgets/pull/12#issuecomment-1")!
    )
    private let other = Alert(
        id: "a2", title: "sam-example approved Add dark mode toggle", body: "Approved these changes.",
        spokenText: "sam-example approved Add dark mode toggle in gadgets", url: URL(string: "https://github.com/acme/gadgets/pull/3")!
    )

    private struct Harness {
        let notifier: Notifier
        let center: FakeBannerCenter
        let speaker: FakeSpeaker
        let beeps: () -> Int
    }

    private func harness(_ style: AlertStyle, center: FakeBannerCenter = FakeBannerCenter()) -> Harness {
        let settings = AlertSettings(store: MemoryStore())
        settings.style = style
        let speaker = FakeSpeaker()
        var beeps = 0
        let notifier = Notifier(settings: settings, center: center, speaker: speaker, beep: { beeps += 1 })
        return Harness(notifier: notifier, center: center, speaker: speaker, beeps: { beeps })
    }

    @Test func beepPutsTheSoundOnTheBanner() async {
        let h = harness(.beep)
        await h.notifier.deliver([alert, other])
        #expect(h.center.posts == [.init(alert: alert, withSound: true), .init(alert: other, withSound: true)])
        #expect(h.beeps() == 0)
        #expect(h.speaker.spoken.isEmpty)
    }

    @Test func beepFallsBackToOneSystemBeepWhenBannerSoundsAreOff() async {
        let h = harness(.beep, center: FakeBannerCenter(.allowed, playsSound: false))
        await h.notifier.deliver([alert, other])
        #expect(h.center.posts.map(\.withSound) == [false, false])
        #expect(h.beeps() == 1)
    }

    @Test func speakReadsEachAlertWithASilentBanner() async {
        let h = harness(.speak)
        await h.notifier.deliver([alert, other])
        #expect(h.center.posts.map(\.withSound) == [false, false])
        #expect(h.speaker.spoken == [alert.spokenText, other.spokenText])
        #expect(h.beeps() == 0)
    }

    @Test func silentShowsOnlyTheBanner() async {
        let h = harness(.silent)
        await h.notifier.deliver([alert])
        #expect(h.center.posts == [.init(alert: alert, withSound: false)])
        #expect(h.speaker.spoken.isEmpty)
        #expect(h.beeps() == 0)
    }

    @Test func asksForPermissionTheFirstTimeOnly() async {
        let h = harness(.beep, center: FakeBannerCenter(.notDetermined))
        await h.notifier.deliver([alert])
        await h.notifier.deliver([other])
        #expect(h.center.requestCount == 1)
        #expect(h.center.posts.map(\.alert) == [alert, other])
        #expect(h.notifier.permission == .allowed)
    }

    @Test func deniedPermissionShowsNoBannerButStillBeepsOrSpeaks() async {
        let beep = harness(.beep, center: FakeBannerCenter(.denied))
        await beep.notifier.deliver([alert])
        #expect(beep.center.posts.isEmpty)
        #expect(beep.beeps() == 1)
        #expect(beep.notifier.permission == .denied)

        let speak = harness(.speak, center: FakeBannerCenter(.denied))
        await speak.notifier.deliver([alert])
        #expect(speak.speaker.spoken == [alert.spokenText])
    }

    @Test func refusedDeliveryStillBeeps() async {
        let center = FakeBannerCenter()
        center.postError = CocoaError(.featureUnsupported)
        let h = harness(.beep, center: center)
        await h.notifier.deliver([alert])
        #expect(h.beeps() == 1)
    }

    @Test func nothingToDeliverDoesNothing() async {
        let h = harness(.beep, center: FakeBannerCenter(.notDetermined))
        await h.notifier.deliver([])
        #expect(h.center.requestCount == 0)
        #expect(h.beeps() == 0)
    }

    @Test func linksToNexusInSystemSettings() {
        let url = Notifier.systemSettingsURL(bundleIdentifier: "com.example.App")
        #expect(url.absoluteString == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.App")
    }
}
