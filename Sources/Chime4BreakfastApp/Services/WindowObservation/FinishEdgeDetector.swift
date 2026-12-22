import Foundation

final class FinishEdgeDetector {
    private struct State {
        var active = false
        var away = false
        var lastTokens: Set<String>?
        var baseline: Set<String>?
        var pendingToken: String?
        var pendingMessage: String?
        var pendingChangeKey: String?
    }
    private struct WindowKey: Hashable { let app: TargetApp; let windowID: String }
    private struct Key: Hashable { let window: WindowKey; let conversationID: String }
    private var states: [Key: State] = [:]
    private var visible: [WindowKey: String] = [:]
    private var visiblePrompts: [WindowKey: String] = [:]

    func reset(watching apps: [TargetApp]) { states.removeAll(); visible.removeAll(); visiblePrompts.removeAll() }
    func reset(app: TargetApp) {
        states = states.filter { $0.key.window.app != app }
        visible = visible.filter { $0.key.app != app }
        visiblePrompts = visiblePrompts.filter { $0.key.app != app }
    }
    func noteActivation(bundleIdentifier: String?) {
        for key in Array(states.keys) where states[key]?.active == true && bundleIdentifier != key.window.app.bundleIdentifier {
            states[key]?.away = true
        }
    }
    func needsMessage(for app: TargetApp) -> Bool { !activeWindowIDs(for: app).isEmpty }
    func needsMessage(for app: TargetApp, windowID: String) -> Bool { activeWindowIDs(for: app).contains(windowID) }
    func needsBaseline(for app: TargetApp, windowID: String) -> Bool {
        let window = WindowKey(app: app, windowID: windowID)
        guard let context = visible[window], let state = states[Key(window: window, conversationID: context)] else { return false }
        return state.active && state.baseline == nil
    }
    func activeWindowIDs(for app: TargetApp) -> Set<String> {
        Set(states.filter { $0.key.window.app == app && $0.value.active && visible[$0.key.window] == $0.key.conversationID }.map { $0.key.window.windowID })
    }
    func retainWindows(_ windows: Set<String>, for app: TargetApp) {
        states = states.filter { $0.key.window.app != app || windows.contains($0.key.window.windowID) }
        visible = visible.filter { $0.key.app != app || windows.contains($0.key.windowID) }
        visiblePrompts = visiblePrompts.filter { $0.key.app != app || windows.contains($0.key.windowID) }
    }
    func isAwaitingConfirmation(for app: TargetApp) -> Bool {
        states.contains { $0.key.window.app == app && $0.value.pendingToken != nil && visible[$0.key.window] == $0.key.conversationID }
    }

    func process(app: TargetApp, windowID: String = "application", generating: Bool, message: String?, changeKey: String? = nil,
                 conversationID: String? = nil, completionTokens: Set<String>? = nil, attentionToken: String? = nil,
                 isFrontmost: Bool, now: Date = Date(), fingerprint: (TargetApp, String) -> String) -> WindowSnapshot? {
        let window = WindowKey(app: app, windowID: windowID)
        // An explicit, visible request is authoritative even while Stop is
        // present or the sidebar is collapsed. A failed scan cannot re-arm it.
        if let attentionToken {
            var away = !isFrontmost
            if let conversation = conversationID ?? visible[window] {
                let key = Key(window: window, conversationID: conversation)
                if let previous = states[key], previous.active { away = away || previous.away }
                states[key]?.pendingToken = nil
                states[key]?.pendingMessage = nil
                states[key]?.pendingChangeKey = nil
            }
            guard visiblePrompts[window] != attentionToken else { return nil }
            visiblePrompts[window] = attentionToken
            return WindowSnapshot(app: app, message: L10n.text("Attention needed"),
                                  fingerprint: fingerprint(app, windowID + attentionToken),
                                  userWasAway: away, eventTypeHint: .attention)
        }
        if completionTokens != nil { visiblePrompts[window] = nil }
        // An unknown scope cannot finish or reassign an active conversation.
        guard let conversationID else { return nil }
        if visible[window] != conversationID {
            if let previous = visible[window] {
                let old = Key(window: window, conversationID: previous)
                states[old]?.pendingToken = nil
                states[old]?.pendingMessage = nil
                states[old]?.pendingChangeKey = nil
            }
            visible[window] = conversationID
            DetectionLog.write("context changed app=\(app.rawValue) window=\(windowID)")
        }
        let key = Key(window: window, conversationID: conversationID)
        var state = states[key] ?? State()
        defer { states[key] = state }
        // Keep bounded dormant contexts so switching back can verify the
        // original task, without polling invisible conversations at 0.5s.
        if states.count > 64, let dormant = states.keys.first(where: { visible[$0.window] != $0.conversationID }) {
            states[dormant] = nil
        }
        if generating {
            if !state.active {
                state.active = true
                state.baseline = completionTokens ?? state.lastTokens
                state.away = false
                DetectionLog.write("transition app=\(app.rawValue) window=\(windowID) state=generating")
            }
            state.away = state.away || !isFrontmost
            if state.baseline == nil, let completionTokens { state.baseline = completionTokens }
            state.pendingToken = nil
            state.pendingMessage = nil
            state.pendingChangeKey = nil
            if let completionTokens { state.lastTokens = completionTokens }
            return nil
        }
        guard let completionTokens else { return nil }
        state.lastTokens = completionTokens
        guard state.active else { return nil }
        guard let baseline = state.baseline, let token = completionTokens.subtracting(baseline).sorted().last else {
            state.pendingToken = nil
            state.pendingMessage = nil
            state.pendingChangeKey = nil
            return nil
        }
        // A fresh completed-response action and unchanged final content must be
        // observed twice, within one verified conversation. No timeout can
        // manufacture a terminal event from a long tool/AX visibility gap.
        if state.pendingToken != token || state.pendingMessage != message || state.pendingChangeKey != changeKey {
            state.pendingToken = token
            state.pendingMessage = message
            state.pendingChangeKey = changeKey
            DetectionLog.write("transition app=\(app.rawValue) window=\(windowID) state=awaiting-confirmation")
            return nil
        }
        state.active = false
        state.pendingToken = nil
        state.pendingMessage = nil
        state.pendingChangeKey = nil
        let text = message ?? L10n.text("Response finished; no text was extracted.")
        return WindowSnapshot(app: app, message: text,
                              fingerprint: fingerprint(app, windowID + conversationID + token),
                              userWasAway: state.away || !isFrontmost)
    }
}
