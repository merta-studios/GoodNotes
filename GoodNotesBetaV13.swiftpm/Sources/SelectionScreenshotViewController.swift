import UIKit
import Photos

// A zoomable, pannable preview of paper ink only; no selection UI is baked in.
final class SelectionScreenshotViewController: UIViewController, UIScrollViewDelegate {
    private let image: UIImage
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
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError("Use init(image:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface
        scrollView.delegate = self
        scrollView.backgroundColor = AppTheme.surface
        scrollView.maximumZoomScale = 8
        scrollView.bouncesZoom = true
        view.addSubview(scrollView)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.frame = CGRect(origin: .zero, size: image.size)
        scrollView.addSubview(imageView)
        scrollView.contentSize = image.size
        header.backgroundColor = AppTheme.surface
        view.addSubview(header)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        header.addSubview(closeButton)
        func configure(_ button: UIButton, title: String, symbol: String) {
            #if compiler(>=6.2)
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
        let top = view.safeAreaInsets.top
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: top + 65)
        closeButton.frame = CGRect(x: 16, y: top + 7, width: 52, height: 52)
        shareButton.frame = CGRect(x: header.bounds.maxX - 128, y: top + 8,
                                   width: 112, height: 48)
        saveButton.frame = CGRect(x: shareButton.frame.minX - 182, y: top + 8,
                                  width: 174, height: 48)
        status.frame = CGRect(x: 80, y: top + 12,
                              width: max(0, saveButton.frame.minX - 85), height: 40)
        let footer = view.safeAreaInsets.bottom
        let newFrame = CGRect(x: 0, y: header.frame.maxY, width: view.bounds.width,
                              height: view.bounds.height - header.frame.maxY - footer)
        if scrollView.frame.size != newFrame.size {
            scrollView.frame = newFrame
            let fit = min(newFrame.width / max(1, image.size.width),
                          newFrame.height / max(1, image.size.height))
            scrollView.minimumZoomScale = min(fit, 1)
            scrollView.zoomScale = scrollView.minimumZoomScale
        } else { scrollView.frame = newFrame }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func close() { dismiss(animated: true) }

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
