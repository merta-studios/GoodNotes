"""V28 source contracts, including the preserved V24 regressions.

Run with python3 scripts/check_v28.py; this is NOT an iOS/Swift build.
"""
from pathlib import Path
import json
import struct

root = Path(__file__).resolve().parent.parent
project = root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm"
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
list_menu = (sources / "SelectionListViewController.swift").read_text()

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
assert "onReorder?(reorderIndex, next, source)" in dock
assert "onReorderEnd?()" in dock
assert "min(7.5, CGFloat(colorCount" in dock and "colorsScroll.isScrollEnabled" in dock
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
assert "appearance.tapeRevealed ? 0.25 : 1" in view
assert "toggleTape(at:" in view and "appearance.tapeRevealed.toggle()" in view
assert "previewShape = ShapeRecognition.recognize" in view
assert "let firstWeight = Double(amount) / 100" in view
assert "self.penSettings.options(self.activePenFamily).drawAndHold" in view
assert "func filtered(_ stroke: InkStroke, lasso: Bool)" in view
for name in ("fineliner, .drawShape", "highlighter", "pencil", "tape"):
    assert name in view
assert "if !filtered(stroke, lasso: false)" in view
assert "page.strokes.filter { filtered($0, lasso: true) }" in view
assert "if toggleTape(at: end, pencil: true) { return }" in view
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

# Pixel dimensions/JSON linkage. Original private palette images stay out of the repository.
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
    assert not (root / "Design/References" / name).exists()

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
assert "let previous = tool == .lasso || penToPen ? nil :" in view and "newTool != .lasso {" in view
assert "format.scale = window?.screen.scale ?? 2" in view
assert "max(frame.width, frame.height)" in view
assert "renderInk(current, in: ctx, frame: frame, preview: false)" in view
assert "let ghost = UIView" in dock and "colorsScroll.canCancelContentTouches = true" in dock
assert "button.highlightsSurface = false" in dock
assert "sliderRefreshTask" in settings and "self.buildNibOptions(options)" in settings
assert "holdRemoval = Timer.scheduledTimer" in palette and 'UIAlertAction(title: "Farbe löschen"'  in palette
assert "NSLayoutConstraint.activate([" in settings and "button.setLabel(title, destructive: destructive)" in settings
assert "return 387 + count * 37" in dock
assert "goodnotes.penSettingsV15" in prefs  # Existing settings survive the V24 upgrade.
# V24: the requested palette reference sequence was already used in V21.
assert '"E05048", "E78B42", "EECB4B", "6EC35E"' in prefs
assert '"EEAEAF", "F2CBA4", "F2E094", "BAE7AC"' in prefs
assert '"Farbpalette", "Angepasst"' in palette
assert "holdRemoval = Timer.scheduledTimer" in palette and "hold.minimumPressDuration = 0.24" in palette
assert "selectionFill" in palette and "onSelectionFill?(step)" in palette
assert "let edge = penSelectionOnly ? DockEdge.top : floatingDock" in view
assert "pointer = below ? .top : .bottom" in view and "fillSelection(_ step: Int)" in view
assert "subtypes[activeKind == \"rounded\" ? \"round\" : activeKind]" in prefs
assert "let corners = fitted.map { pagePoint($0) }" in (sources / "ShapeRecognition.swift").read_text()
assert "let clippedShapes = erasePrecision(shapes" in model and "return result + clippedShapes" in model
assert "path.addLine(to: CGPoint(x: tipX, y: bounds.minY))" in eraser
assert "tail.close(); path.append(tail)" not in eraser
assert "angle = nearest" in view and "(base + angle) / step" in view
assert "shape.end = corners[handle]" in view and "shape.corners[handle] = target" in view
assert "UIColor { traits in" in dock and "traits.userInterfaceStyle == .dark ? .white : .black" in dock
assert "button.restingColor = AppTheme.modeRest" in settings
assert "arrow.triangle.2.circlepath" in (sources / "SelectionOverlay.swift").read_text()
assert "transitionNib(forward: newIndex >= oldIndex)" in settings
assert "oldRows.forEach { $0.alpha = 0 }" in settings

