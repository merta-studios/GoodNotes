import PhotosUI
import GoodNotesEngine
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - NotebookView+ActionsAndPopovers.swift

extension NotebookView {
    // MARK: - V103 (#15): Lasso "Umwandeln" (In Text umwandeln / In Mathe umwandeln)

    /// Returns ONLY selected freehand Main Pen strokes (geometric shapes, highlighters,
    /// pencils, tapes, notes, images, texts, and tables are strictly excluded).
    func selectedConvertibleMainPenStrokes() -> [InkStroke] {
        selectedStrokes.filter { stroke in
            stroke.tool == .fineliner &&
            stroke.shape == nil &&
            !stroke.isNote && !stroke.isImage && !stroke.isText && !stroke.isTable
        }
    }

    func renderMainPenStrokesOnPaperBackground(_ strokes: [InkStroke],
                                                       paddedBounds: CGRect,
                                                       maxPixelDimension: CGFloat) -> UIImage? {
        let aspect = InkGeometry.pageAspect
        let physW = max(1e-4, paddedBounds.width)
        let physH = max(1e-4, paddedBounds.height * aspect)
        let scaleFactor = maxPixelDimension / max(physW, physH)
        let pixelW = max(64, min(maxPixelDimension, ceil(physW * scaleFactor)))
        let pixelH = max(48, min(maxPixelDimension, ceil(physH * scaleFactor)))

        let virtualPageW = pixelW / physW
        let virtualPageH = virtualPageW * aspect
        let virtualPageFrame = CGRect(
            x: -paddedBounds.minX * virtualPageW,
            y: -paddedBounds.minY * virtualPageH,
            width: virtualPageW,
            height: virtualPageH)

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(
            size: CGSize(width: pixelW, height: pixelH),
            format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for stroke in strokes {
                var clean = stroke
                clean.noteParent = nil
                self.renderInk(clean, in: ctx, frame: virtualPageFrame,
                               preview: false, stage: .export)
            }
        }
    }

