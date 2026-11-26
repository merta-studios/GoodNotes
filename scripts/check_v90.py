"""Static checks for GoodNotesBetaV90 compile/warning/Bar-3-window fixes.

Run from the repository root: python3 scripts/check_v90.py
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
version = int((root / "VERSION").read_text().strip())
assert version >= 90, f"Expected VERSION >= 90, got {version}"
pkg = root / f"GoodNotesBetaV{version}.swiftpm"
src = pkg / "Sources"

nb = (src / "NotebookView.swift").read_text()
app = (src / f"GoodNotesBetaV{version}App.swift").read_text()
img_store = (src / "ImageAssetStore.swift").read_text()
sel_ctrl = (src / "SelectionControls.swift").read_text()
text_dock = (src / "TextDockView.swift").read_text()
text_popovers = (src / "TextPopoversViewController.swift").read_text()

# 1. ImageGeometry.rotationAngle replaces nonexistent boxTransform + explicit CropResult closure type.
assert "static func rotationAngle(of stroke: InkStroke, in frame: CGRect) -> CGFloat" in img_store
assert "ImageGeometry.boxTransform" not in nb
assert "ImageGeometry.rotationAngle(of: stroke, in: refFrame)" in nb
assert "(result: ImageCropOverlayView.CropResult) in" in nb

# 2. Zero deprecated traitCollectionDidChange across all Swift sources.
for swift_file in sorted(src.glob("*.swift")):
    assert "traitCollectionDidChange" not in swift_file.read_text(), (
        f"Deprecated traitCollectionDidChange found in {swift_file.name}"
    )
assert "registerForTraitChanges([UITraitUserInterfaceStyle.self])" in sel_ctrl
assert "registerForTraitChanges([UITraitUserInterfaceStyle.self])" in text_dock
assert text_popovers.count("registerForTraitChanges([UITraitUserInterfaceStyle.self])") >= 2

# 3. Bar 3 & Selection Bar window host consistency (fixes UIViewControllerHierarchyInconsistency).
assert "notebookView.hostViewController = self" in app
assert "weak var hostViewController: UIViewController?" in nb
assert "if let hostViewController { return hostViewController }" in nb
assert "let owner = nearestViewController() ?? window?.rootViewController" in nb
assert "penBubble.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)" in nb
assert "popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)" in nb
assert "preparedPanel.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)" in nb

print("OK: all V90 build-error, iOS-17-warning, and Bar-3-window host contracts passed")
