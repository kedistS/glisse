//
//  SettingsStore.swift
//  GlisseKit
//
//  The one place that touches UserDefaults.
//
//  Everything else takes an `AppSettings` snapshot. Consumers that run off the
//  main thread (the gesture actor, the DDC queue) read `snapshot`, which is
//  lock-protected, rather than reaching back into UserDefaults on a hot path.
//

import Foundation

public final class SettingsStore: @unchecked Sendable {

    public static let shared = SettingsStore()

    private static let storageKey = "settings.v1"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var _settings: AppSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loaded = Self.load(from: defaults)
        self._settings = loaded
        Log.diagnosticsEnabled = loaded.diagnosticLogging
    }

    // MARK: Read

    /// Thread-safe snapshot. Cheap: a struct copy under a lock.
    public var snapshot: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return _settings
    }

    // Separate from gesture settings. Closing or skipping setup, updating the
    // app, and resetting effects must never trigger a new permission request.
    // Keep the marker independent of the app version and never cache grants.
    package func claimPermissionSetup(isBundled: Bool, alreadyAuthorized: Bool) -> Bool {
        guard isBundled else { return false }
        let key = "permissionSetupShown"
        lock.lock()
        defer { lock.unlock() }
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        // Migrate existing installations without interrupting their next launch.
        return defaults.data(forKey: Self.storageKey) == nil && !alreadyAuthorized
    }

    // MARK: Write

    /// Applies a mutation, persists it and notifies observers.
    /// - Returns: the settings after mutation and validation.
    @discardableResult
    public func update(_ mutate: (inout AppSettings) -> Void) -> AppSettings {
        lock.lock()
        var next = _settings
        mutate(&next)
        next = next.validated()
        let changed = next != _settings
        if changed { _settings = next }
        lock.unlock()

        guard changed else { return next }

        Log.diagnosticsEnabled = next.diagnosticLogging
        persist(next)
        return next
    }

    public func resetToDefaults() {
        update { $0 = .default }
    }

    // MARK: Persistence

    private func persist(_ settings: AppSettings) {
        do {
            let data = try JSONEncoder().encode(settings)
            defaults.set(data, forKey: Self.storageKey)
        } catch {
            Log.settings.error("failed to encode settings: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func load(from defaults: UserDefaults) -> AppSettings {
        guard let data = defaults.data(forKey: storageKey) else {
            return .default
        }
        do {
            // Decoding into a struct that has gained fields since the data was
            // written would throw, so decode leniently: fall back to defaults
            // for anything missing by round-tripping through a dictionary.
            return try JSONDecoder().decode(AppSettings.self, from: data).validated()
        } catch {
            if let migrated = Self.lenientDecode(data) { return migrated }
            Log.settings.warning("""
                stored settings could not be decoded (\(error.localizedDescription, privacy: .public)); \
                falling back to defaults
                """)
            return .default
        }
    }

    /// Merges stored values over the defaults key by key. Lets a settings file
    /// written by an older build survive adding a new preference.
    private static func lenientDecode(_ data: Data) -> AppSettings? {
        guard
            let storedObject = try? JSONSerialization.jsonObject(with: data),
            var stored = storedObject as? [String: Any],
            let defaultData = try? JSONEncoder().encode(AppSettings.default),
            let defaultObject = try? JSONSerialization.jsonObject(with: defaultData),
            let defaultDict = defaultObject as? [String: Any]
        else { return nil }

        for (key, value) in defaultDict where stored[key] == nil {
            stored[key] = value
        }
        guard
            let merged = try? JSONSerialization.data(withJSONObject: stored),
            let settings = try? JSONDecoder().decode(AppSettings.self, from: merged)
        else { return nil }
        return settings.validated()
    }
}