    func presentConvertToMathNotice() {
        guard let host = nearestViewController() ?? window?.rootViewController else { return }
        let alert = UIAlertController(
            title: "In Mathe umwandeln",
            message: "Diese Funktion befindet sich noch in Entwicklung und steht in einer zukünftigen Version zur Verfügung.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Okay", style: .default))
        host.present(alert, animated: true)
    }

    func presentConvertToHandwritingNotice() {
        guard let host = nearestViewController() ?? window?.rootViewController else { return }
        let alert = UIAlertController(
            title: "In Handschrift umwandeln",
            message: "Diese Funktion befindet sich noch in Entwicklung und steht in einer zukünftigen Version zur Verfügung.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Okay", style: .default))
        host.present(alert, animated: true)
    }

    func presentHandwritingConvertOverlay() {
        let convertible = selectedConvertibleMainPenStrokes()
        guard convertible.count >= 5,
              let rawBounds = SelectionGeometry.bounds(of: convertible, visualTextBounds: false) else {
            return
        }
        let padX = max(0.018, rawBounds.width * 0.06)
        let padY = max(0.018 / InkGeometry.pageAspect, rawBounds.height * 0.08)
        let renderBounds = CGRect(
            x: max(0, rawBounds.minX - padX),
            y: max(0, rawBounds.minY - padY),
            width: min(1, rawBounds.maxX + padX) - max(0, rawBounds.minX - padX),
            height: min(1, rawBounds.maxY + padY) - max(0, rawBounds.minY - padY))
        guard let image = renderMainPenStrokesOnPaperBackground(
            convertible, paddedBounds: renderBounds, maxPixelDimension: 1400) else { return }

        // Most-frequently-used Main Pen color among the recognized strokes.
        var colorCounts: [String: Int] = [:]
        for s in convertible {
            colorCounts[s.appearance.color, default: 0] += 1
        }
        let dominantHex = colorCounts.max(by: { $0.value < $1.value })?.key ??
            convertible.first?.appearance.color ?? "1D1B1C"

        // Rough line count estimate from stroke mid-Y distribution.
        let sortedYs = convertible.compactMap { SelectionGeometry.bounds(of: [$0])?.midY }.sorted()
        var lineCount = 1
        if sortedYs.count > 1 {
            let lineGap = max(0.022, rawBounds.height * 0.18)
            var lastY = sortedYs[0]
            for y in sortedYs.dropFirst() {
                if y - lastY > lineGap {
                    lineCount += 1
                    lastY = y
                }
            }
        }

        let input = HandwritingConvertOverlayView.ConversionInput(
            handwritingImage: image,
            strokeIDs: convertible.map(\.id),
            normalizedBounds: rawBounds,
            dominantColorHex: dominantHex,
            estimatedLineCount: lineCount)

        dismissBar3Windows()
        handwritingConvertOverlay?.removeFromSuperview()
        let overlay = HandwritingConvertOverlayView(input: input)
        overlay.frame = bounds
        overlay.onInteraction = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        overlay.onCopied = { [weak self] in
            self?.showCopiedNotice()
        }
        overlay.onDismiss = { [weak self] in
            guard let self else { return }
            self.handwritingConvertOverlay = nil
            self.updateFingerScrollViewTouchPolicy()
            self.updateHoverCursor()
        }
        overlay.onInsertAsText = { [weak self] text, convInput in
            self?.insertConvertedTextBox(text: text, input: convInput)
        }
        handwritingConvertOverlay = overlay
        addSubview(overlay)
        bringSubviewToFront(overlay)
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        overlay.presentAnimated()
    }

    func insertConvertedTextBox(text: String,
                                        input: HandwritingConvertOverlayView.ConversionInput) {
        let before = page.strokes
        let removeSet = Set(input.strokeIDs)

        // Preserve any shared unfolded note parent if all recognized strokes belonged to it.
        let parentIDs = Set(page.strokes.filter { removeSet.contains($0.id) }.map(\.noteParent))
        let sharedParentNote: UUID? = (parentIDs.count == 1) ? (parentIDs.first ?? nil) : nil

        // Remove ONLY the recognized freehand Main Pen strokes (keep everything else!).
        page.strokes.removeAll { removeSet.contains($0.id) }

        // Fit font size cleanly to the exact original handwriting width & height using the
        // last selected Text Tool font & line spacing, dominant pen color, left-aligned,
        // no formatting, and no box style ("Kein Stil").
        let normW = max(0.08, min(0.96, input.normalizedBounds.width))
        let targetWidthRef = normW * spatialReferenceWidth
        let targetHeightRef = max(24, input.normalizedBounds.height * spatialReferenceWidth * InkGeometry.pageAspect)
        let baseFormatting = TextFormatting(
            colorHex: input.dominantColorHex,
            fontSize: 22,
            fontFamily: activeTextFormatting.fontFamily,
            isBold: false,
            isItalic: false,
            isUnderline: false,
            isStrikethrough: false,
            alignment: .left,
            lineSpacing: activeTextFormatting.lineSpacing,
            boxStyle: .none)

        var bestFontSize = 20
        var bestDiff = CGFloat.greatestFiniteMagnitude
        for candidateSize in 10...96 {
            var fmt = baseFormatting
            fmt.fontSize = candidateSize
            let measuredH = TextBoxGeometry.measureHeightRef(
                text: text, formatting: fmt, widthRef: targetWidthRef)
            let diff = abs(measuredH - targetHeightRef)
            if diff < bestDiff {
                bestDiff = diff
                bestFontSize = candidateSize
            }
            if measuredH > targetHeightRef * 1.15 && candidateSize > 14 {
                break
            }
        }

        var finalFormatting = baseFormatting
        finalFormatting.fontSize = bestFontSize
        let finalHeightRef = TextBoxGeometry.measureHeightRef(
            text: text, formatting: finalFormatting, widthRef: targetWidthRef)
        let normH = max(0.03, finalHeightRef / (spatialReferenceWidth * InkGeometry.pageAspect))
        let clampedX = max(0.01, min(1.0 - normW - 0.01, input.normalizedBounds.minX))
        let clampedY = max(0.01, min(max(0.01, 1.0 - normH - 0.01), input.normalizedBounds.minY))
        let targetRect = CGRect(x: clampedX, y: clampedY, width: normW, height: normH)

        let data = TextBoxData(text: text, formatting: finalFormatting)
        let newStroke = TextBoxGeometry.updatingHeight(
            of: TextBoxGeometry.make(rect: targetRect, data: data, noteParent: sharedParentNote))
        page.strokes.append(newStroke)

        commitSelectionMutation(before)
        select(.lasso)
        enterTextBoxEdit(for: newStroke.id)
    }

    func presentCreateObjectOverlay() {
        guard !selectedIDs.isEmpty,
              selectionDirectShape == nil,
              textSelectionMode == .none else { return }
        let compatible = ObjectsLibraryStore.compatibleObjectStrokes(from: selectedStrokes)
        guard !compatible.isEmpty,
              let rawBounds = SelectionGeometry.bounds(of: compatible, visualTextBounds: true),
              let renderBounds = compatibleVisualRenderBounds(for: compatible) else { return }

        // Render high-resolution transparent image once; reuse tightly trimmed copy for preview
        // AND for saving if "Zu einem Bild umwandeln" is enabled.
        guard let highResImage = renderCompatibleStrokesTransparentImage(
            compatible, paddedBounds: renderBounds, maxPixelDimension: 1200) else { return }
        let previewImage: UIImage
        if let cg = highResImage.cgImage, max(cg.width, cg.height) > 480 {
            let ratio = 480.0 / CGFloat(max(cg.width, cg.height))
            let sz = CGSize(width: max(1, (CGFloat(cg.width) * ratio).rounded()),
                            height: max(1, (CGFloat(cg.height) * ratio).rounded()))
            let fmt = UIGraphicsImageRendererFormat()
            fmt.opaque = false
            fmt.scale = 1
            previewImage = UIGraphicsImageRenderer(size: sz, format: fmt).image { _ in
                highResImage.draw(in: CGRect(origin: .zero, size: sz))
            }
        } else {
            previewImage = highResImage
        }

        let skippedCount = max(0, selectedStrokes.count - compatible.count)
        dismissBar3Windows()
        hideSqueezeRing()
        closeArrowheadBar(animated: false)
        createObjectOverlay?.removeFromSuperview()
        let overlay = CreateObjectOverlayView(
            previewImage: previewImage,
            skippedIncompatibleCount: skippedCount)
        overlay.frame = bounds
        overlay.alpha = 0
        overlay.onClose = { [weak self, weak overlay] in
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self?.createObjectOverlay === overlay {
                    self?.createObjectOverlay = nil
                    self?.updateFingerScrollViewTouchPolicy()
                    self?.updateHoverCursor()
                }
            })
        }
        overlay.onConfirm = { [weak self, weak overlay] convertToImage, destination in
            guard let self, let overlay else { return }
            guard let saved = ObjectsLibraryStore.shared.buildSavedObject(
                from: compatible,
                sourceBounds: rawBounds,
                previewImage: previewImage,
                highResImage: convertToImage ? highResImage : nil,
                convertToImage: convertToImage) else {
                self.showNotice("Objekt konnte nicht gesichert werden")
                return
            }
            let success: Bool
            switch destination {
            case .existingCategory(let categoryID):
                success = ObjectsLibraryStore.shared.addObject(saved, toCategoryID: categoryID)
            case .newCategory(let name):
                success = ObjectsLibraryStore.shared.createCategory(name: name, initialObject: saved) != nil
            }
            guard success else {
                self.showNotice("Limit erreicht – bitte andere Kategorie wählen")
                return
            }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self.createObjectOverlay === overlay {
                    self.createObjectOverlay = nil
                    self.updateFingerScrollViewTouchPolicy()
                    self.updateHoverCursor()
                }
            })
            self.showNotice("✓  Objekt gesichert")
        }
        insertSubview(overlay, belowSubview: hoverOverlay)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        createObjectOverlay = overlay
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        UIView.animate(withDuration: 0.18) { overlay.alpha = 1 }
    }

    func insertSavedObject(_ object: SavedObject) {
        ObjectsLibraryStore.shared.recordRecentUsage(of: object.id)
        // V99 (#8): Insert object centered where the "Objekte" window was positioned (not fixed screen center).
        focusMostVisiblePageForInsertion()
        let screenCenter = imageInsertionAnchorScreenPoint()
        closePreparedPanel(restoreTool: false)

        // 1. Bundled stickers & converted image objects insert as crisp zoom-scaled images in Lasso Resize mode.
        if object.kind == .bundledSticker || object.kind == .customImage {
            guard let img = ObjectsLibraryStore.shared.insertableImage(for: object) else { return }
            insertCanvasImage(img, atScreenPoint: screenCenter)
            return
        }

        // 2. Editable elements object: restore embedded images, scale cleanly to current page zoom,
        //    center in visible window, append to page, and enter Lasso Resize mode!
        guard let storedStrokes = object.strokes, !storedStrokes.isEmpty else { return }
        ObjectsLibraryStore.shared.ensureEmbeddedImagesRegistered(for: object)

        let srcSize = object.sourceBoundsSize
        let pageW = max(1, pageFrame.width)
        let pageH = max(1, pageFrame.height)
        let screenW = srcSize.width * pageW
        let screenH = srcSize.height * pageH
        let maxScreenDim = max(screenW, screenH)
        let targetScreen = min(280, max(150, min(canvasRect.width, canvasRect.height) * 0.36))
        // Adapt object scale smoothly to current page zoom while keeping a balanced on-screen size.
        let scale: CGFloat
        if maxScreenDim > 1 {
            let clampedTarget = min(max(maxScreenDim, targetScreen * 0.55), targetScreen * 1.15)
            // When zoomed far in or out, adapt cleanly toward targetScreen so it always fits nicely in view.
            let desiredScreen = (maxScreenDim > targetScreen * 1.15 || maxScreenDim < targetScreen * 0.45)
                ? targetScreen
                : clampedTarget
            scale = max(0.15, min(6.0, desiredScreen / maxScreenDim))
        } else {
            scale = 1.0
        }

        var normW = srcSize.width * scale
        var normH = srcSize.height * scale
        let marginX = max(0.018, min(0.05, 14 / pageW))
        let marginY = max(0.014, min(0.04, 14 / pageH))
        let maxW = max(0.1, 1 - 2 * marginX)
        let maxH = max(0.1, 1 - 2 * marginY)
        var effectiveScale = scale
        if normW > maxW || normH > maxH {
            let fit = min(maxW / max(1e-4, normW), maxH / max(1e-4, normH))
            effectiveScale *= fit
            normW *= fit
            normH *= fit
        }

        let anchorNorm = normalized(screenCenter)
        var minX = anchorNorm.x - normW * 0.5
        var minY = anchorNorm.y - normH * 0.5
        minX = max(marginX, min(1 - marginX - normW, minX))
        minY = max(marginY, min(1 - marginY - normH, minY))

        let inserted: [InkStroke] = storedStrokes.map { raw in
            var copy = SelectionGeometry.transformed(raw, by: { pt in
                CGPoint(x: minX + pt.x * effectiveScale,
                        y: minY + pt.y * effectiveScale)
            }, keepShape: true)
            copy.id = UUID()
            copy.noteParent = nil
            copy.isLocked = false
            copy.tapeRevealed = false
            if !copy.isImage && !copy.isText {
                copy.appearance.widthMM = max(0.12, min(40.0, copy.appearance.widthMM * Double(effectiveScale)))
            }
            if copy.isText, var tData = copy.textData {
                let scaledFont = Int((CGFloat(tData.formatting.fontSize) * effectiveScale).rounded())
                tData.formatting.fontSize = max(8, min(160, scaledFont))
                copy.textData = tData
            }
            return copy
        }

        let before = page.strokes
        page.strokes.append(contentsOf: inserted)
        enforceLockedImagesAtBack()
        rebuildStrokeIndex()
        select(.lasso)
        selectedIDs = Set(inserted.map(\.id))
        selectionDirectShape = nil
        textSelectionMode = .none
        selectionResize = false
        if let box = SelectionGeometry.bounds(of: inserted, visualTextBounds: true) {
            selectionPath = [
                CGPoint(x: box.minX, y: box.minY),
                CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.maxX, y: box.maxY),
                CGPoint(x: box.minX, y: box.maxY)
            ]
        } else {
            selectionPath = []
        }
        performSelectionAction(.resize, feedback: false)
        commitSelectionMutation(before)
    }

    func showNotice(_ text: String) {
        copyNotice.text = text
        let noticeFont: UIFont = copyNotice.font ?? AppTheme.futuraDemi(18)
        let maxW: CGFloat = max(144, bounds.width - 32)
        let maxTextW = max(100, maxW - 40)
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: maxTextW, height: 140),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: noticeFont],
            context: nil)
        let pillW: CGFloat = max(144, min(maxW, ceil(measured.width) + 40))
        let pillH: CGFloat = max(46, ceil(measured.height) + 22)
        copyNotice.frame = CGRect(x: bounds.midX - pillW / 2, y: bounds.midY - pillH / 2,
                                  width: pillW, height: pillH)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        copyNotice.isHidden = false
        copyTimer?.invalidate()
        copyTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            self?.copyNotice.isHidden = true
        }
    }

    func showCopiedNotice() {
        showNotice("✓  Kopiert")
    }

    func openImageCropWindow(for stroke: InkStroke) {
        guard stroke.isImage, let assetID = stroke.imageAssetID,
              let fullImage = ImageAssetStore.shared.fullImage(for: assetID) else { return }
        dismissBar3Windows()
        hideSqueezeRing()
        closeArrowheadBar(animated: false)
        imageCropOverlay?.removeFromSuperview()
        let origID = stroke.originalImageAssetID ?? assetID
        let origImage = ImageAssetStore.shared.fullImage(for: origID) ?? fullImage
        let wasModified = ImageGeometry.isModifiedFromOriginal(stroke)
        // V89/V90: Match crop modal orientation to the image's nearest 90° rotation on page.
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        let angle = ImageGeometry.rotationAngle(of: stroke, in: refFrame)
        let quarterTurns = Int((angle / (.pi / 2)).rounded())
        let overlay = ImageCropOverlayView(
            image: fullImage,
            originalImage: origImage,
            initialCropRect: stroke.imageCropRect,
            hasBeenModified: wasModified,
            displayQuarterTurns: quarterTurns)
        overlay.frame = bounds
        overlay.alpha = 0
        let targetID = stroke.id
        overlay.onCancel = { [weak self, weak overlay] in
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self?.imageCropOverlay === overlay {
                    self?.imageCropOverlay = nil
                    self?.updateFingerScrollViewTouchPolicy()
                    self?.updateHoverCursor()
                }
            })
        }
        overlay.onRestoreOriginal = { [weak self] in
            // V89: Restore original in-place WITHOUT closing the crop modal!
            guard let self else { return }
            if let idx = self.strokeIndex[targetID], self.page.strokes.indices.contains(idx) {
                let before = self.page.strokes
                let restored = ImageGeometry.restoringOriginal(for: self.page.strokes[idx])
                self.page.strokes[idx] = restored
                self.selectedIDs = [restored.id]
                self.selectionPath = ImageGeometry.corners(of: restored)
                self.selectionResize = true
                self.commitSelectionMutation(before)
                self.updateSelectionOverlay()
            }
        }
        overlay.onFinish = { [weak self, weak overlay] (result: ImageCropOverlayView.CropResult) in
            guard let self else { return }
            if let idx = self.strokeIndex[targetID], self.page.strokes.indices.contains(idx) {
                let before = self.page.strokes
                let updated: InkStroke
                switch result {
                case .standardRect(let newCrop):
                    updated = ImageGeometry.applyingCrop(newCrop, to: self.page.strokes[idx])
                case .processedImage(let newImage):
                    updated = ImageGeometry.applyingProcessedImage(newImage, to: self.page.strokes[idx])
                }
                self.page.strokes[idx] = updated
                self.selectedIDs = [updated.id]
                self.selectionPath = ImageGeometry.corners(of: updated)
                self.selectionResize = true
                self.commitSelectionMutation(before)
                self.updateSelectionOverlay()
            }
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self.imageCropOverlay === overlay {
                    self.imageCropOverlay = nil
                    self.updateFingerScrollViewTouchPolicy()
                    self.updateHoverCursor()
                }
            })
        }
        insertSubview(overlay, belowSubview: hoverOverlay)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        imageCropOverlay = overlay
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        UIView.animate(withDuration: 0.18) { overlay.alpha = 1 }
    }

    func enforceLockedImagesAtBack() {
        // V105 (#19): Locked Images & Locked Text Boxes KEEP their exact Z-layer in `page.strokes`!
    }

    func unlockLockedImage(withID strokeID: UUID) {
        let before = page.strokes
        guard let idx = indexOfStroke(withID: strokeID), page.strokes[idx].isLocked else { return }
        page.strokes[idx].isLocked = false
        enforceLockedImagesAtBack()
        commitSelectionMutation(before)
        refreshLockedImagesSettingsList()
    }

    func unlockAllLockedImages() {
        let before = page.strokes
        var changed = false
        for i in page.strokes.indices where page.strokes[i].isLocked {
            page.strokes[i].isLocked = false
            changed = true
        }
        guard changed else { return }
        commitSelectionMutation(before)
        refreshLockedImagesSettingsList()
    }

    func insertCanvasImage(_ image: UIImage, atScreenPoint screenAnchor: CGPoint) {
        focusMostVisiblePageForInsertion()
        systemImageImportDelivered = true
        let registered = ImageAssetStore.shared.register(image)
        let anchorNorm = normalized(screenAnchor)
        let stroke = ImageGeometry.make(assetID: registered.id,
                                        pixelSize: registered.pixelSize,
                                        anchorNormalized: anchorNorm,
                                        pageFrame: pageFrame,
                                        canvasRect: canvasRect)
        let before = page.strokes
        page.strokes.append(stroke)
        enforceLockedImagesAtBack()
        rebuildStrokeIndex()
        select(.lasso)
        selectSingleStroke(stroke.id)
        performSelectionAction(.resize, feedback: false)
        commitSelectionMutation(before)
    }

    func beginSystemImageImport() -> UIViewController? {
        guard let root = window?.rootViewController else { return nil }
        pendingImageAnchorScreen = imageInsertionAnchorScreenPoint()
        systemImageImportDelivered = false
        closePreparedPanel(restoreTool: false)
        return root
    }

    func openSystemPhotoPicker() {
        guard let root = beginSystemImageImport() else { return }
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 1
        // Allow normal photos, Live Photos (key frame), and screenshots; exclude videos.
        config.filter = .any(of: [.images, .livePhotos, .screenshots])
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        picker.presentationController?.delegate = self
        root.present(picker, animated: true)
    }

    func openSystemCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            showNotice("Kamera auf diesem Gerät nicht verfügbar")
            return
        }
        guard let root = beginSystemImageImport() else { return }
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.mediaTypes = [UTType.image.identifier]
        camera.delegate = self
        camera.presentationController?.delegate = self
        root.present(camera, animated: true)
    }

    func openDocumentScanner() {
        guard VNDocumentCameraViewController.isSupported else {
            showNotice("Dokument-Scanner nicht verfügbar")
            return
        }
        guard let root = beginSystemImageImport() else { return }
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = self
        scanner.presentationController?.delegate = self
        root.present(scanner, animated: true)
    }

    func openFilesImagePicker() {
        guard let root = beginSystemImageImport() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        picker.presentationController?.delegate = self
        root.present(picker, animated: true)
    }

    static func isGIFData(_ data: Data) -> Bool {
        guard data.count >= 6 else { return false }
        let prefix = String(data: data.prefix(6), encoding: .ascii)
        return prefix == "GIF87a" || prefix == "GIF89a"
    }

    static func clipboardItemHasVideo(_ item: [String: Any]) -> Bool {
        for key in item.keys {
            if let ut = UTType(key),
               ut.conforms(to: .movie) || ut.conforms(to: .video) || ut.conforms(to: .audiovisualContent) {
                return true
            }
        }
        return false
    }

    static func clipboardItemHasGIF(_ item: [String: Any]) -> Bool {
        for (key, value) in item {
            if let ut = UTType(key), ut.conforms(to: .gif) {
                return true
            }
            if let data = value as? Data, isGIFData(data) {
                return true
            }
        }
        return false
    }

    static func extractStaticImage(from item: [String: Any]) -> UIImage? {
        guard !clipboardItemHasVideo(item), !clipboardItemHasGIF(item) else { return nil }
        let preferredTypes: [UTType] = [.png, .jpeg, .heic, .tiff, .bmp, .webP, .image]
        for ut in preferredTypes {
            for (key, value) in item {
                guard let keyUT = UTType(key), keyUT.conforms(to: ut), !keyUT.conforms(to: .gif) else { continue }
                if let img = value as? UIImage { return img }
                if let data = value as? Data, !isGIFData(data), let img = UIImage(data: data) {
                    return img
                }
                if let url = value as? URL, url.isFileURL, url.pathExtension.lowercased() != "gif",
                   let data = try? Data(contentsOf: url), !isGIFData(data), let img = UIImage(data: data) {
                    return img
                }
            }
        }
        return nil
    }

    func insertImageFromClipboard() {
        let pb = UIPasteboard.general
        let items = pb.items
        guard items.count == 1, pb.itemProviders.count <= 1 else {
            showNotice(items.count > 1 ? "Bitte nur ein einzelnes Bild einfügen" : "Kein unterstütztes Bild in der Zwischenablage")
            return
        }
        let item = items[0]
        if Self.clipboardItemHasVideo(item) || Self.clipboardItemHasGIF(item) || item[UTType.pdf.identifier] != nil {
            showNotice("GIFs, Videos und PDFs werden hier nicht unterstützt")
            return
        }
        let resolvedImage = Self.extractStaticImage(from: item) ?? pb.image
        guard let image = resolvedImage else {
            showNotice("Kein unterstütztes Bild in der Zwischenablage")
            return
        }
        let anchor = imageInsertionAnchorScreenPoint()
        closePreparedPanel(restoreTool: false)
        insertCanvasImage(image, atScreenPoint: anchor)
    }

    func scaledMenuAsset(_ name: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: name, in: .module, compatibleWith: traitCollection) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol)
    }

    func canInsertImageFromClipboard() -> Bool {
        let pb = UIPasteboard.general
        let items = pb.items
        guard items.count == 1, pb.itemProviders.count <= 1 else { return false }
        let item = items[0]
        if Self.clipboardItemHasVideo(item) || Self.clipboardItemHasGIF(item) || item[UTType.pdf.identifier] != nil {
            return false
        }
        return Self.extractStaticImage(from: item) != nil || pb.image != nil
    }

    func refreshImageAddMenu() {
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else {
                completion([])
                return
            }
            var actions: [UIAction] = [
                UIAction(title: "Fotos",
                         image: self.scaledMenuAsset("B03ImageGreen", fallbackSymbol: "photo.on.rectangle")) { [weak self] _ in
                    self?.openSystemPhotoPicker()
                },
                UIAction(title: "Kamera",
                         image: self.scaledMenuAsset("B03CameraGreen", fallbackSymbol: "camera")) { [weak self] _ in
                    self?.openSystemCamera()
                },
                UIAction(title: "Dokument scannen",
                         image: self.scaledMenuAsset("B03ScanDocumentGreen", fallbackSymbol: "doc.viewfinder")) { [weak self] _ in
                    self?.openDocumentScanner()
                },
                UIAction(title: "Dateien",
                         image: self.scaledMenuAsset("B03FileGreen", fallbackSymbol: "folder")) { [weak self] _ in
                    self?.openFilesImagePicker()
                },
                UIAction(title: "Zwischenablage",
                         image: self.scaledMenuAsset("B01Paste", fallbackSymbol: "doc.on.clipboard"),
                         attributes: self.canInsertImageFromClipboard() ? [] : [.disabled]) { [weak self] _ in
                    self?.insertImageFromClipboard()
                }
            ]
            #if canImport(ImagePlayground)
            if #available(iOS 18.2, *), ImagePlaygroundViewController.isAvailable {
                let icon = self.scaledMenuAsset("B03AIImagePlaygroundGreen", fallbackSymbol: "sparkles")
                actions.append(UIAction(title: "Playground", image: icon) { [weak self] _ in
                    self?.openImagePlayground()
                })
            }
            #endif
            completion(actions)
        }
        preparedPanelAdd.menu = UIMenu(title: "", children: [deferred])
        preparedPanelAdd.showsMenuAsPrimaryAction = true
    }

    func openImagePlayground() {
        #if canImport(ImagePlayground)
        if #available(iOS 18.2, *), ImagePlaygroundViewController.isAvailable {
            guard let root = beginSystemImageImport() else { return }
            let controller = ImagePlaygroundViewController()
            let bridge = ImagePlaygroundBridge(
                onCreate: { [weak self] url in
                    guard let self else { return }
                    let anchor = self.pendingImageAnchorScreen ?? self.imageInsertionAnchorScreenPoint()
                    self.pendingImageAnchorScreen = nil
                    self.activeImagePlaygroundDelegate = nil
                    if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        self.insertCanvasImage(image, atScreenPoint: anchor)
                    } else {
                        self.restoreToolAfterPreparedPanel()
                    }
                },
                onCancel: { [weak self] in
                    guard let self else { return }
                    self.pendingImageAnchorScreen = nil
                    self.activeImagePlaygroundDelegate = nil
                    self.restoreToolAfterPreparedPanel()
                }
            )
            activeImagePlaygroundDelegate = bridge
            controller.delegate = bridge
            controller.presentationController?.delegate = self
            root.present(controller, animated: true)
        }
        #endif
    }

    func showPasteContext(at point: CGPoint) {
        pastePoint = normalized(point)
        selectionMenuRequested = false
        pasteMenuVisible = true
        pasteMenuInteraction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil,
                                                                         sourcePoint: point))
    }

    func eligibleForStrokeSettings(_ stroke: InkStroke) -> Bool {
        if stroke.isNote || stroke.isImage || stroke.isText { return false }
        if stroke.isTable { return true }
        // V99 (#6): ALL main-pen strokes (including Fountain & Brush ink & shapes) are eligible
        // for Lasso Stroke Settings and convert cleanly into Fineliner ("ballpoint") on edit.
        return stroke.tool == .drawShape || stroke.tool == .pencil || stroke.tool == .fineliner
    }

    func editablePointShape(_ stroke: InkStroke) -> Bool {
        !stroke.isNote && !stroke.isImage && !stroke.isText && stroke.tool != .tape &&
            (stroke.shape != nil || stroke.wasPrecisionClipped || stroke.isClosedFragment)
    }

    func selectionActionsMenu() -> UIMenu {
            func item(_ action: SelectionAction, _ title: String, _ symbol: String,
                      disabled: Bool = false, destructive: Bool = false) -> UIAction {
                var attributes: UIMenuElement.Attributes = []
                if disabled { attributes.insert(.disabled) }
                if destructive { attributes.insert(.destructive) }
                let beta: [SelectionAction: String] = [
                    .cut: "B01Cut", .copy: "B01Copy", .duplicate: "B01DuplicateGreen",
                    .paste: "B01Paste", .resize: "B01Resize", .delete: "B01Delete",
                    .front: "B02Front", .back: "B02Back",
                    .screenshot: "B04Screenshot", .recolor: "B01Recolor",
                    .fold: "NoteFold", .unfold: "NoteUnfold",
                    .cropImage: "B06CropImage", .lockImages: "B01LockGreen",
                    .lineStartArrow: "B10LineStartGreen", .lineEndArrow: "B10LineEndGreen",
                    .textFontFamily: "B02FontGreen", .textLineSpacing: "B02LineSpacingGreen",
                    .textFormat: "B02TextFormatGreen", .textBoxStyle: "B05TextBoxStyleGreen"
                ]
                let icon = beta[action].flatMap {
                    UIImage(named: $0, in: .module, compatibleWith: nil)
                }?
                    .withRenderingMode(.alwaysOriginal) ?? UIImage(systemName: symbol)
                return UIAction(title: title, image: icon,
                                attributes: attributes) { [weak self] _ in
                    guard let self else { return }
                    if action == .paste {
                        let center = SelectionGeometry.bounds(of: self.selectedStrokes)
                        self.pastePoint = CGPoint(x: (center?.midX ?? 0.5) + 18 / max(1, self.pageFrame.width),
                                                  y: (center?.midY ?? 0.5) + 18 / max(1, self.pageFrame.height))
                    }
                    self.selectionActionFeedback(self.selectionBar, pencil: false)
                    self.performSelectionAction(action, feedback: false)
                }
            }
            // V97 (#18): Always show ALL selection bar actions, graying out unavailable ones.
            let canText = selectionBar.allowsTextActions
            let canArrows = selectionBar.allowsArrowheadActions
            let canFold = selectionBar.noteAction == .fold
            let canUnfold = selectionBar.noteAction == .unfold
            let canCrop = selectionBar.allowsCropImage
            let canLock = selectedStrokes.contains { $0.isImage || $0.isText }
            let canConvertLines = !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable)
            let canResize = !selectionResize && selectionBar.allowsResize
            let canPoints = selectionBar.allowsPointsMode
            let canRecolor = selectionBar.allowsRecolor
            let canStroke = selectionBar.allowsStrokeSettings
            let textGroup = UIMenu(options: .displayInline, children: [
                item(.textFontFamily, "Schriftart", "textformat", disabled: !canText),
                item(.textFontSize, "Schriftgröße", "textformat.size", disabled: !canText),
                item(.textFormat, "Formatierung", "bold.italic.underline", disabled: !canText),
                item(.textAlignment, "Ausrichtung", "text.alignleft", disabled: !canText),
                item(.textLineSpacing, "Zeilenabstand", "arrow.up.and.down.text.horizontal", disabled: !canText),
                item(.textBoxStyle, "Textfeld-Stil", "square.dashed", disabled: !canText)
            ])
            let canConvert = selectedConvertibleMainPenStrokes().count >= 5
            let canConvertHandwriting = selectedStrokes.contains(where: \.isText)
            let convertAction = item(.convertToText, "In Text umwandeln",
                                     "B02ConvertTextGreen", disabled: !canConvert)
            let convertHandwritingAction = item(.convertToHandwriting, "In Handschrift umwandeln",
                                                "G31ConvertHandwritingGreen", disabled: !canConvertHandwriting)
            let specific = UIMenu(options: .displayInline, children: [
                item(.convertTableToLines, "In Linien umwandeln", "circle.dotted", disabled: !canConvertLines),
                item(.lineStartArrow, "Linienanfang", "arrow.left.to.line", disabled: !canArrows),
                item(.lineEndArrow, "Linienende", "arrow.right.to.line", disabled: !canArrows),
                item(.fold, "Einklappen", "NoteFold", disabled: !canFold),
                item(.unfold, "Ausklappen", "NoteUnfold", disabled: !canUnfold),
                item(.cropImage, "Bild zuschneiden", "crop", disabled: !canCrop),
                item(.lockImages, "Sperren", "lock.fill", disabled: !canLock),
                item(.resize, "Größe anpassen", "square.dashed.inset.filled", disabled: !canResize),
                item(.pointsMode, "Punkte verschieben", "circle.dotted", disabled: !canPoints),
                item(.recolor, "Farbe ändern", "paintpalette", disabled: !canRecolor),
                item(.strokeSettings, "Stiftdicke anpassen", "lineweight", disabled: !canStroke)
            ])
            let leading = UIMenu(options: .displayInline, children: [
                item(.cut, "Ausschneiden", "scissors"),
                item(.front, "Nach vorne", "square.3.layers.3d.top.filled"),
                item(.back, "Nach hinten", "square.3.layers.3d.bottom.filled")])
            let rest = UIMenu(options: .displayInline, children: [
                item(.copy, "Kopieren", "doc.on.doc"),
                item(.duplicate, "Duplizieren", "square.on.square"),
                item(.paste, "Einsetzen", "doc.on.clipboard", disabled: clipboard.isEmpty),
                item(.screenshot, "Bildschirmfoto", "camera.viewfinder"),
                item(.delete, "Löschen", "trash", destructive: true)])
            var menuChildren: [UIMenuElement] = [convertAction, convertHandwritingAction]
            menuChildren.append(contentsOf: [textGroup, specific, leading, rest])
            return UIMenu(children: menuChildren)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        if !selectedIDs.isEmpty { return selectionActionsMenu() }
        let paste = UIAction(title: "Einsetzen", image: UIImage(systemName: "doc.on.clipboard"),
                             attributes: clipboard.isEmpty ? [.disabled] : []) { [weak self] _ in
            guard let self, !self.clipboard.isEmpty else { return }
            self.pasteMenuVisible = false
            self.select(.lasso)
            self.performSelectionAction(.paste)
        }
        return UIMenu(children: [paste])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             willDismissMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        pasteMenuVisible = false
        selectionMenuRequested = false
    }

    var toolRowViews: [UIView] {
        var views: [UIView] = [lassoButton, penButton, eraserButton]
        views.append(contentsOf: preparedButtons.map { $0.1 })
        views.append(contentsOf: bar2UtilityButtons.map { $0.1 })
        views.append(normalOverflowButton)
        views.append(accessoryOverflowButton)
        views.append(contentsOf: [lassoHoverFrame, penHoverFrame, eraserHoverFrame])
        views.append(contentsOf: preparedHoverFrames)
        views.append(contentsOf: bar2UtilityHoverFrames)
        views.append(contentsOf: [
            lassoDivider, rightToolsDivider, lassoChevron, laserChevron,
            zoomViewSelectedTile, rulerSelectedTile, timerSelectedTile
        ])
        return views
    }

    func captureToolRow(presentation: Bool = true) -> [CGRect] {
        toolRowViews.map { view in
            presentation ? (view.layer.presentation()?.frame ?? view.frame) : view.frame
        }
    }

    func animateToolRow(from old: [CGRect], to target: [CGRect]) {
        let views = toolRowViews
        guard views.count == old.count && old.count == target.count else { return }
        toolRowEpoch += 1
        let epoch = toolRowEpoch
        animatingToolRow = true
        UIView.performWithoutAnimation {
            for (view, frame) in zip(views, old) {
                view.layer.removeAllAnimations()
                view.frame = frame
            }
        }
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            for (view, frame) in zip(views, target) { view.frame = frame }
        } completion: { _ in
            guard self.toolRowEpoch == epoch else { return }
            self.animatingToolRow = false
            if !self.animatingSelectedTile { self.syncToolChevrons() }
            self.setNeedsLayout()
        }
    }

    func syncToolChevrons() {
        let showLasso = preparedTool == nil && tool == .lasso
        let showLaser = preparedTool == .laser
        lassoChevron.isHidden = !showLasso
        lassoChevron.alpha = showLasso ? 1 : 0
        lassoChevron.transform = .identity
        laserChevron.isHidden = !showLaser
        laserChevron.alpha = showLaser ? 1 : 0
        laserChevron.transform = .identity
    }

    func updateSelectedTilePress() {
        // Tool selection is morphing locally; don't let the incoming button's
        // UIKit highlight restart an animation on the shared white tile.
        if animatingSelectedTile || animatingReadOnlyMode { return }
        // V96 (#1): When Read-Only mode is active, animate the shared white pill
        // together with bar2Left[3] so the whole button shrinks and bounces back.
        let isPressed: Bool
        if isReadOnlyMode {
            isPressed = bar2Left[3].isHighlighted
        } else {
            let selectedButton = preparedTool.flatMap { kind in
                preparedButtons.first(where: { $0.0 == kind })?.1
            } ?? (tool == .eraser ? eraserButton : tool == .lasso ? lassoButton : penButton)
            isPressed = selectedButton.isHighlighted
        }
        let transform = isPressed
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectedTile.transform = transform
        }
    }

    func updateSidebarTilePress() {
        guard isSidebarOpen else {
            sidebarSelectedTile.transform = .identity
            return
        }
        let transform = bar2Left[0].isHighlighted
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.sidebarSelectedTile.transform = transform
        }
    }

    func updateAddPageTilePress() {
        guard penPanel is AddPagePopoverViewController, !addPageOpenedFromSidebar else {
            addPageSelectedTile.transform = .identity
            return
        }
        let transform = bar2Right[0].isHighlighted
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.addPageSelectedTile.transform = transform
        }
    }

    func updateMoreTilePress() {
        guard penPanel is MorePopoverViewController else {
            moreSelectedTile.transform = .identity
            return
        }
        let transform = bar2Right[2].isHighlighted
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.moreSelectedTile.transform = transform
        }
    }

    /// V104 (#15): Universal reliable dismissal of ALL open popovers, sheets, and flyout menus
    /// whenever another control, utility, tool, or outside canvas point is activated.
    func dismissAllOpenPopovers(animated: Bool = true, restorePreparedTool: Bool = false) {
        outsidePopoverPendingOpenerTouches.removeAll()
        if penPanel != nil { closePenPanel(animated: animated) }
        // V158 (P6): if the host tore down a classic hosted settings window,
        // keep the overlay's toggle state in sync (no callback — it is
        // already closed; a stale tracker would make the next row tap a
        // silent no-op).
        moreTemplatesOverlay?.hostedSettingsPanelClosedExternally()
        if openPopover != nil { closePopover(animated: animated) }
        if preparedPanelKind != nil { closePreparedPanel(restoreTool: restorePreparedTool) }
        if arrowheadBarPopover != nil { closeArrowheadBar(animated: animated) }
        if isSidebarOpen && sidebarPresentedAsSheet { setSidebarOpen(false, animated: animated) }
        activeSelectionSubmenuView?.removeFromSuperview()
        activeSelectionSubmenuView = nil
    }

    func updateShareTilePress() {
        guard penPanel is SharePopoverViewController else {
            shareSelectedTile.transform = .identity
            return
        }
        let transform = bar2Right[1].isHighlighted
            ? CGAffineTransform(scaleX: 0.91, y: 0.91) : .identity
        UIView.animate(withDuration: 0.14, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.shareSelectedTile.transform = transform
        }
    }

    func toggleSharePopover() {
        if penPanel is SharePopoverViewController {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        let panel = SharePopoverViewController(
            currentPageNumber: activePageIndex + 1,
            totalPages: pages.count
        )
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onExportCurrentPage = { [weak self] _ in
            self?.presentExportModalOverlay()
        }
        panel.onExportAllPages = { [weak self] _ in
            self?.presentExportModalOverlay()
        }
        showPenPanel(panel, from: bar2Right[1], forSelection: false, forBar2Anchor: true)
    }

    /// V104 (#8/#9) / V105 (#20): Updates Bar 2 left & right B01 icons AND white square selection
    /// tiles for Sidebar, Read-Only, Add Page (`B01AddPageColor`), Share, and More (`B01MoreColor`)!
    func updateBar2NavIcons() {
        let addPageOpen = (penPanel is AddPagePopoverViewController) && !addPageOpenedFromSidebar
        let shareOpen = (penPanel is SharePopoverViewController)
        let moreOpen = (penPanel is MorePopoverViewController)
        let sidebarName = isSidebarOpen ? "B01SidebarColor" : "B01SidebarBlack"
        let readOnlyName = isReadOnlyMode ? "B01ReadModeColor" : "B01ReadModeBlack"
        let addPageName = addPageOpen ? "B01AddPageColor" : "B01AddPageBlack"
        let moreName = moreOpen ? "B01MoreColor" : "B01MoreBlack"
        bar2Left[0].setArtwork(UIImage(named: sidebarName, in: .module, compatibleWith: nil))
        bar2Left[1].setArtwork(UIImage(named: "B01SearchBlack", in: .module, compatibleWith: nil))
        bar2Left[2].setArtwork(UIImage(named: "B01WorldBlack", in: .module, compatibleWith: nil))
        bar2Left[3].setArtwork(UIImage(named: readOnlyName, in: .module, compatibleWith: nil))
        bar2Right[0].setArtwork(UIImage(named: addPageName, in: .module, compatibleWith: nil))
        bar2Right[1].setArtwork(UIImage(named: "B01ShareBlack", in: .module, compatibleWith: nil))
        bar2Right[2].setArtwork(UIImage(named: moreName, in: .module, compatibleWith: nil))

        bar2Right[0].suppressHoverHalo = addPageOpen
        bar2Right[1].suppressHoverHalo = shareOpen
        bar2Right[2].suppressHoverHalo = moreOpen
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.addPageSelectedTile.alpha = addPageOpen ? 1 : 0
            self.shareSelectedTile.alpha = shareOpen ? 1 : 0
            self.moreSelectedTile.alpha = moreOpen ? 1 : 0
            if !addPageOpen { self.addPageSelectedTile.transform = .identity }
            if !shareOpen { self.shareSelectedTile.transform = .identity }
            if !moreOpen { self.moreSelectedTile.transform = .identity }
        }
    }

    func toggleAddPagePopover() {
        if penPanel is AddPagePopoverViewController {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        addPageOpenedFromSidebar = false
        let panel = AddPagePopoverViewController(
            currentTemplate: page.template,
            showsPositionControl: true,
            hasCopiedNotebookPage: hasActiveCopiedPage())
        panel.onActivation = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onInsertTemplate = { [weak self] descriptor, position in
            guard let self else { return }
            PageTemplateStore.shared.recordUsed(descriptor)
            self.insertNewPages([NotebookPage(strokes: [], template: descriptor)], at: position)
        }
        panel.onOpenMoreTemplates = { [weak self] position in
            self?.presentMoreTemplatesOverlay(changeCurrentPage: false, insertPosition: position)
        }
        panel.onImportSource = { [weak self] source, position in
            self?.startPageImport(source: source, position: position)
        }
        showPenPanel(panel, from: bar2Right[0], forSelection: false, forBar2Anchor: true)
    }

    func presentAddPagePopoverFromSidebarEndTile(_ sourceView: UIView) {
        if penPanel is AddPagePopoverViewController {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        addPageOpenedFromSidebar = true
        let panel = AddPagePopoverViewController(
            currentTemplate: page.template,
            showsPositionControl: false,
            hasCopiedNotebookPage: hasActiveCopiedPage())
        panel.onActivation = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onInsertTemplate = { [weak self] descriptor, _ in
            guard let self else { return }
            PageTemplateStore.shared.recordUsed(descriptor)
            self.insertNewPages([NotebookPage(strokes: [], template: descriptor)], at: .lastPage)
        }
        panel.onOpenMoreTemplates = { [weak self] _ in
            self?.presentMoreTemplatesOverlay(changeCurrentPage: false, insertPosition: .lastPage)
        }
        panel.onImportSource = { [weak self] source, _ in
            self?.startPageImport(source: source, position: .lastPage)
        }
        let edge: DockEdge? = (sidebarPresentedAsWindow || sidebarPresentedAsSheet) ? nil : .left
        showPenPanel(panel, from: sourceView, forSelection: false, forBar2Anchor: false, preferredEdge: edge)
    }

    func presentMoreTemplatesOverlay(changeCurrentPage: Bool,
                                             insertPosition: PageInsertPosition = .afterCurrent) {
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        moreTemplatesOverlay?.removeFromSuperview()
        let overlay = MoreTemplatesOverlayView(initialTemplate: page.template)
        overlay.hostViewController = hostViewController ?? window?.rootViewController
        overlay.onRequestImportTemplate = { [weak self] source, categoryID in
            self?.startCustomTemplateImport(source: source, categoryID: categoryID)
        }
        // V159 (P6): Größe / Ausrichtung / Dicke are the EXISTING classic
        // windows (`TemplateSettingsWindow`, non-hosted) presented right
        // inside the overlay — the user asked to simply DUPLICATE what is
        // already nearby instead of re-hosting them in the pen bubble. The
        // V158 hosted-panel wiring is gone; no closures to keep in sync.
        overlay.onConfirm = { [weak self] descriptor in
            guard let self else { return }
            self.moreTemplatesOverlay = nil
            PageTemplateStore.shared.recordUsed(descriptor)
            if changeCurrentPage {
                // V116 (#11): Changing the paper size of a page that already has content
                // re-lays-out everything, so confirm once and then scale like a sticky note.
                let old = self.page.template
                let sizeChanged = abs(old.effectiveWidthMM - descriptor.effectiveWidthMM) > 0.5 ||
                    abs(old.effectiveHeightMM - descriptor.effectiveHeightMM) > 0.5
                if sizeChanged && !self.page.strokes.isEmpty {
                    let alert = UIAlertController(
                        title: "Seitengröße ändern?",
                        message: "Inhalte könnten danach nicht mehr wie gewünscht angeordnet sein. Alles wird proportional von oben links mitskaliert.",
                        preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel) { _ in
                        self.moreTemplatesOverlay = nil
                    })
                    alert.addAction(UIAlertAction(title: "Weiter", style: .default) { _ in
                        self.applyTemplateToActivePage(descriptor, scaleExistingContent: true)
                    })
                    (self.hostViewController ?? self.window?.rootViewController)?.present(alert, animated: true)
                } else {
                    self.applyTemplateToActivePage(descriptor, scaleExistingContent: sizeChanged)
                }
            } else {
                self.insertNewPages([NotebookPage(strokes: [], template: descriptor)], at: insertPosition)
            }
        }
        overlay.onDismiss = { [weak self] in
            self?.moreTemplatesOverlay = nil
        }
        moreTemplatesOverlay = overlay
        overlay.presentAnimated(in: self)
    }

    func startCustomTemplateImport(source: AddPageImportSource, categoryID: String) {
        guard let host = hostViewController ?? window?.rootViewController else { return }
        pendingCustomTemplateImportCategoryID = categoryID
        switch source {
        case .photoLibrary:
            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            picker.presentationController?.delegate = self
            picker.modalPresentationStyle = .popover
            picker.preferredContentSize = CGSize(width: 390, height: 520)
            if let pop = picker.popoverPresentationController {
                pop.sourceView = self
                pop.sourceRect = CGRect(x: bounds.midX - 20, y: bounds.midY - 20, width: 40, height: 40)
                pop.permittedArrowDirections = [.any]
            }
            host.present(picker, animated: true)
        case .importFile:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .image], asCopy: true)
            picker.allowsMultipleSelection = false
            picker.delegate = self
            picker.presentationController?.delegate = self
            host.present(picker, animated: true)
        case .takePhoto, .scanDocuments, .pasteboard:
            pendingCustomTemplateImportCategoryID = nil
        }
    }

    /// V116 (#11): Template change. When the paper size changes, existing content is
    /// scaled uniformly and stays anchored to the page's top-left corner — exactly like
    /// resizing a sticky note. Normalized positions are preserved, so the ratio to the
    /// left/top edge never changes; pen widths scale with the sheet.
    func applyTemplateToActivePage(_ descriptor: PageTemplateDescriptor,
                                          scaleExistingContent: Bool = false) {
        guard pages.indices.contains(activePageIndex) else { return }
        cancelActiveScrollAnimationsForDocumentMutation()
        let oldTemplate = pages[activePageIndex].template
        var contentScaled = false
        if scaleExistingContent {
            let oldW = max(10, oldTemplate.effectiveWidthMM)
            let oldH = max(10, oldTemplate.effectiveHeightMM)
            let newW = max(10, descriptor.effectiveWidthMM)
            let newH = max(10, descriptor.effectiveHeightMM)
            let uniform = min(newW / oldW, newH / oldH)
            if abs(uniform - 1) > 0.002 {
                contentScaled = true
                pages[activePageIndex].strokes = pages[activePageIndex].strokes.map { stroke in
                    var scaled = stroke
                    scaled.appearance.widthMM = max(0.1, min(30, stroke.appearance.widthMM * uniform))
                    // Text/image/table geometry is normalized: keep it anchored top-left.
                    if stroke.isText, var data = stroke.textData {
                        data.formatting.fontSize = max(6, Int((Double(data.formatting.fontSize) * Double(uniform)).rounded()))
                        scaled.textData = data
                    }
                    return scaled
                }
            }
        }
        pages[activePageIndex].template = descriptor
        pageRevisions[activePageIndex] &+= 1
        documentTemplateVersion &+= 1
        pageRenderCache.invalidate(pageIndex: activePageIndex)
        zoomBakedPageCache.removeValue(forKey: activePageIndex)
        InkGeometry.setPage(descriptor)
        activePaperTemplateView.template = descriptor
        let newActiveSize = displaySize(for: descriptor)
        if newActiveSize.width > 1 {
            pageSize = newActiveSize
        }
        activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
        recomputePanForActivePage()
        syncFingerScrollViewGeometry()
        if contentScaled {
            pencilKitModelRevision &+= 1
            rebuildStrokeIndex()
            inkLayerCount = page.strokes.count
            if pencilKitProjection.superview != nil {
                pencilKitProjection.setCommitted(
                    displayedPencilKitStrokes(),
                    revision: pencilKitModelRevision,
                    force: true,
                    allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
            }
        }
        if isMetalEngineActive {
            metalPageScene.setCommittedStrokes(page.strokes, aspect: descriptor.aspectRatio)
            renderMetalCanvases(syncWithTransaction: true)
        }
        updatePencilKitSurfaceGeometry()
        updateVisiblePassivePages(forceRefresh: true)
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            refreshZoomViewSlice(immediate: true)
        }
        refreshPagesSidebar()
    }

    /// V108 (#12) / V109 (#12): Syncs live page thumbnails & active-page highlight inside `PagesSidebarView`.
    func refreshPagesSidebar(scrollToActive: Bool = false) {
        guard isSidebarOpen || !pagesSidebar.isHidden else { return }
        pagesSidebar.hostViewController = window?.rootViewController
        pagesSidebar.update(
            pages: pages,
            revisions: pageRevisions,
            activeIndex: activePageIndex,
            scrollToActive: scrollToActive)
    }

    func clonedPageCopy(from source: NotebookPage) -> NotebookPage {
        var idMap: [UUID: UUID] = [:]
        for s in source.strokes { idMap[s.id] = UUID() }
        let clonedStrokes: [InkStroke] = source.strokes.map { s in
            var copy = s
            copy.id = idMap[s.id] ?? UUID()
            copy.noteParent = s.noteParent.flatMap { idMap[$0] ?? $0 }
            return copy
        }
        PencilKitProjectionView.seedTranslatedStrokes(
            Array(zip(source.strokes, clonedStrokes)),
            dx: 0, dy: 0, aspect: source.template.aspectRatio)
        return NotebookPage(strokes: clonedStrokes, template: source.template, isBookmarked: false)
    }

    func hasActiveCopiedPage() -> Bool {
        guard !copiedPages.isEmpty else { return false }
        if UIPasteboard.general.changeCount != copiedPagePasteboardGen {
            copiedPages.removeAll()
            copiedPagePasteboardGen = -1
            return false
        }
        return true
    }

    func copyPage(at index: Int) {
        guard pages.indices.contains(index) else { return }
        copiedPages = [clonedPageCopy(from: pages[index])]
        UIPasteboard.general.setItems([[Self.copiedPagePasteboardType: Data([1])]], options: [:])
        copiedPagePasteboardGen = UIPasteboard.general.changeCount
        showNotice("✓  Kopiert")
    }

    func pastePage(relativeTo index: Int, position: PageInsertPosition) {
        guard pages.indices.contains(index) else { return }
        if index != activePageIndex {
            switchActivePage(to: index, scrollToVisible: false)
        }
        if hasActiveCopiedPage(), !copiedPages.isEmpty {
            insertNewPages(copiedPages.map { clonedPageCopy(from: $0) }, at: position)
        } else {
            importPagesFromClipboard(at: position)
        }
    }

    /// V108 (#12): Duplicates page at `index` (cloning every stroke/object with fresh UUIDs and
    /// preserving sticky note parent links) directly after `index`.
    func duplicatePage(at index: Int) {
        guard pages.indices.contains(index) else { return }
        let cloned = clonedPageCopy(from: pages[index])
        if index != activePageIndex {
            switchActivePage(to: index, scrollToVisible: false)
        }
        insertNewPages([cloned], at: .afterCurrent)
    }

    @discardableResult
    func toggleBookmark(at index: Int) -> Bool {
        guard pages.indices.contains(index) else { return false }
        pages[index].isBookmarked.toggle()
        refreshPagesSidebar(scrollToActive: false)
        return pages[index].isBookmarked
    }

    /// V108 (#12) / V109 (#12): Undoably deletes page at `index` (when at least 2 pages exist),
    /// pushes a full-page restoration entry onto `undoStack`, updates scroll geometry, and activates
    /// the adjacent page smoothly.
    func deletePage(at index: Int) {
        guard pages.count > 1, pages.indices.contains(index) else { return }
        cancelActiveScrollAnimationsForDocumentMutation()
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }

        let oldDeletedScreen = screenFrame(forPage: index)
        let oldOffset = fingerScrollView.contentOffset
        let deletedCrop = oldDeletedScreen.intersection(canvasRect)
        let aboveRect = CGRect(
            x: canvasRect.minX,
            y: canvasRect.minY,
            width: canvasRect.width,
            height: max(0, min(canvasRect.maxY, oldDeletedScreen.minY) - canvasRect.minY))
        let canCapture = canvasRect.width > 1 && canvasRect.height > 1 && window != nil
        let aboveSnap: UIView? = (canCapture && aboveRect.height > 1)
            ? resizableSnapshotView(from: aboveRect, afterScreenUpdates: false, withCapInsets: .zero)
            : nil
        let deletedSnap: UIView? = (canCapture && !deletedCrop.isNull && deletedCrop.width > 1 && deletedCrop.height > 1)
            ? resizableSnapshotView(from: deletedCrop, afterScreenUpdates: false, withCapInsets: .zero)
            : nil
        let pageGapScreen = documentLayout.pageGap * zoom

        let removedPage = pages[index]
        let removedRev = pageRevisions[index]
        let preDeleteVisible = mostVisiblePageIndex()
        let preDeleteVisibleID = pages.indices.contains(preDeleteVisible) ? pages[preDeleteVisible].id : nil
        let preDeleteAnchorLocalY = (basePageWidth > 0 && canvasRect.width > 0 && pages.indices.contains(preDeleteVisible))
            ? documentLayout.localRect(forPage: preDeleteVisible).minY : 0
        let preDeleteZoomPageID = (isZoomViewActive && pages.indices.contains(zoomPrimaryPageIndex()))
            ? pages[zoomPrimaryPageIndex()].id : nil
        pages.remove(at: index)
        pageRevisions.remove(at: index)
        redoStack.removeAll()
        for i in undoStack.indices where undoStack[i].pageIndex > index {
            undoStack[i].pageIndex -= 1
        }
        undoStack.append(HistoryEntry(
            pageIndex: index,
            before: [],
            after: [],
            deletedPages: [(index: index, page: removedPage, revision: removedRev)],
            previousActivePageIndex: preDeleteVisible))
        if undoStack.count > 30 { undoStack.removeFirst() }

        pageRenderCache.invalidateAll()
        zoomBakedPageCache.removeAll()
        pagesSidebar.invalidateAllThumbnails()
        for (_, slot) in passivePageSlots {
            slot.prepareForReuse()
            slot.isHidden = true
            recycledPassiveSlots.append(slot)
        }
        passivePageSlots.removeAll()

        let survivedIdx = preDeleteVisibleID.flatMap { id in pages.firstIndex(where: { $0.id == id }) }
        let nextActive = survivedIdx ?? min(pages.count - 1, max(0, index < activePageIndex ? activePageIndex - 1 : activePageIndex))
        activePageIndex = nextActive
        lastDocumentPageCount = pages.count
        documentTemplateVersion &+= 1

        let newTemplate = pages[activePageIndex].template
        InkGeometry.setPage(newTemplate)
        activePaperTemplateView.template = newTemplate
        let newActiveSize = displaySize(for: newTemplate)
        if newActiveSize.width > 1 { pageSize = newActiveSize }
        activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)

        let layout = documentLayout
        let docSize = layout.contentSize
        let z = min(max(effectiveMinimumZoom, zoom), effectiveMaximumZoom)
        let desiredOffset: CGPoint
        if let survivedIdx {
            let shiftY = (layout.localRect(forPage: survivedIdx).minY - preDeleteAnchorLocalY) * z
            desiredOffset = CGPoint(x: oldOffset.x, y: oldOffset.y + shiftY)
        } else {
            desiredOffset = oldOffset
        }
        let insets = restingFingerScrollViewInsets(for: z, verticalOffset: desiredOffset.y)
        let clampedOffset = clampedFingerOffset(desiredOffset, for: insets, zoomScale: z)
        pan = CGPoint(
            x: docSize.width * z * 0.5 - (canvasRect.width * 0.5 + clampedOffset.x),
            y: docSize.height * z * 0.5 - (canvasRect.height * 0.5 + clampedOffset.y))
        gesturePan = pan
        syncFingerScrollViewGeometry()

        pencilKitModelRevision &+= 1
        rebuildStrokeIndex()
        inkLayerCount = page.strokes.count
        pencilKitProjection.setCommitted(
            displayedPencilKitStrokes(),
            revision: pencilKitModelRevision,
            force: true,
            allowsHighResolutionRefresh: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        if isMetalEngineActive {
            metalPageScene.pageTemplate = newTemplate
            metalPageScene.setCommittedStrokes(page.strokes, aspect: newTemplate.aspectRatio)
            renderMetalCanvases(syncWithTransaction: true)
        }
        updatePencilKitSurfaceGeometry()
        updateVisiblePassivePages(forceRefresh: true)
        updateHistoryButtons()
        updateHoverCursor()
        if isZoomViewActive {
            if let zId = preDeleteZoomPageID, pages.contains(where: { $0.id == zId }) {
                // Keep zoom rect anchored on its surviving page.
            } else {
                moveZoomRectToPage(at: activePageIndex)
            }
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar(scrollToActive: false)

        guard survivedIdx == nil else {
            deletedSnap?.removeFromSuperview()
            aboveSnap?.removeFromSuperview()
            return
        }

        let offsetDeltaY = oldOffset.y - clampedOffset.y
        let placeSnapBelowAnchor: (UIView) -> Void = { v in
            self.insertSubview(v, belowSubview: self.barContainer)
            if self.isSidebarOpen && !self.sidebarPresentedAsSheet && !self.sidebarPresentedAsWindow &&
                self.pagesSidebar.superview === self {
                self.insertSubview(v, belowSubview: self.pagesSidebar)
            }
        }
        if let deletedSnap {
            deletedSnap.frame = deletedCrop
            deletedSnap.isUserInteractionEnabled = false
            placeSnapBelowAnchor(deletedSnap)
        }
        let useStaticAbove = aboveSnap != nil && abs(offsetDeltaY) < 2.0
        if useStaticAbove, let aboveSnap {
            aboveSnap.frame = aboveRect
            aboveSnap.isUserInteractionEnabled = false
            placeSnapBelowAnchor(aboveSnap)
        }
        let incomingViews: [UIView] = isMetalEngineActive
            ? [fingerScrollView, metalCanvasView]
            : [fingerScrollView]
        let slideDy: CGFloat = useStaticAbove
            ? (oldDeletedScreen.height + pageGapScreen)
            : -offsetDeltaY
        for v in incomingViews {
            v.transform = CGAffineTransform(translationX: 0, y: slideDy)
        }
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.12,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            deletedSnap?.alpha = 0
            deletedSnap?.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            for v in incomingViews {
                v.transform = .identity
            }
        } completion: { _ in
            deletedSnap?.removeFromSuperview()
            aboveSnap?.removeFromSuperview()
        }
    }

    /// V108 (#12): Reorders a page from `sourceIndex` to `destinationIndex` (sidebar drag & drop),
    /// remapping `activePageIndex` and undo/redo page indices seamlessly.
    func movePage(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              pages.indices.contains(sourceIndex),
              pages.indices.contains(destinationIndex) else { return }
        cancelActiveScrollAnimationsForDocumentMutation()
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }

        let movedPage = pages.remove(at: sourceIndex)
        let movedRev = pageRevisions.remove(at: sourceIndex)
        pages.insert(movedPage, at: destinationIndex)
        pageRevisions.insert(movedRev, at: destinationIndex)

        func remap(_ idx: Int) -> Int {
            if idx == sourceIndex { return destinationIndex }
            if sourceIndex < destinationIndex {
                return (idx > sourceIndex && idx <= destinationIndex) ? (idx - 1) : idx
            } else {
                return (idx >= destinationIndex && idx < sourceIndex) ? (idx + 1) : idx
            }
        }
        activePageIndex = remap(activePageIndex)
        for i in undoStack.indices { undoStack[i].pageIndex = remap(undoStack[i].pageIndex) }
        for i in redoStack.indices { redoStack[i].pageIndex = remap(redoStack[i].pageIndex) }

        pageRenderCache.invalidateAll()
        zoomBakedPageCache.removeAll()
        pagesSidebar.invalidateAllThumbnails()
        for (_, slot) in passivePageSlots {
            slot.prepareForReuse()
            slot.isHidden = true
            recycledPassiveSlots.append(slot)
        }
        passivePageSlots.removeAll()

        documentTemplateVersion &+= 1
        syncFingerScrollViewGeometry()
        // V173: Sync activePageIndex to the page actually visible in the main canvas after reorder
        // so the sidebar's active green border and page numbers match what is on screen!
        let visibleIdx = mostVisiblePageIndex()
        if pages.indices.contains(visibleIdx) && visibleIdx != activePageIndex {
            activePageIndex = visibleIdx
            let tpl = pages[activePageIndex].template
            InkGeometry.setPage(tpl)
            activePaperTemplateView.template = tpl
            let sz = displaySize(for: tpl)
            if sz.width > 1 { pageSize = sz }
            activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
            pencilKitModelRevision &+= 1
            rebuildStrokeIndex()
            inkLayerCount = page.strokes.count
            pencilKitProjection.setCommitted(
                displayedPencilKitStrokes(),
                revision: pencilKitModelRevision,
                force: true,
                allowsHighResolutionRefresh: true)
            pencilKitProjectionRevision = pencilKitModelRevision
            if isMetalEngineActive {
                metalPageScene.pageTemplate = tpl
                metalPageScene.setCommittedStrokes(page.strokes, aspect: tpl.aspectRatio)
                renderMetalCanvases(syncWithTransaction: true)
            }
            updatePencilKitSurfaceGeometry()
        }
        updateVisiblePassivePages(forceRefresh: true)
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar(scrollToActive: false)
    }

    func startPageImport(source: AddPageImportSource, position: PageInsertPosition) {
        guard let host = hostViewController ?? window?.rootViewController else { return }
        pendingPageImport = (source, position)
        switch source {
        case .photoLibrary:
            // V106 (#17) / V107 (#10): Present official Apple PHPickerViewController as a popover
            // anchored directly to the Add Page button — strictly max 1 image added!
            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            picker.presentationController?.delegate = self
            picker.modalPresentationStyle = .popover
            picker.preferredContentSize = CGSize(width: 390, height: 520)
            if let pop = picker.popoverPresentationController {
                let anchorBtn = bar2Right[0]
                pop.sourceView = self
                pop.sourceRect = anchorBtn.convert(anchorBtn.bounds, to: self)
                pop.permittedArrowDirections = [.up, .any]
            }
            host.present(picker, animated: true)
        case .takePhoto:
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                pendingPageImport = nil
                showNotice("Kamera auf diesem Gerät nicht verfügbar")
                return
            }
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            picker.presentationController?.delegate = self
            host.present(picker, animated: true)
        case .scanDocuments:
            guard VNDocumentCameraViewController.isSupported else {
                pendingPageImport = nil
                showNotice("Dokumentenscanner auf diesem Gerät nicht verfügbar")
                return
            }
            let scanner = VNDocumentCameraViewController()
            scanner.delegate = self
            host.present(scanner, animated: true)
        case .importFile:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .image], asCopy: true)
            picker.allowsMultipleSelection = false
            picker.delegate = self
            picker.presentationController?.delegate = self
            host.present(picker, animated: true)
        case .pasteboard:
            pendingPageImport = nil
            importPagesFromClipboard(at: position)
        }
    }

    func importPagesFromClipboard(at position: PageInsertPosition) {
        if hasActiveCopiedPage(), !copiedPages.isEmpty {
            insertNewPages(copiedPages.map { clonedPageCopy(from: $0) }, at: position)
            return
        }
        let pb = UIPasteboard.general
        var pagesToInsert: [NotebookPage] = []
        for item in pb.items {
            if Self.clipboardItemHasVideo(item) || Self.clipboardItemHasGIF(item) { continue }
            if let pdfData = item[UTType.pdf.identifier] as? Data {
                let pdfPages = loadImportedPDFPages(fromData: pdfData)
                if !pdfPages.isEmpty {
                    pagesToInsert.append(contentsOf: pdfPages)
                    continue
                }
            }
            if let pdfURL = item[UTType.pdf.identifier] as? URL, pdfURL.isFileURL {
                let pdfPages = loadImportedPDFPages(from: pdfURL)
                if !pdfPages.isEmpty {
                    pagesToInsert.append(contentsOf: pdfPages)
                    continue
                }
            }
            if let img = Self.extractStaticImage(from: item) {
                pagesToInsert.append(NotebookPage(strokes: [], template: .importedImage(from: img)))
            }
        }
        if pagesToInsert.isEmpty,
           pb.items.allSatisfy({ !Self.clipboardItemHasVideo($0) && !Self.clipboardItemHasGIF($0) }),
           let fallbackImage = pb.image {
            pagesToInsert.append(NotebookPage(strokes: [], template: .importedImage(from: fallbackImage)))
        }
        guard !pagesToInsert.isEmpty else {
            showNotice("Keine unterstützte Grafik oder PDF in der Zwischenablage")
            return
        }
        insertNewPages(pagesToInsert, at: position)
    }

    func loadImportedPDFPages(fromData data: Data) -> [NotebookPage] {
        guard let provider = CGDataProvider(data: data as CFData),
              let doc = CGPDFDocument(provider), doc.numberOfPages > 0 else { return [] }
        return renderPDFDocumentPages(doc)
    }

    /// Renders every page of a PDF URL into exact-aspect imported page descriptors.
    func loadImportedPDFPages(from url: URL) -> [NotebookPage] {
        guard let doc = CGPDFDocument(url as CFURL), doc.numberOfPages > 0 else { return [] }
        return renderPDFDocumentPages(doc)
    }

    func renderPDFDocumentPages(_ doc: CGPDFDocument) -> [NotebookPage] {
        var result: [NotebookPage] = []
        result.reserveCapacity(doc.numberOfPages)
        for p in 1...doc.numberOfPages {
            guard let pdfPage = doc.page(at: p) else { continue }
            var box = pdfPage.getBoxRect(.mediaBox)
            let rot = ((pdfPage.rotationAngle % 360) + 360) % 360
            if rot == 90 || rot == 270 {
                box = CGRect(x: 0, y: 0, width: box.height, height: box.width)
            }
            guard box.width > 1, box.height > 1 else { continue }
            let maxSide: CGFloat = 2048
            let scale = min(2.4, maxSide / max(box.width, box.height))
            let pxSize = CGSize(width: max(64, ceil(box.width * scale)),
                                height: max(64, ceil(box.height * scale)))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let rendered = UIGraphicsImageRenderer(size: pxSize, format: format).image { ctx in
                let cg = ctx.cgContext
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(CGRect(origin: .zero, size: pxSize))
                cg.translateBy(x: 0, y: pxSize.height)
                cg.scaleBy(x: 1, y: -1)
                let drawTransform = pdfPage.getDrawingTransform(
                    .mediaBox,
                    rect: CGRect(origin: .zero, size: pxSize),
                    rotate: 0,
                    preserveAspectRatio: true)
                cg.concatenate(drawTransform)
                cg.interpolationQuality = .high
                cg.drawPDFPage(pdfPage)
            }
            let descriptor = PageTemplateDescriptor.importedPDFPage(mediaBoxPoints: box.size, image: rendered)
            result.append(NotebookPage(strokes: [], template: descriptor))
        }
        return result
    }

    func toggleSidebar() {
        if !isSidebarOpen {
            dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        }
        setSidebarOpen(!isSidebarOpen, animated: true)
    }

    func layoutSidebarSheetFrame() {
        // V104 (#7): Never overwrite bottom-sheet frame while the user is actively dragging it downward!
        if sidebarSheetBubble.isInteractivelyDraggingSheet { return }
        let pref = CGSize(width: min(380, max(280, bounds.width)),
                          height: min(440, max(260, bounds.height * 0.56)))
        let sheet = bottomSheetFrame(preferredSize: pref)
        sidebarSheetBubble.frame = sheet
        let bodyH = max(1, sheet.height - 18)
        sidebarSheetBubble.contentView.contentSize = CGSize(width: sheet.width, height: bodyH)
        sidebarSheetBubble.contentView.isScrollEnabled = false
        pagesSidebar.frame = CGRect(x: 0, y: 0, width: sheet.width, height: bodyH)
        sidebarSheetBubble.layoutIfNeeded()
        pagesSidebar.layoutIfNeeded()
    }

    func layoutPagesWindowOverlay() {
        guard let overlay = pagesWindowOverlay,
              let backdrop = pagesWindowBackdrop,
              let panel = pagesWindowPanel else { return }
        overlay.frame = bounds
        backdrop.frame = overlay.bounds
        let safeW = max(320, bounds.width - 48)
        let safeH = max(340, bounds.height - 56)
        // Square modal window ("Fenster") matching Settings / More Templates modal geometry.
        let side = min(740, max(360, min(safeW, safeH) * 0.88))
        panel.frame = CGRect(
            x: round((bounds.width - side) * 0.5),
            y: round((bounds.height - side) * 0.5),
            width: round(side),
            height: round(side))
        pagesSidebar.frame = panel.bounds
        pagesSidebar.layoutIfNeeded()
    }

    func presentPagesWindowOverlay(animated: Bool) {
        closePenPanel(animated: false)
        closePopover(animated: false)
        closePreparedPanel(restoreTool: false)
        closeArrowheadBar(animated: false)
        sidebarPresentedAsSheet = false
        sidebarSheetBubble.isHidden = true
        hideSheetBackdropIfNoSheet(animated: false)

        sidebarPresentedAsWindow = true
        pagesSidebar.isSheetPresentation = false
        pagesSidebar.isWindowPresentation = true
        pagesSidebar.isHidden = false

        let overlay = pagesWindowOverlay ?? UIView(frame: bounds)
        overlay.backgroundColor = .clear
        let backdrop = pagesWindowBackdrop ?? UIView(frame: overlay.bounds)
        // V110 (#5): Unified centered modal backdrop — dimmed, tapping outside does NOT dismiss!
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdrop.isUserInteractionEnabled = true
        if backdrop.superview !== overlay {
            overlay.addSubview(backdrop)
        }
        let panel = pagesWindowPanel ?? UIView(frame: .zero)
        panel.backgroundColor = traitCollection.userInterfaceStyle == .dark
            ? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
            : UIColor(red: 0.965, green: 0.968, blue: 0.974, alpha: 1.0)
        panel.layer.cornerRadius = 24
        panel.layer.cornerCurve = .continuous
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 26
        panel.layer.shadowOffset = CGSize(width: 0, height: 12)
        panel.clipsToBounds = false
        if panel.superview !== overlay {
            overlay.addSubview(panel)
        }

        pagesSidebar.removeFromSuperview()
        pagesSidebar.layer.cornerRadius = 24
        pagesSidebar.layer.cornerCurve = .continuous
        pagesSidebar.clipsToBounds = true
        panel.addSubview(pagesSidebar)

        pagesWindowOverlay = overlay
        pagesWindowBackdrop = backdrop
        pagesWindowPanel = panel

        if overlay.superview !== self {
            addSubview(overlay)
        }
        bringSubviewToFront(overlay)
        bringSubviewToFront(hoverOverlay)
        UIView.performWithoutAnimation {
            layoutPagesWindowOverlay()
            pagesSidebar.setNeedsLayout()
            pagesSidebar.layoutIfNeeded()
        }

        if animated {
            // V110 (#5): Unified centered modal presentation — pure opacity fade, no scale transform.
            backdrop.alpha = 0
            panel.alpha = 0
            panel.transform = .identity
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.sidebarSelectedTile.alpha = 1
                self.sidebarSelectedTile.transform = .identity
                backdrop.alpha = 1
                panel.alpha = 1
            }
        } else {
            sidebarSelectedTile.alpha = 1
            sidebarSelectedTile.transform = .identity
            backdrop.alpha = 1
            panel.alpha = 1
            panel.transform = .identity
        }
        updateFingerScrollViewTouchPolicy()
    }

    func dismissPagesWindowOverlay(animated: Bool, restoreHidden: Bool, completion: (() -> Void)? = nil) {
        guard let overlay = pagesWindowOverlay,
              let backdrop = pagesWindowBackdrop,
              let panel = pagesWindowPanel else {
            sidebarPresentedAsWindow = false
            pagesSidebar.isWindowPresentation = false
            completion?()
            return
        }
        sidebarPresentedAsWindow = false
        let finish = {
            overlay.removeFromSuperview()
            self.pagesWindowOverlay = nil
            self.pagesWindowBackdrop = nil
            self.pagesWindowPanel = nil
            self.pagesSidebar.isWindowPresentation = false
            self.pagesSidebar.layer.cornerRadius = 0
            self.pagesSidebar.clipsToBounds = false
            if self.pagesSidebar.superview !== self {
                self.pagesSidebar.removeFromSuperview()
                self.insertSubview(self.pagesSidebar, belowSubview: self.barContainer)
            }
            if restoreHidden && !self.isSidebarOpen {
                self.pagesSidebar.isHidden = true
            }
            self.updateFingerScrollViewTouchPolicy()
            completion?()
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                if restoreHidden {
                    self.sidebarSelectedTile.alpha = 0
                    self.sidebarSelectedTile.transform = .identity
                }
                backdrop.alpha = 0
                panel.alpha = 0
            } completion: { _ in finish() }
        } else {
            if restoreHidden {
                sidebarSelectedTile.alpha = 0
                sidebarSelectedTile.transform = .identity
            }
            finish()
        }
    }

    /// V109 (#12): Live switching between Sidebar (`Klein` / `Groß`) and centered 4-column Modal Window (`Fenster`).
    func handlePagesDisplayModeChange(_ mode: PagesDisplayMode) {
        guard isSidebarOpen else { return }
        if mode == .window {
            guard !sidebarPresentedAsWindow else { return }
            if pageSize.width > 0, canvasRect.width > 0 {
                lastDocumentScreenOriginBeforeLayout =
                    fingerScrollView.convert(fingerScrollContent.frame, to: self).origin
                pendingViewportShiftKind = .sidebar
            }
            presentPagesWindowOverlay(animated: true)
            setNeedsLayout()
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 0.90, initialSpringVelocity: 0.0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
            UIView.performWithoutAnimation {
                self.layoutPagesWindowOverlay()
            }
        } else if sidebarPresentedAsWindow {
            dismissPagesWindowOverlay(animated: false, restoreHidden: false) { [weak self] in
                guard let self, self.isSidebarOpen else { return }
                let asSheet = self.isSidebarBottomSheet
                if asSheet {
                    self.sidebarPresentedAsSheet = true
                    self.pagesSidebar.isSheetPresentation = true
                    self.pagesSidebar.isHidden = false
                    self.pagesSidebar.removeFromSuperview()
                    self.sidebarSheetBubble.contentView.addSubview(self.pagesSidebar)
                    self.sidebarSheetBubble.isHidden = false
                    self.sidebarSheetBubble.alpha = 1
                    self.sidebarSheetBubble.transform = .identity
                    self.sidebarSheetBubble.isUserInteractionEnabled = true
                    self.layoutSidebarSheetFrame()
                    self.showSheetBackdrop(below: self.sidebarSheetBubble, animated: true)
                } else {
                    if self.pageSize.width > 0, self.canvasRect.width > 0 {
                        self.lastDocumentScreenOriginBeforeLayout =
                            self.fingerScrollView.convert(self.fingerScrollContent.frame, to: self).origin
                        self.pendingViewportShiftKind = .sidebar
                    }
                    self.pagesSidebar.isHidden = false
                    let statusInset = self.resolvedStatusInset()
                    let paperTop = self.upperGreenBaseHeight + self.secondBarHeight + statusInset
                    let sw = self.sidebarWidth
                    self.pagesSidebar.frame = CGRect(x: -sw, y: paperTop, width: sw,
                                                     height: max(0, self.bounds.height - paperTop))
                    self.setNeedsLayout()
                    UIView.animate(withDuration: 0.26, delay: 0,
                                   usingSpringWithDamping: 0.90, initialSpringVelocity: 0.0,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        self.layoutIfNeeded()
                    }
                }
                self.pagesSidebar.centerPageCard(at: self.mostVisiblePageIndex(), animated: false)
            }
        } else if !sidebarPresentedAsSheet {
            if pageSize.width > 0, canvasRect.width > 0 {
                lastDocumentScreenOriginBeforeLayout =
                    fingerScrollView.convert(fingerScrollContent.frame, to: self).origin
                pendingViewportShiftKind = .sidebar
            }
            setNeedsLayout()
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.90, initialSpringVelocity: 0.0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
    }

    func setSidebarOpen(_ open: Bool, animated: Bool) {
        guard isSidebarOpen != open else { return }
        // Cancel any active scroll/inertia/glide BEFORE capturing mostVisiblePageIndex and
        // screen origin so opening the sidebar never triggers a delayed page jump.
        if ownedMotionLink != nil { stopOwnedMotion() }
        if ownedGlideLink != nil {
            stopOwnedGlide()
            metalCompositingNavigation = false
            if metalCanvasView.transform != .identity { setMetalCanvasTransform(.identity) }
            if !fingerScrollView.clipsToBounds { fingerScrollView.clipsToBounds = true }
            layoutMetalCanvasHost()
        }
        if fingerScrollView.isDecelerating {
            fingerScrollView.setContentOffset(fingerScrollView.contentOffset, animated: false)
        }
        if paperMotionOwnsConsumers || paperMotion.isAnimating || nativePaperMotionActive {
            cancelPaperMotionForGesture()
            nativePaperMotionActive = false
            paperMotionOwnsConsumers = false
        }
        adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
        isSidebarOpen = open
        updateBar2NavIcons()
        let asWindow = (pagesSidebar.displayMode == .window)
        let asSheet = !asWindow && isSidebarBottomSheet
        bar2Left[0].suppressHoverHalo = open
        bar2Left[0].accessibilityTraits = open ? [.button, .selected] : .button

        if open {
            pagesSidebar.hostViewController = window?.rootViewController
            let centeredIdx = mostVisiblePageIndex()
            pagesSidebar.prepareForOpen(mostVisiblePageIndex: centeredIdx)
            refreshPagesSidebar(scrollToActive: false)
            if asWindow {
                presentPagesWindowOverlay(animated: animated)
                pagesSidebar.centerPageCard(at: centeredIdx, animated: false)
                return
            }
            if asSheet {
                closePenPanel(animated: false)
                closePopover(animated: false)
                closePreparedPanel(restoreTool: false)
                closeArrowheadBar(animated: false)
                sidebarPresentedAsSheet = true
                pagesSidebar.isSheetPresentation = true
                pagesSidebar.isWindowPresentation = false
                // V116 (#9): Forced bottom sheet => presentation cannot change.
                pagesSidebar.setControlsLocked(true)
                pagesSidebar.isHidden = false
                if pagesSidebar.superview !== sidebarSheetBubble.contentView {
                    pagesSidebar.removeFromSuperview()
                    sidebarSheetBubble.contentView.addSubview(pagesSidebar)
                }
                sidebarSheetBubble.layer.removeAllAnimations()
                sidebarSheetBubble.transform = .identity
                sidebarSheetBubble.alpha = 1
                sidebarSheetBubble.isHidden = false
                sidebarSheetBubble.isUserInteractionEnabled = true
                layoutSidebarSheetFrame()
                pagesSidebar.centerPageCard(at: centeredIdx, animated: false)
                showSheetBackdrop(below: sidebarSheetBubble, animated: animated)
                if animated {
                    sidebarSheetBubble.transform = CGAffineTransform(translationX: 0,
                                                                     y: sidebarSheetBubble.frame.height + 24)
                    UIView.animate(withDuration: 0.34, delay: 0,
                                   usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        self.sidebarSelectedTile.alpha = 1
                        self.sidebarSelectedTile.transform = .identity
                        self.sidebarSheetBubble.transform = .identity
                    }
                } else {
                    sidebarSelectedTile.alpha = 1
                    sidebarSelectedTile.transform = .identity
                }
                updateFingerScrollViewTouchPolicy()
                return
            } else {
                sidebarPresentedAsSheet = false
                sidebarSheetBubble.isHidden = true
                pagesSidebar.setControlsLocked(false)
                pagesSidebar.isSheetPresentation = false
                pagesSidebar.isWindowPresentation = false
                pagesSidebar.isHidden = false
                if pagesSidebar.superview !== self {
                    pagesSidebar.removeFromSuperview()
                    insertSubview(pagesSidebar, belowSubview: barContainer)
                } else {
                    insertSubview(pagesSidebar, belowSubview: barContainer)
                }
                if squeezeRing.superview === self && !squeezeRing.isHidden {
                    bringSubviewToFront(squeezeRing)
                    bringSubviewToFront(hoverOverlay)
                }
                // Ensure initial off-screen left placement directly under Bar 2 before animating in.
                let statusInset = resolvedStatusInset()
                let paperTop = upperGreenBaseHeight + secondBarHeight + statusInset
                let sw = sidebarWidth
                if pagesSidebar.frame.width < 1 || pagesSidebar.frame.origin.x < -sw - 1 {
                    pagesSidebar.frame = CGRect(x: -sw, y: paperTop, width: sw,
                                                height: max(0, bounds.height - paperTop))
                    pagesSidebar.layoutIfNeeded()
                }
                pagesSidebar.centerPageCard(at: centeredIdx, animated: false)
            }
        } else if sidebarPresentedAsWindow {
            dismissPagesWindowOverlay(animated: animated, restoreHidden: true)
            return
        } else if sidebarPresentedAsSheet {
            sidebarPresentedAsSheet = false
            sidebarSheetBubble.isUserInteractionEnabled = false
            hideSheetBackdropIfNoSheet(animated: animated)
            let finishSheetClose = {
                guard !self.isSidebarOpen else { return }
                self.sidebarSheetBubble.isHidden = true
                self.sidebarSheetBubble.transform = .identity
                self.pagesSidebar.isHidden = true
                self.pagesSidebar.setControlsLocked(false)
                self.pagesSidebar.isSheetPresentation = false
                if self.pagesSidebar.superview !== self {
                    self.pagesSidebar.removeFromSuperview()
                    self.insertSubview(self.pagesSidebar, belowSubview: self.barContainer)
                }
                self.updateFingerScrollViewTouchPolicy()
            }
            if animated {
                let slideY = sidebarSheetBubble.frame.height + 24
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                    self.sidebarSelectedTile.alpha = 0
                    self.sidebarSelectedTile.transform = .identity
                    self.sidebarSheetBubble.transform = CGAffineTransform(translationX: 0, y: slideY)
                } completion: { _ in finishSheetClose() }
            } else {
                sidebarSelectedTile.alpha = 0
                sidebarSelectedTile.transform = .identity
                finishSheetClose()
            }
            return
        }

        // Cancel any in-flight programmatic glide before computing the pre-layout screen origin
        // so rapid sidebar toggle spam never skips `syncFingerScrollViewGeometry` or corrupts pan.
        if ownedGlideLink != nil {
            stopOwnedGlide()
            metalCompositingNavigation = false
            if metalCanvasView.transform != .identity { setMetalCanvasTransform(.identity) }
            if !fingerScrollView.clipsToBounds { fingerScrollView.clipsToBounds = true }
            layoutMetalCanvasHost()
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        }
        sidebarAnimToken &+= 1
        let animToken = sidebarAnimToken

        // V107 (#5): Capture exact screen-space document origin before sidebar animates
        // so vertical offset NEVER shifts and horizontal accommodation glides without jumping!
        if pageSize.width > 0, canvasRect.width > 0 {
            lastDocumentScreenOriginBeforeLayout =
                fingerScrollView.convert(fingerScrollContent.frame, to: self).origin
            pendingViewportShiftKind = .sidebar
        }

        if animated {
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.sidebarSelectedTile.alpha = open ? 1 : 0
                self.sidebarSelectedTile.transform = .identity
                self.setNeedsLayout()
                self.layoutIfNeeded()
            } completion: { [weak self] _ in
                guard let self, self.sidebarAnimToken == animToken else { return }
                if self.ownedGlideLink == nil {
                    self.fingerScrollView.clipsToBounds = true
                    self.layoutMetalCanvasHost()
                    self.adoptFingerScrollViewState(self.fingerScrollView,
                                                    allowsHighResolutionRefresh: true)
                }
                if !self.isSidebarOpen {
                    self.pagesSidebar.isHidden = true
                }
            }
        } else {
            sidebarSelectedTile.alpha = open ? 1 : 0
            sidebarSelectedTile.transform = .identity
            pagesSidebar.isHidden = !open
            setNeedsLayout()
            layoutIfNeeded()
            fingerScrollView.clipsToBounds = true
        }
    }

    func refreshSelection() {
        selectedTile.isHidden = false
        laserChevron.contentMode = .scaleAspectFit
        let light = UITraitCollection(userInterfaceStyle: .light)
        for (kind, button) in preparedButtons {
            let selected = kind == preparedTool
            button.setArtwork(BlattwerkArtwork.image(kind.icon, selected: selected, traits: light))
            button.backgroundColor = .clear // The same shared white tile as the main tools.
            button.isSelectedTool = selected
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        let lassoSelected = preparedTool == nil && tool == .lasso
        if !animatingSelectedTile && !animatingToolRow { syncToolChevrons() }
        setLassoIconInsets(selected: lassoSelected)
        setNeedsLayout()
        updateToolArtwork()
        for (button, isSelected) in [(lassoButton, lassoSelected),
                                     (penButton, preparedTool == nil && tool != .lasso && tool != .eraser),
                                     (eraserButton, preparedTool == nil && tool == .eraser)] {
            button.isSelectedTool = isSelected
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
        syncSqueezeRingState()
    }

    /// V102 (#12): Visual document tab path glued onto Bar 2.
    func documentTabPath(width: CGFloat, height: CGFloat,
                                 topRadius: CGFloat, bottomRadius: CGFloat) -> UIBezierPath {
        AppTheme.documentTabPath(width: width, height: height,
                                 topRadius: topRadius, bottomRadius: bottomRadius)
    }

    /// V102 (#14): Auto-centers the active Bar 2 tool button whenever Bar 2 is in compact
    /// horizontal scroll mode (including programmatic changes via Squeeze Bar or element taps).
    func scrollBar2ToActiveTool(animated: Bool) {
        guard isBar2CompactScroll, bar2ScrollView.isScrollEnabled,
              bar2ScrollView.bounds.width > 1 else { return }
        let targetButton: UIView = isReadOnlyMode
            ? bar2Left[3]
            : (preparedTool.flatMap { kind in
                preparedButtons.first(where: { $0.0 == kind })?.1
            } ?? (tool == .lasso ? lassoButton : tool == .eraser ? eraserButton : penButton))
        let maxOffset = max(0, bar2ScrollView.contentSize.width - bar2ScrollView.bounds.width)
        let desiredX = max(0, min(maxOffset, targetButton.frame.midX - bar2ScrollView.bounds.width * 0.5))
        if abs(bar2ScrollView.contentOffset.x - desiredX) > 1 {
            bar2ScrollView.setContentOffset(CGPoint(x: desiredX, y: 0), animated: animated)
        }
    }

    /// V104 (#5): Top Bar 3 pushes right FIRST when touching Undo/Redo, then switches into
    /// Sticky Bar 3 as soon as right-side room runs out for the active tool (switching Pen
    /// and Text earlier based on their true full horizontal widths, while keeping Eraser,
    /// Objects, Images, Forms, Notes, Laser, Tables, and Lasso thresholds unchanged).
    var isCompactStickyBar3: Bool {
        let historyRight = workspaceLeft + 12 + 2 * barHeight
        let availableRight = (bounds.width - 12) - (historyRight + 12)
        let requiredWidth: CGFloat
        if preparedTool == .text {
            requiredWidth = TextDockView.horizontalPreferredWidth
        } else if preparedTool == nil && tool != .eraser && tool != .lasso {
            var penWidth: CGFloat = PenDockView.preferredWidth(
                colorCount: penSettings.options(.main).colors.count)
            for family in PenFamily.allCases {
                penWidth = max(penWidth, PenDockView.preferredWidth(
                    colorCount: penSettings.options(family).colors.count))
            }
            requiredWidth = max(410, min(penWidth, 640))
        } else {
            requiredWidth = 410
        }
        return availableRight < requiredWidth
    }

    var hasVisibleBar3Content: Bool {
        if isReadOnlyMode { return false }
        if tool == .lasso && preparedTool == nil { return false }
        if let p = preparedTool, !p.hasEmptyDock { return false }
        if compactStickyActive { return true }
        return !floatingHidden
    }

    /// V102 (#16): True whenever the app window is compact enough that ALL popovers/windows
    /// should transform into bottom slide-in sheets that can be pulled down to dismiss.
    var usesBottomSheetPopovers: Bool {
        traitCollection.horizontalSizeClass == .compact || bounds.width < 600 || bounds.height < 520
    }

    /// V103 (#12): Bottom slide-in sheet keeps each popover's TRUE original width (centered
    /// horizontally, clamped only when the window itself is narrower than the popover!).
    func bottomSheetFrame(preferredSize: CGSize) -> CGRect {
        let naturalW = max(240, preferredSize.width + 16)
        let sheetW = min(bounds.width, naturalW)
        let sheetX = floor((bounds.width - sheetW) * 0.5)
        let topBarClearance = upperGreenBaseHeight + secondBarHeight + resolvedStatusInset()
            + (compactStickyActive ? barHeight : 0) + 20
        let bottomAnchor = activeKeyboardHeight > 0 ? (bounds.height - activeKeyboardHeight) : bounds.height
        let maxSheetH = max(160, bottomAnchor - topBarClearance)
        let bottomSafe: CGFloat = activeKeyboardHeight > 0 ? 8 : max(safeAreaInsets.bottom, 8)
        let desiredH = preferredSize.height + 24 + bottomSafe
        let sheetH = min(maxSheetH, desiredH)
        return CGRect(x: sheetX, y: max(topBarClearance, bottomAnchor - sheetH),
                      width: sheetW, height: sheetH)
    }

    /// V103 (#12/#13): Shows the full-screen dimmed modal backdrop right underneath `sheetView`
    /// so everything outside the bottom sheet is dimmed and non-interactive until closed.
    func showSheetBackdrop(below sheetView: UIView, animated: Bool) {
        sheetBackdropView.frame = bounds
        sheetBackdropView.isHidden = false
        sheetBackdropView.isUserInteractionEnabled = true
        bringSubviewToFront(sheetBackdropView)
        bringSubviewToFront(sheetView)
        if let sub = activeSelectionSubmenuView, sub.superview === self {
            bringSubviewToFront(sub)
        }
        bringSubviewToFront(hoverOverlay)
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.sheetBackdropView.alpha = 1
            }
        } else {
            sheetBackdropView.alpha = 1
        }
        updateFingerScrollViewTouchPolicy()
    }

    func hideSheetBackdropIfNoSheet(animated: Bool) {
        let hasTopSheet =
            (penPanel != nil && penBubble.isBottomSheet) ||
            (openPopover != nil && popover.isBottomSheet) ||
            (preparedPanelKind != nil && preparedPanel.isBottomSheet) ||
            (arrowheadBarPopover != nil && !arrowheadSheetBubble.isHidden)
        if hasTopSheet { return }
        if isSidebarOpen && sidebarPresentedAsSheet {
            // Keep backdrop directly beneath the still-open sheet sidebar so it never traps sidebar taps.
            insertSubview(sheetBackdropView, belowSubview: sidebarSheetBubble)
            return
        }
        sheetBackdropView.isUserInteractionEnabled = false
        if animated {
            UIView.animate(withDuration: 0.20, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.sheetBackdropView.alpha = 0
            } completion: { _ in
                if self.activeBottomSheetView == nil {
                    self.sheetBackdropView.isHidden = true
                    self.updateFingerScrollViewTouchPolicy()
                }
            }
        } else {
            sheetBackdropView.alpha = 0
            sheetBackdropView.isHidden = true
            updateFingerScrollViewTouchPolicy()
        }
    }

    func updateSheetBackdropDragProgress(_ progress: CGFloat) {
        guard !sheetBackdropView.isHidden else { return }
        let clamped = max(0, min(1, progress))
        sheetBackdropView.alpha = 1 - clamped
    }

    @objc func handleSheetBackdropTap() {
        if penPanel != nil && penBubble.isBottomSheet { closePenPanel(animated: true); return }
        if openPopover != nil && popover.isBottomSheet { closePopover(animated: true); return }
        if preparedPanelKind != nil && preparedPanel.isBottomSheet { closePreparedPanel(restoreTool: true); return }
        if arrowheadBarPopover != nil && !arrowheadSheetBubble.isHidden { closeArrowheadBar(animated: true); return }
        if isSidebarOpen && sidebarPresentedAsSheet {
            setSidebarOpen(false, animated: true)
            return
        }
    }

    func updateCompactStickyScrollMask() {
        guard compactStickyActive else { return }
        let maskRect = CGRect(x: compactStickyScroll.contentOffset.x,
                              y: 0,
                              width: max(1, compactStickyScroll.bounds.width),
                              height: 2400)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        compactStickyScrollMask.path = UIBezierPath(rect: maskRect).cgPath
        CATransaction.commit()
    }

    /// V102 (#15) / V103 (#5): Transitions Undo/Redo + Bar 3 between floating bars and a unified white sticky
    /// top bar directly under Bar 2 (temporarily undocking any side/bottom dock until wide again).
    func syncCompactStickyBar3(active: Bool) {
        guard compactStickyActive != active else { return }
        compactStickyActive = active
        historyScrubRecognizer?.requireVerticalDominance = active
        if active {
            floatingHidden = false
            if savedDockBeforeCompact == nil {
                savedDockBeforeCompact = floatingDock
            }
            floatingDock = .top
            dockHoldRecognizer?.isEnabled = false
            compactStickyBar3.isHidden = false
            compactStickyBar3.alpha = isReadOnlyMode ? 0 : 1
            compactStickyBar3.isUserInteractionEnabled = !isReadOnlyMode

            // Move historyBar (unless mid-scrub) & floatingBar into the unified white sticky strip.
            if scrubOriginal == nil && !restoringHistoryBar {
                historyBar.removeFromSuperview()
                compactStickyScroll.addSubview(historyBar)
                historyBar.backgroundColor = .clear
                historyBar.layer.borderWidth = 0
                historyBar.layer.shadowOpacity = 0
                historyBar.layer.cornerRadius = 0
            }
            floatingBar.layer.removeAllAnimations()
            floatingBar.transform = .identity
            floatingBar.removeFromSuperview()
            compactStickyScroll.addSubview(floatingBar)
            floatingBar.backgroundColor = .clear
            floatingBar.layer.borderWidth = 0
            floatingBar.layer.shadowOpacity = 0
            floatingBar.layer.cornerRadius = 0
            compactStickyScroll.contentOffset = .zero
            updateCompactStickyScrollMask()
        } else {
            compactStickyBar3.isHidden = true
            compactStickyBar3.scrubbingHistoryBar = nil
            let restoredEdge = savedDockBeforeCompact ?? .top
            savedDockBeforeCompact = nil
            floatingDock = restoredEdge
            dockHoldRecognizer?.isEnabled = true

            if scrubOriginal == nil && !restoringHistoryBar {
                historyBar.removeFromSuperview()
                insertSubview(historyBar, belowSubview: popover)
                historyBar.backgroundColor = AppTheme.surface
                historyBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
                historyBar.layer.borderWidth = 1
                historyBar.layer.cornerRadius = 12
                historyBar.layer.shadowOpacity = 0.17
            }
            floatingBar.removeFromSuperview()
            insertSubview(floatingBar, belowSubview: barContainer)
            floatingBar.backgroundColor = AppTheme.surface
            floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
            floatingBar.layer.borderWidth = 1
            floatingBar.layer.cornerRadius = 12
            floatingBar.layer.shadowOpacity = 0.20
            configureFloating(square: false, edge: floatingDock)
            floatingBar.center = floatingHidden ? offscreenCenter(for: floatingDock) : dockCenter(floatingDock)
        }
    }

    func layoutCompactStickyBar3() {
        guard compactStickyActive else { return }
        let radius = barCornerRadius
        let statusInset = resolvedStatusInset()
        let topY = upperGreenBaseHeight + secondBarHeight + statusInset
        // V103 (#11): Sidebar takes priority over sticky Bar 3 — shift sticky Bar 3 right
        // beside the open left sidebar instead of covering it!
        let stickyLeft = activeSidebarWidth
        let stickyWidth = max(120, bounds.width - stickyLeft)
        compactStickyBar3.frame = CGRect(x: stickyLeft, y: topY, width: stickyWidth, height: barHeight + radius)
        let stickyPath = outwardBarPath(width: stickyWidth, height: barHeight, radius: radius).cgPath
        compactStickyShape.frame = compactStickyBar3.bounds
        compactStickyShape.path = stickyPath
        compactStickyShape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        compactStickyBorder.frame = compactStickyBar3.bounds
        compactStickyBorder.path = stickyPath
        compactStickyBorder.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor

        compactStickyScroll.frame = CGRect(x: 0, y: 0, width: stickyWidth, height: barHeight)
        let historyWidth = 2 * barHeight
        let canonical = canonicalHistoryFrames()
        if scrubOriginal == nil && !restoringHistoryBar && historyBar.superview === compactStickyScroll {
            historyBar.frame = CGRect(x: 8, y: 0, width: historyWidth, height: barHeight)
            undoButton.frame = canonical.undo
            redoButton.frame = canonical.redo
        }
        let showBar3 = hasVisibleBar3Content
        compactStickyDivider.isHidden = !showBar3
        compactStickyDivider.frame = CGRect(x: 8 + historyWidth + 6, y: (barHeight - 28) * 0.5,
                                            width: 1, height: 28)
        floatingBar.isHidden = !showBar3
        if showBar3 {
            configureFloating(square: false, edge: .top)
            let bar3Size = dockSize(for: .top)
            floatingBar.transform = .identity
            floatingBar.frame = CGRect(x: compactStickyDivider.frame.maxX + 6,
                                       y: (barHeight - bar3Size.height) * 0.5,
                                       width: bar3Size.width,
                                       height: bar3Size.height)
            floatingBar.backgroundColor = .clear
            floatingBar.layer.borderWidth = 0
            floatingBar.layer.shadowOpacity = 0
            floatingBar.layer.shadowPath = nil
        }
        let contentW = showBar3 ? (floatingBar.frame.maxX + 12) : (8 + historyWidth + 12)
        compactStickyScroll.contentSize = CGSize(width: max(stickyWidth, contentW), height: barHeight)
        let allowScroll = (scrubOriginal == nil && !restoringHistoryBar) && (contentW > stickyWidth + 1)
        compactStickyScroll.isScrollEnabled = allowScroll
        if !allowScroll && scrubOriginal == nil && compactStickyScroll.contentOffset.x != 0 {
            compactStickyScroll.contentOffset = .zero
        }
        updateCompactStickyScrollMask()
    }

    // The user's sketch: the flat bottom ends at x=r. A genuine circular
    // QUARTER ARC then descends to the screen edge at y=height+r. No arbitrary
    // Bézier control points, S-bends, or radius-dependent pointed tails.
    func outwardBarPath(width: CGFloat, height: CGFloat, radius: CGFloat) -> UIBezierPath {
        let r: CGFloat = min(radius, min(height, width / 2))
        let path = UIBezierPath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: width, y: 0))
        path.addLine(to: CGPoint(x: width, y: height + r))
        path.addArc(withCenter: CGPoint(x: width - r, y: height + r), radius: r,
                    startAngle: 0, endAngle: -.pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: r, y: height))
        path.addArc(withCenter: CGPoint(x: r, y: height + r), radius: r,
                    startAngle: -.pi / 2, endAngle: -.pi, clockwise: false)
        path.close()
        return path
    }

    func maxSideDockVisibleLength() -> CGFloat {
        let topLimit = upperGreenBaseHeight + secondBarHeight + resolvedStatusInset() + 10
        let bottomLimit = bounds.height - max(safeAreaInsets.bottom, 10)
        return max(140, bottomLimit - topLimit)
    }

    func dockCenter(_ edge: DockEdge) -> CGPoint {
        let top = upperGreenBaseHeight + secondBarHeight + resolvedStatusInset()
        switch edge {
        case .top:
            // V103 (#8): Push top Bar 3 smoothly right before merging into sticky Bar 3
            // whenever centering would touch the Undo/Redo bar on the left!
            let barW = dockSize(for: .top).width
            let historyRight = workspaceLeft + 12 + 2 * barHeight
            let minX = historyRight + 12 + barW * 0.5
            let maxX = max(minX, bounds.maxX - 12 - barW * 0.5)
            let targetX = min(maxX, max(minX, workspaceMidX))
            return CGPoint(x: targetX, y: top + 3 + barHeight / 2)
        case .bottom:
            // V107 (#8): Sit noticeably lower when docked at the bottom edge while staying cleanly
            // above the home indicator (keeps existing upright left-to-right ordering!).
            let bottomPad = max(8, safeAreaInsets.bottom - 10)
            return CGPoint(x: workspaceMidX,
                           y: bounds.maxY - bottomPad - barHeight / 2)
        case .left, .right:
            // V103 (#10): In low-height windows, push side-docked Bar 3 down below Bar 2 FIRST
            // before clamping and turning on vertical scrolling!
            let topLimit = top + 10
            let bottomLimit = bounds.height - max(safeAreaInsets.bottom, 10)
            let visualLen = min(dockSize(for: edge).width, maxSideDockVisibleLength())
            let idealY = canvasRect.height > 1 ? canvasRect.midY : bounds.midY
            let clampedY = max(topLimit + visualLen * 0.5,
                               min(bottomLimit - visualLen * 0.5, idealY))
            let x = edge == .left
                ? (workspaceLeft + barHeight / 2 + 12)
                : (bounds.maxX - barHeight / 2 - 12)
            return CGPoint(x: x, y: clampedY)
        }
    }

    func setFloatingHidden(_ hidden: Bool) {
        // V104 (#2): In Sticky Bar 3 mode, tapping the active tool in Bar 2 must NEVER hide Bar 3.
        if hidden && compactStickyActive { return }
        guard floatingHidden != hidden else { return }
        floatingHidden = hidden
        if hidden { closePopover() } else { floatingBar.isHidden = false }
        if compactStickyActive {
            layoutCompactStickyBar3()
            if isTimerBarVisible { layoutTimerBar(animated: true) }
            return
        }
        floatingBar.layer.removeAllAnimations()
        animatingFloatingVisibility = true
        floatingVisibilityEpoch += 1
        let epoch = floatingVisibilityEpoch
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.floatingBar.center = hidden ? self.offscreenCenter(for: self.floatingDock) :
                self.dockCenter(self.floatingDock)
        } completion: { _ in
            guard self.floatingVisibilityEpoch == epoch else { return }
            self.animatingFloatingVisibility = false
            // Only the most recent tap owns visibility and destination.
            self.floatingBar.isHidden = self.floatingHidden
            self.floatingBar.center = self.floatingHidden ? self.offscreenCenter(for: self.floatingDock) :
                self.dockCenter(self.floatingDock)
        }
    }

    func dockAngle(_ edge: DockEdge) -> CGFloat {
        switch edge {
        case .top: return 0
        case .left: return .pi / 2
        case .right: return .pi / 2
        // V106 (#15): Never rotate Bar 3 180° at the bottom — keep exact left-to-right
        // ordering for Pen, Eraser, Forms, Sticky Note, and Text docks!
        case .bottom: return 0
        }
    }

    func configureFloating(square: Bool, edge: DockEdge) {
        // Animating center must never implicitly animate orientation/children.
        UIView.performWithoutAnimation { configureFloatingImmediately(square: square, edge: edge) }
    }

    func setDockCenterImmediately(_ center: CGPoint) {
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.floatingBar.layer.removeAllAnimations()
            self.floatingBar.center = center
            CATransaction.commit()
        }
    }

    func configureFloatingImmediately(square: Bool, edge: DockEdge) {
        // No implicit/UIView/Core Animation for shape, rotation or icon visibility.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        floatingBar.transform = .identity
        let sideSquare = barHeight * 1.1
        let isSideEdge = (edge == .left || edge == .right)
        let fullSize = dockSize(for: edge)
        let visibleSize: CGSize
        if square {
            visibleSize = CGSize(width: sideSquare, height: sideSquare)
        } else if isSideEdge && !compactStickyActive {
            let clampedLen = min(fullSize.width, maxSideDockVisibleLength())
            visibleSize = CGSize(width: clampedLen, height: fullSize.height)
        } else {
            visibleSize = fullSize
        }
        floatingBar.bounds = CGRect(origin: .zero, size: visibleSize)
        floatingBar.layer.cornerRadius = 12
        floatingBar.layer.shadowPath = UIBezierPath(roundedRect: floatingBar.bounds,
            cornerRadius: 12).cgPath

        floatingBarScroll.isHidden = square
        floatingBarScroll.frame = floatingBar.bounds
        let contentBounds = CGRect(origin: .zero, size: fullSize)
        let needsSideScroll = !square && isSideEdge && !compactStickyActive && (fullSize.width > visibleSize.width + 1)
        floatingBarScroll.contentSize = fullSize
        floatingBarScroll.isScrollEnabled = needsSideScroll
        floatingBarScroll.alwaysBounceHorizontal = needsSideScroll
        if !needsSideScroll && floatingBarScroll.contentOffset != .zero {
            floatingBarScroll.contentOffset = .zero
        }

        let showEraserControls = preparedTool == nil && tool == .eraser && !square
        penDock.isHidden = preparedTool != nil || square || tool == .eraser || tool == .lasso
        penDock.frame = contentBounds
        noteDock.isHidden = preparedTool != .note || square
        noteDock.frame = contentBounds
        let showFormsDock = preparedTool == .forms && !square
        formsDock.isHidden = !showFormsDock
        formsDock.frame = contentBounds
        if showFormsDock {
            formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                              colorHex: FormsToolPreferences.shared.colorHex,
                              animated: false)
        }
        let showTextDock = preparedTool == .text && !square
        textDock.isHidden = !showTextDock
        if showTextDock {
            let side = edge == .left || edge == .right
            let angle = dockAngle(edge)
            textDock.transform = .identity
            textDock.bounds = CGRect(origin: .zero,
                                     size: side
                                     ? CGSize(width: contentBounds.height,
                                              height: contentBounds.width)
                                     : contentBounds.size)
            textDock.center = CGPoint(x: contentBounds.midX, y: contentBounds.midY)
            textDock.transform = CGAffineTransform(rotationAngle: -angle)
            refreshTextDock(vertical: side)
        }
        floatingIcon.isHidden = !square
        modeButton.isHidden = !showEraserControls
        controlsButton.isHidden = !showEraserControls
        sizeButtons.forEach { $0.isHidden = !showEraserControls }
        floatingIcon.frame = floatingBar.bounds.insetBy(dx: 7, dy: 7)
        eraserSizesClip.frame = contentBounds
        eraserSizesClip.isHidden = !showEraserControls
        if showEraserControls {
            let h = contentBounds.height
            let side = edge == .left || edge == .right
            let angle = dockAngle(edge)
            let slot = h - 10 // 5pt clear above/below the gray mode surface.
            // V102 (#11): Clear any prior 90°/180° rotation transform BEFORE assigning `.frame`!
            // Setting `.frame` while rotated -90° swaps width & height in `.bounds`, distorting
            // Eraser Type into a tall narrow pillar when returning from side dock preview to top.
            modeButton.restingTransform = .identity
            modeButton.transform = .identity
            controlsButton.restingTransform = .identity
            controlsButton.transform = .identity
            sizeButtons.forEach { $0.transform = .identity }
            modeButton.compact = side
            let startX: CGFloat = side ?
                (contentBounds.width - (2 * slot + 28 + 50 + 80 + 16 + 8)) / 2 : 6
            modeButton.frame = CGRect(x: startX, y: 5, width: side ? slot : 3 * slot, height: slot)
            controlsButton.frame = CGRect(x: modeButton.frame.maxX + 8, y: 5,
                                          width: slot, height: slot)
            var x = controlsButton.frame.maxX + 8
            for button in sizeButtons {
                button.frame = CGRect(x: x, y: (h - button.diameter) / 2,
                                      width: button.diameter, height: button.diameter)
                x += button.diameter + 4
            }
            // Rotate the BAR into the dock, never its controls or lettering.
            // Square controls remain upright and follow one another vertically.
            modeButton.restingTransform = CGAffineTransform(rotationAngle: -angle)
            controlsButton.restingTransform = CGAffineTransform(rotationAngle: -angle)
            sizeButtons.forEach { $0.transform = CGAffineTransform(rotationAngle: -angle) }
        }
        penDock.setOrientation(square ? 0 : -dockAngle(edge))
        formsDock.setOrientation(square ? 0 : -dockAngle(edge))
        floatingIcon.transform = CGAffineTransform(rotationAngle: square ? 0 : -dockAngle(edge))
        floatingBar.transform = CGAffineTransform(rotationAngle: square ? 0 : dockAngle(edge))
    }

    func offscreenCenter(for edge: DockEdge) -> CGPoint {
        let center = dockCenter(edge)
        switch edge {
        case .top: return CGPoint(x: center.x, y: -barHeight - 12)
        case .bottom: return CGPoint(x: center.x, y: bounds.maxY + barHeight + 12)
        case .left: return CGPoint(x: workspaceLeft - barHeight - 12, y: center.y)
        case .right: return CGPoint(x: bounds.maxX + barHeight + 12, y: center.y)
        }
    }

    func refreshFloatingIcon() {
        let name: String
        switch activePenFamily {
        case .main: name = "BWPen"
        case .marker: name = "BWHighlighter"
        case .pencil: name = "BWPencil"
        case .tape: name = "BWTape"
        case .shape: name = "BWDrawShape"
        }
        floatingIcon.image = BlattwerkArtwork.image(preparedTool?.icon ??
            (tool == .eraser ? "BWEraser" : name), selected: true, traits: traitCollection)
    }

    func configurePenDock() {
        penDock.onFamily = { [weak self] family, selected, source in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: source.wasPressedByPencil)
            if selected {
                self.showPenSettings(for: family, section: .tool, from: source)
            } else {
                self.select(family.drawingTool, pencilGesture: source.wasPressedByPencil)
            }
        }
        penDock.onSize = { [weak self] index, selected, source in
            guard let self, self.activePencil == nil else { return }
            self.interactionFeedback(source, pencil: source.wasPressedByPencil)
            let family = self.activePenFamily
            if selected { self.showPenSettings(for: family, section: .size(index), from: source) }
            else {
                self.penSettings.edit(family) { $0.activeSize = index }
                self.refreshPenUI()
                self.dismissBar3Windows()
            }
        }
        penDock.onColor = { [weak self] index, selected, source in
            guard let self, self.activePencil == nil else { return }
            self.interactionFeedback(source, pencil: source.wasPressedByPencil)
            let family = self.activePenFamily
            if selected { self.showPenPalette(for: family, adding: false, from: source) }
            else {
                self.penSettings.edit(family) { $0.activeColor = index }
                self.refreshPenUI()
                self.dismissBar3Windows()
            }
        }
        penDock.onAddColor = { [weak self] source in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: source.wasPressedByPencil)
            self.showPenPalette(for: self.activePenFamily, adding: true, from: source)
        }
        penDock.onReorder = { [weak self] from, to, button in
            guard let self else { return }
            self.closePenPanel(animated: true)
            self.closePopover(animated: true)
            self.penSettings.edit(self.activePenFamily) { options in
                options.colors.swapAt(from, to)
                if options.activeColor == from { options.activeColor = to }
                else if options.activeColor == to { options.activeColor = from }
            }
            self.penDock.moveSwatch(from: from, to: to)
            if button.wasPressedByPencil, #available(iOS 17.5, *) {
                self.canvasFeedback.alignmentOccurred(at: button.convert(
                    CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self))
                self.canvasFeedback.prepare()
            } else { self.legacyFeedback.selectionChanged(); self.legacyFeedback.prepare() }
        }
        penDock.onReorderEnd = { [weak self] in self?.refreshPenUI() }
    }

    func refreshPenUI() {
        let oldBounds = floatingBar.bounds
        let addingColor = penSettings.options(activePenFamily).colors.count > penDock.colorCount
        penDock.mainKind = penSettings.options(.main).activeKind
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        syncSqueezeRingState()
        if !draggingFloating && tool != .eraser && tool != .lasso,
           floatingBar.bounds.size != dockSize(for: floatingDock) {
            configureFloating(square: false, edge: floatingDock)
            if addingColor {
                let widthDelta = floatingBar.bounds.width - oldBounds.width
                switch floatingDock {
                case .top, .bottom:
                    floatingBar.center.x = min(bounds.width - floatingBar.bounds.width / 2 - 10,
                        floatingBar.center.x + widthDelta / 2)
                case .left, .right:
                    floatingBar.center.y = min(bounds.height - floatingBar.bounds.width / 2 - 10,
                        floatingBar.center.y + widthDelta / 2)
                }
            } else { animatePenDockWidth(from: oldBounds) }
        }
        refreshFloatingIcon()
        invalidateInk(bounds)
        updateHoverCursor()
    }

    func animatePenDockWidth(from oldBounds: CGRect) {
        let targetBounds = floatingBar.bounds
        guard oldBounds.size != targetBounds.size, !floatingHidden,
              window != nil else { return }
        floatingBar.bounds = oldBounds
        penDock.frame = oldBounds
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.floatingBar.bounds = targetBounds
            self.penDock.frame = targetBounds
            self.penDock.layoutIfNeeded()
        }
    }

    // The pen/size/palette windows use precisely the same AccessoryBubble,
    func nearestViewController() -> UIViewController? {
        if let hostViewController { return hostViewController }
        var responder: UIResponder? = next
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return nil
    }

    // pointer geometry, shadow and animation as the eraser and Lasso windows.
    // Adding a child VC preserves its native UIKit controls and modal alerts,
    // without UIPopoverPresentationController intercepting Bar-2 taps.
    /// V156 (P6): returns whether the panel was actually attached to the shared
    /// bubble. A silent `return` here used to leave callers (the template
    /// settings windows) with no feedback that nothing opened — the overlay now
    /// falls back to its in-card window immediately on `false`.
    @discardableResult
    func showPenPanel(_ panel: UIViewController & BubbleHostedPanel,
                              from source: UIView, forSelection: Bool = false,
                              forBar2Anchor: Bool = false,
                              anchorPointInSelf: CGPoint? = nil,
                              preferredEdge: DockEdge? = nil) -> Bool {
        guard penPanel == nil,
              let owner = nearestViewController() ?? window?.rootViewController else { return false }
        closePopover(animated: false)
        penBubbleEpoch += 1
        penPanel = panel
        updateHoverCursor()
        penSource = source
        penSelectionOnly = forSelection
        penBar2Anchor = forBar2Anchor
        penAnchorPointInSelf = anchorPointInSelf
        penPreferredEdge = preferredEdge
        panel.onBubbleDismiss = { [weak self] in self?.closePenPanel() }
        owner.addChild(panel)
        panel.loadViewIfNeeded() // Resolve the actual height before showing.
        panel.view.autoresizingMask = []
        panel.onBubbleSizeChange = { [weak self] in self?.layoutPenPanel(animated: true) }
        penBubble.layer.removeAllAnimations()
        penBubble.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        penBubble.transform = .identity
        penBubble.contentView.contentInsetAdjustmentBehavior = .never
        penBubble.isHidden = false
        penBubble.isUserInteractionEnabled = true
        penBubble.alpha = 0
        // A previous closing animation can still be in flight when another
        // opener is tapped: never briefly show two panels in one bubble.
        closingPenView?.isHidden = true
        penBubble.contentView.contentOffset = .zero
        penBubble.contentView.addSubview(panel.view)
        panel.didMove(toParent: owner)
        bringSubviewToFront(penBubble)
        // V89: ALWAYS lay out frame at `.identity` transform BEFORE pinning anchor
        // and applying the intro scale transform — setting `.frame` while scaled
        // left `bounds.width == 0` -> NaN anchorPoint crash on first Text Bar 3 tap!
        layoutPenPanel(animated: false)
        updateBar2NavIcons()
        if penBubble.isBottomSheet {
            showSheetBackdrop(below: penBubble, animated: true)
            penBubble.alpha = 1
            penBubble.transform = CGAffineTransform(translationX: 0, y: penBubble.frame.height + 24)
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.penBubble.transform = .identity
            }
        } else {
            penBubble.pinAnimationToPointer()
            penBubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.penBubble.alpha = 1
                self.penBubble.transform = .identity
            }
        }
        return true
    }

    func layoutPenPanel(animated: Bool) {
        // V104 (#7): Never overwrite bottom-sheet frame while the user is actively dragging it downward!
        if penBubble.isInteractivelyDraggingSheet { return }
        guard let panel = penPanel, let source = penSource,
              bounds.width > 0, bounds.height > 0 else { return }
        let isSheet = usesBottomSheetPopovers
        penBubble.isBottomSheet = isSheet
        if let listPanel = panel as? SelectionListViewController {
            listPanel.prefersSlideInSubmenu = isSheet
        }
        if isSheet {
            let prefSize = panel.preferredContentSize
            let target = bottomSheetFrame(preferredSize: prefSize)
            let bodyH = max(1, target.height - 18)
            let innerW = max(1, target.width - 8)
            let panelW = min(prefSize.width, innerW)
            let panelX = floor((target.width - panelW) * 0.5)
            let panelHeight: CGFloat
            if panel is SelectionListViewController {
                panelHeight = min(prefSize.height, max(80, bodyH))
            } else {
                panelHeight = prefSize.height
            }
            let panelFrame = CGRect(x: panelX, y: 0, width: panelW, height: panelHeight)
            // V108 (#10): Never add synthetic +16pt content overflow when the panel fits in `bodyH`!
            let targetContentSize = CGSize(width: target.width,
                                           height: panel is SelectionListViewController ? bodyH : max(bodyH, panelHeight))
            let allowScroll = !(panel is SelectionListViewController) && panelHeight > bodyH + 1
            let applySheetLayout = {
                self.penBubble.resetAnchorToCenter()
                self.penBubble.setAnchorSafeFrame(target)
                self.penBubble.contentView.contentSize = targetContentSize
                self.penBubble.contentView.isScrollEnabled = allowScroll
                self.penBubble.contentView.alwaysBounceVertical = allowScroll
                if !allowScroll && self.penBubble.contentView.contentOffset.y != 0 {
                    self.penBubble.contentView.contentOffset = .zero
                }
                panel.view.frame = panelFrame
                self.penBubble.layoutIfNeeded()
                panel.view.layoutIfNeeded()
            }
            if animated {
                UIView.animate(withDuration: 0.24, delay: 0,
                               usingSpringWithDamping: 0.92, initialSpringVelocity: 0.0,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: applySheetLayout)
            } else {
                applySheetLayout()
            }
            return
        }
        let anchor: CGRect
        if let pt = penAnchorPointInSelf {
            anchor = CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)
        } else if panel is SidebarPageMenuPopoverViewController, let cardAnchor = source.superview {
            anchor = cardAnchor.convert(cardAnchor.bounds, to: self)
        } else {
            anchor = source.convert(source.bounds, to: self)
        }
        // V108 (#10): In compact sticky mode Bar 3 sits at the top edge regardless of `floatingDock`.
        let edge = penPreferredEdge ?? ((penSelectionOnly || penBar2Anchor || penAnchorPointInSelf != nil || compactStickyActive) ? DockEdge.top : floatingDock)
        let side = edge == .left || edge == .right
        let width = min(panel.preferredContentSize.width + (side ? 16 : 8), bounds.width - 24)
        // V108 (#10): Reserve exact pointer height (12pt for top/bottom pointers) plus matching
        // body breathing room so `bodyHeight == targetContentSize.height` whenever the popover fits,
        // eliminating the 4pt shrink & unwanted scrollability on every non-Lasso popover!
        let pointerReserve: CGFloat = side ? 0 : 12
        let bottomBreath: CGFloat = (panel is SelectionListViewController) ? 0 : 4
        let desiredHeight = panel.preferredContentSize.height + pointerReserve + bottomBreath
        let usesFullScreenHeight = (panel is SidebarPageMenuPopoverViewController) ||
            (panel is BubbleConfirmPopoverViewController) ||
            (panel is BubbleTextInputPopoverViewController)
        let isBar1Popover = (panel is Bar1TabMenuPopoverViewController)
        let minY = (!usesFullScreenHeight &&
                    (penSelectionOnly || penBar2Anchor || penAnchorPointInSelf != nil || penPreferredEdge != nil))
            ? (isBar1Popover ? max(anchor.maxY + 6, safeAreaInsets.top + 5) : max(canvasRect.minY + 4, safeAreaInsets.top + 5))
            : max(12, safeAreaInsets.top + 5)
        let effectiveKB: CGFloat = (editingTextStrokeID != nil || textEditorView.isFirstResponder) ? activeKeyboardHeight : 0
        let bottomLimit = bounds.height - max(safeAreaInsets.bottom, effectiveKB) - 12
        let pointer: AccessoryBubble.PointerEdge
        let x: CGFloat, y: CGFloat, height: CGFloat
        switch edge {
        case .left:
            height = min(desiredHeight, max(160, bottomLimit - minY))
            let maxY = max(minY, bottomLimit - height)
            pointer = .left
            let minXBound = penPreferredEdge == .left ? 12 : (workspaceLeft + 12)
            x = min(bounds.width - width - 12, max(minXBound, anchor.maxX + 10))
            y = min(maxY, max(minY, anchor.midY - height / 2))
        case .right:
            height = min(desiredHeight, max(160, bottomLimit - minY))
            let maxY = max(minY, bottomLimit - height)
            pointer = .right
            let minXBound = penPreferredEdge == .right ? 12 : (workspaceLeft + 12)
            x = max(minXBound, anchor.minX - width - 10)
            y = min(maxY, max(minY, anchor.midY - height / 2))
        case .top, .bottom:
            let spaceBelow = max(0, bottomLimit - (anchor.maxY + 9))
            let spaceAbove = max(0, (anchor.minY - 9) - minY)
            // V91 (#35) & V100 (#8): Point-anchored speech bubbles (e.g. Dynamic Point deletion)
            // ALWAYS prefer opening directly ABOVE the tapped point; Selection Bar popovers open
            // away from the selection; Bar 2 / Timer popovers open downward below their source.
            let preferUpward: Bool
            if penAnchorPointInSelf != nil {
                preferUpward = true
            } else if penBar2Anchor || compactStickyActive {
                preferUpward = false
            } else if penSelectionOnly, let selBounds = SelectionGeometry.bounds(of: selectedStrokes) {
                let selScreen = selectionOverlay.screen(selBounds)
                preferUpward = anchor.midY < selScreen.midY
            } else {
                preferUpward = (floatingDock == .bottom)
            }
            let below: Bool
            if preferUpward {
                if spaceAbove >= desiredHeight { below = false }
                else if spaceBelow >= desiredHeight { below = true }
                else { below = spaceBelow > spaceAbove }
            } else {
                if spaceBelow >= desiredHeight { below = true }
                else if spaceAbove >= desiredHeight { below = false }
                else { below = spaceBelow >= spaceAbove }
            }
            let available = max(120, below ? spaceBelow : spaceAbove)
            height = min(desiredHeight, available)
            let maxY = max(minY, bottomLimit - height)
            pointer = below ? .top : .bottom
            let minLeft = penBar2Anchor ? 12 : (workspaceLeft + 12)
            x = min(bounds.width - width - 12, max(minLeft, anchor.midX - width / 2))
            y = min(maxY, max(minY, below ? anchor.maxY + 9 : anchor.minY - height - 9))
        }
        let target = CGRect(x: x, y: y, width: width, height: height)
        // V96 (#5): Keep Bar 2 "..." ("Mehr") popover arrow centered right under the button
        // with compact corner rounding so the arrow never collides with the corner.
        penBubble.prefersExactPointerPosition = penBar2Anchor
        penBubble.pointerEdge = pointer
        penBubble.pointerX = anchor.midX - target.minX
        penBubble.pointerY = anchor.midY - target.minY
        // penBubble.clipsContentToBody insets contentView to the rounded bubble
        // body (excluding the 12pt pointer), so panel content starts cleanly
        // inside body coordinates and never overflows the bottom border.
        let bodyWidth = side ? max(1, width - 12) : width
        let bodyHeight = side ? height : max(1, height - 12)
        let padX: CGFloat = side ? 2 : 4
        let padY: CGFloat = 0
        let panelWidth = max(1, bodyWidth - 2 * padX)
        let panelHeight: CGFloat
        if panel is SelectionListViewController {
            panelHeight = min(panel.preferredContentSize.height, max(80, bodyHeight))
        } else {
            panelHeight = panel.preferredContentSize.height
        }
        let panelFrame = CGRect(x: padX, y: padY,
                                width: panelWidth, height: panelHeight)
        let contentNeededH = padY + panelHeight + bottomBreath
        let allowScroll = !(panel is SelectionListViewController) && contentNeededH > bodyHeight + 1
        let targetContentSize = CGSize(width: bodyWidth,
                                       height: allowScroll ? contentNeededH : bodyHeight)
        let applyPopoverLayout = {
            // V109 (#1): Position via `setAnchorSafeFrame` so `pinAnimationToPointer()`'s
            // non-centered `layer.anchorPoint` NEVER shifts popovers downward by half their height!
            self.penBubble.setAnchorSafeFrame(target)
            self.penBubble.contentView.contentSize = targetContentSize
            self.penBubble.contentView.isScrollEnabled = allowScroll
            self.penBubble.contentView.alwaysBounceVertical = allowScroll
            if !allowScroll && self.penBubble.contentView.contentOffset.y != 0 {
                self.penBubble.contentView.contentOffset = .zero
            }
            panel.view.frame = panelFrame
            self.penBubble.layoutIfNeeded()
            panel.view.layoutIfNeeded()
        }
        if animated {
            // V101 (#5): Animate both AccessoryBubble frame/shape AND hosted panel layout smoothly together!
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0.0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: applyPopoverLayout)
        } else {
            applyPopoverLayout()
        }
    }

}

