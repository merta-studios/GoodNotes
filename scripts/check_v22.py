"""V22 source, preference, geometry and original asset contracts.

Run with python3 scripts/check_v22.py; this is NOT an iOS/Swift build.
"""
from pathlib import Path
import json
import struct

root = Path(__file__).resolve().parent.parent
project = root / "GoodNotesBetaV22.swiftpm"
sources = project / "Sources"
assets = project / "Resources/ToolIcons.xcassets"
view = (sources / "NotebookView.swift").read_text()
model = (sources / "Stroke.swift").read_text()
prefs = (sources / "PenPreferences.swift").read_text()
dock = (sources / "PenDockView.swift").read_text()
settings = (sources / "PenSettingsViewController.swift").read_text()
palette = (sources / "PenPaletteViewController.swift").read_text()
actions = (sources / "SelectionControls.swift").read_text()
eraser = (sources / "EraserControls.swift").read_text()
screenshot = (sources / "SelectionScreenshotViewController.swift").read_text()
geometry = (sources / "SelectionGeometry.swift").read_text()

# Five distinct selectable families and a separate subtype preference per main nib.
for name in ("main", "marker", "pencil", "tape", "shape"):
    assert name in prefs.split("enum PenFamily:")[1].split("var title:")[0] and f".{name}" in prefs
for name in ("fineliner", "highlighter", "pencil", "tape", "drawShape"):
    assert name in model
for name in ("fountain", "ballpoint", "brush", "round", "rounded"):
    assert f'"{name}"' in settings
assert 'private let key = "goodnotes.penSettingsV15"' in prefs
assert "result.drawAndHold = subtype.drawAndHold" in prefs
assert "main.colors = value.colors" in prefs and "main.sizes = value.sizes" in prefs
assert "colors = Array(colors.prefix(13))" in prefs
assert "presets = Array(presets.prefix(24))" in prefs
assert "if fill && fillOpacity == 0 { fillOpacity = 1 }" in prefs
assert "if fillOpacity == 0 { fill = false }" in prefs
assert "var roll: Double = 0" in model
assert "appearance: stroke.appearance" in model  # Both eraser split paths.
assert model.count("appearance: stroke.appearance") >= 2
assert "lastNonEraserTool" in view and "penDock.onFamily" in view
assert "for kind in PenFamily.allCases" in dock
assert "onFamily?(family, family == self.family, button)" in dock
assert "onReorder?(reorderIndex, target, source)" in dock
assert "onReorderEnd?()" in dock
assert "min(7.5, CGFloat(state.colors.count" in dock and "colorsScroll.isScrollEnabled" in dock
assert "preview(options)" in settings and "GlassCloseButton" in settings
assert "GlassBackButton" in settings and "setHold(on)" in settings
assert "self.confirm(" in settings and "Alle Tapes entfernen" in settings
assert 'steps: 10' in settings and '(mm * 20).rounded() / 20' in settings
assert "contentHeight += height" in settings  # Scroll height, not unlaid-out bounds.
assert "LassoColorPickerViewController(color: customColor)" in palette
assert "UIColorPickerViewController()" in palette and "onSelectionColor" in palette
assert "presets.swapAt" in palette and "o.presets.remove(at:" in palette
assert "addingFromDock" in palette and "o.colors.count < 13" in palette
assert "Farbpalette zurücksetzen" in palette and "confirm(" in palette

# The renderer uses per-stroke appearance, not the currently selected tool.
assert "appearance: currentAppearance()" in view
assert "renderInk(stroke, in: ctx" in view
assert "for layer in 0...2" in view
assert "stroke.tool == .highlighter ? 0" in view
assert "stroke.tool == .tape ? 2 : 1" in view
assert "markerOpacity: tool == .highlighter ? 0.5 : 1" in view
assert "appearance.tapeRevealed ? 0.20 : 1" in view
assert "toggleTape(at:" in view and "appearance.tapeRevealed.toggle()" in view
assert "previewShape = ShapeRecognition.recognize" in view
assert "let weight = Double(amount) / 100" in view
assert "self.penSettings.options(self.activePenFamily).drawAndHold" in view
assert "func filtered(_ stroke: InkStroke, lasso: Bool)" in view
for name in ("fineliner, .drawShape", "highlighter", "pencil", "tape"):
    assert name in view
assert "if !filtered(stroke, lasso: false)" in view
assert "page.strokes.filter { filtered($0, lasso: true) }" in view
assert "if toggleTape(at: end) { return }" in view
assert "static func hitShape(" in geometry

