import Foundation
import UsageCore

/// What the Keychain held when the form opened.
enum SecretBaseline: Equatable, Sendable {
    /// nil: no item.
    case loaded(String?)
    /// The read failed (prompt denied, or another Keychain error). The stored item, if
    /// any, is left alone unless the user types a new value.
    case unreadable(String)
}

/// What saving does to one secret.
enum SecretEdit: Equatable, Sendable {
    case unchanged
    case set(String)
    case cleared
}

/// A secret text field and the value it started from.
struct SecretField: Equatable, Sendable {
    var value: String
    var baseline: SecretBaseline

    init(baseline: SecretBaseline) {
        self.baseline = baseline
        if case .loaded(let stored?) = baseline { value = stored } else { value = "" }
    }

    /// Trimmed; nil when empty.
    var entered: String? { SetupForm.trimmedOrNil(value) }

    var edit: SecretEdit {
        switch baseline {
        case .loaded(let stored):
            guard let entered else { return stored == nil ? .unchanged : .cleared }
            return entered == stored ? .unchanged : .set(entered)
        case .unreadable:
            return entered.map { .set($0) } ?? .unchanged
        }
    }
}

struct AliasRow: Identifiable, Equatable, Sendable {
    let id: UUID
    var fileKey: String
    var identity: String

    init(id: UUID = UUID(), fileKey: String = "", identity: String = "") {
        self.id = id
        self.fileKey = fileKey
        self.identity = identity
    }
}

enum SetupFormError: Error, Equatable, Sendable {
    case invalidURL
    case credentialsInURL
    case missingURL
    case missingKey
    case invalidStaleMinutes
    case incompleteAlias(row: Int)
    case duplicateAlias(String)

    var message: String {
        switch self {
        case .invalidURL:
            "Use an http:// or https:// URL with a host for cliproxy."
        case .credentialsInURL:
            "Use the Management key field for credentials. URLs are saved in plain text."
        case .missingURL:
            "Enter the cliproxy URL first."
        case .missingKey:
            "Enter the cliproxy management key first."
        case .invalidStaleMinutes:
            "Stale after must be a whole number from 1 to \(SetupForm.maxStaleMinutes) minutes."
        case .incompleteAlias(let row):
            "Alias row \(row) needs both a credential filename and a target account."
        case .duplicateAlias(let fileKey):
            "The credential file \(fileKey) is listed more than once."
        }
    }
}

/// What a valid form saves.
struct SaveRequest: Equatable, Sendable {
    var settings: AppSettings
    var cliproxyKey: SecretEdit
}

/// The Settings form's values, as typed. Pure: no I/O. `SetupModel` owns one and the
/// view binds to it.
struct SetupForm: Equatable, Sendable {
    static let maxStaleMinutes = 7 * 24 * 60

    var cliproxyURL: String
    var cliproxyKey: SecretField
    var menubarStyle: MenubarStyle
    var staleMinutes: String
    var aliases: [AliasRow]
    /// Keep the original URL when the field normalizes to the same value, so Test
    /// matches the saved config and an unrelated Save doesn't rewrite it.
    private let savedURL: URL?

    init(settings: AppSettings, cliproxyKey: SecretBaseline) {
        savedURL = settings.cliproxyURL
        cliproxyURL = settings.cliproxyURL?.absoluteString ?? ""
        self.cliproxyKey = SecretField(baseline: cliproxyKey)
        menubarStyle = settings.menubarStyle
        let minutes = settings.pool.staleAfter / 60
        staleMinutes = minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
        aliases = settings.pool.identityAliases
            .sorted { $0.key < $1.key }
            .map { AliasRow(fileKey: $0.key, identity: $0.value) }
    }

    /// Test requires a URL and key. Sending a request without a key counts toward the IP ban.
    func sourceConfig() -> Result<SourceConfig, SetupFormError> {
        switch resolvedURL() {
        case .failure(let e): return .failure(e)
        case .success(nil): return .failure(.missingURL)
        case .success(let url?):
            guard let secret = cliproxyKey.entered else { return .failure(.missingKey) }
            return .success(SourceConfig(url: url, secret: secret))
        }
    }

    /// The settings to save. Fields the form doesn't show (`activeCallsEnabled`) come
    /// from `base`.
    func saveRequest(base: AppSettings) -> Result<SaveRequest, SetupFormError> {
        do throws(SetupFormError) {
            var settings = base
            settings.cliproxyURL = try resolvedURL().get()
            settings.menubarStyle = menubarStyle
            settings.pool.staleAfter = try staleAfter().get()
            settings.pool.identityAliases = try identityAliases().get()
            // A configured cliproxy needs a key. An unreadable Keychain item may still
            // hold one, so only a known-empty field is refused.
            if settings.cliproxyURL != nil, cliproxyKey.entered == nil,
               case .loaded = cliproxyKey.baseline {
                throw SetupFormError.missingKey
            }
            return .success(SaveRequest(settings: settings, cliproxyKey: cliproxyKey.edit))
        } catch {
            return .failure(error)
        }
    }

    private func staleAfter() -> Result<TimeInterval, SetupFormError> {
        guard let minutes = Int(staleMinutes.trimmingCharacters(in: .whitespaces)),
              (1...Self.maxStaleMinutes).contains(minutes) else {
            return .failure(.invalidStaleMinutes)
        }
        return .success(TimeInterval(minutes * 60))
    }

    /// Blank rows are dropped; a half-filled row or a repeated file is an error.
    private func identityAliases() -> Result<[String: String], SetupFormError> {
        var result: [String: String] = [:]
        for (index, row) in aliases.enumerated() {
            let fileKey = Self.trimmedOrNil(row.fileKey)
            let identity = Self.trimmedOrNil(row.identity)
            switch (fileKey, identity) {
            case (nil, nil): continue
            case (let fileKey?, let identity?):
                guard result[fileKey] == nil else { return .failure(.duplicateAlias(fileKey)) }
                result[fileKey] = identity
            default:
                return .failure(.incompleteAlias(row: index + 1))
            }
        }
        return .success(result)
    }

    /// The field's URL, or the saved URL unchanged when the field normalizes to it.
    func resolvedURL() -> Result<URL?, SetupFormError> {
        let parsed = Self.parseURL(cliproxyURL)
        if case .success(let url?) = parsed, let saved = savedURL,
           case .success(url?) = Self.parseURL(saved.absoluteString) {
            return .success(saved)
        }
        return parsed
    }

    /// nil for an empty field. Accepts cliproxy's management page URL as pasted from the
    /// browser, as T3 does: drops the query and fragment, trailing slashes and a
    /// `/management.html` path suffix (any case). Refuses a user name or password, which
    /// would otherwise be saved in plain text.
    static func parseURL(_ text: String) -> Result<URL?, SetupFormError> {
        guard let trimmed = trimmedOrNil(text) else { return .success(nil) }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            return .failure(.invalidURL)
        }
        if components.user != nil || components.password != nil {
            return .failure(.credentialsInURL)
        }
        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        let page = "/management.html"
        if path.lowercased().hasSuffix(page) { path.removeLast(page.count) }
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path
        guard let url = components.url else { return .failure(.invalidURL) }
        return .success(url)
    }

    static func trimmedOrNil(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
