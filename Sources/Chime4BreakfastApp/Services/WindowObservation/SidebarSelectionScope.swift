import Foundation

/// Value-scoped ancestry, independent of captions and conversation text.
/// Codex's global Home and a thread row can both be aria-current="page".
struct SidebarSelectionScope {
    private(set) var inSidebar = false
    private(set) var inConversationList = false

    func entering(role: String, isSidebarRoot: Bool) -> Self {
        var child = self
        child.inSidebar = inSidebar || isSidebarRoot
        child.inConversationList = child.inSidebar && (inConversationList || role == "AXList")
        return child
    }

    func isSelectedConversation(ariaCurrent: String?) -> Bool {
        // Real Codex thread rows live in the sidebar's AXList. Global page
        // navigation lives outside it, even when it is also aria-current.
        inSidebar && inConversationList && ["page", "true"].contains(ariaCurrent ?? "")
    }
}
