import Photos
import UIKit

/// V85 (#20): Custom in-app screenshot preview overlay hosted inside `NotebookView`
/// below `hoverOverlay` so the Apple Pencil shadow stays visible over the entire
/// window. Features a dimmed backdrop (tap outside to close), semi-transparent
/// card chrome so white screenshot edges stay clearly distinguishable, full
/// pinch-zoom + pan, and triggers the app's floating black pill notice on save.
final class ScreenshotOverlayView: UIView, UIScrollViewDelegate {
    private let image: UIImage
    var onClose: (() -> Void)?
    var onSavedToPhotos: (() -> Void)?
    var onShareRequested: ((UIImage, UIView) -> Void)?

    private let backdropView = UIView()
    private let cardView = UIView()
    private let cardBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let cardTint = UIView()
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let buttonBar = UIView()
    private let saveButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private var lastScrollBounds: CGSize = .zero
    private var isSaving = false

    init(image: UIImage) {
        self.image = image
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.46)
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped))
        backdropView.addGestureRecognizer(dismissTap)
        addSubview(backdropView)

        // Semi-transparent chrome (blur + subtle neutral tint, NOT solid opaque
        // white) so bright/white paper screenshot edges stand out cleanly.
        cardView.backgroundColor = .clear
        cardView.layer.cornerRadius = 26
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.22)
                : UIColor.black.withAlphaComponent(0.14)
        }.cgColor
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.24
        cardView.layer.shadowRadius = 26
        cardView.layer.shadowOffset = CGSize(width: 0, height: 10)
        addSubview(cardView)

        cardBlur.layer.cornerRadius = 26
        cardBlur.clipsToBounds = true
        cardView.addSubview(cardBlur)

        cardTint.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.14, alpha: 0.42)
                : UIColor(white: 0.56, alpha: 0.24)
        }
        cardTint.isUserInteractionEnabled = false
        cardBlur.contentView.addSubview(cardTint)

        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = true
        scrollView.bouncesZoom = true
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 8
        scrollView.backgroundColor = .clear
        cardBlur.contentView.addSubview(scrollView)

        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.layer.shadowColor = UIColor.black.cgColor
        imageView.layer.shadowOpacity = 0.22
        imageView.layer.shadowRadius = 10
        imageView.layer.shadowOffset = CGSize(width: 0, height: 3)
        scrollView.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        closeButton.addTarget(self, action: #selector(closePressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(closeButton)

        buttonBar.backgroundColor = .clear
        cardBlur.contentView.addSubview(buttonBar)

        configureOpaqueActionButton(saveButton, title: "In Fotos sichern", systemImage: "square.and.arrow.down")
        saveButton.addTarget(self, action: #selector(savePressed), for: .touchUpInside)
        buttonBar.addSubview(saveButton)

        configureOpaqueActionButton(shareButton, title: "Teilen", systemImage: "square.and.arrow.up")
        shareButton.addTarget(self, action: #selector(sharePressed), for: .touchUpInside)
        buttonBar.addSubview(shareButton)
    }

    required init?(coder: NSCoder) { fatalError("Use init(image:)") }

    private func configureOpaqueActionButton(_ button: UIButton, title: String, systemImage: String) {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.image = UIImage(systemName: systemImage)
        config.imagePadding = 8
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(white: 0.20, alpha: 1) : .white
        }
        config.baseForegroundColor = AppTheme.ink
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var attrs = incoming
            attrs.font = AppTheme.futuraDemi(15)
            return attrs
        }
        button.configuration = config
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.14
        button.layer.shadowRadius = 8
        button.layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let marginX: CGFloat = max(24, min(64, bounds.width * 0.08))
        let marginY: CGFloat = max(28, min(64, bounds.height * 0.09))
        let cardW = min(760, max(300, bounds.width - marginX * 2))
        let cardH = min(660, max(300, bounds.height - marginY * 2))
        cardView.frame = CGRect(
            x: (bounds.width - cardW) / 2,
            y: (bounds.height - cardH) / 2,
            width: cardW, height: cardH
        )
        cardBlur.frame = cardView.bounds
        cardTint.frame = cardBlur.bounds
        closeButton.frame = CGRect(x: cardW - 60, y: 12, width: 46, height: 46)
        buttonBar.frame = CGRect(x: 16, y: cardH - 68, width: cardW - 32, height: 52)
        let btnW: CGFloat = min(195, (buttonBar.bounds.width - 14) / 2)
        let totalBtnsW = btnW * 2 + 14
        let startX = (buttonBar.bounds.width - totalBtnsW) / 2
        saveButton.frame = CGRect(x: startX, y: 4, width: btnW, height: 44)
        shareButton.frame = CGRect(x: startX + btnW + 14, y: 4, width: btnW, height: 44)

        let stageFrame = CGRect(x: 20, y: 66, width: cardW - 40, height: max(80, cardH - 146))
        scrollView.frame = stageFrame
        if stageFrame.size != lastScrollBounds {
            lastScrollBounds = stageFrame.size
            resetZoomToFit()
        } else {
            centerImageView()
        }
    }

    private func resetZoomToFit() {
        let stage = scrollView.bounds.size
        guard stage.width > 1, stage.height > 1 else { return }
        let imgW = max(1, image.size.width)
        let imgH = max(1, image.size.height)
        let fit = min(stage.width / imgW, stage.height / imgH)
        let fittedSize = CGSize(width: max(1, imgW * fit), height: max(1, imgH * fit))
        scrollView.zoomScale = 1
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 8
        imageView.frame = CGRect(origin: .zero, size: fittedSize)
        scrollView.contentSize = fittedSize
        centerImageView()
    }

    private func centerImageView() {
        let boundsSize = scrollView.bounds.size
        let contentSize = scrollView.contentSize
        let offsetX = max(0, (boundsSize.width - contentSize.width) * 0.5)
        let offsetY = max(0, (boundsSize.height - contentSize.height) * 0.5)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX,
                                               bottom: offsetY, right: offsetX)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImageView() }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.05 {
            scrollView.setZoomScale(1, animated: true)
        } else {
            let point = gesture.location(in: imageView)
            let zoom: CGFloat = 2.6
            let w = scrollView.bounds.width / zoom
            let h = scrollView.bounds.height / zoom
            let rect = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
            scrollView.zoom(to: rect, animated: true)
        }
    }

    @objc private func backdropTapped() { onClose?() }
    @objc private func closePressed() { onClose?() }

    // V99 (#7): Fully absorb all touches so nothing behind the screenshot window can receive input.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    @objc private func savePressed() {
        guard !isSaving else { return }
        isSaving = true
        let targetImage = image
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self?.isSaving = false }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: targetImage)
            }) { [weak self] saved, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isSaving = false
                    if saved {
                        self.onSavedToPhotos?()
                    }
                }
            }
        }
    }

    @objc private func sharePressed() {
        onShareRequested?(image, shareButton)
    }
}