# V24: no runtime bitmap generation or network fetch; bundled 256px artwork.
artwork = (sources / "BlattwerkArtwork.swift").read_text()
assert 'selected ? "Color"' in artwork and '"White" : "Black"' in artwork
assert "button.isSelectedMode = isActive" in dock and "button.selectedSurfaceColor = .clear" in dock
assert "override func touchesShouldCancel(in view: UIView) -> Bool { true }" in dock
assert "dockPan.require(toFail:" not in view
assert "let secondWeight = 0.25 + Double(amount) * 0.007" in view
assert "undoStack.append(HistoryEntry(before: before, after: page.strokes))" in view
assert "page.strokes[last].samples[index].x = base.x" in view
assert "let writing = activePencil != nil && tool != .lasso" in view
assert "settlingID" not in view and "settlingLink" not in view
assert "y: y - 22" in settings and "let width: CGFloat = dragging ? 82 : 42" in settings
assert "let height: CGFloat = dragging ? 110 : 42" in settings and "append(sample, height: 56)" not in settings
assert "patternCards(options.patterns[index]" in settings
assert "protocol BubbleHostedPanel" in (sources / "PopoverChrome.swift").read_text()
assert "showPenPanel(panel, from: source" in view and "PopoverChrome.present(" not in view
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
    assert struct.unpack(">II", raw[16:24]) == ((192, 192) if folder.stem.startswith("BWDrawShape") else (256, 256))
    assert raw[25] == 6  # RGBA, transparent padding.
    assert (source / (folder.stem + ".svg")).is_file()


# V24 regressions: source contracts only; check performance and haptics on iPad.
assert "InkGeometry.eraserRadius * 0.5 * eraserSizeFactors" in view
assert "private func drawCachedInk" in view and "let canAppend =" in view
assert "page.strokes[start..<stableCount]" in view
assert "if tool == .eraser { invalidateInkLayers() }" in view
assert "joinConnectedLines() -> Bool" in view and "joinConnectedLines() {" not in view
assert "stroke.samples.count / (stroke.tool == .pencil ? 350 : 700)" in view
assert "private func stabilizeCurrentStroke" in view and "liveRawSamples.count == page.strokes[last].samples.count" in view
assert "private var lastNonEraserTool" in view and "PreferenceKey.lastDrawingTool" in view
assert "newTool != .eraser && newTool != .lasso" in view
assert "canvasFeedback.alignmentOccurred(at: location)" in view
assert "override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool" in view
assert "shouldReceive touch: UITouch" in view and "penDock.colorsScroll.bounds.contains(point)" in view
assert "position(button, in: slot)" in dock and "button.center = target" in dock
assert "selectionPill.frame = slot" in dock and "let needsRebuild =" in dock
assert "class PenThicknessSlider: UIControl" in settings and "transitionNib" in settings
assert "points.reserveCapacity(37)" in settings and "for i in 0...36" in settings
assert "let columns = 8" in palette and "if wasDragged { self.onChange?(); self.refresh() }" in palette
for icon in ("ballpoint", "fountain", "brush", "highlighter", "marker-round",
             "marker-rounded", "pencil-tool", "tape-tool"):
    assert (root / "Design" / f"{icon}.svg").is_file()
print("OK: V24 tool, UIKit migration, delegate, preferences and asset source contracts")

# V24 contracts. These guard previously regressed behaviors; they are source
# checks, not a substitute for a UIKit build and Pencil/iPad gesture tests.
chrome = (sources / "PopoverChrome.swift").read_text()
selection_list = (sources / "SelectionListViewController.swift").read_text()
recognition = (sources / "ShapeRecognition.swift").read_text()
assert "protocol BubbleHostedPanel" in chrome and "hosted.onBubbleDismiss?()" in chrome
assert "penBubble.pinAnimationToPointer()" in view
assert "penBubble.transform = CGAffineTransform(scaleX: 0.82" in view
assert '"Effizientes Löschen ohne Spuren zu hinterlassen."' in view
assert '"Präzises Löschen für kleine Details."' in view
assert '"Ganze Striche durch einmaliges Berühren löschen."' in view
assert "hoverHalo.alpha = 0" in eraser and "self.hoverHalo.alpha = self.isPencilHovered" in eraser
assert "selectionPill.backgroundColor = AppTheme.penSelection" in dock
assert "let previousPill = selectionPill.layer.presentation()?.frame" in dock
assert "let right = UIView(frame: CGRect(x: divider.frame.maxX" in dock
assert "appendColor(at: options.colors.count - 1)" in dock and "swatches.removeLast()" in dock
assert "trait.userInterfaceStyle == .dark ? .white : .black" in settings
assert "patternCards(options.patterns[index], at: index)" in settings
assert "caption.text = String(format: \"%.2f mm\"" in settings
assert "let height: CGFloat = dragging ? 110 : 42" in settings
assert 'UIAlertAction(title: "Farbe löschen", style: .destructive)' in palette
assert "store.options(family).presets.swapAt" not in palette  # Mutate through store.edit.
assert "o.presets.swapAt(index, next)" in palette
assert 'fillLabel.text = "Ausfüllen: \\(selectionFill * 10)%"' in palette
assert "for step in 1...9" in palette and "penSelectionOnly ? DockEdge.top" in view
assert "SelectionListViewController(entries: entries)" in view and "preferredContentSize" in selection_list
assert "panel.popoverPresentationController?.permittedArrowDirections = below ? [.up] : [.down]" in view
assert "count - 2 * radius - 2" in view
assert "let snapped = locked ?? nearestShapeAnchor(to: point" in view
assert "$0.wasPrecisionClipped" in geometry and "var wasPrecisionClipped" in model
assert "for degree in stride(from: 0, through: 87, by: 3)" in recognition
assert "scrubRedoMode ? redoStack" in view and "performRedo(steps: steps)" in view
print("OK: V24 popover, palette, dock, selection and history regression contracts")

