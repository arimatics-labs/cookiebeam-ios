/// Tracks a host-focus handoff separately from the presentation binding: clearing the binding
/// starts dismissal, but the host is not focusable until the modal's onDismiss callback.
package struct TcfFocusRestoration {
    private var pending = false
    package init() {}
    package mutating func presented() { pending = true }
    package mutating func dismissed(hasActivePresentation: Bool) -> Bool {
        guard pending, !hasActivePresentation else { return false }
        pending = false
        return true
    }
}
