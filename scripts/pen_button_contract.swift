import Foundation
assert(PenButtonTransition.action(current: "fineliner", prepared: false) == .toggleDock)
for other in ["highlighter", "pencil", "tape", "drawShape", "eraser", "lasso"] {
    assert(PenButtonTransition.action(current: other, prepared: false) == .selectMain)
}
assert(PenButtonTransition.action(current: "fineliner", prepared: true) == .selectMain)
assert(PenButtonTransition.remembered(previous: "pencil", target: "eraser") == "pencil")
assert(PenButtonTransition.remembered(previous: "highlighter", target: "fineliner") == "fineliner")
assert(PenButtonTransition.remembered(previous: "tape", target: "lasso") == nil)
print("OK: main pen toggle only when active; eraser retains last drawing family")
