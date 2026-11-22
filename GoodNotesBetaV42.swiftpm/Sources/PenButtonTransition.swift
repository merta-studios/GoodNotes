// Kept independent of UIKit so the Bar-2 decision and last-family rule can
// execute in the macOS contract as well as in NotebookView's real tap path.
enum PenButtonTransition {
    enum Action: Equatable { case toggleDock, selectMain }

    static func action(current: String, prepared: Bool) -> Action {
        !prepared && current == "fineliner" ? .toggleDock : .selectMain
    }

    static func remembered(previous: String?, target: String) -> String? {
        if target == "eraser" { return previous }
        if target == "lasso" { return nil }
        return target
    }
}