// MARK: - NotebookView+SqueezeAndImport.swift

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

// MARK: - NotebookView+Bar1Tabs.swift

extension NotebookView {
    // MARK: - V171 (#16): Real Multi-Document Bar 1 Tabs + "+" New Tab Button

    @available(iOS 17.5, *)
    var bar1TabCanvasFeedback: UICanvasFeedbackGenerator {
        if let gen = bar1TabCanvasFeedbackStorage as? UICanvasFeedbackGenerator { return gen }
        let gen = UICanvasFeedbackGenerator(view: bar1TabsScrollView)
        bar1TabCanvasFeedbackStorage = gen
        return gen
    }

    func initializeBar1TabsIfNeeded() {
        guard bar1Tabs.isEmpty else { return }
        let firstID = UUID()
        activeBar1TabID = firstID
        let defaultTpl = pages.first?.template ?? PageTemplateDescriptor.defaultBlankA5
        var items: [Bar1TabItem] = [
            Bar1TabItem(id: firstID, title: "Betadokument", pages: pages,
                        activePageIndex: activePageIndex, undoStack: undoStack,
                        redoStack: redoStack, pan: pan, zoom: zoom)
        ]
        for idx in 1...10 {
            items.append(Bar1TabItem(
                id: UUID(),
                title: "Platzhalter \(idx)",
                pages: [NotebookPage(strokes: [], template: defaultTpl)],
                activePageIndex: 0,
                undoStack: [],
                redoStack: [],
                pan: .zero,
                zoom: 1))
        }
        bar1Tabs = items
    }

