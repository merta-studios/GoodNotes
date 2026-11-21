import UIKit
import Photos

// A zoomable, pannable preview of paper ink only; no selection UI is baked in.
final class SelectionScreenshotViewController: UIViewController, UIScrollViewDelegate {
    private let image: UIImage
    private let card = UIView()
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let header = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let saveButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let status = UILabel()

    init(image: UIImage) {
        self.image = image
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
    }
    required init?(coder: NSCoder) { fatalError("Use init(image:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.58)
        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 24
        card.clipsToBounds = true
        view.addSubview(card)
        scrollView.delegate = self
        scrollView.backgroundColor = AppTheme.surface
        scrollView.maximumZoomScale = 8
        scrollView.bouncesZoom = true
        card.addSubview(scrollView)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.frame = CGRect(origin: .zero, size: image.size)
        scrollView.addSubview(imageView)
        scrollView.contentSize = image.size
        header.backgroundColor = AppTheme.surface
        card.addSubview(header)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        header.addSubview(closeButton)
        func configure(_ button: UIButton, title: String, symbol: String) {
            #if compiler(>=6.0)
            var config: UIButton.Configuration
            if #available(iOS 26.0, *) { config = .glass() }
            else { config = .filled() }
            #else
            var config = UIButton.Configuration.filled()
            #endif
            config.title = title
            config.image = UIImage(systemName: symbol)
            config.imagePadding = 7
            config.cornerStyle = .capsule
            config.baseForegroundColor = AppTheme.ink
            button.configuration = config
            button.accessibilityLabel = title
            header.addSubview(button)
        }
        configure(saveButton, title: "In Fotos sichern", symbol: "square.and.arrow.down")
        configure(shareButton, title: "Teilen", symbol: "square.and.arrow.up")
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        shareButton.addTarget(self, action: #selector(share), for: .touchUpInside)
        status.font = AppTheme.futuraDemi(13)
        status.textColor = AppTheme.ink
        status.textAlignment = .center
        header.addSubview(status)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let side = max(280, min(590, view.bounds.width - 48,
                                view.bounds.height - view.safeAreaInsets.top -
                                view.safeAreaInsets.bottom - 72))
        card.frame = CGRect(x: (view.bounds.width - side) / 2,
                            y: (view.bounds.height - side) / 2,
                            width: side, height: side)
        header.frame = CGRect(x: 0, y: 0, width: side, height: 116)
        closeButton.frame = CGRect(x: 12, y: 10, width: 48, height: 48)
        shareButton.frame = CGRect(x: side - 122, y: 10, width: 110, height: 46)
        saveButton.frame = CGRect(x: max(65, shareButton.frame.minX - 177), y: 10,
                                  width: 169, height: 46)
        status.frame = CGRect(x: 20, y: 67, width: side - 40, height: 34)
        let newFrame = CGRect(x: 12, y: 116, width: side - 24, height: side - 128)
        if scrollView.frame.size != newFrame.size {
            scrollView.frame = newFrame
            let fit = min(newFrame.width / max(1, image.size.width),
                          newFrame.height / max(1, image.size.height))
            scrollView.minimumZoomScale = min(fit, 1)
            scrollView.zoomScale = scrollView.minimumZoomScale
        } else { scrollView.frame = newFrame }
        centerImage()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }
    private func centerImage() {
        scrollView.contentInset = UIEdgeInsets(
            top: max(0, (scrollView.bounds.height - scrollView.contentSize.height) / 2),
            left: max(0, (scrollView.bounds.width - scrollView.contentSize.width) / 2),
            bottom: 0, right: 0)
    }

    @objc private func close() {
        closeButton.feedback(in: view)
        dismiss(animated: true)
    }

    @objc private func share() {
        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = shareButton
        controller.popoverPresentationController?.sourceRect = shareButton.bounds
        present(controller, animated: true)
    }

    @objc private func save() {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] permission in
            guard let self else { return }
            guard permission == .authorized || permission == .limited else {
                DispatchQueue.main.async { self.status.text = "Fotos-Zugriff verweigert" }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAsset(from: self.image)
            }) { success, _ in
                DispatchQueue.main.async {
                    self.status.text = success ? "In Fotos gesichert" : "Speichern fehlgeschlagen"
                }
            }
        }
    }
}