# Earlier selection/undo/navigation fixes must survive the new toolbar.
assert "case recolor, duplicate" in actions
assert "for action in [SelectionAction.recolor, .copy" in actions
assert "ctx.setBlendMode(.clear)" in actions
assert "for step in 0..<72" in actions  # Multi-colour conic swatch.
assert "showPenPalette(for: .main, adding: false, from: button, forSelection: true)" in view
assert "page.strokes[index].appearance.color = hex" in view
assert "bar2Right = [\"AddPage\", \"Share\", \"More\"]" in view
assert "private func snappedLineEnd" in view and "canvasFeedback.alignmentOccurred" in view
assert "HistoryScrubRecognizer: UIPanGestureRecognizer" in eraser
assert "PHPhotoLibrary.requestAuthorization(for: .addOnly)" in screenshot
assert "UIActivityViewController(activityItems: [image]" in screenshot
assert "UIButton.Configuration.glass()" in eraser

# Pixel dimensions/JSON linkage, and original colour references kept with source.
for name in ("Ballpoint", "Fountain", "Brush", "Highlighter", "MarkerRound",
             "MarkerRounded", "PencilTool", "TapeTool", "DrawShape"):
    folder = assets / f"{name}.imageset"
    metadata = json.loads((folder / "Contents.json").read_text())
    assert metadata["images"]
    for image in metadata["images"]:
        raw = (folder / image["filename"]).read_bytes()
        assert raw[:8] == b"\x89PNG\r\n\x1a\n"
        assert struct.unpack(">II", raw[16:24]) == (192, 192)
for name in ("IMG_0631.jpeg", "IMG_0632.jpeg"):
    assert (root / "Design/References" / name).is_file()

# iPad compiler feedback: no deprecated image-state/inset APIs, menu delegate
# takes a nonoptional animator, and Bar 3 no longer relies on a large mixed
# numeric expression for its preferred width. This is a source contract, not
# a UIKit type-check; still build the .swiftpm on an iPad before declaring it good.
for file in sources.glob("*.swift"):
    swift = file.read_text()
    for deprecated in ("adjustsImageWhenHighlighted", "adjustsImageWhenDisabled",
                       "imageEdgeInsets", "contentEdgeInsets"):
        assert deprecated not in swift, (file.name, deprecated)
assert "animator: any UIEditMenuInteractionAnimating)" in view
assert "animator: UIEditMenuInteractionAnimating?" not in view
# Image views have explicit point sizes, rather than relying on button image
# insets which do not cap the intrinsic 3x raster artwork.
assert "homeButton.iconSize = 22" in view
assert "glyph.frame = CGRect(x: (bounds.width - 27) / 2" in view
assert "glyph.frame = CGRect(x: (available - 29) / 2" in view
assert "button.iconSize = 30" in dock and "FittedIconButton" in dock
assert "CGRect(x: 7, y: 7, width: 20, height: 20)" in dock
assert "bar2Right.count - index" in view
assert "clearSelection()" in view.split("private func performUndo(steps: Int)")[1].split("@objc private func undoAction")[0]
assert "if points.count == 1" in view and "ctx.fillEllipse(in:" in view
assert "drawCachedInk(in: ctx, frame: frame)" in view and "invalidateInkLayers()" in view
assert "ShapeRecognition.recognize(page.strokes[index].samples" in view
assert "private func transitionPage(to next: Bool)" in settings
assert "private func transitionContent(forward: Bool" in palette
assert "let previous = tool == .lasso ? nil :" in view and "newTool != .lasso {" in view
assert "format.scale = window?.screen.scale ?? 2" in view
assert "max(frame.width, frame.height)" in view
assert "renderInk(current, in: ctx, frame: frame, preview: false)" in view
assert "let ghost = UIView" in dock and "colorsScroll.canCancelContentTouches = true" in dock
assert "button.highlightsSurface = false" in dock
assert "sliderRefreshTask" in settings and "old.removeFromSuperview()" in settings
assert "holdRemoval = Timer.scheduledTimer" in palette and "button.transform = CGAffineTransform(scaleX: 0.1" in palette
assert "NSLayoutConstraint.activate([" in settings and "button.accessibilityLabel = caption.text" in settings
assert "return 387 + count * 37" in dock
assert "goodnotes.penSettingsV15" in prefs  # Existing settings survive the V22 upgrade.
# V22: the requested palette reference sequence was already used in V21.
assert '"E05048", "E78B42", "EECB4B", "6EC35E"' in prefs
assert '"EEAEAF", "F2CBA4", "F2E094", "BAE7AC"' in prefs
assert '"Farbpalette", "Angepasst"' in palette
assert "holdRemoval = Timer.scheduledTimer" in palette and "hold.minimumPressDuration = 0.52" in palette
assert "selectionFill" in palette and "onSelectionFill?(step)" in palette
assert "forSelection ? [.up, .down]" in view and "fillSelection(_ step: Int)" in view
assert "subtypes[activeKind == \"rounded\" ? \"round\" : activeKind]" in prefs
assert "let corners = fitted.map { pagePoint($0) }" in (sources / "ShapeRecognition.swift").read_text()
assert "let clippedShapes = erasePrecision(shapes" in model and "return result + clippedShapes" in model
assert "path.addLine(to: CGPoint(x: tipX, y: bounds.minY))" in eraser
assert "tail.close(); path.append(tail)" not in eraser
assert "angle = nearest" in view and "(base + angle) / step" in view
assert "shape.end = corners[handle]" in view and "shape.corners[handle] = target" in view
assert "UIColor { traits in" in dock and "traits.userInterfaceStyle == .dark ? .white : .black" in dock
assert "button.restingColor = AppTheme.modeRest" in view
assert "arrow.triangle.2.circlepath" in (sources / "SelectionOverlay.swift").read_text()
assert "transitionNib(forward: newIndex >= oldIndex)" in settings
assert "old.transform = CGAffineTransform(translationX: -direction * distance" in settings