    func saveActiveBar1TabState() {
        guard let idx = bar1Tabs.firstIndex(where: { $0.id == activeBar1TabID }) else { return }
        bar1Tabs[idx].pages = pages
        bar1Tabs[idx].activePageIndex = activePageIndex
        bar1Tabs[idx].undoStack = undoStack
        bar1Tabs[idx].redoStack = redoStack
        bar1Tabs[idx].pan = pan
        bar1Tabs[idx].zoom = zoom
    }

    func applyBar1TabState(_ item: Bar1TabItem) {
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: true)
        cancelActiveScrollAnimationsForDocumentMutation()

        activeBar1TabID = item.id
        pages = item.pages.isEmpty ? [NotebookPage(strokes: [])] : item.pages
        activePageIndex = max(0, min(pages.count - 1, item.activePageIndex))
        pageRevisions = Array(repeating: 1, count: pages.count)
        lastDocumentPageCount = pages.count
        undoStack = item.undoStack
        redoStack = item.redoStack
        documentTemplateVersion &+= 1

        let tpl = pages[activePageIndex].template
        InkGeometry.setPage(tpl)
        activePaperTemplateView.template = tpl
        let newActiveSize = displaySize(for: tpl)
        if newActiveSize.width > 1 { pageSize = newActiveSize }
        activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
        zoom = item.zoom
        pan = item.pan
        gesturePan = pan
        syncFingerScrollViewGeometry()

