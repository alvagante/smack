import Foundation
import Testing
@testable import Smack

@MainActor
private struct SavedSettings {
    let name = "LighterRecording-\(UUID().uuidString)"
    let defaults: UserDefaults

    init(_ json: String?, key: String = SettingsStore.storageKey) throws {
        defaults = try #require(UserDefaults(suiteName: name))
        if let json { defaults.set(Data(json.utf8), forKey: key) }
    }

    func open() -> SettingsStore { SettingsStore(defaults: defaults, legacyDefaults: nil, loginItemEnabled: { false }) }
    func remove() { defaults.removePersistentDomain(forName: name) }
}

@Suite @MainActor struct LighterRecordingTests {
    private static let untouched = #"{"sampling":{"backgroundSystemInterval":5,"backgroundProcessInterval":10},"history":{"recordProcessHistory":true,"processHistoryTopCount":0,"retentionDays":30}}"#

    @Test func aNewInstallRecordsLightlyWithoutANotice() throws {
        let saved = try SavedSettings(nil)
        defer { saved.remove() }
        let store = saved.open()
        #expect(store.settings.recordingDetail == .light)
        #expect(!store.showsLighterRecordingNotice)
        #expect(PerformancePreset.matching(CollectionSettings()) == .standard)
    }

    @Test func untouchedDefaultsMoveOnceAndSaySo() throws {
        let saved = try SavedSettings(Self.untouched)
        defer { saved.remove() }
        let store = saved.open()
        #expect(store.settings.recordingDetail == .light)
        #expect(store.settings.history.retentionDays == 30, "other Settings are left alone")
        #expect(saved.open().showsLighterRecordingNotice, "the notice waits for an answer across launches")
        saved.open().answerLighterRecordingNotice(keepDetailed: false)
        #expect(!saved.open().showsLighterRecordingNotice)
        #expect(saved.open().settings.recordingDetail == .light)
    }

    @Test func theNoticeCanBringDetailedHistoryBackForGood() throws {
        let saved = try SavedSettings(Self.untouched)
        defer { saved.remove() }
        saved.open().answerLighterRecordingNotice(keepDetailed: true)
        let reopened = saved.open()
        #expect(reopened.settings.recordingDetail == .detailed)
        #expect(!reopened.showsLighterRecordingNotice)
        #expect(PerformancePreset.matching(reopened.settings) == .detailed)
    }

    @Test(arguments: [
        #"{"sampling":{"backgroundSystemInterval":15,"backgroundProcessInterval":10},"history":{"processHistoryTopCount":0}}"#,
        #"{"sampling":{"backgroundSystemInterval":5,"backgroundProcessInterval":null},"history":{"processHistoryTopCount":0}}"#,
        #"{"sampling":{"backgroundSystemInterval":5,"backgroundProcessInterval":10},"history":{"processHistoryTopCount":50}}"#,
        #"{"sampling":{"backgroundSystemInterval":5,"backgroundProcessInterval":10},"history":{"recordProcessHistory":false,"processHistoryTopCount":0}}"#,
    ])
    func customisedRecordingStays(_ json: String) throws {
        let saved = try SavedSettings(json)
        defer { saved.remove() }
        let before = try JSONDecoder().decode(CollectionSettings.self, from: Data(json.utf8)).recordingDetail
        let store = saved.open()
        #expect(store.settings.recordingDetail == before)
        #expect(!store.showsLighterRecordingNotice)
        #expect(saved.open().settings.recordingDetail == before)
    }

    /// A key an older release did not write meant that release's default, also on the next launch.
    @Test func missingKeysKeepTheirEarlierMeaning() throws {
        let saved = try SavedSettings(#"{"sampling":{"backgroundSystemInterval":15}}"#)
        defer { saved.remove() }
        let expected = RecordingDetail(systemInterval: 15, processInterval: 10, processCount: 0)
        #expect(saved.open().settings.recordingDetail == expected)
        #expect(saved.open().settings.recordingDetail == expected)
    }

    @Test func theFlatLayoutMovesToo() throws {
        let saved = try SavedSettings(#"{"retentionDays":30}"#, key: SettingsStore.legacyStorageKey)
        defer { saved.remove() }
        let store = saved.open()
        #expect(store.settings.recordingDetail == .light && store.showsLighterRecordingNotice)
        #expect(store.settings.history.retentionDays == 30)
    }
}
