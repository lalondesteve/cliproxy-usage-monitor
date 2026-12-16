import Foundation
import UsageCore

/// The `PollControl` calls one save needs.
struct SettingsChanges: Equatable, Sendable {
    var configChanged = false
    /// Set when the stale threshold or the alias list changed.
    var poolSettings: PoolSettings?
}

enum SettingsDiff {
    /// Pure. A menubar style change alone needs no `PollControl` call.
    static func changes(from old: AppSettings, to request: SaveRequest) -> SettingsChanges {
        let new = request.settings
        return SettingsChanges(
            configChanged: old.cliproxyURL != new.cliproxyURL || request.cliproxyKey != .unchanged,
            poolSettings: old.pool != new.pool ? new.pool : nil)
    }
}

private struct KeychainSaveError: Error, CustomStringConvertible {
    let reason: String

    var description: String {
        "the cliproxy management key couldn't be written to the Keychain (\(reason))"
    }
}

/// Saves the form: secrets to the `SecretStore`, the rest to UserDefaults, then tells the
/// coordinator what changed. Settings never calls a source directly.
struct SettingsSaver: Sendable {
    let settingsStore: SettingsStore
    let secrets: any SecretStore
    let pollControl: any PollControl

    /// Writes the Keychain first, then UserDefaults, then calls `PollControl`. Keychain
    /// calls run off the caller's thread, since a pending access prompt blocks them.
    ///
    /// If the Keychain errors, leave the saved settings in place.
    func save(_ request: SaveRequest, replacing old: AppSettings) async throws -> SettingsChanges {
        let changes = SettingsDiff.changes(from: old, to: request)
        let secrets = self.secrets
        do {
            try await Task.detached {
                switch request.cliproxyKey {
                case .unchanged: break
                case .set(let value): try secrets.write(value, for: .cliproxyKey)
                case .cleared: try secrets.delete(.cliproxyKey)
                }
            }.value
        } catch {
            throw KeychainSaveError(reason: "\(error)")
        }
        try settingsStore.save(request.settings)
        if changes.configChanged {
            await pollControl.configChanged(.cliproxy)
        }
        if let pool = changes.poolSettings {
            await pollControl.poolSettingsChanged(pool)
        }
        return changes
    }
}