        pencilKitModelRevision &+= 1
        rebuildStrokeIndex()
        inkLayerCount = page.strokes.count
        pencilKitProjection.setCommitted(
            displayedPencilKitStrokes(),
            revision: pencilKitModelRevision,
            force: true,
            allowsHighResolutionRefresh: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        if isMetalEngineActive {
            metalPageScene.setCommittedStrokes(page.strokes, aspect: tpl.aspectRatio)
            renderMetalCanvases(syncWithTransaction: true)
        }
        updatePencilKitSurfaceGeometry()
        updateVisiblePassivePages(forceRefresh: true)
        updateHistoryButtons()
        updateHoverCursor()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar(scrollToActive: true)
    }

    func switchBar1Tab(to tabID: UUID) {
        guard tabID != activeBar1TabID,
              let target = bar1Tabs.first(where: { $0.id == tabID }) else { return }
        let snap = captureCanvasTransitionSnapshot()
        saveActiveBar1TabState()
        applyBar1TabState(target)
        for v in bar1TabViews {
            v.isActive = (v.itemID == activeBar1TabID)
            v.showsCloseButton = bar1Tabs.count > 1
        }
        UIView.animate(withDuration: 0.22, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            let upperHeight = self.upperGreenBaseHeight + self.resolvedStatusInset()
            let tabH: CGFloat = min(34, max(26, upperHeight - 4))
            self.layoutBar1Tabs(tabHeight: tabH)
            if let activeView = self.bar1TabViews.first(where: { $0.itemID == self.activeBar1TabID }) {
                self.bar1TabsScrollView.scrollRectToVisible(activeView.frame.insetBy(dx: -16, dy: 0), animated: false)
            }
        }
        animatePageCountTransition(snapshot: snap, removing: false)
    }

