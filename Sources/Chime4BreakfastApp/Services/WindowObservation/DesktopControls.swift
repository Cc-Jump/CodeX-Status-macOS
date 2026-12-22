import Foundation

/// Decode only named controls. Both traversals visit siblings in reverse
/// display order. Never retain a title, field value, prompt or response here.
struct DesktopControls: Sendable {
    struct Turn: Equatable, Sendable {
        let request: UInt
        let response: UInt?
        // Answering a question appends a second user action without a
        // response strip between the two. Never cross a completed reply.
        var previousUnanswered: UInt?
    }

    private struct Actions: Sendable {
        var dismiss = false
        var skip = false
        var send: UInt?
        var feedback: UInt?
        var copy = false
        var readAloud = false
    }

    private var groups: [UInt: Actions] = [:]
    private var requestParent: UInt?
    private(set) var generating = false
    private(set) var turn: Turn?
    private(set) var prompt: String?

    mutating func observe(_ labels: [String], role: String = "AXButton", id: UInt, parent: UInt) {
        guard ["AXButton", "AXCheckBox", "AXPopUpButton"].contains(role) else { return }
        var group = groups[parent] ?? Actions()
        var changed = false
        for raw in labels where raw.utf8.count <= 96 {
            let label = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if role == "AXButton" {
                if let match = AttentionControl.match(label, role: role, inSidebar: false) {
                    if prompt == nil { prompt = "\(match.rawValue)-\(id)" }
                    continue
                }
                // Only a genuine Stop action can arm the metadata-only path.
                // Progress prose and historical thinking controls never arm it.
                if label.hasPrefix("停止") || label.hasPrefix("stop") {
                    generating = generating || AXScan.isGeneratingString(label)
                }
            }
            switch (role, label) {
            case ("AXButton", "忽略"), ("AXButton", "dismiss"), ("AXButton", "ignore"):
                group.dismiss = true
            case ("AXButton", "跳过"), ("AXButton", "skip"):
                group.skip = true
            case ("AXButton", "发送"), ("AXButton", "send"):
                group.send = id
            case ("AXButton", "复制"), ("AXButton", "copy"):
                group.copy = true
            case ("AXCheckBox", "朗读"), ("AXCheckBox", "read aloud"):
                group.readAloud = true
            case ("AXPopUpButton", "反馈"), ("AXPopUpButton", "feedback"):
                if group.feedback == nil { group.feedback = id }
            case ("AXButton", "复制消息"), ("AXButton", "copy message"):
                // This is the newest request encountered. Older actions in
                // the same flattened Electron group cannot be its response.
                if turn == nil {
                    let response = group.copy && group.readAloud ? group.feedback : nil
                    turn = Turn(request: id, response: response)
                    requestParent = parent
                    group.copy = false
                    group.feedback = nil
                    group.readAloud = false
                    changed = true
                } else if requestParent == parent, id != turn?.request {
                    // The immediately preceding request must be in the same
                    // container. Even a partial earlier strip is a boundary.
                    if !group.copy, group.feedback == nil, !group.readAloud {
                        turn?.previousUnanswered = id
                    }
                    requestParent = nil
                }
                continue
            default:
                continue
            }
            changed = true
        }
        if changed {
            groups[parent] = group
            if prompt == nil, group.dismiss, group.skip, let send = group.send {
                prompt = "answer-\(send)"
            }
        }
    }
}
