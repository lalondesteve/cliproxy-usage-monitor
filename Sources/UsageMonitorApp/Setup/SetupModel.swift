import Foundation
import Observation
import UsageCore

/// The Settings view binds to `form` and calls this model for Test and Save. The form
/// stays disabled while a Keychain read runs off the main thread.
///
/// Loads, saves and Tests can overlap (a slow Keychain read, a slow server), so each
/// takes a generation number and a result applies only if nothing newer started.
@MainActor @Observable
final class SetupModel {
    enum Phase: Equatable { case loading, ready }

    enum TestState: Equatable {
        case idle, running
        case succeeded(String), failed(String)
    }

    enum SaveState: Equatable {
        case idle, saving, saved
        case failed(String)
    }

    /// A Test's state and the form input it ran on: the config it sent, or the form
    /// error that stopped it.
    private struct TestRecord {
        var state: TestState
        var input: Result<SourceConfig, SetupFormError>
    }

    private(set) var phase: Phase = .loading
    var form: SetupForm
    private var testRecord: TestRecord?
    private(set) var saveState: SaveState = .idle
    /// The last saved settings.
    private(set) var settings: AppSettings

    /// Called after each successful save to apply the menubar style.
    var onSaved: ((AppSettings, SettingsChanges) -> Void)?
    /// Called when the menubar style changes. The style applies and is stored at once,
    /// without Save.
    var onMenubarStyle: ((MenubarStyle) -> Void)?

    private let saver: SettingsSaver
    /// Bumped by each load and each save; a load result applies only if it still matches.
    private var formGeneration = 0
    /// Bumped by each Test and by each load.
    private var testGeneration = 0
    /// Keys cliproxy rejected (401) on Test since its last successful Test. cliproxy bans
    /// this Mac's IP after 5, so the next Test asks first. Survives reopening the window,
    /// since the ban counts on the server.
    private(set) var cliproxyRejections = 0
    /// The Test generation of the newest counted rejection. A success clears the count
    /// only if its Test was sent after that one.
    private var newestRejection = 0

    init(settings: AppSettings, saver: SettingsSaver) {
        self.settings = settings
        self.saver = saver
        form = SetupForm(settings: settings, cliproxyKey: .loaded(nil))
    }

    var isBusy: Bool { phase == .loading || saveState == .saving }

    /// Stores the style on top of the last saved settings (other unsaved edits stay in
    /// the form) and applies it.
    func setMenubarStyle(_ style: MenubarStyle) {
        form.menubarStyle = style
        guard style != settings.menubarStyle else { return }
        var updated = settings
        updated.menubarStyle = style
        do {
            try saver.settingsStore.save(updated)
            settings = updated
        } catch {
            saveState = .failed("Couldn't save the menubar style: \(error).")
        }
        onMenubarStyle?(style)
    }

    /// The Test button asks before sending when cliproxy already rejected a key.
    var confirmsTest: Bool { cliproxyRejections > 0 }

    /// A Test result, or the form error that stopped a Test, shows only while the form
    /// still holds the same input.
    var testState: TestState {
        guard let record = testRecord, form.sourceConfig() == record.input else { return .idle }
        return record.state
    }

    /// Resets the form to saved values every time the window opens. The read finishes
    /// in the returned task, after the form has cleared stale edits.
    @discardableResult
    func startLoad() -> Task<Void, Never> {
        guard saveState != .saving else { return Task {} }
        formGeneration += 1
        let generation = formGeneration
        phase = .loading
        // Placeholder until the Keychain answers, which may take as long as a prompt.
        form = SetupForm(settings: settings, cliproxyKey: .loaded(nil))
        testRecord = nil
        testGeneration += 1
        saveState = .idle
        let secrets = saver.secrets
        return Task {
            let key = await Task.detached {
                Self.baseline(secrets)
            }.value
            guard generation == formGeneration else { return }
            form = SetupForm(settings: settings, cliproxyKey: key)
            phase = .ready
        }
    }

    func load() async { await startLoad().value }

    /// One request with the form's values. The button is disabled while it runs, so a
    /// Test is never sent twice by a double click.
    func test() async {
        guard phase == .ready, testState != .running else { return }
        testGeneration += 1
        let generation = testGeneration
        let input = form.sourceConfig()
        switch input {
        case .failure(let error):
            testRecord = TestRecord(state: .failed(error.message), input: input)
        case .success(let config):
            testRecord = TestRecord(state: .running, input: input)
            let result = await saver.pollControl.test(.cliproxy, config)
            // The request reached the server, so a rejection counts even if the form
            // moved on. A success clears the count only if it was sent after the newest
            // rejection: an older success arriving late must not erase a newer one.
            switch result {
            case .success:
                if generation > newestRejection { cliproxyRejections = 0 }
            case .failure(.unauthorized):
                cliproxyRejections += 1
                newestRejection = max(newestRejection, generation)
            case .failure: break
            }
            guard generation == testGeneration else { return }
            guard form.sourceConfig() == input else {
                testRecord = nil
                return
            }
            let text = SetupMessages.result(result)
            testRecord = TestRecord(state: result.isSuccess ? .succeeded(text) : .failed(text), input: input)
        }
    }

    func save() async {
        guard phase == .ready, saveState != .saving else { return }
        let request: SaveRequest
        switch form.saveRequest(base: settings) {
        case .failure(let error):
            saveState = .failed(error.message)
            return
        case .success(let r):
            request = r
        }
        formGeneration += 1
        saveState = .saving
        do {
            let changes = try await saver.save(request, replacing: settings)
            settings = request.settings
            form = SetupForm(settings: request.settings,
                             cliproxyKey: Self.baseline(after: request.cliproxyKey, form.cliproxyKey.baseline))
            // The cleared URL is now the saved state.
            if case .failure? = testRecord?.input { testRecord = nil }
            saveState = .saved
            onSaved?(request.settings, changes)
        } catch {
            saveState = .failed("Couldn't save: \(error).")
        }
    }

    private nonisolated static func baseline(_ store: any SecretStore) -> SecretBaseline {
        do { return .loaded(try store.read(.cliproxyKey)) } catch { return .unreadable("\(error)") }
    }

    private static func baseline(after edit: SecretEdit, _ old: SecretBaseline) -> SecretBaseline {
        switch edit {
        case .unchanged: old
        case .set(let value): .loaded(value)
        case .cleared: .loaded(nil)
        }
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { true } else { false }
    }
}