    func rebuildBar1TabViews() {
        for v in bar1TabViews { v.removeFromSuperview() }
        bar1TabViews.removeAll()
        for d in bar1TabDividers { d.removeFromSuperview() }
        bar1TabDividers.removeAll()
        let showClose = bar1Tabs.count > 1
        for (idx, item) in bar1Tabs.enumerated() {
            let isActive = (item.id == activeBar1TabID)
            let tab = Bar1TabControl(itemID: item.id, title: item.title,
                                     isActive: isActive,
                                     showsCloseButton: showClose)
            tab.onTapBody = isActive ? { [weak self] control, wasPencil in
                guard let self, !self.isAnyToolbarScrolling else { return }
                self.interactionFeedback(control, pencil: wasPencil)
                self.presentBar1TabMenu(for: control.itemID, from: control)
            } : nil
            tab.onTapClose = nil
            tab.onTapArrow = { [weak self] control, arrowBtn, wasPencil in
                guard let self, !self.isAnyToolbarScrolling else { return }
                self.interactionFeedback(arrowBtn, pencil: wasPencil)
                self.presentBar1TabMenu(for: control.itemID, from: arrowBtn)
            }
            bar1TabsScrollView.addSubview(tab)
            bar1TabViews.append(tab)
            if idx + 1 < bar1Tabs.count {
                let divider = UIView()
                divider.backgroundColor = UIColor.white.withAlphaComponent(0.14)
                divider.layer.cornerRadius = 0.5
                divider.isUserInteractionEnabled = false
                bar1TabsScrollView.addSubview(divider)
                bar1TabDividers.append(divider)
            }
        }
        setNeedsLayout()
    }

