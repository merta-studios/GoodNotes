import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

extension NotebookView: UIPencilInteractionDelegate {
    func currentSqueezeTool() -> SqueezeTool {
        if let prepared = preparedTool {
            switch prepared {
            case .text: return .text
            case .stickers: return .stickers
            case .images: return .images
            case .forms: return .forms
            case .note: return .note
            case .laser: return .laser
            case .table: return .table
            }
        }
        switch tool {
        case .lasso: return .lasso
        case .fineliner: return .mainPen
        case .highlighter: return .highlighter
        case .pencil: return .pencil
        case .tape: return .tape
        case .drawShape: return .drawShape
        case .eraser: return .eraser
        }
    }

    func squeezeFeedback(pencil: Bool) {
        if pencil, #available(iOS 17.5, *) {
            let pt = squeezeRing.convert(CGPoint(x: squeezeRing.bounds.midX,
                                                 y: squeezeRing.bounds.midY), to: self)
            canvasFeedback.alignmentOccurred(at: pt)
        } else {
            legacyFeedback.selectionChanged()
        }
    }

    func syncSqueezeRingState() {
        let family = activePenFamily
        squeezeRing.selectedTool = currentSqueezeTool()
        squeezeRing.isTimerActive = isTimerBarVisible
        squeezeRing.isRulerActive = isRulerVisible
        squeezeRing.isZoomViewActive = isZoomViewActive
        squeezeRing.activeFormsSubTool = FormsToolPreferences.shared.selectedSubTool
        squeezeRing.updateToolContext(
            penFamily: family,
            penOptions: penSettings.options(family),
            noteColorIndex: noteDock.selectedIndex,
            laserPointMode: laserPointMode,
            lassoBoxMode: lassoMode == .rectangle,
            mainPenKind: penSettings.options(.main).activeKind,
            eraserSizeIndex: eraserSizeIndex,
            undoCount: undoStack.count,
            redoCount: redoStack.count)
        squeezeRing.refreshAllButtonArtwork()
    }

    // MARK: - V96 (#8): Squeeze Bar Circular Undo/Redo History Scrubbing

    func beginSqueezeHistoryScrub(isRedo: Bool) {
        guard activePencil == nil, scrubOriginal == nil else { return }
        guard !undoStack.isEmpty || !redoStack.isEmpty else { return }
        closePopover()
        clearSelection()
        squeezeScrubOriginal = page.strokes
        squeezeScrubRedoMode = isRedo
        squeezeScrubStep = 0
        if #available(iOS 17.5, *) { canvasFeedback.prepare() }
        legacyFeedback.prepare()
    }

    func updateSqueezeHistoryScrub(step: Int, isRedo: Bool) {
        guard let original = squeezeScrubOriginal else { return }
        let stack = isRedo ? redoStack : undoStack
        let clamped = max(0, min(stack.count, step))
        let previousSigned = squeezeScrubRedoMode ? squeezeScrubStep : -squeezeScrubStep
        let newSigned = isRedo ? clamped : -clamped
        guard newSigned != previousSigned else { return }
        squeezeScrubStep = clamped
        squeezeScrubRedoMode = isRedo
        if clamped == 0 {
            page.strokes = original
            dismissScrubPreviewOverlay()
            if isZoomViewActive {
                syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: false)
                refreshZoomBluePreviewAfterDocumentMutation()
            }
        } else {
            let targetEntry = isRedo
                ? redoStack[redoStack.count - clamped]
                : undoStack[undoStack.count - clamped]
            if targetEntry.pageIndex == activePageIndex {
                page.strokes = isRedo ? targetEntry.after : targetEntry.before
            }
            if isZoomViewActive && zoomViewState.autoAdvancePreviewActive {
                refreshZoomBluePreviewAfterDocumentMutation()
            }
            scheduleDebouncedScrubPreview(strokes: page.strokes)
        }
        let delta = newSigned > previousSigned ? 1 : -1
        for _ in stride(from: previousSigned + delta, through: newSigned, by: delta) {
            squeezeFeedback(pencil: true)
        }
    }

    func endSqueezeHistoryScrub(cancelled: Bool) {
        guard let original = squeezeScrubOriginal else { return }
        let steps = cancelled ? 0 : squeezeScrubStep
        let isRedo = squeezeScrubRedoMode
        page.strokes = original
        rebuildStrokeIndex()
        squeezeScrubOriginal = nil
        squeezeScrubStep = 0
        zoomBakedPageCache.removeValue(forKey: activePageIndex)
        if steps > 0 {
            armScrubPreviewSwapHandoff()
            if isRedo { performRedo(steps: steps) }
            else { performUndo(steps: steps) }
        } else {
            dismissScrubPreviewOverlay()
            if isZoomViewActive {
                syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
            }
        }
        updateHistoryButtons()
        syncSqueezeRingState()
    }

    func activatePreparedFromSqueeze(_ kind: PreparedTool) {
        guard let button = preparedButtons.first(where: { $0.0 == kind })?.1 else { return }
        if preparedTool != kind {
            selectPrepared(kind, from: button, userInitiated: true)
        } else if kind == .images || kind == .stickers {
            showPreparedPanel(kind)
        }
    }

    /// V95 (#4), V96 (#11) & V105 (#17): Keep the entire visible Squeeze Bar inside the active
    /// workspace with top clearance from the iPadOS system bar matching the "Betadokument" tab!
    func clampSqueezeRingToWindowBounds(animated: Bool) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let localArc = squeezeRing.visibleArcBoundingBox(includeOuterBar: squeezeRing.isOuterBarVisible)
        let topClearance = resolvedStatusInset() + 4
        let allowed = CGRect(x: bounds.minX + 2, y: topClearance,
                             width: max(1, bounds.width - 4),
                             height: max(1, bounds.height - topClearance - 4))
        let origin = squeezeRing.frame.origin
        let visibleInSelf = localArc.offsetBy(dx: origin.x, dy: origin.y)
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if visibleInSelf.minX < allowed.minX {
            dx = allowed.minX - visibleInSelf.minX
        } else if visibleInSelf.maxX > allowed.maxX {
            dx = allowed.maxX - visibleInSelf.maxX
        }
        if visibleInSelf.minY < allowed.minY {
            dy = allowed.minY - visibleInSelf.minY
        } else if visibleInSelf.maxY > allowed.maxY {
            dy = allowed.maxY - visibleInSelf.maxY
        }
        guard abs(dx) > 0.25 || abs(dy) > 0.25 else { return }
        let targetCenter = CGPoint(x: squeezeRing.center.x + dx, y: squeezeRing.center.y + dy)
        if animated && !squeezeRing.isHidden && squeezeRing.alpha > 0.01 {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.center = targetCenter
            }
        } else {
            squeezeRing.center = targetCenter
        }
    }

    func positionSqueezeRing(at point: CGPoint) {
        // Large enough container so inner arc + right extension + outer arc never clip
        // while edge clamping uses ONLY the visible arc's tight bounding box (Req #4).
        let radius: CGFloat = 280
        squeezeRing.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        squeezeRing.center = point
        clampSqueezeRingToWindowBounds(animated: false)
    }

    func positionSqueezeRingWithMoveButton(at releasePoint: CGPoint) {
        let radius: CGFloat = 280
        squeezeRing.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        let offset = squeezeRing.moveButtonOffsetFromCenter()
        squeezeRing.center = CGPoint(x: releasePoint.x - offset.x, y: releasePoint.y - offset.y)
        clampSqueezeRingToWindowBounds(animated: false)
    }

    func panCanvasForSqueezeMove(delta: CGPoint) {
        guard pageSize.width > 0, canvasRect.width > 0 else { return }
        // V104 (#16): While Zoom View Mode is active, Squeeze Bar Blitz Move pans the Zoom Area!
        if isZoomViewActive {
            let speedMultiplier: CGFloat = 1.45
            panZoomAreaByScreenDelta(CGPoint(x: delta.x * speedMultiplier,
                                             y: delta.y * speedMultiplier))
            return
        }
        // V95 (#3): Page pans noticeably faster than the Move drag gesture (1.75×).
        let speedMultiplier: CGFloat = 1.75
        let currentZoom = fingerScrollView.zoomScale
        let desired = CGPoint(
            x: fingerScrollView.contentOffset.x - delta.x * speedMultiplier,
            y: fingerScrollView.contentOffset.y - delta.y * speedMultiplier)
        let clamped = clampedFingerOffset(desired, for: fingerScrollView.contentInset,
                                          zoomScale: currentZoom)
        if paperMotionOwnsConsumers || paperMotion.isAnimating {
            cancelPaperMotionForGesture()
        }
        syncingFingerScrollView = true
        fingerScrollView.contentOffset = clamped
        syncingFingerScrollView = false
        adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
    }

    func dismissSqueezeMoveHint() {
        squeezeMoveHintDismiss?.cancel()
        squeezeMoveHintDismiss = nil
        squeezeMoveHintView?.removeFromSuperview()
        squeezeMoveHintView = nil
    }

    /// V95 (#3): Red warning speech bubble matching the Pipette warning design
    /// (PenPaletteViewController.showPipetteWarning), placed above or below whichever fits better.
    func showSqueezeMoveHint(from sourceView: UIView) {
        guard let host = window else { return }
        let source = sourceView.convert(sourceView.bounds, to: host)
        showRedWarningBubble(
            message: "Halte mich gedrückt und ziehe mich, um die Seite zu verschieben",
            fromRectInHost: source,
            preferredWidth: 276)
    }

    /// V102 (#6): Shared red speech-bubble warning (identical to Pipette & Squeeze Bar Move
    /// warnings) anchored cleanly below or above any source rect in `window` coordinates.
    func showRedWarningBubble(message: String,
                                      fromRectInHost source: CGRect,
                                      preferredWidth: CGFloat? = nil) {
        guard let host = window else { return }
        dismissSqueezeMoveHint()

        let margin: CGFloat = 10
        let maxW = max(140, min(preferredWidth ?? 276, host.bounds.width - margin * 2))
        let font = AppTheme.futuraDemi(12)
        let measured = (message as NSString).boundingRect(
            with: CGSize(width: maxW - 20, height: 140),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        let bubbleWidth = preferredWidth.map { min($0, host.bounds.width - margin * 2) }
            ?? min(maxW, max(168, ceil(measured.width) + 24))
        let bodyHeight = max(36, ceil(measured.height) + 16)
        let tailHeight: CGFloat = 9
        let totalHeight = bodyHeight + tailHeight

        let safeTop = host.safeAreaInsets.top + margin
        let safeBottom = host.bounds.maxY - host.safeAreaInsets.bottom - margin
        let spaceBelow = safeBottom - (source.maxY + 6)
        let spaceAbove = (source.minY - 6) - safeTop
        let placeBelow = spaceBelow >= totalHeight && (spaceBelow >= spaceAbove || spaceAbove < totalHeight)

        let rawX = source.midX - bubbleWidth / 2
        let clampedX = min(max(margin, rawX), max(margin, host.bounds.width - bubbleWidth - margin))
        let bubbleY: CGFloat
        if placeBelow {
            bubbleY = min(safeBottom - totalHeight, source.maxY + 6)
        } else {
            bubbleY = max(safeTop, source.minY - totalHeight - 6)
        }

        let container = UIView(frame: CGRect(x: clampedX, y: bubbleY,
                                             width: bubbleWidth, height: totalHeight))
        container.isUserInteractionEnabled = false

        let tipX = min(max(18, source.midX - clampedX), bubbleWidth - 18)
        let tail = CAShapeLayer()
        let path = UIBezierPath()
        if placeBelow {
            path.move(to: CGPoint(x: tipX, y: 0))
            path.addLine(to: CGPoint(x: tipX - 10, y: tailHeight + 1))
            path.addLine(to: CGPoint(x: tipX + 10, y: tailHeight + 1))
        } else {
            path.move(to: CGPoint(x: tipX, y: totalHeight))
            path.addLine(to: CGPoint(x: tipX - 10, y: bodyHeight - 1))
            path.addLine(to: CGPoint(x: tipX + 10, y: bodyHeight - 1))
        }
        path.close()
        tail.path = path.cgPath
        tail.fillColor = UIColor.systemRed.cgColor
        container.layer.addSublayer(tail)

        let bodyY: CGFloat = placeBelow ? tailHeight : 0
        let body = UIView(frame: CGRect(x: 0, y: bodyY, width: bubbleWidth, height: bodyHeight))
        body.backgroundColor = .systemRed
        body.layer.cornerRadius = 9
        body.clipsToBounds = true
        container.addSubview(body)

        let label = UILabel(frame: body.bounds.insetBy(dx: 10, dy: 4))
        label.text = message
        label.font = font
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        body.addSubview(label)

        container.alpha = 0
        container.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        host.addSubview(container)
        squeezeMoveHintView = container
        UIView.animate(withDuration: 0.18) {
            container.alpha = 1
            container.transform = .identity
        }
        let dismiss = DispatchWorkItem { [weak self, weak container] in
            guard let container else { return }
            UIView.animate(withDuration: 0.22, animations: {
                container.alpha = 0
                container.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            }, completion: { _ in
                container.removeFromSuperview()
                if self?.squeezeMoveHintView === container { self?.squeezeMoveHintView = nil }
            })
        }
        squeezeMoveHintDismiss = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: dismiss)
    }

    func hideSqueezeRing() {
        dismissSqueezeMoveHint()
        isSqueezeMoveDragging = false
        guard !squeezeRing.isHidden else { return }
        squeezeRing.resetButtonStates()
        squeezeRing.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.11, animations: {
            self.squeezeRing.alpha = 0
        }, completion: { _ in
            if self.squeezeRing.alpha == 0 { self.squeezeRing.isHidden = true }
        })
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        // V99 (#7): Never open or interact with the Squeeze Bar while a large modal window is open.
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard UIPencilInteraction.preferredSqueezeAction == .showContextualPalette else { return }
        if squeeze.phase == .began { squeezeArmed = true }
        else if squeeze.phase == .ended {
            if squeezeArmed { squeezeArmed = false; return }
        } else { return }
        if !squeezeRing.isHidden { hideSqueezeRing(); return }
        let location = squeeze.hoverPose?.location ??
            (hasSeenPencilHover ? hoverOverlay.location : CGPoint(x: bounds.midX, y: bounds.midY))
        // V106 (#9): Dismiss Objects / Images / popovers restoring the previously active
        // drawing tool FIRST, then sync Squeeze Ring highlights to that restored tool!
        dismissAllOpenPopovers(animated: false, restorePreparedTool: true)
        syncSqueezeRingState()
        squeezeRing.direction = hoverOverlay.azimuth
        squeezeRing.resetButtonStates()
        positionSqueezeRing(at: location)
        squeezeRing.setNeedsLayout()
        squeezeRing.layoutIfNeeded()
        squeezeRing.layer.removeAllAnimations()
        squeezeRing.alpha = 0
        squeezeRing.isHidden = false
        bringSubviewToFront(squeezeRing)
        bringSubviewToFront(hoverOverlay) // Only the Pencil shadow covers it.
        UIView.animate(withDuration: 0.11) { self.squeezeRing.alpha = 1 }
    }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveTap tap: UIPencilInteraction.Tap) {
        togglePencilTool()
    }

    // Keep double tap working on iPadOS 17.0–17.4 without calling a deprecated
    // API on newer versions. UIKit uses the new callback when available.
    @available(iOS, introduced: 12.1, deprecated: 17.5)
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if #available(iOS 17.5, *) { return }
        togglePencilTool()
    }
}

