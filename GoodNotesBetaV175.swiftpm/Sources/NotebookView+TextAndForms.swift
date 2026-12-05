import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - V89: Text Tool Lifecycle, Two-Mode Lasso, Inline Style Runs & Keyboard Auto-Pan

extension NotebookView: UITextViewDelegate {
    func configureTextEditorOverlay() {
        textEditorContainer.isHidden = true
        textEditorContainer.backgroundColor = .clear
        textEditorContainer.layer.cornerCurve = .continuous
        textEditorContainer.clipsToBounds = false

        textEditorView.backgroundColor = .clear
        textEditorView.isScrollEnabled = false
        textEditorView.delegate = self
        textEditorView.textContainer.lineFragmentPadding = 0
        textEditorView.textContainerInset = .zero
        textEditorView.autocorrectionType = .default
        textEditorView.spellCheckingType = .default
        textEditorView.tintColor = AppTheme.selected
        textEditorContainer.addSubview(textEditorView)

        // V89: Clean solid border only in "Text bearbeiten" (drawn by SelectionOverlay).
        // Keep legacy handles hidden so there are no extra floating pills in Text Edit mode.
        textEditorMovePill.isHidden = true
        textEditorWidthHandle.isHidden = true

        insertSubview(textEditorContainer, belowSubview: selectionOverlay)

        // V89: Keyboard observers for PAN-ONLY auto-scroll (never zooming).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardDidHideNotification,
            object: nil)
    }

    func isPointInsideTextEditor(_ screenPoint: CGPoint) -> Bool {
        guard editingTextStrokeID != nil, !textEditorContainer.isHidden else { return false }
        let local = textEditorContainer.convert(screenPoint, from: self)
        return textEditorContainer.bounds.insetBy(dx: -8, dy: -8).contains(local)
    }

    func refreshTextDock(vertical: Bool? = nil) {
        let isVert = vertical ?? (floatingDock == .left || floatingDock == .right)
        textDock.update(formatting: activeTextFormatting,
                        isPinned: isTextToolPinned,
                        activeControl: activeTextPopoverControl,
                        vertical: isVert)
        if editingTextStrokeID != nil {
            selectionBar.updateTextActionVisuals(formatting: activeTextFormatting,
                                                 activeAction: activeSelectionTextAction)
            selectionBar.setColors([activeTextFormatting.colorHex])
        }
    }

    func hitTextStroke(at point: CGPoint, among candidates: [InkStroke]) -> UUID? {
        // Standalone Text Boxes sit on the very highest layer above Sticky Notes.
        // V105 (#19): Ignore locked Text Boxes in normal hit-testing (they use dedicated locked-tap selection).
        for stroke in candidates.reversed() where stroke.isText && !stroke.isLocked && stroke.noteParent == nil {
            let corners = TextBoxGeometry.corners(of: stroke)
            if SelectionGeometry.contains(point, polygon: corners) {
                return stroke.id
            }
        }
        // V91 (#39): Text Boxes attached inside unfolded Sticky Notes.
        for stroke in candidates.reversed() where stroke.isText && !stroke.isLocked && stroke.noteParent != nil {
            if let pid = stroke.noteParent, indexedStroke(withID: pid)?.noteCollapsed == true {
                continue
            }
            let corners = TextBoxGeometry.corners(of: stroke)
            if SelectionGeometry.contains(point, polygon: corners) {
                return stroke.id
            }
        }
        return nil
    }

    /// V91 (#33): When the Selection Bar sits BELOW the active text box, grow/shrink
    /// the box UPWARD (anchorBottom = true) so the Selection Bar stays completely still;
    /// when the bar sits ABOVE, grow/shrink DOWNWARD (anchorBottom = false).
    var shouldAnchorTextBoxBottom: Bool {
        guard !selectionBar.isHidden, selectionBar.alpha > 0.01,
              let box = SelectionGeometry.bounds(of: selectedStrokes) else { return false }
        let boxScreen = selectionOverlay.screen(box)
        return selectionBar.center.y > boxScreen.midY
    }

    /// V89: Mode 2 — "Textfeld bearbeiten": solid border + ONLY left/right width
    /// handles [6, 7] + top rotation handle + Selection Bar with the 6 text options.
    func enterTextBoxEdit(for id: UUID) {
        guard let stroke = indexedStroke(withID: id), stroke.isText else { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        selectedIDs = [id]
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = true
        textSelectionMode = .textBoxEdit
        selectionPath = TextBoxGeometry.corners(of: stroke)
        updateSelectionOverlay()
    }

    /// Applies a box-wide formatting mutation to ALL currently selected text boxes
    /// (preserving each box's rotation angle and anchoring the edge nearest the
    /// Selection Bar so the bar does not jump while resizing font/family!).
    func applySelectionTextMutation(_ mutate: (inout TextBoxData) -> Void) {
        let targets = selectedStrokes.filter(\.isText)
        guard !targets.isEmpty else { return }
        let anchorBottom = shouldAnchorTextBoxBottom
        let before = page.strokes
        let aspect = InkGeometry.pageAspect
        let refH = TextBoxGeometry.referenceWidth * aspect
        for i in page.strokes.indices where selectedIDs.contains(page.strokes[i].id) && page.strokes[i].isText {
            guard var data = page.strokes[i].textData else { continue }
            let oldInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            mutate(&data)
            let newInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            page.strokes[i].textData = data
            page.strokes[i].appearance.color = data.formatting.colorHex
            // V93: When Rahmenabstand / border thickness changes, expand or contract the
            // box around its text column so the border visibly moves outward/inward!
            if abs(newInset - oldInset) > 0.01 {
                let refBox = TextBoxGeometry.referenceBox(of: page.strokes[i])
                let newWidth = max(TextBoxGeometry.minimumWidthRef,
                                   min(TextBoxGeometry.referenceWidth * 0.94,
                                       refBox.widthRef + 2.0 * (newInset - oldInset)))
                let newHeight = TextBoxGeometry.measureHeightRef(data: data, widthRef: newWidth)
                let centerNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                         y: refBox.centerRef.y / refH)
                page.strokes[i] = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: centerNorm, widthRef: newWidth, heightRef: newHeight,
                    angle: refBox.angle, on: page.strokes[i])
            } else {
                page.strokes[i] = TextBoxGeometry.updatingHeight(of: page.strokes[i],
                                                                 anchorBottom: anchorBottom)
            }
        }
        if let firstFmt = selectedStrokes.first?.textData?.formatting {
            activeTextFormatting = firstFmt
            TextToolPreferences.shared.formatting = firstFmt
            selectionBar.updateTextActionVisuals(formatting: firstFmt,
                                                 activeAction: activeSelectionTextAction)
            refreshTextDock()
        }
        if selectedIDs.count == 1, let id = selectedIDs.first,
           let updated = indexedStroke(withID: id), updated.isText {
            selectionPath = TextBoxGeometry.corners(of: updated)
        }
        commitSelectionMutation(before)
        updateSelectionOverlay()
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
    }

    /// V91: Handles the 6 Text Selection Bar actions (FontSize, FontFamily, BoxStyle,
    /// Alignment, LineSpacing, Format) cleanly in BOTH `.textEdit` (live UITextView)
    /// AND `.textBoxEdit`!
    func handleSelectionTextAction(_ action: SelectionAction) {
        let targets = selectedStrokes.filter(\.isText)
        guard !targets.isEmpty,
              let primaryData = targets.first?.textData,
              let button = selectionBar.buttons.first(where: { $0.0 == action })?.1 else { return }
        if activeSelectionTextAction == action && penPanel != nil {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        activeSelectionTextAction = action
        let isLiveEdit = editingTextStrokeID != nil
        let fmt = isLiveEdit ? activeTextFormatting : primaryData.formatting
        selectionBar.updateTextActionVisuals(formatting: fmt, activeAction: action)

        switch action {
        case .textFontSize:
            let vc = TextFontSizePopoverViewController(
                fontSize: fmt.fontSize,
                defaultSize: TextToolPreferences.shared.defaultFormatting.fontSize)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeSize = { [weak self] sz in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontSize = sz }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontSize = sz }
                }
            }
            vc.onResetSize = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.fontSize
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontSize = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontSize = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textFontFamily:
            let vc = TextFontFamilyPopoverViewController(
                selectedFamily: fmt.fontFamily,
                defaultFamily: TextToolPreferences.shared.defaultFormatting.fontFamily)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectFont = { [weak self] fam in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontFamily = fam }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontFamily = fam }
                }
            }
            vc.onResetFont = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.fontFamily
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontFamily = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontFamily = def }
                }
            }
            vc.onFontListChanged = { [weak self] in
                self?.refreshTextDock()
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textBoxStyle:
            let vc = TextBoxStylePopoverViewController(formatting: fmt, penStore: penSettings)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeBoxStyle = { [weak self] style in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.boxStyle = style }
                } else {
                    self.applySelectionTextMutation { $0.formatting.boxStyle = style }
                }
            }
            vc.onResetBoxStyle = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.boxStyle
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.boxStyle = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.boxStyle = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textAlignment:
            let vc = TextAlignmentPopoverViewController(alignment: fmt.alignment)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectAlignment = { [weak self] mode in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.alignment = mode }
                } else {
                    self.applySelectionTextMutation { $0.formatting.alignment = mode }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textLineSpacing:
            let vc = TextLineSpacingPopoverViewController(
                lineSpacing: fmt.lineSpacing,
                defaultLineSpacing: TextToolPreferences.shared.defaultFormatting.lineSpacing)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeLineSpacing = { [weak self] spacing in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.lineSpacing = spacing }
                } else {
                    self.applySelectionTextMutation { $0.formatting.lineSpacing = spacing }
                }
            }
            vc.onResetLineSpacing = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.lineSpacing
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.lineSpacing = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.lineSpacing = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textFormat:
            let states = isLiveEdit
                ? currentEditorFormatStates()
                : aggregatedSelectionFormatFlags(for: targets)
            let vc = TextFormattingPopoverViewController(
                bold: states.bold, italic: states.italic,
                underline: states.underline, strikethrough: states.strikethrough)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onToggleFlag = { [weak self] flag, enabled in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyFormatFlagToggle(flag, enabled: enabled)
                } else {
                    self.applySelectionTextMutation { data in
                        switch flag {
                        case .bold:
                            data.formatting.isBold = enabled
                            data.clearInlineOverrides(bold: true)
                        case .italic:
                            data.formatting.isItalic = enabled
                            data.clearInlineOverrides(italic: true)
                        case .underline:
                            data.formatting.isUnderline = enabled
                            data.clearInlineOverrides(underline: true)
                        case .strikethrough:
                            data.formatting.isStrikethrough = enabled
                            data.clearInlineOverrides(strikethrough: true)
                        }
                    }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        default:
            break
        }
    }

    func aggregatedSelectionFormatFlags(for strokes: [InkStroke])
        -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        var bVals: Set<Bool> = [], iVals: Set<Bool> = []
        var uVals: Set<Bool> = [], sVals: Set<Bool> = []
        for s in strokes {
            guard let d = s.textData else { continue }
            let len = (d.text as NSString).length
            let flags = len > 0
                ? d.effectiveFlags(in: NSRange(location: 0, length: len))
                : (d.formatting.isBold, d.formatting.isItalic, d.formatting.isUnderline, d.formatting.isStrikethrough)
            if let v = flags.bold { bVals.insert(v) } else { bVals.insert(true); bVals.insert(false) }
            if let v = flags.italic { iVals.insert(v) } else { iVals.insert(true); iVals.insert(false) }
            if let v = flags.underline { uVals.insert(v) } else { uVals.insert(true); uVals.insert(false) }
            if let v = flags.strikethrough { sVals.insert(v) } else { sVals.insert(true); sVals.insert(false) }
        }
        return (
            bVals.count == 1 ? bVals.first : nil,
            iVals.count == 1 ? iVals.first : nil,
            uVals.count == 1 ? uVals.first : nil,
            sVals.count == 1 ? sVals.first : nil
        )
    }

    /// Applies a box-wide formatting change (FontFamily, FontSize, BoxStyle, Alignment, LineSpacing, Favorite)
    /// to active formatting + currently edited text box (or selected text boxes).
    func applyBoxWideTextFormattingChange(_ mutate: (inout TextFormatting) -> Void,
                                                  clearAllInlineRuns: Bool = false) {
        mutate(&activeTextFormatting)
        mutate(&activeTypingFormatting)
        TextToolPreferences.shared.formatting = activeTextFormatting
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let oldInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            mutate(&data.formatting)
            let newInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            if clearAllInlineRuns {
                data.clearInlineOverrides(color: true, bold: true, italic: true,
                                          underline: true, strikethrough: true)
            }
            page.strokes[idx].textData = data
            page.strokes[idx].appearance.color = data.formatting.colorHex
            if !textEditorIsAutoGrowing && abs(newInset - oldInset) > 0.01 {
                let refBox = TextBoxGeometry.referenceBox(of: page.strokes[idx])
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let newWidth = max(TextBoxGeometry.minimumWidthRef,
                                   min(TextBoxGeometry.referenceWidth * 0.94,
                                       refBox.widthRef + 2.0 * (newInset - oldInset)))
                let newHeight = TextBoxGeometry.measureHeightRef(data: data, widthRef: newWidth)
                let centerNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                         y: refBox.centerRef.y / refH)
                page.strokes[idx] = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: centerNorm, widthRef: newWidth, heightRef: newHeight,
                    angle: refBox.angle, on: page.strokes[idx])
            }
            syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
            recomputeEditingTextBoxGeometry()
            layoutActiveTextEditor()
            selectionBar.updateTextActionVisuals(formatting: activeTextFormatting,
                                                 activeAction: activeSelectionTextAction)
        } else if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            applySelectionTextMutation { data in
                mutate(&data.formatting)
                if clearAllInlineRuns {
                    data.clearInlineOverrides(color: true, bold: true, italic: true,
                                              underline: true, strikethrough: true)
                }
            }
        }
        refreshTextDock()
    }

    /// V89: Range-aware Format flag toggle (Bold / Italic / Underline / Strikethrough).
    /// - Marked selection in active UITextView -> applies ONLY to selected range!
    /// - Caret only in active UITextView -> updates active typing attributes for new characters!
    /// - No active editor -> applies to default formatting & selected text boxes!
    func applyFormatFlagToggle(_ flag: TextFormattingPopoverViewController.FormatFlag,
                                       enabled: Bool) {
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                switch flag {
                case .bold:          data.applyInlineOverride(to: sel, bold: enabled)
                case .italic:        data.applyInlineOverride(to: sel, italic: enabled)
                case .underline:     data.applyInlineOverride(to: sel, underline: enabled)
                case .strikethrough: data.applyInlineOverride(to: sel, strikethrough: enabled)
                }
                page.strokes[idx].textData = data
                syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
                recomputeEditingTextBoxGeometry()
                layoutActiveTextEditor()
            } else {
                // Caret only: apply to future typing at cursor (and box base if text is still empty).
                switch flag {
                case .bold:          activeTypingFormatting.isBold = enabled
                case .italic:        activeTypingFormatting.isItalic = enabled
                case .underline:     activeTypingFormatting.isUnderline = enabled
                case .strikethrough: activeTypingFormatting.isStrikethrough = enabled
                }
                if data.text.isEmpty {
                    data.formatting.isBold = activeTypingFormatting.isBold
                    data.formatting.isItalic = activeTypingFormatting.isItalic
                    data.formatting.isUnderline = activeTypingFormatting.isUnderline
                    data.formatting.isStrikethrough = activeTypingFormatting.isStrikethrough
                    page.strokes[idx].textData = data
                }
                let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
                textEditorView.typingAttributes = TextToolPreferences.attributes(
                    for: activeTypingFormatting, scale: scale)
            }
            activeTextFormatting.isBold = activeTypingFormatting.isBold
            activeTextFormatting.isItalic = activeTypingFormatting.isItalic
            activeTextFormatting.isUnderline = activeTypingFormatting.isUnderline
            activeTextFormatting.isStrikethrough = activeTypingFormatting.isStrikethrough
            TextToolPreferences.shared.formatting = activeTextFormatting
            refreshTextDock()
            return
        }

        // Not in inline editor: update default formatting + any selected text boxes.
        applyBoxWideTextFormattingChange { fmt in
            switch flag {
            case .bold:          fmt.isBold = enabled
            case .italic:        fmt.isItalic = enabled
            case .underline:     fmt.isUnderline = enabled
            case .strikethrough: fmt.isStrikethrough = enabled
            }
        }
        if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            applySelectionTextMutation { data in
                switch flag {
                case .bold:          data.clearInlineOverrides(bold: true)
                case .italic:        data.clearInlineOverrides(italic: true)
                case .underline:     data.clearInlineOverrides(underline: true)
                case .strikethrough: data.clearInlineOverrides(strikethrough: true)
                }
            }
        }
    }

    /// V89: Range-aware Color change in Bar 3:
    /// - Marked selection -> recolors ONLY selected range!
    /// - Caret only -> sets typing color for newly typed characters!
    /// - No active editor -> updates default color + selected text boxes!
    func applyTextColorChange(_ hex: String) {
        activeTextFormatting.colorHex = hex
        activeTypingFormatting.colorHex = hex
        TextToolPreferences.shared.formatting = activeTextFormatting
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                data.applyInlineOverride(to: sel, colorHex: hex)
                page.strokes[idx].textData = data
                syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
            } else {
                if data.text.isEmpty {
                    data.formatting.colorHex = hex
                    page.strokes[idx].textData = data
                    page.strokes[idx].appearance.color = hex
                }
                let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
                textEditorView.typingAttributes = TextToolPreferences.attributes(
                    for: activeTypingFormatting, scale: scale)
            }
            refreshTextDock()
            selectionBar.setColors(selectedColorsForSelectionBar())
            return
        }
        if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            recolorSelection(hex)
        }
        refreshTextDock()
        selectionBar.setColors(selectedColorsForSelectionBar())
    }

    func currentEditorFormatStates()
        -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           let data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                return data.effectiveFlags(in: sel)
            }
            return (activeTypingFormatting.isBold, activeTypingFormatting.isItalic,
                    activeTypingFormatting.isUnderline, activeTypingFormatting.isStrikethrough)
        }
        return (activeTextFormatting.isBold, activeTextFormatting.isItalic,
                activeTextFormatting.isUnderline, activeTextFormatting.isStrikethrough)
    }

    func openFormsColorPicker(from source: AccessoryButton, fromPencil: Bool) {
        buttonFeedback(source, wasPencil: fromPencil)
        if penPanel != nil {
            let same = (penSource === source)
            closePenPanel(animated: same)
            if same { return }
        }
        if openPopover != nil { closePopover(animated: false) }
        let prefs = FormsToolPreferences.shared
        let pal = PenPaletteViewController(
            family: .main, store: penSettings,
            addingFromDock: false,
            initialColorHex: prefs.colorHex)
        pal.customTitle = "Farbe"
        pal.hideSettingsButton = true
        pal.formsFillEnabled = prefs.fillEnabled
        pal.formsFillOpacityStep = prefs.fillOpacityStep
        pal.onFormsFillChange = { [weak self] enabled, step in
            FormsToolPreferences.shared.fillEnabled = enabled
            FormsToolPreferences.shared.fillOpacityStep = step
            self?.formsDock.refreshShapeIcons()
            self?.syncSqueezeRingState()
        }
        pal.singleResetTitle = "Farbe zurücksetzen"
        pal.isSingleResetEnabled = {
            let p = FormsToolPreferences.shared
            return p.colorHex != FormsToolPreferences.defaultColorHex ||
                p.fillEnabled ||
                p.fillOpacityStep != 0
        }
        pal.onSingleReset = { [weak self, weak pal] in
            FormsToolPreferences.shared.colorHex = FormsToolPreferences.defaultColorHex
            FormsToolPreferences.shared.fillEnabled = false
            FormsToolPreferences.shared.fillOpacityStep = 0
            pal?.formsFillEnabled = false
            pal?.formsFillOpacityStep = 0
            self?.formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                                    colorHex: FormsToolPreferences.shared.colorHex,
                                    animated: false)
            self?.formsDock.refreshShapeIcons()
            self?.syncSqueezeRingState()
        }
        pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        pal.onSelectionColor = { [weak self] hex in
            FormsToolPreferences.shared.colorHex = hex
            self?.formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                                    colorHex: hex,
                                    animated: false)
            self?.syncSqueezeRingState()
        }
        showPenPanel(pal, from: source)
    }

    func openFormsStrokeSettings(from source: AccessoryButton, fromPencil: Bool) {
        buttonFeedback(source, wasPencil: fromPencil)
        if penPanel != nil {
            let same = (penSource === source)
            closePenPanel(animated: same)
            if same { return }
        }
        if openPopover != nil { closePopover(animated: false) }
        let panel = FormsStrokeSettingsViewController()
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onChange = { [weak self] in
            self?.formsDock.refreshShapeIcons()
            self?.syncSqueezeRingState()
        }
        showPenPanel(panel, from: source)
    }

    // MARK: - V96 (#12): Forms Tool Shape Creation (Tap 1:1 / Drag Live -> Immediate Lasso Resize)

    func buildFormsShapeStroke(subTool: FormsSubTool,
                                       startScreen: CGPoint,
                                       endScreen: CGPoint,
                                       isTap: Bool) -> InkStroke? {
        guard subTool.isShapeTool, pageFrame.width > 1, pageFrame.height > 1 else { return nil }
        let prefs = FormsToolPreferences.shared
        let rounding = prefs.effectiveCornerRounding
        let appearance = InkAppearance(
            color: prefs.colorHex,
            widthMM: prefs.widthMM,
            pattern: prefs.pattern,
            kind: "ballpoint",
            fillOpacity: prefs.effectiveFillOpacity)

        let rectNorm: CGRect
        if isTap {
            let centerNorm = normalized(startScreen)
            // Zoom-scaled 1:1 square matching Sticky Note's responsive screen size feel.
            let screenSide = min(176, max(104, min(canvasRect.width, canvasRect.height) * 0.22))
            let nw = min(0.92, screenSide / pageFrame.width)
            let nh = min(0.92, screenSide / pageFrame.height)
            let minX = max(0.015, min(0.985 - nw, centerNorm.x - nw * 0.5))
            let minY = max(0.015, min(0.985 - nh, centerNorm.y - nh * 0.5))
            rectNorm = CGRect(x: minX, y: minY, width: nw, height: nh)
        } else {
            let a = normalized(startScreen)
            let b = normalized(endScreen)
            let minX = max(0.005, min(0.995, min(a.x, b.x)))
            let maxX = max(0.005, min(0.995, max(a.x, b.x)))
            let minY = max(0.005, min(0.995, min(a.y, b.y)))
            let maxY = max(0.005, min(0.995, max(a.y, b.y)))
            let nw = max(12 / pageFrame.width, maxX - minX)
            let nh = max(12 / pageFrame.height, maxY - minY)
            rectNorm = CGRect(x: minX, y: minY, width: nw, height: nh)
        }

        let shape: InkShape
        switch subTool {
        case .square:
            let tl = CGPoint(x: rectNorm.minX, y: rectNorm.minY)
            let tr = CGPoint(x: rectNorm.maxX, y: rectNorm.minY)
            let br = CGPoint(x: rectNorm.maxX, y: rectNorm.maxY)
            let bl = CGPoint(x: rectNorm.minX, y: rectNorm.maxY)
            shape = InkShape(kind: .rectangle, start: tl, end: br,
                             corners: [tl, tr, br, bl], cornerRounding: rounding)
        case .circle:
            let center = CGPoint(x: rectNorm.midX, y: rectNorm.midY)
            if isTap {
                let rx = max(0.002, rectNorm.width * 0.5)
                shape = InkShape(kind: .circle, start: center,
                                 end: CGPoint(x: center.x + rx, y: center.y))
            } else {
                let rx = max(0.002, rectNorm.width * 0.5)
                let ry = max(0.002, rectNorm.height * 0.5)
                shape = InkShape(kind: .ellipse, start: center,
                                 end: CGPoint(x: center.x + rx, y: center.y + ry))
            }
        case .triangle:
            let apex = CGPoint(x: rectNorm.midX, y: rectNorm.minY)
            let br = CGPoint(x: rectNorm.maxX, y: rectNorm.maxY)
            let bl = CGPoint(x: rectNorm.minX, y: rectNorm.maxY)
            // V97 (#8): Pass `vertices:` (not `corners:`) so InkShape.polyline renders the triangle!
            shape = InkShape(kind: .polyline, start: apex, end: apex,
                             vertices: [apex, br, bl, apex], cornerRounding: rounding)
        case .diamond:
            // 45°-rotated rectangle whose vertices touch the 4 cardinal midpoints of rectNorm
            // (exact 45°-rotated 90° square on tap, and cleanly scalable diamond on drag).
            let top = CGPoint(x: rectNorm.midX, y: rectNorm.minY)
            let right = CGPoint(x: rectNorm.maxX, y: rectNorm.midY)
            let bottom = CGPoint(x: rectNorm.midX, y: rectNorm.maxY)
            let left = CGPoint(x: rectNorm.minX, y: rectNorm.midY)
            shape = InkShape(kind: .rectangle, start: top, end: bottom,
                             corners: [top, right, bottom, left], cornerRounding: rounding)
        case .mixed, .roundLines, .angularLines:
            return nil
        }

        // Attach to unfolded Sticky Note if created inside one.
        let centerNorm = CGPoint(x: rectNorm.midX, y: rectNorm.midY)
        let parentNoteID: UUID? = noteIndices.reversed().first(where: { index in
            page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                !page.strokes[index].noteCollapsed &&
                StickyNoteGeometry.contains(centerNorm, note: page.strokes[index])
        }).map { page.strokes[$0].id }

        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape,
                               appearance: appearance, noteParent: parentNoteID)
        stroke.setShape(shape)
        return stroke
    }

    func commitFormsShapeAndEnterLassoResize(_ stroke: InkStroke) {
        let before = page.strokes
        page.strokes.append(stroke)
        commitSelectionMutation(before)
        select(.lasso)
        selectSingleStroke(stroke.id)
        performSelectionAction(.resize, feedback: false)
    }

    func placeFormsShapeByTap(at location: CGPoint) {
        guard containsPage(location) else { return }
        let subTool = FormsToolPreferences.shared.selectedSubTool
        guard let stroke = buildFormsShapeStroke(
            subTool: subTool, startScreen: location, endScreen: location, isTap: true) else {
            return
        }
        commitFormsShapeAndEnterLassoResize(stroke)
    }

    func beginFormsShapeTouch(_ touch: UITouch, at location: CGPoint) {
        guard activeFormsTouch == nil else { return }
        if penPanel != nil { closePenPanel(animated: true) }
        if openPopover != nil { closePopover(animated: true) }
        closeArrowheadBar(animated: true)
        activeFormsTouch = touch
        updateGlobalPencilLock()
        formsDragStartScreen = location
        formsDragCurrentScreen = location
        formsHasDragged = false
        formsPreviewStroke = nil
        formsFreehandSamples.removeAll(keepingCapacity: true)
        formsFreehandParentNote = nil
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            formsFreehandStartTime = touch.timestamp
            let startNorm = normalized(location)
            formsFreehandParentNote = noteIndices.reversed().first(where: { index in
                page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                    !page.strokes[index].noteCollapsed &&
                    StickyNoteGeometry.contains(startNorm, note: page.strokes[index])
            }).map { page.strokes[$0].id }
            let s = StrokeSample(x: Double(startNorm.x), y: Double(startNorm.y),
                                 time: 0, force: 0.5, altitude: 1, azimuth: 0, roll: 0)
            formsFreehandSamples.append(s)
        }
    }

    func updateFormsShapeTouch(_ touch: UITouch, event: UIEvent? = nil) {
        guard touch === activeFormsTouch else { return }
        let pt = touch.location(in: self)
        formsDragCurrentScreen = pt
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            let updates = event?.coalescedTouches(for: touch) ?? [touch]
            for u in updates {
                let loc = u.preciseLocation(in: self)
                let norm = normalized(loc)
                if let last = formsFreehandSamples.last,
                   hypot((norm.x - CGFloat(last.x)) * pageFrame.width,
                         (norm.y - CGFloat(last.y)) * pageFrame.height) < 1.0 {
                    continue
                }
                let s = StrokeSample(x: Double(norm.x), y: Double(norm.y),
                                     time: max(0, u.timestamp - formsFreehandStartTime),
                                     force: 0.5, altitude: 1, azimuth: 0, roll: 0)
                formsFreehandSamples.append(s)
            }
            if !formsHasDragged && hypot(pt.x - formsDragStartScreen.x, pt.y - formsDragStartScreen.y) >= 6 {
                formsHasDragged = true
            }
            guard formsFreehandSamples.count >= 2 else { return }
            let prefs = FormsToolPreferences.shared
            let appearance = InkAppearance(
                color: prefs.colorHex,
                widthMM: prefs.widthMM,
                pattern: prefs.pattern,
                kind: "ballpoint",
                fillOpacity: 0)
            formsPreviewStroke = InkStroke(
                tool: .drawShape,
                samples: formsFreehandSamples,
                appearance: appearance,
                noteParent: formsFreehandParentNote)
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
            if pencilKitProjection.superview == nil { setNeedsDisplay() }
            return
        }
        if !formsHasDragged && hypot(pt.x - formsDragStartScreen.x, pt.y - formsDragStartScreen.y) >= 10 {
            formsHasDragged = true
        }
        guard formsHasDragged else { return }
        formsPreviewStroke = buildFormsShapeStroke(
            subTool: subTool,
            startScreen: formsDragStartScreen,
            endScreen: formsDragCurrentScreen,
            isTap: false)
        syncActiveLiveOverlayLayers()
        updateLiveOverlayTipRectForCurrentState()
        pencilKitProjection.invalidateLiveInk()
        if pencilKitProjection.superview == nil { setNeedsDisplay() }
    }

    func endFormsShapeTouch(_ touch: UITouch, cancelled: Bool) {
        guard touch === activeFormsTouch else { return }
        let endPt = touch.location(in: self)
        let wasDrag = formsHasDragged
        let startPt = formsDragStartScreen
        let freehandSamples = formsFreehandSamples
        let freehandParent = formsFreehandParentNote
        activeFormsTouch = nil
        updateGlobalPencilLock()
        formsHasDragged = false
        formsPreviewStroke = nil
        formsFreehandSamples.removeAll(keepingCapacity: true)
        formsFreehandParentNote = nil
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateLiveInk()
        if pencilKitProjection.superview == nil { setNeedsDisplay() }
        guard !cancelled else { return }
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            guard freehandSamples.count >= 2 else { return }
            let prefs = FormsToolPreferences.shared
            var finalAppearance = InkAppearance(
                color: prefs.colorHex,
                widthMM: prefs.widthMM,
                pattern: prefs.pattern,
                kind: "ballpoint",
                fillOpacity: 0)
            let resultShape: InkShape?
            switch subTool {
            case .roundLines:
                resultShape = DynamicCurveGeometry.fitDynamicCurve(
                    samples: freehandSamples,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
            case .angularLines:
                resultShape = DynamicCurveGeometry.fitDynamicElbow(
                    samples: freehandSamples,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
            case .mixed:
                let recognized = DynamicCurveGeometry.classifyMixedFormsStroke(
                    samples: freehandSamples,
                    pageWidth: pageFrame.width,
                    rounding: prefs.effectiveCornerRounding,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
                if let s = recognized,
                   (s.kind == .circle || s.kind == .ellipse || s.kind == .rectangle || s.isClosed) {
                    finalAppearance.fillOpacity = prefs.effectiveFillOpacity
                }
                resultShape = recognized
            default:
                resultShape = nil
            }
            guard let finalShape = resultShape else { return }
            var stroke = InkStroke(tool: .drawShape, samples: [], shape: finalShape,
                                   appearance: finalAppearance, noteParent: freehandParent)
            stroke.setShape(finalShape)
            let before = page.strokes
            page.strokes.append(stroke)
            commitSelectionMutation(before)
            return
        }
        guard let stroke = buildFormsShapeStroke(
            subTool: subTool,
            startScreen: startPt,
            endScreen: endPt,
            isTap: !wasDrag) else { return }
        commitFormsShapeAndEnterLassoResize(stroke)
    }

    // MARK: - V97 (#15): Floating Arrowhead Selector Bar & Delete Point Prompt

    func openArrowheadBar(for action: SelectionAction, from anchor: UIView) {
        closeArrowheadBar(animated: false)
        let isStart = (action == .lineStartArrow)
        let currentStyle: FormsArrowheadStyle = selectedStrokes.first?.shape.map {
            isStart ? $0.startArrowhead : $0.endArrowhead
        } ?? .none
        let bar = ArrowheadBarPopoverView(frame: .zero)
        bar.configure(isEnd: !isStart, currentStyle: currentStyle)
        bar.onSelect = { [weak self] style in
            self?.applyArrowheadChange(style: style, isStart: isStart)
        }
        arrowheadBarPopover = bar
        arrowheadBarAction = action
        arrowheadBarAnchor = anchor
        // V99 (#4): Highlight the exact line/curve endpoint currently being edited with a red circle.
        if let shape = selectedStrokes.first?.shape {
            let endpoint = isStart ? (shape.vertices.first ?? shape.start) : (shape.vertices.last ?? shape.end)
            selectionOverlay.highlightedArrowEndpoint = endpoint
            selectionOverlay.setNeedsDisplay()
        }
        positionArrowheadBar()
        if usesBottomSheetPopovers {
            arrowheadSheetBubble.layer.removeAllAnimations()
            arrowheadSheetBubble.isHidden = false
            arrowheadSheetBubble.alpha = 1
            arrowheadSheetBubble.transform = CGAffineTransform(translationX: 0, y: arrowheadSheetBubble.frame.height + 24)
            showSheetBackdrop(below: arrowheadSheetBubble, animated: true)
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.arrowheadSheetBubble.transform = .identity
            }
        } else {
            arrowheadSheetBubble.isHidden = true
            bar.alpha = 0
            bar.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            addSubview(bar)
            bringSubviewToFront(hoverOverlay)
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 1
                bar.transform = .identity
            }
        }
    }

    /// V98 (#11) / V102 (#16): Positions the arrowhead picker bar either above/below `selectionBar`
    /// or inside the bottom slide-in sheet when the window is compact.
    func positionArrowheadBar() {
        // V104 (#7): Never overwrite bottom-sheet frame while the user is actively dragging it downward!
        if arrowheadSheetBubble.isInteractivelyDraggingSheet { return }
        guard let bar = arrowheadBarPopover else { return }
        let size = ArrowheadBarPopoverView.barSize
        if usesBottomSheetPopovers {
            let sheet = bottomSheetFrame(preferredSize: CGSize(width: size.width, height: size.height + 32))
            arrowheadSheetBubble.isBottomSheet = true
            arrowheadSheetBubble.isHidden = false
            arrowheadSheetBubble.frame = sheet
            arrowheadSheetBubble.layoutIfNeeded()
            if bar.superview !== arrowheadSheetBubble.contentView {
                bar.removeFromSuperview()
                arrowheadSheetBubble.contentView.addSubview(bar)
            }
            let contentW = max(sheet.width, size.width + 24)
            let bodyH = max(size.height + 24, arrowheadSheetBubble.contentView.bounds.height)
            arrowheadSheetBubble.contentView.contentSize = CGSize(width: contentW, height: bodyH)
            bar.alpha = 1
            bar.transform = .identity
            bar.frame = CGRect(x: (contentW - size.width) * 0.5,
                               y: 12,
                               width: size.width,
                               height: size.height)
            return
        }
        if bar.superview !== self {
            bar.removeFromSuperview()
            addSubview(bar)
        }
        arrowheadSheetBubble.isHidden = true
        let anchorView = arrowheadBarAnchor ?? selectionBar
        let anchorRect = anchorView.convert(anchorView.bounds, to: self)
        let safeLeft = workspaceLeft + 10
        let safeRight = bounds.maxX - 10 - size.width
        let x = max(safeLeft, min(safeRight, anchorRect.midX - size.width * 0.5))
        let gap: CGFloat = 8
        let safeTop = canvasRect.minY + (compactStickyActive ? barHeight : 0) + 8
        let safeBottom = bounds.height - max(safeAreaInsets.bottom, activeKeyboardHeight) - 8
        let spaceAbove = selectionBar.frame.minY - safeTop
        let spaceBelow = safeBottom - selectionBar.frame.maxY
        let aboveY = selectionBar.frame.minY - gap - size.height
        let belowY = selectionBar.frame.maxY + gap
        let placeBelow = (spaceBelow > spaceAbove && belowY + size.height <= safeBottom) ||
            (aboveY < safeTop && belowY + size.height <= safeBottom)
        let rawY = placeBelow ? belowY : aboveY
        let y = max(safeTop, min(safeBottom - size.height, rawY))
        bar.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    func closeArrowheadBar(animated: Bool) {
        if selectionOverlay.highlightedArrowEndpoint != nil {
            selectionOverlay.highlightedArrowEndpoint = nil
            selectionOverlay.setNeedsDisplay()
        }
        guard let bar = arrowheadBarPopover else { return }
        arrowheadBarPopover = nil
        arrowheadBarAction = nil
        arrowheadBarAnchor = nil
        if !arrowheadSheetBubble.isHidden {
            hideSheetBackdropIfNoSheet(animated: animated)
            let finishSheet = {
                bar.removeFromSuperview()
                if self.arrowheadBarPopover == nil {
                    self.arrowheadSheetBubble.isHidden = true
                    self.arrowheadSheetBubble.transform = .identity
                }
            }
            if animated {
                let slideY = arrowheadSheetBubble.frame.height + 24
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                    self.arrowheadSheetBubble.transform = CGAffineTransform(translationX: 0, y: slideY)
                } completion: { _ in finishSheet() }
            } else {
                finishSheet()
            }
            return
        }
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 0
                bar.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            } completion: { _ in
                bar.removeFromSuperview()
            }
        } else {
            bar.removeFromSuperview()
        }
    }

    func applyArrowheadChange(style: FormsArrowheadStyle, isStart: Bool) {
        let before = page.strokes
        var changed = false
        for idx in page.strokes.indices where selectedIDs.contains(page.strokes[idx].id) {
            guard page.strokes[idx].supportsArrowheads,
                  var shape = page.strokes[idx].shape else { continue }
            if isStart {
                if shape.startArrowhead != style {
                    shape.startArrowhead = style
                    page.strokes[idx].setShape(shape)
                    changed = true
                }
            } else {
                if shape.endArrowhead != style {
                    shape.endArrowhead = style
                    page.strokes[idx].setShape(shape)
                    changed = true
                }
            }
        }
        arrowheadBarPopover?.configure(isEnd: !isStart, currentStyle: style)
        guard changed else { return }
        commitSelectionMutation(before)
        pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                         force: true, allowsHighResolutionRefresh: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        invalidateInk(bounds)
    }

}

