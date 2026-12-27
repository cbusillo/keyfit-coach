/// One place to look: the words or the lit keys, never both as two instructions (docs/design.md).
extension TutorScreen {
    /// `urgent` is what has to be said whatever is tested, such as that the keys still reach the Mac.
    public func following(_ tests: Activity.Tests?, urgent: String? = nil) -> TutorScreen {
        guard tests == .reach, running else { return self }
        var screen = self
        // The picture is the whole instruction; with none on show yet, there is something to wait for, and that is said.
        guard !targets.isEmpty || !dimTargets.isEmpty || wrists != nil else { return self }
        screen.prompt = nil
        screen.promptTyped = nil
        screen.typing = nil
        screen.instruction = urgent ?? ""
        return screen
    }
}
