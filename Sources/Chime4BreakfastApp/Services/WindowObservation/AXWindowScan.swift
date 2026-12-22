import AppKit
import ApplicationServices
import Foundation

struct AXWindowObservation: Sendable {
    let id: String
    /// nil means incomplete/failed AX traversal. Never turn a failed read into
    /// a Stop-to-idle edge.
    let generating: Bool?
    let message: String?
    let changeKey: String?
    let conversationID: String?
    let completionTokens: Set<String>?
    let attentionToken: String?
    var desktopTurn: DesktopControls.Turn?
}

struct AXWindowBatch: Sendable {
    let windowIDs: Set<String>?
    let observations: [AXWindowObservation]
}

/// Match controls, never arbitrary questions, input fields or quoted transcript text.
enum AttentionControl: String {
    case approval, answer

    static func match(_ label: String, role: String, inSidebar: Bool) -> Self? {
        guard role == "AXButton", !inSidebar, label.utf8.count <= 96 else { return nil }
        switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "allow once", "allow this time", "approve once", "允许一次", "允许本次",
             "本次允许", "仅允许一次", "批准一次", "本次批准", "仅本次允许":
            return .approval
        case "submit answers", "submit answer", "提交回答", "提交答案":
            return .answer
        default:
            return nil
        }
    }
}