    func presentBar1TabMenu(for tabID: UUID, from sourceView: UIView) {
        guard let idx = bar1Tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if penPanel is Bar1TabMenuPopoverViewController, penSource === sourceView {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let panel = Bar1TabMenuPopoverViewController(tabTitle: bar1Tabs[idx].title)
        panel.onFeedback = { [weak self] v, pencil in
            self?.interactionFeedback(v, pencil: pencil)
        }
        panel.onLiveTitleChange = { [weak self] newTitle in
            guard let self,
                  let targetIdx = self.bar1Tabs.firstIndex(where: { $0.id == tabID }) else { return }
            self.bar1Tabs[targetIdx].title = newTitle
            if self.bar1TabViews.indices.contains(targetIdx) {
                self.bar1TabViews[targetIdx].setTitle(newTitle)
            }
        }
        panel.onEditDocument = { [weak self] in
            self?.presentDocumentEditModal()
        }
        showPenPanel(panel, from: sourceView, forSelection: false, forBar2Anchor: true)
    }

    func presentDocumentEditModal() {
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        documentEditOverlay?.removeFromSuperview()
        let overlay = DocumentEditModalOverlayView()
        overlay.onDismiss = { [weak self] in
            self?.documentEditOverlay = nil
        }
        documentEditOverlay = overlay
        overlay.presentAnimated(in: self)
    }

    func bar1UniformTabWidth(tabHeight: CGFloat) -> CGFloat {
        return round(tabHeight * 6.0)
    }

    func layoutBar1Tabs(tabHeight: CGFloat) {
        guard tabHeight > 4 else { return }
        // V175 / V176: Compensate for the 11pt curved bottom ears (`tabBottomR`) on each tab so
        // adjacent tab bodies sit compactly close together with centered subtle vertical dividers.
        let gap: CGFloat = -16
        let uniformW = bar1UniformTabWidth(tabHeight: tabHeight)
        let activeIdx = bar1Tabs.firstIndex(where: { $0.id == activeBar1TabID })
        var x: CGFloat = 0
        for (idx, _) in bar1Tabs.enumerated() where bar1TabViews.indices.contains(idx) {
            let v = bar1TabViews[idx]
            if bar1DraggingTabIndex == idx {
                v.bounds = CGRect(origin: .zero, size: CGSize(width: uniformW, height: tabHeight))
                v.layoutTabContent()
            } else {
                v.frame = CGRect(x: x, y: 0, width: uniformW, height: tabHeight)
            }
            if bar1TabDividers.indices.contains(idx) {
                let div = bar1TabDividers[idx]
                let divH = min(18, max(12, tabHeight * 0.56))
                let divX = round(x + uniformW + (gap - 1.0) * 0.5)
                div.frame = CGRect(x: divX, y: round((tabHeight - divH) * 0.5), width: 1.0, height: divH)
                let adjacentToActive = (activeIdx == idx || activeIdx == idx + 1)
                let adjacentToDrag = (bar1DraggingTabIndex == idx || bar1DraggingTabIndex == idx + 1)
                div.isHidden = adjacentToActive || adjacentToDrag
            }
            x += uniformW + gap
        }
        if let activeIdx, bar1DraggingTabIndex == nil, bar1TabViews.indices.contains(activeIdx) {
            bar1TabsScrollView.bringSubviewToFront(bar1TabViews[activeIdx])
        }
        let totalW = max(x + 14, bar1TabsScrollView.bounds.width + 1)
        bar1TabsScrollView.contentSize = CGSize(width: totalW, height: tabHeight)
        bar1TabsScrollView.isScrollEnabled = true
    }

    @objc func handleBar1TabReorder(_ gesture: UILongPressGestureRecognizer) {
        let upperHeight = upperGreenBaseHeight + resolvedStatusInset()
        let tabH: CGFloat = min(34, max(26, upperHeight - 4))
        let loc = gesture.location(in: bar1TabsScrollView)

        switch gesture.state {
        case .began:
            guard let hitIdx = bar1TabViews.firstIndex(where: { $0.frame.contains(loc) }) else {
                gesture.isEnabled = false
                gesture.isEnabled = true
                return
            }
            bar1TabsScrollView.panGestureRecognizer.isEnabled = false
            bar1TabsScrollView.panGestureRecognizer.isEnabled = true
            bar1DraggingTabIndex = hitIdx
            bar1TabDragStartOffsetX = bar1TabViews[hitIdx].center.x - loc.x
            let dragged = bar1TabViews[hitIdx]
            bar1TabsScrollView.bringSubviewToFront(dragged)
            if #available(iOS 17.5, *) {
                bar1TabCanvasFeedback.alignmentOccurred(at: loc)
            } else {
                legacyFeedback.selectionChanged()
            }
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                dragged.transform = CGAffineTransform(scaleX: 1.05, y: 1.05)
                dragged.alpha = 0.94
            }

        case .changed:
            guard let dragIdx = bar1DraggingTabIndex, bar1TabViews.indices.contains(dragIdx) else { return }
            let dragged = bar1TabViews[dragIdx]
            let halfW = dragged.bounds.width * 0.5
            let maxCenterX = max(halfW, bar1TabsScrollView.contentSize.width - halfW)
            let clampedCenterX = min(maxCenterX, max(0, loc.x + bar1TabDragStartOffsetX))
            dragged.center = CGPoint(x: clampedCenterX, y: tabH * 0.5)

            // Auto-scroll softly when dragging near left/right clip bounds
            let visX = loc.x - bar1TabsScrollView.contentOffset.x
            let edgeZone: CGFloat = 34
            if visX < edgeZone && bar1TabsScrollView.contentOffset.x > 0 {
                let nextX = max(0, bar1TabsScrollView.contentOffset.x - 8)
                bar1TabsScrollView.contentOffset.x = nextX
            } else if visX > bar1TabsScrollView.bounds.width - edgeZone {
                let maxOff = max(0, bar1TabsScrollView.contentSize.width - bar1TabsScrollView.bounds.width)
                let nextX = min(maxOff, bar1TabsScrollView.contentOffset.x + 8)
                bar1TabsScrollView.contentOffset.x = nextX
            }

            let gap: CGFloat = -16
            let slotStep = max(1, bar1UniformTabWidth(tabHeight: tabH) + gap)
            var targetIdx = dragIdx
            for idx in bar1Tabs.indices where idx != dragIdx {
                let slotMidX = CGFloat(idx) * slotStep + dragged.bounds.width * 0.5
                if idx < dragIdx && clampedCenterX < slotMidX {
                    targetIdx = min(targetIdx, idx)
                } else if idx > dragIdx && clampedCenterX > slotMidX {
                    targetIdx = max(targetIdx, idx)
                }
            }
            if targetIdx != dragIdx {
                let item = bar1Tabs.remove(at: dragIdx)
                bar1Tabs.insert(item, at: targetIdx)
                let view = bar1TabViews.remove(at: dragIdx)
                bar1TabViews.insert(view, at: targetIdx)
                bar1DraggingTabIndex = targetIdx
                if #available(iOS 17.5, *) {
                    bar1TabCanvasFeedback.alignmentOccurred(at: CGPoint(x: clampedCenterX, y: tabH * 0.5))
                } else {
                    legacyFeedback.selectionChanged()
                }
                UIView.animate(withDuration: 0.18, delay: 0,
                               usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.layoutBar1Tabs(tabHeight: tabH)
                }
            }

