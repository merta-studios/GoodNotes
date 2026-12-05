// Bar 2 represents every Bar-3 drawing family, not just the main nib.
// This pure decision is called by NotebookView's real button action.
enum PenButtonTransition {
    enum Action: Equatable { case toggleDock, selectMain }

    static func action(current: String, prepared: Bool) -> Action {
        !prepared && !["eraser", "lasso"].contains(current) ? .toggleDock : .selectMain
    }

    static func remembered(previous: String?, target: String) -> String? {
        if target == "eraser" { return previous }
        if target == "lasso" { return nil }
        return target
    }
}