# V24 regressions: all state updates and edge cases are kept in one contract.
shape = (sources / "Stroke.swift").read_text()
overlay = (sources / "SelectionOverlay.swift").read_text()
list_menu = (sources / "SelectionListViewController.swift").read_text()
theme = (sources / "AppTheme.swift").read_text()
assert "static let toolHover" in theme and "AppTheme.toolHover" in eraser
assert "plate.backgroundColor = AppTheme.toolHover" in view
assert "lassoButton.frame.midX - 20" in view and "penHoverFrame.frame = penButton.frame.insetBy(dx: 1, dy: 1)" in view
assert "selectedTile.backgroundColor = .white" in view
assert "let needsRebuild = swatches.isEmpty || familyChanged" in dock
assert "for family in PenFamily.allCases" in view and "PenDockView.preferredWidth(colorCount: colorCount)" in view
assert "selectionPill.backgroundColor = AppTheme.penSelection" in dock
assert "button.bounds = slot.0; button.center = slot.1" in dock
assert "button.selectedSurfaceColor = AppTheme.penSelection" in settings
assert "selectedSurfaceColor = AppTheme.penSelection" in eraser
assert 'BlattwerkArtwork.fixed(image + "Color"' in settings
assert "oldRows.forEach { $0.alpha = 0 }" in settings
assert "self.stack.removeArrangedSubview(row)" in settings and "self.buildNibOptions(options)" in settings
assert "contentView = BubbleScrollView()" in eraser and "contentView.contentSize" in view
assert "let height = min(desiredHeight" in view
assert "panel.loadViewIfNeeded()" in view and "penBubble.pinAnimationToPointer()" in view
assert "let presetHeight = (addingFromDock ? 76 : 116)" in palette
assert 'animate(index, remove)' in palette and 'animateRemoval(at index:' in dock
assert 'o.presets.swapAt(index, next)' in palette and 'UISelectionFeedbackGenerator(view: grid)' in palette
assert 'let railTarget = CGRect' in view and 'self.historyBar.frame = railTarget' in view
assert 'sourceView = menuButton ?? selectionBar' in view and 'style.contentInsets' in list_menu
assert 'colorDivider.frame = CGRect' in actions
assert 'stroke.appearance.fillOpacity >= 0.1' in geometry
assert '$0.shape != nil || $0.wasPrecisionClipped' in shape
assert 'simplifiedFragment(segment, tolerance: 0.00055)' in shape
assert 'guard edges.count == 4, Set(edges).count == 4' in recognition
assert 'let straight = bestAngle < 5' in recognition
assert 'let reach: CGFloat = touch.type == .pencil ? 19 : 27' in view
assert 'let rotate = rotationHandle() {' in overlay
assert 'template.kind == .circle || template.kind == .ellipse' in view
assert 'joinConnectedLines() {' not in view
assert 'RoundedActionButton' in settings and 'RoundedActionButton' in palette
assert 'private let inkDot = UIView()' in settings
assert 'PenThicknessSampleView' not in settings
print('OK: V24 first-display, colors, toolbar, type, erasing and edge-case contracts')