# V22: no runtime bitmap generation or network fetch; bundled 256px artwork.
artwork = (sources / "BlattwerkArtwork.swift").read_text()
assert 'selected ? "Color"' in artwork and '"White" : "Black"' in artwork
assert "button.isSelectedMode = isActive" in dock and "button.selectedSurfaceColor = .clear" in dock
assert "override func touchesShouldCancel(in view: UIView) -> Bool { true }" in dock
assert "dockPan.require(toFail:" not in view
assert "settledSamples(original, amount: amount)" in view
assert "undoStack.append(HistoryEntry(before: before, after: page.strokes))" in view
assert "page.strokes[page.strokes.count - 1].samples = original" in view
assert "let writing = (activePencil != nil && tool != .lasso) || settlingID != nil" in view
assert "link.preferredFramesPerSecond = 30" in view and "finishSettlingStroke()" in view
assert "y: y - 28" in settings and "dragging ? 18 : 12" in settings
assert "y: y + 80" in settings and "isSizePreview" in settings
assert "view.layer.shadowOpacity" in settings and "view.layer.shadowOpacity" in palette
assert "shape.strokeColor" in eraser and "floatingBar.layer.shadowOpacity" in view
assert "selectionRing.isHidden = false" in dock and "dot.frame.insetBy(dx: -3, dy: -3)" in dock
source = root / "Design/BlattwerkIcons"
assert (source / "generate.py").is_file() and (source / "STILGUIDE.md").is_file()
bw = list(assets.glob("BW*.imageset"))
assert len(bw) == 47, len(bw)
for folder in bw:
    metadata = json.loads((folder / "Contents.json").read_text())
    assert metadata["images"][0]["scale"] == "3x"
    raw = (folder / metadata["images"][0]["filename"]).read_bytes()
    assert raw[:8] == b"\x89PNG\r\n\x1a\n"
    assert struct.unpack(">II", raw[16:24]) == (256, 256)
    assert raw[25] == 6  # RGBA, transparent padding.
    assert (source / (folder.stem + ".svg")).is_file()


# V22 regressions: source contracts only; check performance and haptics on iPad.
assert "InkGeometry.eraserRadius * 0.5 * eraserSizeFactors" in view
assert "private func drawCachedInk" in view and "let canAppend =" in view
assert "page.strokes[start..<stableCount]" in view
assert "if tool == .eraser { invalidateInkLayers() }" in view
assert "joinConnectedLines() -> Bool" in view and "invalidateInkLayers() // An earlier cached stroke" in view
assert "stroke.samples.count / 700" in view
assert "private func stabilizeCurrentStroke" in view and "baseFollow * (1 - Double(stabilization) / 108)" in view
assert "private var lastNonEraserTool" in view and "PreferenceKey.lastDrawingTool" in view
assert "newTool != .lasso && newTool != .drawShape" in view
assert "canvasFeedback.alignmentOccurred(at: location)" in view
assert "override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool" in view
assert "shouldReceive touch: UITouch" in view and "penDock.colorsScroll.bounds.contains(point)" in view
assert "position(button, in: slot)" in dock and "button.center = target" in dock
assert "selectionPill.frame = slot" in dock and "let needsRebuild =" in dock
assert "class PenThicknessSlider: UIControl" in settings and "transitionNib" in settings
assert "ctx.addCurve(to: CGPoint(x: bounds.maxX - 8, y: y)" in settings
assert "let columns = 8" in palette and "if wasDragged { self.onChange?(); self.refresh() }" in palette
for icon in ("ballpoint", "fountain", "brush", "highlighter", "marker-round",
             "marker-rounded", "pencil-tool", "tape-tool"):
    assert (root / "Design" / f"{icon}.svg").is_file()
print("OK: V22 tool, UIKit migration, delegate, preferences and asset source contracts")
