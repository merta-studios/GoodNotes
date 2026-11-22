import Foundation
for family in ["fineliner", "highlighter", "pencil", "tape", "drawShape"] {
    assert(PenButtonTransition.action(current: family, prepared: false) == .toggleDock)
    assert(PenButtonTransition.remembered(previous: nil, target: family) == family)
}
for other in ["eraser", "lasso"] {
    assert(PenButtonTransition.action(current: other, prepared: false) == .selectMain)
}
assert(PenButtonTransition.action(current: "fineliner", prepared: true) == .selectMain)
assert(PenButtonTransition.remembered(previous: "tape", target: "eraser") == "tape")
assert(PenButtonTransition.remembered(previous: "tape", target: "lasso") == nil)
print("OK: Bar 2 toggles every selected Bar-3 family; return restores last family")