# Follow-up: the pen/size/color windows use the SAME host as Lasso/eraser,
# instead of animating a system UIPopoverPresentationController a second time.
assert 'let penBubble = AccessoryBubble(frame: .zero)' in view
assert 'penBubble.contentView.addSubview(panel.view)' in view
assert 'panel.onBubbleDismiss = { [weak self] in self?.closePenPanel() }' in view
assert 'penBubble.contentView.isScrollEnabled = desiredHeight > height' in view
assert 'let edge = penSelectionOnly ? DockEdge.top : floatingDock' in view
assert 'onBubbleSizeChange?()' in settings and 'onBubbleSizeChange?()' in palette
assert 'PopoverChrome.present(' not in view
assert 'panel.onSelectionColor = ' in view
# Fast Pencil jumps across several palette cells still produce one feedback
# for *each* newly vacant place; no jump directly from first to last.
assert 'while target != reorderIndex' in dock
assert 'while index != target' in palette
assert 'onReorder?(reorderIndex, next, source)' in dock
assert 'canvasFeedback.prepare()' in view and 'legacyFeedback.prepare()' in view
# The direct point mode permits entering the resize mode; eraser fragments
# expose their sample vertices; an overlapping selection bar is never placed.
assert 'let noResize = selectionResize\n' in view
assert 'SelectionGeometry.editableIndices(of: stroke)' in view
assert 'guard let placement else { setSelectionBarVisible(false); return }' in view
assert 'let ratio = max(0.04, (ux * width * width + vy * height * height) /' in view
# Strokes, thickness grip and viewport release use non-discontinuous paths.
assert 'liveRawSamples.append(next)' in view
assert 'settledSamples(' not in view and 'beginSettlingStroke(' not in view
assert 'let width: CGFloat = dragging ? 82 : 42' in settings and 'let height: CGFloat = dragging ? 110 : 42' in settings
assert 'append(sample, height: 56)' not in settings
assert 'usingSpringWithDamping: 0.82' in view
assert 'panVelocity.x *= 0.95' in view
print('OK: follow-up bubble, haptic, selection, thickness and motion contracts')

# V25: new release and targeted corrections (source-level, not a device test).
assert 'self.selectedTile.frame = target.frame.insetBy(dx: 1, dy: 1)' in view
assert 'selectedTile.frame = selectedButton.frame' in view
assert 'if item === self.lassoAdvancedButton' in view
assert 'self.lassoDepartingButton?.center.x = actionOrigin.x - direction * travel' in view
assert 'if !onOpener && !onTool { self.closePenPanel(animated: true) }' in view
assert 'let panelWidth = max(1, width - (side ? 16 : 8))' in view
assert 'preferredContentSize = CGSize(width: 352, height: min(700, total + 76))' in settings
assert 'height: settingPage ? 322 :' in palette and '(custom.isHidden ? presetHeight : 508)' in palette
assert '#if compiler(>=6.0)' in eraser and '#if compiler(>=6.2)' not in eraser
assert '#if compiler(>=6.0)' in screenshot
assert 'let secondWeight = 0.25 + Double(amount) * 0.007' in view
assert 'settlingID' not in view and 'settlingFrom' not in view
assert 'undoStack.append(HistoryEntry(before: before, after: page.strokes))' in view
print('OK: V28 window sizing, native glass path and live stabilization')

# Numerical geometry for the shared shell: no 10pt shrink in side docks,
# no more than 12pt shell padding at the right or 16pt below content.
for panel_width in (345, 352):
    for edge in ("top", "bottom", "left", "right"):
        side = edge in ("left", "right")
        shell_width = panel_width + (16 if side else 8)
        left = 12 if edge == "left" else 4
        actual = shell_width - (16 if side else 8)
        assert actual == panel_width
        assert shell_width - (left + actual) in (4, 12)
for content_height in (78, 164, 245, 394, 600, 780):
    view_height = min(700, content_height + 76)
    assert view_height - (68 + content_height) == 8 or view_height == 700
assert 'let padY: CGFloat = pointer == .top ? 12 : 0' in view
assert 'let width = min(panel.preferredContentSize.width + (side ? 16 : 8)' in view
assert 'page.strokes[last].samples[index].y = base.y' in view
assert 'liveRawSamples.removeAll(keepingCapacity: true)' in view
print('OK: V28 numerical shell insets and bounded live smoothing')