// Pencil hover and ordinary finger/Pencil presses use the SAME feedback.
// This button never changes the drawing tool or intercepts dock gestures.

extension NotebookView: PHPickerViewControllerDelegate,
                        UIImagePickerControllerDelegate,
                        UINavigationControllerDelegate,
                        VNDocumentCameraViewControllerDelegate,
                        UIDocumentPickerDelegate,
                        UIAdaptivePresentationControllerDelegate {
    private func consumePendingImageAnchor() -> CGPoint {
        let anchor = pendingImageAnchorScreen ?? imageInsertionAnchorScreenPoint()
        pendingImageAnchorScreen = nil
        return anchor
    }

    private func restoreToolIfSystemImportCanceled() {
        if !systemImageImportDelivered {
            restoreToolAfterPreparedPanel()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        pendingImageAnchorScreen = nil
        pendingPageImport = nil
        pendingCustomTemplateImportCategoryID = nil
        activeImagePlaygroundDelegate = nil
        restoreToolIfSystemImportCanceled()
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let customTemplateCategory = pendingCustomTemplateImportCategoryID
        pendingCustomTemplateImportCategoryID = nil
        let pageImport = pendingPageImport
        pendingPageImport = nil
        let anchorScreen = consumePendingImageAnchor()
        picker.dismiss(animated: true)
        if let customTemplateCategory {
            guard let provider = results.first?.itemProvider,
                  !provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier),
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            let suggested = provider.suggestedName ?? "Foto-Vorlage"
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                DispatchQueue.main.async {
                    guard let self, let img = object as? UIImage else { return }
                    // V107 (#11): Transition More Templates modal into the dedicated
                    // "Vorlage importieren" preview + title + size editor!
                    self.moreTemplatesOverlay?.beginImportPreview(
                        image: img,
                        suggestedTitle: suggested,
                        suggestedSizeMM: nil,
                        categoryID: customTemplateCategory)
                }
            }
            return
        }
        if let pageImport {
            // V107 (#10): Enforce maximum 1 imported image page!
            guard let provider = results.first?.itemProvider else { return }
            if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
                showNotice("GIFs werden nicht unterstützt")
                return
            }
            guard provider.canLoadObject(ofClass: UIImage.self) else {
                showNotice("Bild konnte nicht geladen werden")
                return
            }
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard let img = object as? UIImage else {
                        self.showNotice("Bild konnte nicht geladen werden")
                        return
                    }
                    let page = NotebookPage(strokes: [],
                                            template: PageTemplateDescriptor.importedImage(from: img))
                    self.insertNewPages([page], at: pageImport.position)
                }
            }
            return
        }
        guard let provider = results.first?.itemProvider else {
            // V87 (#10): Closing PHPicker without picking restores the previous tool.
            restoreToolIfSystemImportCanceled()
            return
        }
        // Reject animated GIFs (normal photos, Live Photos key frame, and screenshots accepted).
        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            showNotice("GIFs werden nicht unterstützt")
            restoreToolIfSystemImportCanceled()
            return
        }
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            restoreToolIfSystemImportCanceled()
            return
        }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let image = object as? UIImage {
                    self.insertCanvasImage(image, atScreenPoint: anchorScreen)
                } else {
                    self.restoreToolIfSystemImportCanceled()
                }
            }
        }
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let pageImport = pendingPageImport
        pendingPageImport = nil
        let anchorScreen = consumePendingImageAnchor()
        let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        picker.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let pageImport {
                if let image {
                    let desc = PageTemplateDescriptor.importedImage(from: image)
                    self.insertNewPages([NotebookPage(strokes: [], template: desc)], at: pageImport.position)
                }
                return
            }
            if let image {
                self.insertCanvasImage(image, atScreenPoint: anchorScreen)
            } else {
                self.restoreToolIfSystemImportCanceled()
            }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        pendingImageAnchorScreen = nil
        pendingPageImport = nil
        picker.dismiss(animated: true) { [weak self] in
            self?.restoreToolIfSystemImportCanceled()
        }
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFinishWith scan: VNDocumentCameraScan) {
        let pageImport = pendingPageImport
        pendingPageImport = nil
        let anchorScreen = consumePendingImageAnchor()
        controller.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            guard scan.pageCount > 0 else {
                if pageImport == nil { self.restoreToolIfSystemImportCanceled() }
                return
            }
            if let pageImport {
                // V107 (#10): Enforce maximum 1 scanned page added via Add Page!
                let img = scan.imageOfPage(at: 0)
                let scanned = NotebookPage(strokes: [],
                                           template: PageTemplateDescriptor.importedImage(from: img))
                self.insertNewPages([scanned], at: pageImport.position)
                return
            }
            for pageIdx in 0..<scan.pageCount {
                let offset = CGFloat(pageIdx) * 18
                let pt = CGPoint(x: anchorScreen.x + offset, y: anchorScreen.y + offset)
                self.insertCanvasImage(scan.imageOfPage(at: pageIdx), atScreenPoint: pt)
            }
        }
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        pendingImageAnchorScreen = nil
        pendingPageImport = nil
        controller.dismiss(animated: true) { [weak self] in
            self?.restoreToolIfSystemImportCanceled()
        }
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFailWithError error: Error) {
        pendingImageAnchorScreen = nil
        pendingPageImport = nil
        controller.dismiss(animated: true) { [weak self] in
            self?.restoreToolIfSystemImportCanceled()
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let customTemplateCategory = pendingCustomTemplateImportCategoryID
        pendingCustomTemplateImportCategoryID = nil
        let pageImport = pendingPageImport
        pendingPageImport = nil
        let anchorScreen = consumePendingImageAnchor()
        if let customTemplateCategory {
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension.lowercased()
            let baseName = url.deletingPathExtension().lastPathComponent
            if ext == "pdf",
               let firstPage = loadImportedPDFPages(from: url).first,
               let img = PageTemplateImageCache.shared.image(for: firstPage.template.importedImageID) {
                moreTemplatesOverlay?.beginImportPreview(
                    image: img,
                    suggestedTitle: baseName.isEmpty ? "PDF-Vorlage" : baseName,
                    suggestedSizeMM: firstPage.template.physicalSizeMM,
                    categoryID: customTemplateCategory)
            } else if ext != "gif", let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                moreTemplatesOverlay?.beginImportPreview(
                    image: img,
                    suggestedTitle: baseName.isEmpty ? "Eigene Vorlage" : baseName,
                    suggestedSizeMM: nil,
                    categoryID: customTemplateCategory)
            } else {
                showNotice("Vorlage konnte nicht importiert werden")
            }
            return
        }
        if let pageImport {
            // V107 (#10): Enforce maximum 1 imported page from Datei!
            var importedPage: NotebookPage?
            if let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.lowercased()
                if ext == "pdf" {
                    importedPage = loadImportedPDFPages(from: url).first
                } else if ext != "gif", let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                    importedPage = NotebookPage(
                        strokes: [],
                        template: PageTemplateDescriptor.importedImage(from: img))
                }
            }
            if let importedPage {
                insertNewPages([importedPage], at: pageImport.position)
            } else {
                showNotice("Datei konnte nicht importiert werden")
            }
            return
        }
        guard let url = urls.first else {
            restoreToolIfSystemImportCanceled()
            return
        }
        if url.pathExtension.lowercased() == "gif" {
            showNotice("GIFs werden nicht unterstützt")
            restoreToolIfSystemImportCanceled()
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
            insertCanvasImage(image, atScreenPoint: anchorScreen)
        } else {
            showNotice("Bild konnte nicht geladen werden")
            restoreToolIfSystemImportCanceled()
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingCustomTemplateImportCategoryID = nil
        pendingImageAnchorScreen = nil
        pendingPageImport = nil
        restoreToolIfSystemImportCanceled()
    }
}