extension AXScan {
    /// Scan every real window separately; no title/English prose heuristic can
    /// redirect one window's completion to a richer or still-generating one.
    static func scanWindows(
        app: TargetApp,
        pid: pid_t,
        activeWindowIDs: Set<String>,
        lastScans: [String: Date],
        controlsOnly: Bool = false
    ) -> AXWindowBatch {
        _ = configureGlobalTimeout
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.3)
        // Electron exposes a richer tree after this opt-in. No user content is
        // changed, and TCC still controls whether access is allowed.
        configureElectronAccessibility(application, pid: pid)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else {
            DetectionLog.write("windows enumeration=failed")
            return AXWindowBatch(windowIDs: nil, observations: [])
        }
        let identities = windowIdentities.identify(pid: pid, windows: windows)
        let ids = Set(identities)
        DetectionLog.write("windows count=\(windows.count)")
        var observations: [AXWindowObservation] = []
        for (index, window) in windows.enumerated() {
            let id = identities[index]
            guard MonitoringScanPolicy.shouldScanWindow(isActive: activeWindowIDs.contains(id), lastScanAt: lastScans[id], now: Date()) else { continue }
            // A cached generation control cannot prove there is no new
            // approval sheet. Scan only button metadata in journal mode.
            if controlsOnly {
                var scan = ControlScan()
                scan.walk(window)
                observations.append(AXWindowObservation(
                    id: id, generating: scan.complete || scan.controls.prompt != nil ? scan.controls.generating : nil,
                    message: nil, changeKey: nil, conversationID: nil,
                    completionTokens: scan.complete ? [] : nil, attentionToken: scan.controls.prompt,
                    desktopTurn: scan.complete ? scan.controls.turn : nil
                ))
                continue
            }
            let started = CFAbsoluteTimeGetCurrent()
            var scan = WindowTraversal(app: app, deadline: started + 1.5, collectText: activeWindowIDs.contains(id))
            scan.walk(window, depth: 0)
            let extract = scan.complete && MonitoringScanPolicy.shouldExtractMessage(
                hasActiveFinishEdge: activeWindowIDs.contains(id), generating: scan.generating
            )
            let candidate = extract ? MessageCandidateSelector().selectCandidate(from: scan.strings) : nil
            let generation: Bool? = scan.generating ? true : (scan.complete ? false : nil)
            let context = scan.selectedConversations.count == 1 ? scan.selectedConversations.first : (scan.conversationIDs.count == 1 ? scan.conversationIDs.first : nil)
            DetectionLog.write("evidence window=\(id) context=\(context != nil) selected=\(scan.selectedConversations.count) documents=\(scan.conversationIDs.count) terminals=\(scan.terminalControls.count) complete=\(scan.complete)")
            DetectionLog.write("window id=\(id) nodes=\(scan.visited.count) complete=\(scan.complete) generating=\(generation.map(String.init) ?? "unknown") candidate=\(candidate != nil) textNodes=\(scan.strings.count) ms=\(Int((CFAbsoluteTimeGetCurrent()-started)*1000))")
            observations.append(AXWindowObservation(
                id: id, generating: generation,
                message: CompletionMessagePolicy.message(candidate: candidate?.message, wasActive: activeWindowIDs.contains(id), generating: generation, complete: scan.complete),
                changeKey: candidate == nil ? nil : MessageCandidateSelector().tailKey(from: scan.strings),
                conversationID: context,
                completionTokens: scan.complete ? Set(scan.terminalControls.prefix(1)) : nil,
                attentionToken: scan.controls.prompt,
                desktopTurn: scan.complete ? scan.controls.turn : nil
            ))
        }
        return AXWindowBatch(windowIDs: ids, observations: observations)
    }

    private final class WindowIdentities: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [pid_t: [(AXUIElement, String)]] = [:]
        func identify(pid: pid_t, windows: [AXUIElement]) -> [String] {
            lock.lock()
            defer { lock.unlock() }
            let old = entries[pid] ?? []
            let identified = windows.map { window in
                (window, old.first(where: { CFEqual($0.0, window) })?.1 ?? UUID().uuidString)
            }
            // Only one desktop target is monitored. Don't retain AX windows
            // from every previous launch of the app.
            entries = [pid: identified]
            return identified.map { $0.1 }
        }
    }
    private static let windowIdentities = WindowIdentities()

    private static let fieldNames = ["AXRole", "AXValue", "AXTitle", "AXDescription", "AXIdentifier", "AXHelp", "AXChildren", "AXURL", "AXDocument", "AXDOMIdentifier", "AXARIACurrent"]

    private static func readFields(_ element: AXUIElement) -> [Any]? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, fieldNames as CFArray, [], &raw) == .success,
              let result = raw as? [Any], result.count == fieldNames.count else { return nil }
        return result
    }

    private static func generationLabel(_ fields: [Any]) -> String? {
        let role = fields[0] as? String ?? ""
        // Transcript prose is not a control. In particular a quoted "Stop" or
        // old thinking disclosure must not keep a task generating forever.
        guard ["AXButton", "AXStaticText", "AXCheckBox", "AXProgressIndicator"].contains(role) else { return nil }
        for index in 1...5 {
            guard let label = fields[index] as? String else { continue }
            if isGeneratingString(label) { return label }
        }
        return nil
    }

    /// When local metadata handles completions, never collect page text,
    /// field values, documents, conversation names, or a response candidate.
    private struct ControlScan {
        private let deadline = CFAbsoluteTimeGetCurrent() + 1.5
        private var visited = Set<CFHashCode>()
        private static let treeFields = ["AXRole", "AXChildren", "AXDOMIdentifier"]
        var complete = true
        var controls = DesktopControls()

        mutating func walk(_ element: AXUIElement, depth: Int = 0, parent: UInt = 0) {
            guard depth < maxDepth, visited.count < maxBudget, CFAbsoluteTimeGetCurrent() < deadline else {
                complete = false
                return
            }
            guard visited.insert(CFHash(element)).inserted else { return }
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, Self.treeFields as CFArray, [], &values) == .success,
                  let fields = values as? [Any], fields.count == 3, let role = fields[0] as? String else {
                complete = false
                return
            }
            if fields[2] as? String == "app-shell-sidebar" { return }
            switch role {
            case "AXButton", "AXPopUpButton", "AXCheckBox":
                var labels: CFArray?
                if AXUIElementCopyMultipleAttributeValues(element, generationIndicatorAttributes as CFArray, [], &labels) == .success,
                   let fields = labels as? [Any] {
                    controls.observe(fields.compactMap { $0 as? String }, role: role, id: CFHash(element), parent: parent)
                } else {
                    complete = false
                }
                return
            case "AXStaticText", "AXTextField", "AXTextArea", "AXImage", "AXLink":
                return
            default:
                break
            }
            if let children = fields[1] as? [AXUIElement] {
                for child in children.reversed() {
                    walk(child, depth: depth + 1, parent: CFHash(element))
                    if visited.count >= maxBudget || CFAbsoluteTimeGetCurrent() >= deadline {
                        complete = false
                        return
                    }
                }
            }
        }
    }

    private struct WindowTraversal {
        let app: TargetApp
        let deadline: CFAbsoluteTime
        let collectText: Bool
        var visited = Set<CFHashCode>()
        var strings: [String] = []
        var complete = true
        var generating = false
        var conversationIDs = Set<String>()
        var selectedConversations = Set<String>()
        var controls = DesktopControls()
        var terminalControls: [String] = []

        mutating func walk(_ element: AXUIElement, depth: Int, scope: SidebarSelectionScope = .init(), parent: UInt = 0) {
            guard depth < maxDepth, visited.count < maxBudget, CFAbsoluteTimeGetCurrent() < deadline else {
                complete = false
                return
            }
            guard visited.insert(CFHash(element)).inserted else { return }
            guard let fields = readFields(element) else { complete = false; return }
            let scope = scope.entering(role: fields[0] as? String ?? "", isSidebarRoot: (fields[9] as? String) == "app-shell-sidebar")
            let sidebar = scope.inSidebar
            if scope.isSelectedConversation(ariaCurrent: fields[10] as? String) {
                selectedConversations.insert("selected-\(CFHash(element))")
            }
            if !sidebar, generationLabel(fields) != nil { generating = true }
            let role = fields[0] as? String ?? ""
            if !sidebar, ["AXButton", "AXPopUpButton", "AXCheckBox"].contains(role) {
                controls.observe(fields[1...5].compactMap { $0 as? String }, role: role, id: CFHash(element), parent: parent)
            }
            if !sidebar && role == "AXButton" {
                for index in 1...3 {
                    if let label = fields[index] as? String, CompletionEvidence.isTerminalLabel(label, app: app) {
                        // Reverse traversal visits the latest turn first. Use
                        // the completed response action identity, not a count of old
                        // labels that can change when history is scrolled in.
                        terminalControls.append("terminal-\(CFHash(element))")
                        break
                    }
                }
            }
            if ["AXWebArea", "AXWindow"].contains(role) {
                for index in [7, 8] {
                    let value = (fields[index] as? URL)?.absoluteString ?? (fields[index] as? String)
                    if let value, let id = CompletionEvidence.conversationID(from: value) { conversationIDs.insert(id) }
                }
            }
            let start = strings.count
            if !sidebar && !["AXTextField", "AXTextArea"].contains(role) {
                for index in 1...3 {
                    if let text = fields[index] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       collectText || (["AXButton", "AXStaticText"].contains(role) && CompletionEvidence.isTerminalLabel(text, app: app)) {
                        strings.append(text)
                    }
                }
            }
            // Visit the composer/footer first so Stop is found quickly even in
            // very long conversations. Restore document order for extraction.
            let own = Array(strings[start...])
            strings.removeSubrange(start...)
            var chunks: [[String]] = []
            // AppKit/Electron accessibility containers can publish content via
            // AXContents or AXRows without also exposing it as AXChildren.
            var relationships: [[AXUIElement]] = []
            if let children = fields[6] as? [AXUIElement], !children.isEmpty {
                relationships.append(children)
            } else if ["AXWindow", "AXGroup", "AXWebArea", "AXScrollArea", "AXTable", "AXOutline", "AXSplitGroup"].contains(role) {
                for attribute in ["AXContents", "AXRows"] {
                    var raw: CFTypeRef?
                    if AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
                       let children = raw as? [AXUIElement], !children.isEmpty {
                        relationships.append(children)
                    }
                }
            }
            for children in relationships {
                for child in children.reversed() {
                    let offset = strings.count
                    walk(child, depth: depth + 1, scope: scope, parent: CFHash(element))
                    chunks.append(Array(strings[offset...]))
                    strings.removeSubrange(offset...)
                }
            }
            strings.append(contentsOf: own)
            for chunk in chunks.reversed() { strings.append(contentsOf: chunk) }
        }
    }
}