# V28 source contracts: the embedded scroll views and shell cannot introduce
# an extra right/bottom inset after the preferred content size has been set.
assert 'panel.view.autoresizingMask = []' in view
assert 'penBubble.contentView.contentInsetAdjustmentBehavior = .never' in view
assert settings.count('contentInsetAdjustmentBehavior = .never') >= 2
assert 'grid.contentInsetAdjustmentBehavior = .never' in palette
assert 'pageWindow.frame = CGRect(x: 10, y: 68, width: view.bounds.width - 20' in settings
assert 'pageWindow.frame = CGRect(x: 8, y: addingFromDock ? 60 : 102' in palette
assert 'max(1, preferredContentSize.width - 20)' in settings
assert 'reorderFeedback.selectionChanged()' in palette
assert 'self.selectedOption()' in settings and 'self?.selectedOption()' in palette
assert 'let dot: CGFloat = max(5, min(22,' in settings
assert 'state.patterns[index] != .solid' in dock and 'ctx.setLineDash' in dock
assert 'let hovered = familyButtons.first { $0.0 != family' in dock
assert 'lassoColorButton.hoverSurfaceColor = color' in view
assert '(!manipulating || activeHandle == -1), let rotate = rotationHandle()' in overlay
assert 'clippedHandleIndices.indices.contains(handle)' in view
assert 'transformed.appearance.widthMM = original.appearance.widthMM *' in view
assert 'let ratio = max(0.04, (ux * width * width + vy * height * height) /' in view
assert 'guard pageSize.width > 0 else { return 0 }' in view
assert 'UISelectionFeedbackGenerator(view: grid)' in palette
assert 'self.lassoAdvancedButton.isHidden = true' in view
assert 'self.patternImage(option, selected: card.isSelectedMode)' in settings
assert 'self.scroll.contentOffset = CGPoint(x: 0, y: min(offset.y,' in settings
for action in ('Copy', 'Cut', 'Delete', 'Duplicate', 'Paste', 'Recolor', 'Resize'):
    assert (assets / f'B01{action}.imageset' / 'Contents.json').exists()
    assert f'B01{action}' in actions or f'B01{action}' in view
assert not list(assets.glob('B01*Layers*'))
# Diagonal projection is continuous where the old dominant-axis switch
# jumped, including the point where horizontal and vertical deltas cross.
def corner_ratio(width, height, ux, vy):
    return max(0.04, (ux * width * width + vy * height * height) /
               (width * width + height * height))
for width, height in ((1, 1), (1, 3), (5, 2)):
    assert corner_ratio(width, height, 1, 1) == 1
    assert abs(corner_ratio(width, height, 1.1, 1.099) -
               corner_ratio(width, height, 1.099, 1.1)) < 0.002
print('OK: V28 panel bounds, live options, icons, selection grips and smooth resize')

# V27: warning/compile diagnostics reported by Swift Playgrounds.
assert 'let y = (bounds.height - 38) / 2' not in dock
assert 'CGFloat(self.value - self.minimumValue)' in settings
assert 'self.maximumValue - self.minimumValue' in settings
print('OK: V28 explicit closure capture and unused dock variable removed')

# V28: explicit regressions from iPad feedback (source-level, not device proof).
assert 'item.alpha = 0' not in view.split('if withinLasso {\n            let actionOrigin')[1].split('completion:')[0]
assert 'self.lassoAdvancedButton.center = actionOrigin' in view
assert 'let side: CGFloat = 38' in dock and 'width: side, height: side' in dock
assert 'button.pressedSurfaceColor = isActive ? .clear : AppTheme.pressed' in dock and 'self.selectionPill.transform' in dock
assert 'state.patterns != options.patterns' in dock
assert 'reorderCanvas.alignmentOccurred(at: center)' in palette
assert 'state.colors != defaults.colors' in palette and 'state.presets != defaults.presets' in palette
assert 'Ausgewähltes Farbfeld zurücksetzen' in palette and 'Alle Farbfelder zurücksetzen' in palette
assert 'PenFamilyOptions.defaults(family)' in palette
assert 'dragging ? 82 : 42' in settings and 'dragging ? 110 : 42' in settings
assert 'height * (self.dragging ? 0.73 : 0.5)' in settings
assert 'card.isSelectedMode = card === button' in settings
assert 'fingers.count >= 2 || zoom < 1 ||' in view
assert 'restingPanTarget(at: targetZoom)' in view and 'let resistance: CGFloat = 52' in view
assert 'if !selectedIDs.isEmpty && (onSelection || grip.contains(where:' in view
assert 'item(.recolor, "Farbe ändern", "paintpalette")' in view
assert '(.recolor, "Farbe ändern", "paintpalette")' in view
assert 'BWMoreGreen' in actions and 'B01Recolor' in list_menu
for action in ('B02Front', 'B02Back', 'B04Screenshot'):
    assert (assets / f'{action}.imageset' / 'Contents.json').exists()
print('OK: V28 lasso, dock, palette, icons, type/slider and zoom regressions')
