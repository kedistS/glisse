import ApplicationServices

/// Read-only checks for optional features. The sliders, pointer hold and
/// edge effects never depend on these capabilities.
public struct OptionalInputAccess: Equatable, Sendable {
    public var keyboard = false
    public var clicks = false

    public init() {}

    static var current: Self {
        var access = Self()
        // These are separate, non-prompting OS preflights. Typing detection
        // can use Input Monitoring alone without control of other apps.
        access.keyboard = CGPreflightListenEventAccess()
        access.clicks = CGPreflightPostEventAccess()
        return access
    }
}
