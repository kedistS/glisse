import AppKit
import CoreFoundation

/// Main-queue playback state. The recognizer can keep receiving touch frames
/// while a reply is pending, or even after the player has rejected a hold.
package struct PlaybackRequests {
    package enum Outcome: Equatable {
        case stale, retry, failed, accepted(Int)
    }

    private var generation = 0
    private var direction: PlaybackAction?
    private var accepted = 0
    private var retried = false
    package private(set) var pending: Int?

    package init() {}

    package mutating func cancel() {
        pending = nil
        direction = nil
        accepted = 0
    }

    package mutating func begin(_ action: PlaybackAction, jumpCount: Int) -> Int? {
        if jumpCount == 1 {
            cancel()
            if action.isSeek { direction = action }
        } else {
            guard direction == action, pending == nil, accepted > 0 else { return nil }
        }
        generation &+= 1
        pending = generation
        retried = false
        return generation
    }

    package mutating func resolve(_ request: Int, error: Int32, statuses: [Int]) -> Outcome {
        guard pending == request else { return .stale }
        if error == 0 && (statuses.isEmpty || statuses.contains(0)) {
            pending = nil
            accepted += 1
            return .accepted(accepted)
        }

        // The player can report CommandFailed as a handler status (2) or
        // through MediaRemote (187). Never retry an ambiguous delivery,
        // a toggle, or a repeat that might arrive after the finger lifts.
        let commandFailed = (error == 187 && !statuses.contains(0)) ||
            (error == 0 && !statuses.isEmpty && statuses.allSatisfy { $0 == 2 })
        if commandFailed, direction != nil, accepted == 0, !retried {
            retried = true
            return .retry
        }
        cancel()
        return .failed
    }
}

/// Controls the current media session without inspecting the app, media
/// metadata, URL or position.
@MainActor
final class PlaybackController {
    private typealias Reply = @convention(block) (Int32, CFArray?) -> Void
    private typealias SendCommand = @convention(c) (
        Int32, CFDictionary, UnsafeRawPointer?, CFString?, UInt32, DispatchQueue, @escaping Reply
    ) -> Bool

    // Resolve the private API lazily, matching the other hardware bridges.
    // Keep the image loaded while the asynchronous reply is outstanding.
    private static let sendCommand: SendCommand? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let framework = dlopen(path, RTLD_LAZY | RTLD_LOCAL),
              let address = dlsym(framework, "MRMediaRemoteSendCommandToApp") else { return nil }
        return unsafeBitCast(address, to: SendCommand.self)
    }()

    private let settings: SettingsStore
    private let feedback = PlaybackFeedback()
    private var requests = PlaybackRequests()
    private var activeAction: PlaybackAction?
    private var pipTask: Task<Void, Never>?
    private let onAccepted: () -> Void
    private(set) var lastResult = "No gesture yet"

    init(settings: SettingsStore, onAccepted: @escaping () -> Void = {}) {
        self.settings = settings
        self.onAccepted = onAccepted
    }

    func settingsDidChange(_ snapshot: AppSettings) {
        if !snapshot.isEnabled || activeAction?.enabled(in: snapshot) == false {
            cancel()
        } else if snapshot.effects.style == .off {
            feedback.hide()
        }
    }

    func cancel() {
        pipTask?.cancel()
        pipTask = nil
        activeAction = nil
        requests.cancel()
        feedback.hide()
    }

    func previewTop() {
        cancel()
        activeAction = .previous
        feedback.show(.previous, effects: settings.snapshot.effects, preview: true)
    }

    func preview() {
        cancel()
        activeAction = .backward
        feedback.show(.backward, effects: settings.snapshot.effects, preview: true)
    }

    func perform(_ action: PlaybackAction, jumpCount: Int = 1) {
        let snapshot = settings.snapshot
        guard action.enabled(in: snapshot) else { return }
        if action == .pictureInPicture {
            guard jumpCount == 1, pipTask == nil else { return }
            cancel()
            activeAction = action
            openPictureInPicture()
            return
        }
        guard let request = requests.begin(action, jumpCount: jumpCount) else { return }
        pipTask?.cancel()
        pipTask = nil
        activeAction = action
        lastResult = "Sent \(action)"
        send(action, request: request)
        // A lost reply must never leave a hold queued or cause a blind retry.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
            guard let self, self.requests.pending == request else { return }
            self.requests.cancel()
            self.failure(action, reason: "No player reply")
        }
    }

    private func openPictureInPicture() {
        let app = NSWorkspace.shared.frontmostApplication
        let pid = app?.processIdentifier
        let bundleID = app?.bundleIdentifier
        pipTask = Task { [weak self] in
            let result = await PictureInPicture.open(pid: pid, bundleID: bundleID)
            guard !Task.isCancelled, let self else { return }
            self.pipTask = nil
            let current = self.settings.snapshot
            guard PlaybackAction.pictureInPicture.enabled(in: current) else { return }
            self.lastResult = result == .toolbarPressed
                ? "Picture in Picture: toolbar button"
                : "Picture in Picture: \(result)"
            if result.accepted { self.onAccepted() }
            self.feedback.show(.pictureInPicture, effects: current.effects,
                               unavailable: !result.accepted, notice: result.notice)
        }
    }

    private func send(_ action: PlaybackAction, request: Int) {
        let command: Int32
        var options: [String: Any] = ["kMRMediaRemoteOptionDisableImplicitAppLaunchBehaviors": true]
        switch action {
        case .toggle: command = 2
        case .next: command = 4
        case .previous: command = 5
        case .pictureInPicture: return
        case .forward, .backward:
            // Interval commands are distinct from the next/previous item
            // commands. A player without seek support must stay on its item.
            command = action == .forward ? 17 : 18
            options["kMRMediaRemoteOptionSkipInterval"] = PlaybackAction.skipSeconds
        }
        let queued = Self.sendCommand?(command, options as CFDictionary, nil, nil, 0, .main) {
            [weak self] error, statuses in
            let codes = (statuses as? [NSNumber])?.map(\.intValue) ?? []
            MainActor.assumeIsolated {
                self?.receive(action, request: request, error: error, statuses: codes)
            }
        } ?? false
        if !queued, requests.pending == request {
            requests.cancel()
            failure(action, reason: "Media command could not be sent")
        }
    }

    private func receive(_ action: PlaybackAction, request: Int, error: Int32, statuses: [Int]) {
        switch requests.resolve(request, error: error, statuses: statuses) {
        case .stale:
            return
        case .retry:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.requests.pending == request else { return }
                let current = self.settings.snapshot
                guard current.isEnabled, current.bottomPlaybackEnabled else { self.cancel(); return }
                self.send(action, request: request)
            }
        case .accepted(let count):
            lastResult = "Accepted \(action)"
            onAccepted()
            feedback.show(action, effects: settings.snapshot.effects, jumpCount: count)
        case .failed:
            failure(action, reason: "Player rejected request (error \(error), status \(statuses))")
        }
    }

    private func failure(_ action: PlaybackAction, reason: String) {
        lastResult = "\(action): \(reason)"
        feedback.show(action, effects: settings.snapshot.effects, unavailable: true)
    }
}
