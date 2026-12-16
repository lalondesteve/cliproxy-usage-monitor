import Foundation
import Testing
@testable import UsageCore

/// T10 review: the saved configuration is read again when a Test succeeds with values
/// the coordinator doesn't poll with (a Keychain read denied at launch cached a nil key).
@Suite("T10 coordinator re-reads the saved config")
struct T10SavedConfigTests {
    static let url = URL(string: "https://cliproxy.test")!

    @Test func successfulTestOfNewlySavedKeyClearsTheLatch() async throws {
        let db = T5TempDatabase()
        let noKey = SourceConfig(url: Self.url, secret: nil)
        let key = SourceConfig(url: Self.url, secret: "saved-key")
        let rig = try T8Rig(db: db, at: date("2026-11-22T12:00:00Z"), configs: [.cliproxy: noKey])
        rig.cliproxy.answer(.failure(.unauthorized))
        await rig.coordinator.tick()
        #expect(await rig.coordinator.model?.sources[.cliproxy] == .authStopped(.unauthorized))

        // The key isn't saved yet: a successful Test of it leaves polling latched.
        rig.cliproxy.answer { now in
            .success(SourceSnapshot(source: .cliproxy, takenAt: now, accounts: [], readings: [],
                                    unclassified: [], routing: nil))
        }
        #expect(await rig.coordinator.test(.cliproxy, key) == .success("ok"))
        #expect(rig.log.count(.fetch(.cliproxy)) == 1)

        // Saved now (the Keychain read succeeds), but the Test sends other values: latched.
        rig.configs.set([.cliproxy: key])
        _ = await rig.coordinator.test(.cliproxy, SourceConfig(url: Self.url, secret: "typed-key"))
        #expect(rig.log.count(.fetch(.cliproxy)) == 1)
        #expect(await rig.coordinator.model?.sources[.cliproxy] == .authStopped(.unauthorized))

        // A Test of the saved values clears the latch and polls at once.
        rig.clock.advance(60)
        #expect(await rig.coordinator.test(.cliproxy, key) == .success("ok"))
        #expect(rig.log.count(.fetch(.cliproxy)) == 2)
        #expect(await rig.coordinator.model?.sources[.cliproxy] == .ok(at: date("2026-11-22T12:01:00Z")))
        rig.clock.advance(60)
        await rig.coordinator.tick()
        #expect(rig.log.count(.fetch(.cliproxy)) == 3)
    }
}