        case .ended, .cancelled, .failed:
            guard let dragIdx = bar1DraggingTabIndex, bar1TabViews.indices.contains(dragIdx) else {
                bar1DraggingTabIndex = nil
                return
            }
            let dragged = bar1TabViews[dragIdx]
            bar1DraggingTabIndex = nil
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                dragged.transform = .identity
                dragged.alpha = 1
                self.layoutBar1Tabs(tabHeight: tabH)
            }

        default:
            break
        }
    }
}

/// Interactive Bar 1 tab view: uniform width, background-free when inactive, downward
/// chevron button (black on hover & click, no background hubbel), and non-destructive X/body.
final class Bar1TabControl: UIControl {
    let itemID: UUID
    var isActive: Bool {
        didSet {
            guard isActive != oldValue else { return }
            updateAppearance()
            setNeedsLayout()
        }
    }
    var showsCloseButton: Bool {
        didSet {
            closeButton.isHidden = !showsCloseButton
            setNeedsLayout()
        }
    }
    var onTapBody: ((Bar1TabControl, Bool) -> Void)?
    var onTapClose: ((Bar1TabControl, UIView, Bool) -> Void)?
    var onTapArrow: ((Bar1TabControl, UIView, Bool) -> Void)?

    private let shapeLayer = CAShapeLayer()
    private let bodyHighlightLayer = CAShapeLayer()
    private let titleLabel = UILabel()
    private let arrowButton = UIButton(type: .custom)
    private let closeButton = AccessoryButton(type: .custom)
    private var lastTouchWasPencil = false
    private var isBodyHovered = false
    private var isBodyPressed = false
    private var isArrowHovered = false
    private var isArrowPressed = false
    private var arrowTouchWasPencil = false

    init(itemID: UUID, title: String, isActive: Bool, showsCloseButton: Bool) {
        self.itemID = itemID
        self.isActive = isActive
        self.showsCloseButton = showsCloseButton
        super.init(frame: .zero)
        layer.addSublayer(shapeLayer)
        layer.addSublayer(bodyHighlightLayer)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(13.5)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let downCfg = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        let downTemplate = UIImage(systemName: "chevron.down", withConfiguration: downCfg)?
            .withRenderingMode(.alwaysTemplate)
        arrowButton.setImage(downTemplate, for: .normal)
        arrowButton.backgroundColor = .clear
        arrowButton.layer.cornerRadius = 8
        arrowButton.layer.cornerCurve = .continuous
        arrowButton.tintColor = .white
        arrowButton.imageView?.contentMode = .scaleAspectFit
        arrowButton.accessibilityLabel = "Dokumentoptionen"
        arrowButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleArrowHover(_:))))
        arrowButton.addTarget(self, action: #selector(arrowTouchDown(_:forEvent:)), for: .touchDown)
        arrowButton.addTarget(self, action: #selector(arrowTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        arrowButton.addTarget(self, action: #selector(arrowTapped), for: .touchUpInside)
        addSubview(arrowButton)

        let xImg = UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))?
            .withTintColor(UIColor.white.withAlphaComponent(0.92), renderingMode: .alwaysOriginal)
        closeButton.setImage(xImg, for: .normal)
        closeButton.restingColor = .clear
        closeButton.hoverSurfaceColor = UIColor.black.withAlphaComponent(0.14)
        closeButton.pressedSurfaceColor = UIColor.black.withAlphaComponent(0.24)
        closeButton.layer.cornerRadius = 9
        closeButton.isHidden = !showsCloseButton
        closeButton.accessibilityLabel = "Tab schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleBodyHover(_:))))
        addTarget(self, action: #selector(bodyTouchDown), for: .touchDown)
        addTarget(self, action: #selector(bodyTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        addTarget(self, action: #selector(bodyActivated), for: .touchUpInside)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError("Use init(itemID:title:isActive:showsCloseButton:)") }

    func setTitle(_ title: String) {
        titleLabel.text = title
        setNeedsLayout()
    }

    private func updateAppearance() {
        if isActive {
            shapeLayer.fillColor = UIColor(red: 0.36, green: 0.57, blue: 0.43, alpha: 1).cgColor
        } else {
            shapeLayer.fillColor = UIColor.clear.cgColor
            shapeLayer.path = nil
        }
        titleLabel.textColor = isActive ? .white : UIColor.white.withAlphaComponent(0.90)
        refreshBodyHighlight()
        refreshArrowTint()
    }

    private func refreshBodyHighlight() {
        if isBodyPressed {
            bodyHighlightLayer.fillColor = UIColor.black.withAlphaComponent(0.18).cgColor
        } else if isBodyHovered {
            bodyHighlightLayer.fillColor = UIColor.black.withAlphaComponent(0.10).cgColor
        } else {
            bodyHighlightLayer.fillColor = UIColor.clear.cgColor
        }
    }

    private func refreshArrowTint() {
        if isArrowPressed {
            arrowButton.backgroundColor = UIColor.black.withAlphaComponent(0.24)
            arrowButton.tintColor = .white
        } else if isArrowHovered {
            arrowButton.backgroundColor = UIColor.black.withAlphaComponent(0.14)
            arrowButton.tintColor = .white
        } else {
            arrowButton.backgroundColor = .clear
            arrowButton.tintColor = isActive ? .white : UIColor.white.withAlphaComponent(0.88)
        }
    }

    @objc private func handleBodyHover(_ gesture: UIHoverGestureRecognizer) {
        let pt = gesture.location(in: self)
        let onChild = arrowButton.frame.contains(pt) || (!closeButton.isHidden && closeButton.frame.contains(pt))
        let hovered = !onChild && (gesture.state == .began || gesture.state == .changed)
        guard hovered != isBodyHovered else { return }
        isBodyHovered = hovered
        refreshBodyHighlight()
    }

    @objc private func bodyTouchDown() {
        isBodyPressed = true
        refreshBodyHighlight()
    }

    @objc private func bodyTouchUp() {
        isBodyPressed = false
        refreshBodyHighlight()
    }

    @objc private func handleArrowHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isArrowHovered else { return }
        isArrowHovered = hovered
        refreshArrowTint()
    }

    @objc private func arrowTouchDown(_ sender: UIButton, forEvent event: UIEvent?) {
        arrowTouchWasPencil = event?.allTouches?.contains(where: { $0.type == .pencil }) ?? false
        isArrowPressed = true
        refreshArrowTint()
    }

    @objc private func arrowTouchUp() {
        isArrowPressed = false
        refreshArrowTint()
    }

    @objc private func arrowTapped() {
        onTapArrow?(self, arrowButton, arrowTouchWasPencil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastTouchWasPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTabContent()
    }

    func layoutTabContent() {
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }
        shapeLayer.frame = bounds
        bodyHighlightLayer.frame = bounds
        let bottomR = min(11, h * 0.36)
        let tabPath = AppTheme.documentTabPath(width: w, height: h,
                                               topRadius: 11, bottomRadius: bottomR).cgPath
        bodyHighlightLayer.path = tabPath
        if isActive {
            shapeLayer.path = tabPath
        } else {
            shapeLayer.path = nil
        }
        let bodyLeft = bottomR + 8
        let bodyRight = w - bottomR - 8
        let closeSide: CGFloat = showsCloseButton ? 18 : 0
        closeButton.frame = CGRect(x: bodyRight - closeSide,
                                   y: (h - closeSide) * 0.5,
                                   width: closeSide, height: closeSide)
        let arrowBtnW: CGFloat = 20
        let arrowGap: CGFloat = 4
        let maxLabelW = max(24, closeButton.frame.minX - (showsCloseButton ? 6 : 0) - arrowBtnW - arrowGap - bodyLeft)
        let measuredLabelW = ceil(titleLabel.sizeThatFits(CGSize(width: maxLabelW, height: h)).width)
        let labelW = min(maxLabelW, measuredLabelW)
        titleLabel.frame = CGRect(x: bodyLeft, y: 0, width: labelW, height: h)
        arrowButton.frame = CGRect(x: titleLabel.frame.maxX + arrowGap,
                                   y: (h - 20) * 0.5,
                                   width: arrowBtnW, height: 20)
    }

    @objc private func bodyActivated() {
        onTapBody?(self, lastTouchWasPencil)
    }

    @objc private func closeTapped() {
        onTapClose?(self, closeButton, closeButton.wasPressedByPencil)
    }
}

/// V173: Empty modal window opened by "Dokument bearbeiten" in the Bar 1 tab menu,
/// matching `MoreTemplatesOverlayView`'s exact chrome, shadow, and close button.
final class DocumentEditModalOverlayView: UIView {
    var onDismiss: (() -> Void)?

    private let backdropView = UIView()
    private let panel = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.borderWidth = 0.8
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.28
        panel.layer.shadowRadius = 30
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)

        headerBar.backgroundColor = AppTheme.surface
        panel.addSubview(headerBar)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        titleLabel.text = "Dokument bearbeiten"
        titleLabel.font = AppTheme.futuraDemi(17)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        headerBar.addSubview(headerDivider)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let panelW = min(bounds.width - 36, 760)
        let panelH = min(bounds.height - 40, 740)
        panel.frame = CGRect(
            x: round((bounds.width - panelW) * 0.5),
            y: round((bounds.height - panelH) * 0.5),
            width: panelW, height: panelH)

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: max(120, panelW - 128), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: panelW, height: 0.6)
    }

    func presentAnimated(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    @objc private func closeTapped() {
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { [weak self] _ in
            guard let self else { return }
            self.removeFromSuperview()
            self.onDismiss?()
        }
    }
}

final class NotebookTextView: UITextView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        false
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.remove(menu: .standardEdit)
        builder.remove(menu: .lookup)
        builder.remove(menu: .share)
        builder.remove(menu: .replace)
        builder.remove(menu: .format)
        builder.remove(menu: .textStyle)
        builder.remove(menu: .spelling)
        builder.remove(menu: .substitutions)
        builder.remove(menu: .transformations)
        builder.remove(menu: .speech)
    }
}

final class TextEditorHostView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }
}

#if canImport(ImagePlayground)
@MainActor
@available(iOS 18.2, *)
final class ImagePlaygroundBridge: NSObject, ImagePlaygroundViewController.Delegate {
    private let onCreate: (URL) -> Void
    private let onCancel: () -> Void

    init(onCreate: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onCreate = onCreate
        self.onCancel = onCancel
    }

    func imagePlaygroundViewController(_ imagePlaygroundViewController: ImagePlaygroundViewController,
                                       didCreateImageAt imageURL: URL) {
        imagePlaygroundViewController.dismiss(animated: true) { [onCreate] in
            onCreate(imageURL)
        }
    }

    func imagePlaygroundViewControllerDidCancel(_ imagePlaygroundViewController: ImagePlaygroundViewController) {
        imagePlaygroundViewController.dismiss(animated: true) { [onCancel] in
            onCancel()
        }
    }
}
#endif

/// Screen-space live ink rendered by NotebookView's original Core Graphics
/// renderer. It is never converted to PencilKit until Pencil lift.
