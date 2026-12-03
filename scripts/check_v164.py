#!/usr/bin/env python3
"""V164 source contracts (V163 invariants carried over plus V164 updates)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "164", f"VERSION must be 164, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV164.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

for path in sorted(SRC.glob("*.swift")):
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV164App.swift"
assert app.is_file() and "struct GoodNotesBetaV164App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()

assert "if !isZoomViewActive {\n                activateCenteredVisiblePageIfIdle()\n            }" in notebook
assert "let zoomOverviewTopMin: CGFloat = zoomPanelCoverage > 0 ? max(0, (canvasRect.height - zoomPanelCoverage) * 0.55) : 0" in notebook
assert "final class TemplatePaperColorWindow: TemplateSettingsWindow" in settings
assert "ctx.setLineWidth(1.6)" in settings
assert "exclamationmark.circle.fill" in settings
assert "@objc private func openColorWindow()" in overlay
assert "let showCustomSize = false" in overlay

print("check_v164: all V164 source contracts passed")