// Keyboard Auto-Pan & UITextViewDelegate
extension NotebookView {
    // MARK: - V89 Keyboard Auto-Pan (PAN ONLY — NEVER ZOOM!)

    @objc func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard let info = notification.userInfo,
              let endFrameScreen = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
            return
        }
        // V96 (#6): Ignore empty/zero frames (e.g. Scribble / hardware keyboard),
        // convert properly from screen -> window -> self, and ONLY treat genuinely
        // bottom-docked keyboards as overlapping the bottom of the canvas.
        let overlap: CGFloat
        if endFrameScreen.isNull || endFrameScreen.isEmpty ||
           endFrameScreen.width < 1 || endFrameScreen.height < 1 {
            overlap = 0
        } else {
            let endFrameInWindow: CGRect
            if let window {
                endFrameInWindow = window.convert(endFrameScreen, from: nil)
            } else {
                endFrameInWindow = endFrameScreen
            }
            let endFrameLocal = convert(endFrameInWindow, from: window)
            let clipped = endFrameLocal.intersection(bounds)
            let touchesBottom = !clipped.isNull && !clipped.isEmpty &&
                endFrameLocal.maxY >= bounds.maxY - 24
            let dockedWidth = endFrameLocal.width >= bounds.width * 0.70
            overlap = (touchesBottom && dockedWidth && clipped.height > 20) ? clipped.height : 0
        }
        activeKeyboardHeight = overlap
        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let updatedInsets = restingFingerScrollViewInsets(for: currentZoom)
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = updatedInsets
        }
        syncingFingerScrollView = false
        if editingTextStrokeID != nil {
            ensureEditingCaretVisible(animated: true)
        }
        if !selectedIDs.isEmpty { layoutSelectionControls() }
        if penPanel != nil { layoutPenPanel(animated: true) }
    }

    @objc func handleKeyboardWillHide(_ notification: Notification) {
        let wasEditingText = (editingTextStrokeID != nil)
        if activeKeyboardHeight > 0 {
            activeKeyboardHeight = 0
            settleFingerScrollViewInsets(animated: true)
        }
        if wasEditingText && notification.name == UIResponder.keyboardWillHideNotification {
            // Closing the keyboard during Lasso text editing automatically switches to
            // `.textBoxEdit` (Textfeld-verändern-Modus).
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
            return
        }
        if !selectedIDs.isEmpty { layoutSelectionControls() }
        if penPanel != nil { layoutPenPanel(animated: true) }
    }

    /// Pans `fingerScrollView` vertically ONLY (never changing zoom!) so the active
    /// text box stays comfortably visible above the software keyboard without
    /// overshooting or pushing zoomed-in boxes above the top of the canvas.
    func ensureEditingTextBoxVisibleAboveKeyboard(animated: Bool) {
        guard let id = editingTextStrokeID,
              let idx = indexOfStroke(withID: id),
              activeKeyboardHeight > 0,
              !textEditorContainer.isHidden,
              pageSize.width > 0, canvasRect.height > 0 else { return }
        // V96 (#6): Measure directly from authoritative model geometry in `pageFrame`
        // (idempotent across repeated keyboard notifications and mid-animation states),
        // and clamp upward shift so zoomed-in tall boxes NEVER fly above `canvasRect.minY`.
        let box = TextBoxGeometry.boxTransform(
            of: page.strokes[idx], in: presentationAwarePageFrame())
        let halfH = abs(cos(box.angle)) * box.height * 0.5 + abs(sin(box.angle)) * box.width * 0.5
        let boxMinY = box.center.y - halfH
        let boxMaxY = box.center.y + halfH

        let keyboardTop = bounds.maxY - activeKeyboardHeight
        let comfortMargin: CGFloat = 20
        let visibleBottomLimit = keyboardTop - comfortMargin
        let safeTopY = canvasRect.minY + 18
        guard boxMaxY > visibleBottomLimit else { return }

        let rawShiftY = boxMaxY - visibleBottomLimit
        let maxShiftKeepingTopVisible = max(0, boxMinY - safeTopY)
        let shiftY = min(rawShiftY, maxShiftKeepingTopVisible)
        guard shiftY > 0.5 else { return }

        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let insets = restingFingerScrollViewInsets(for: currentZoom)
        if paperMotionOwnsConsumers || paperMotion.isAnimating {
            paperMotionOwnsConsumers = false
            paperMotionPageJump = false
            isAnimatingPageJump = false
            settlingFingerScrollInsets = false
            fingerInsetSettleRetry?.invalidate()
            fingerInsetSettleRetry = nil
            fingerInsetSettleRetryCount = 0
            paperMotion.cancel()
        }
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = insets
        }
        syncingFingerScrollView = false
        let targetPanY = pan.y - shiftY
        let desiredOffset = CGPoint(
            x: pageSize.width * currentZoom / 2 - (canvasRect.width / 2 + pan.x),
            y: pageSize.height * currentZoom / 2 - (canvasRect.height / 2 + targetPanY))
        let clamped = clampedFingerOffset(desiredOffset, for: insets, zoomScale: currentZoom)
        if animated {
            startOwnedGlide(toOffset: clamped, zoom: currentZoom, duration: 0.24)
        } else {
            applyOwnedFrame(offset: clamped, zoom: currentZoom)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        }
    }

    /// Scrolls `fingerScrollView` minimally in X and Y so the active text box's
    /// typing cursor (caret) remains comfortably inside the visible unobstructed
    /// viewport on every keystroke, deletion, or selection move.
    func ensureEditingCaretVisible(animated: Bool) {
        guard let id = editingTextStrokeID,
              indexOfStroke(withID: id) != nil,
              !textEditorContainer.isHidden,
              pageSize.width > 0, canvasRect.height > 0 else { return }
        textEditorContainer.layoutIfNeeded()
        textEditorView.layoutIfNeeded()
        let caretRectInSelf: CGRect
        if let sel = textEditorView.selectedTextRange {
            let localCaret = textEditorView.caretRect(for: sel.end)
            if !localCaret.isNull && !localCaret.isInfinite &&
               localCaret.minX.isFinite && localCaret.minY.isFinite &&
               localCaret.height > 0 {
                caretRectInSelf = textEditorView.convert(localCaret, to: self)
            } else {
                caretRectInSelf = textEditorContainer.frame
            }
        } else {
            caretRectInSelf = textEditorContainer.frame
        }
        guard caretRectInSelf.minX.isFinite && caretRectInSelf.minY.isFinite else { return }

        let safeLeft = activeSidebarWidth + 20
        let safeRight = max(safeLeft + 40, bounds.width - 20)
        let topBarPad = compactStickyActive ? barHeight : 0
        let safeTop = canvasRect.minY + topBarPad + 18
        let bottomBound = activeKeyboardHeight > 0
            ? (bounds.maxY - activeKeyboardHeight - 24)
            : (bounds.maxY - max(safeAreaInsets.bottom, 18) - 24)
        let safeBottom = max(safeTop + 32, bottomBound)

        var dx: CGFloat = 0
        if caretRectInSelf.minX < safeLeft {
            dx = caretRectInSelf.minX - safeLeft
        } else if caretRectInSelf.maxX > safeRight {
            dx = caretRectInSelf.maxX - safeRight
        }

        var dy: CGFloat = 0
        if caretRectInSelf.minY < safeTop {
            dy = caretRectInSelf.minY - safeTop
        } else if caretRectInSelf.maxY > safeBottom {
            dy = caretRectInSelf.maxY - safeBottom
        }

        guard abs(dx) > 0.5 || abs(dy) > 0.5 else { return }

        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let rawTarget = CGPoint(
            x: fingerScrollView.contentOffset.x + dx,
            y: fingerScrollView.contentOffset.y + dy)
        let insets = restingFingerScrollViewInsets(for: currentZoom, verticalOffset: rawTarget.y)
        let clamped = clampedFingerOffset(rawTarget, for: insets, zoomScale: currentZoom)
        guard hypot(clamped.x - fingerScrollView.contentOffset.x,
                    clamped.y - fingerScrollView.contentOffset.y) > 0.5 else { return }
        if animated, ownedGlideLink != nil,
           hypot(ownedGlideTargetOffset.x - clamped.x,
                 ownedGlideTargetOffset.y - clamped.y) < 1.0 {
            return
        }

        if paperMotionOwnsConsumers || paperMotion.isAnimating {
            paperMotionOwnsConsumers = false
            paperMotionPageJump = false
            isAnimatingPageJump = false
            settlingFingerScrollInsets = false
            fingerInsetSettleRetry?.invalidate()
            fingerInsetSettleRetry = nil
            fingerInsetSettleRetryCount = 0
            paperMotion.cancel()
        }
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = insets
        }
        syncingFingerScrollView = false
        if animated {
            startOwnedGlide(toOffset: clamped, zoom: currentZoom, duration: 0.20)
        } else {
            applyOwnedFrame(offset: clamped, zoom: currentZoom)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        }
    }

    // MARK: - UITextViewDelegate

    func textViewDidChange(_ textView: UITextView) {
        guard textView === textEditorView else { return }
        recomputeEditingTextBoxGeometry()
        layoutActiveTextEditor()
        selectionBar.setColors(selectedColorsForSelectionBar())
        ensureEditingCaretVisible(animated: true)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard textView === textEditorView,
              textView.markedTextRange == nil,
              let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              let data = page.strokes[idx].textData else { return }
        let sel = textView.selectedRange
        if sel.length == 0 {
            ensureEditingCaretVisible(animated: true)
        }
        let totalLen = (data.text as NSString).length
        if sel.length == 0 {
            // Sync active typing formatting from the character immediately preceding the caret.
            var nextTyping = data.formatting
            if totalLen > 0 {
                let probeLoc = max(0, min(totalLen - 1, sel.location > 0 ? sel.location - 1 : 0))
                let probeRange = NSRange(location: probeLoc, length: 1)
                let flags = data.effectiveFlags(in: probeRange)
                nextTyping.isBold = flags.bold ?? data.formatting.isBold
                nextTyping.isItalic = flags.italic ?? data.formatting.isItalic
                nextTyping.isUnderline = flags.underline ?? data.formatting.isUnderline
                nextTyping.isStrikethrough = flags.strikethrough ?? data.formatting.isStrikethrough
                if let c = data.colorHexes(in: probeRange).first {
                    nextTyping.colorHex = c
                }
            }
            activeTypingFormatting = nextTyping
            activeTextFormatting.colorHex = nextTyping.colorHex
            let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
            textEditorView.typingAttributes = TextToolPreferences.attributes(
                for: activeTypingFormatting, scale: scale)
            refreshTextDock()
        } else {
            let colors = data.colorHexes(in: sel)
            if colors.count == 1, let single = colors.first {
                activeTextFormatting.colorHex = single
                refreshTextDock()
            }
        }
        // V92: Immediately reflect single, split, or multi-color text ranges on the Selection Bar color circle!
        selectionBar.setColors(selectedColorsForSelectionBar())
        // Keep open Format popover synchronized with mixed / uniform range states!
        if let formatVC = penPanel as? TextFormattingPopoverViewController {
            let states = currentEditorFormatStates()
            formatVC.updateStates(bold: states.bold, italic: states.italic,
                                  underline: states.underline, strikethrough: states.strikethrough)
        }
    }

    /// V91 (#32): Suppress ALL iPadOS floating text edit menus (Select, Select All,
    /// AutoFill, Look Up, Apple Intelligence / Writing Tools) inside active text boxes
    /// so our Selection Bar owns all editing cleanly.
    func textView(_ textView: UITextView,
                  editMenuForTextIn range: NSRange,
                  suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard textView === textEditorView else { return nil }
        return UIMenu(children: [])
    }

}