// MARK: - V88 (#13): iPadOS Multitasking Drag & Drop Images from Other Apps

extension NotebookView: UIDropInteractionDelegate {
    func setExternalDropScrollLocked(_ locked: Bool) {
        if locked {
            if !externalDropActive {
                stopOwnedMotion()
                ownedPan?.isEnabled = false
                ownedPinch?.isEnabled = false
                externalDropActive = true
                externalDropLockedOffset = fingerScrollView.contentOffset
                fingerScrollView.setContentOffset(fingerScrollView.contentOffset, animated: false)
                fingerScrollView.isScrollEnabled = false
                fingerScrollView.panGestureRecognizer.isEnabled = false
                fingerScrollView.pinchGestureRecognizer?.isEnabled = false
            }
        } else if externalDropActive {
            externalDropActive = false
            ownedPan?.isEnabled = true
            ownedPinch?.isEnabled = true
            externalDropLockedOffset = nil
            fingerScrollView.isScrollEnabled = true
            fingerScrollView.panGestureRecognizer.isEnabled = false
            fingerScrollView.pinchGestureRecognizer?.isEnabled = false
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         canHandle session: UIDropSession) -> Bool {
        session.canLoadObjects(ofClass: UIImage.self) ||
            session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidEnter session: UIDropSession) {
        // V89: Prevent iPadOS drag-edge auto-scrolling from frantically panning the canvas.
        setExternalDropScrollLocked(true)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        setExternalDropScrollLocked(true)
        if let locked = externalDropLockedOffset, fingerScrollView.contentOffset != locked {
            fingerScrollView.setContentOffset(locked, animated: false)
        }
        let loc = session.location(in: self)
        guard containsPage(loc) else {
            return UIDropProposal(operation: .cancel)
        }
        return UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidExit session: UIDropSession) {
        setExternalDropScrollLocked(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidEnd session: UIDropSession) {
        setExternalDropScrollLocked(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         performDrop session: UIDropSession) {
        setExternalDropScrollLocked(false)
        let dropPoint = session.location(in: self)
        guard containsPage(dropPoint) else { return }
        if session.canLoadObjects(ofClass: UIImage.self) {
            session.loadObjects(ofClass: UIImage.self) { [weak self] items in
                guard let self else { return }
                let images = items.compactMap { $0 as? UIImage }
                DispatchQueue.main.async {
                    for (idx, image) in images.enumerated() {
                        let offset = CGFloat(idx) * 20
                        let pt = CGPoint(x: dropPoint.x + offset, y: dropPoint.y + offset)
                        self.insertCanvasImage(image, atScreenPoint: pt)
                    }
                }
            }
            return
        }
        for (idx, item) in session.items.enumerated() {
            let provider = item.itemProvider
            guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { continue }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                guard let self, let data, let image = UIImage(data: data) else { return }
                DispatchQueue.main.async {
                    let offset = CGFloat(idx) * 20
                    let pt = CGPoint(x: dropPoint.x + offset, y: dropPoint.y + offset)
                    self.insertCanvasImage(image, atScreenPoint: pt)
                }
            }
        }
    }
}

