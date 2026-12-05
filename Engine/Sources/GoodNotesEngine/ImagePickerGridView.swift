import Photos
import PhotosUI
import UniformTypeIdentifiers
import UIKit

/// Recent Photos grid for the Bilder popover window.
/// V87 updates:
/// - #9: Rounder thumbnail tile corners (15 pt)
/// - #11: Clear German denied-access view when Photos authorization is denied/restricted
/// - #12: `prepareForPresentation()` always resets scroll to top & reloads fresh photos
/// - #13: Smooth hover zoom animation on thumbnail & picker tiles
public final class ImagePickerGridView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    public static let columns: Int = 4
    public static let maxRecentPhotos: Int = 51 // 12 full rows (48) + 3 photos in row 13
    public static let spacing: CGFloat = 8
    public static let horizontalPadding: CGFloat = 14
    public static let tileCornerRadius: CGFloat = 15

    public var onSelectImage: ((UIImage) -> Void)?
    public var onOpenSystemPicker: (() -> Void)?

    private let layout = UICollectionViewFlowLayout()
    private let collectionView: UICollectionView
    private let deniedContainer = UIView()
    private let deniedIconView = UIImageView()
    private let deniedTitleLabel = UILabel()
    private let deniedMessageLabel = UILabel()
    private let openSettingsButton = UIButton(type: .system)
    private let manualPickerButton = UIButton(type: .system)
    private let imageManager = PHCachingImageManager()
    private var assets: [PHAsset] = []
    private var currentAssetIDs: [String] = []
    private var thumbnailCache: [String: UIImage] = [:]
    private var isFetchingImage = false
    private var pendingScrollToTop = false

    /// Exact grid viewport height for 4.5 visible rows at a given popover width.
    public static func preferredGridHeight(forContentWidth width: CGFloat) -> CGFloat {
        let usable = max(120, width - horizontalPadding * 2)
        let side = floor((usable - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return side * 4.5 + spacing * 4 + 8
    }

    public override init(frame: CGRect) {
        layout.scrollDirection = .vertical
        layout.minimumInteritemSpacing = Self.spacing
        layout.minimumLineSpacing = Self.spacing
        layout.sectionInset = UIEdgeInsets(top: 6, left: Self.horizontalPadding,
                                           bottom: 12, right: Self.horizontalPadding)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        backgroundColor = .clear

        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = true
        collectionView.alwaysBounceVertical = false
        collectionView.delaysContentTouches = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(PhotoThumbnailCell.self, forCellWithReuseIdentifier: PhotoThumbnailCell.reuseID)
        collectionView.register(PhotoLibraryTileCell.self, forCellWithReuseIdentifier: PhotoLibraryTileCell.reuseID)
        addSubview(collectionView)

        configureDeniedView()
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureDeniedView() {
        deniedContainer.backgroundColor = .clear
        deniedContainer.isHidden = true
        addSubview(deniedContainer)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        deniedIconView.image = UIImage(systemName: "photo.badge.exclamationmark", withConfiguration: iconCfg)
            ?? UIImage(systemName: "photo", withConfiguration: iconCfg)
        deniedIconView.tintColor = AppTheme.muted
        deniedIconView.contentMode = .scaleAspectFit
        deniedContainer.addSubview(deniedIconView)

        deniedTitleLabel.text = "Zugriff auf Fotos verweigert"
        deniedTitleLabel.font = AppTheme.futuraDemi(16)
        deniedTitleLabel.textColor = AppTheme.ink
        deniedTitleLabel.textAlignment = .center
        deniedTitleLabel.numberOfLines = 2
        deniedContainer.addSubview(deniedTitleLabel)

        deniedMessageLabel.text = "Erlaube den Zugriff in den iPad-Einstellungen, um hier deine letzten Fotos zu sehen, oder wähle Bilder manuell aus."
        deniedMessageLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        deniedMessageLabel.textColor = AppTheme.muted
        deniedMessageLabel.textAlignment = .center
        deniedMessageLabel.numberOfLines = 0
        deniedContainer.addSubview(deniedMessageLabel)

        var settingsStyle = UIButton.Configuration.filled()
        settingsStyle.title = "Einstellungen öffnen"
        settingsStyle.cornerStyle = .capsule
        settingsStyle.baseBackgroundColor = UIColor(red: 0.20, green: 0.66, blue: 0.33, alpha: 1)
        settingsStyle.baseForegroundColor = .white
        settingsStyle.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        openSettingsButton.configuration = settingsStyle
        openSettingsButton.addTarget(self, action: #selector(openSystemSettings), for: .touchUpInside)
        deniedContainer.addSubview(openSettingsButton)

        var manualStyle = UIButton.Configuration.tinted()
        manualStyle.title = "Aus Fotos auswählen"
        manualStyle.cornerStyle = .capsule
        manualStyle.baseForegroundColor = AppTheme.ink
        manualStyle.baseBackgroundColor = AppTheme.ink.withAlphaComponent(0.10)
        manualStyle.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        manualPickerButton.configuration = manualStyle
        manualPickerButton.addTarget(self, action: #selector(openManualPicker), for: .touchUpInside)
        deniedContainer.addSubview(manualPickerButton)
    }

    @objc private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    @objc private func openManualPicker() {
        onOpenSystemPicker?()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        collectionView.frame = bounds
        deniedContainer.frame = bounds
        if !deniedContainer.isHidden {
            let pad: CGFloat = 24
            let contentW = max(120, bounds.width - pad * 2)
            let msgSize = deniedMessageLabel.sizeThatFits(CGSize(width: contentW, height: 140))
            let settingsSize = openSettingsButton.sizeThatFits(CGSize(width: contentW, height: 40))
            let manualSize = manualPickerButton.sizeThatFits(CGSize(width: contentW, height: 40))
            let totalH = 40 + 10 + 22 + 8 + msgSize.height + 16 + max(34, settingsSize.height) + 8 + max(32, manualSize.height)
            var y = max(12, (bounds.height - totalH) * 0.45)
            deniedIconView.frame = CGRect(x: (bounds.width - 44) / 2, y: y, width: 44, height: 40)
            y += 50
            deniedTitleLabel.frame = CGRect(x: pad, y: y, width: contentW, height: 22)
            y += 30
            deniedMessageLabel.frame = CGRect(x: pad, y: y, width: contentW, height: msgSize.height)
            y += msgSize.height + 16
            let sW = min(contentW, max(168, settingsSize.width))
            openSettingsButton.frame = CGRect(x: (bounds.width - sW) / 2, y: y, width: sW, height: max(34, settingsSize.height))
            y += openSettingsButton.frame.height + 8
            let mW = min(contentW, max(168, manualSize.width))
            manualPickerButton.frame = CGRect(x: (bounds.width - mW) / 2, y: y, width: mW, height: max(32, manualSize.height))
        }
        layout.invalidateLayout()
        updateScrollEnabled()
    }

    private func updateScrollEnabled() {
        guard !collectionView.isHidden else { return }
        collectionView.layoutIfNeeded()
        let needsScroll = collectionView.collectionViewLayout.collectionViewContentSize.height >
            collectionView.bounds.height + 1
        collectionView.isScrollEnabled = needsScroll
        collectionView.alwaysBounceVertical = needsScroll
        if !needsScroll && collectionView.contentOffset.y != 0 {
            collectionView.contentOffset = .zero
        }
    }

    /// V87 (#12): Called every time the Images popover opens — resets scroll to
    /// the very top AND refreshes recent photos to pick up newly saved images/screenshots.
    public func prepareForPresentation() {
        isFetchingImage = false
        pendingScrollToTop = true
        collectionView.setContentOffset(.zero, animated: false)
        reloadRecentPhotos()
    }

    public func reloadRecentPhotos() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            showDeniedMessage(false)
            fetchAssetsAsync()
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] newStatus in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if newStatus == .authorized || newStatus == .limited {
                        self.showDeniedMessage(false)
                        self.fetchAssetsAsync()
                    } else {
                        self.assets = []
                        self.currentAssetIDs = []
                        self.showDeniedMessage(true)
                        self.collectionView.reloadData()
                    }
                }
            }
        default:
            assets = []
            currentAssetIDs = []
            showDeniedMessage(true)
            collectionView.reloadData()
        }
    }

    private func showDeniedMessage(_ denied: Bool) {
        deniedContainer.isHidden = !denied
        collectionView.isHidden = denied
        setNeedsLayout()
    }

    private func fetchAssetsAsync() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            // Fetch slightly more than 51 to allow skipping animated GIFs while
            // still filling up to 51 recent photos (normal, Live Photos, screenshots).
            options.fetchLimit = 120
            let fetched = PHAsset.fetchAssets(with: .image, options: options)
            var filteredIDs: [String] = []
            filteredIDs.reserveCapacity(Self.maxRecentPhotos)
            fetched.enumerateObjects { asset, _, stop in
                if !Self.isAnimatedGIF(asset) {
                    filteredIDs.append(asset.localIdentifier)
                    if filteredIDs.count >= Self.maxRecentPhotos {
                        stop.pointee = true
                    }
                }
            }
            let ids = filteredIDs
            DispatchQueue.main.async {
                guard let self else { return }
                // V88 (#12): Skip `reloadData()` when the photo list is unchanged
                // so opening the Images window NEVER flashes/flickers thumbnails!
                let unchanged = (ids == self.currentAssetIDs)
                if !unchanged {
                    self.currentAssetIDs = ids
                    if ids.isEmpty {
                        self.assets = []
                    } else {
                        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
                        var byID: [String: PHAsset] = [:]
                        result.enumerateObjects { asset, _, _ in
                            byID[asset.localIdentifier] = asset
                        }
                        self.assets = ids.compactMap { byID[$0] }
                    }
                    let activeSet = Set(ids)
                    self.thumbnailCache = self.thumbnailCache.filter { activeSet.contains($0.key) }
                    UIView.performWithoutAnimation {
                        self.collectionView.reloadData()
                        self.collectionView.layoutIfNeeded()
                    }
                }
                self.updateScrollEnabled()
                if self.pendingScrollToTop {
                    self.pendingScrollToTop = false
                    self.collectionView.setContentOffset(.zero, animated: false)
                }
            }
        }
    }

    private static func isAnimatedGIF(_ asset: PHAsset) -> Bool {
        let resources = PHAssetResource.assetResources(for: asset)
        for resource in resources {
            if resource.uniformTypeIdentifier.lowercased() == UTType.gif.identifier.lowercased() {
                return true
            }
        }
        return false
    }

    // MARK: UICollectionViewDataSource
    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        assets.count + 1 // Recent photos (max 51) + 1 dashed Photos picker tile
    }

    public func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.item == assets.count {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: PhotoLibraryTileCell.reuseID, for: indexPath) as! PhotoLibraryTileCell
            return cell
        }
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PhotoThumbnailCell.reuseID, for: indexPath) as! PhotoThumbnailCell
        let asset = assets[indexPath.item]
        let targetAssetID = asset.localIdentifier
        cell.representedAssetIdentifier = targetAssetID
        if let cached = thumbnailCache[targetAssetID] {
            cell.imageView.image = cached
            return cell
        }
        cell.imageView.image = nil
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let side = cellSideLength() * scale
        let reqOpts = PHImageRequestOptions()
        reqOpts.deliveryMode = .opportunistic
        reqOpts.resizeMode = .fast
        reqOpts.isNetworkAccessAllowed = true
        cell.requestID = imageManager.requestImage(
            for: asset,
            targetSize: CGSize(width: side, height: side),
            contentMode: .aspectFill,
            options: reqOpts
        ) { [weak self, weak cell] image, info in
            guard let image else { return }
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            DispatchQueue.main.async {
                if !isDegraded {
                    self?.thumbnailCache[targetAssetID] = image
                } else if self?.thumbnailCache[targetAssetID] == nil {
                    self?.thumbnailCache[targetAssetID] = image
                }
                guard let cell, cell.representedAssetIdentifier == targetAssetID else { return }
                cell.imageView.image = image
            }
        }
        return cell
    }

    // MARK: UICollectionViewDelegate
    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if indexPath.item == assets.count {
            onOpenSystemPicker?()
            return
        }
        guard !isFetchingImage, assets.indices.contains(indexPath.item) else { return }
        isFetchingImage = true
        let asset = assets[indexPath.item]
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .exact
        opts.isNetworkAccessAllowed = true
        // Request directly downsampled <= 2048px so high-res 48 MP photos never lag.
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 2048, height: 2048),
            contentMode: .aspectFit,
            options: opts
        ) { [weak self] image, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            if degraded { return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isFetchingImage = false
                if let image {
                    self.onSelectImage?(image)
                }
            }
        }
    }

    // MARK: UICollectionViewDelegateFlowLayout
    private func cellSideLength() -> CGFloat {
        let usable = max(120, collectionView.bounds.width - Self.horizontalPadding * 2)
        return floor((usable - Self.spacing * CGFloat(Self.columns - 1)) / CGFloat(Self.columns))
    }

    public func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let side = cellSideLength()
        return CGSize(width: side, height: side)
    }
}

/// Square rounded thumbnail cell: centered aspect-fill, 15 pt rounded corners (#9),
/// soft inner shadow, and smooth spring hover zoom animation (#13).
private final class PhotoThumbnailCell: UICollectionViewCell {
    static let reuseID = "PhotoThumbnailCell"
    let imageView = UIImageView()
    private let innerShadowLayer = CAShapeLayer()
    private let subtleBorderLayer = CAShapeLayer()
    var representedAssetIdentifier: String?
    var requestID: PHImageRequestID = PHInvalidImageRequestID
    private var isHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let r = ImagePickerGridView.tileCornerRadius
        contentView.backgroundColor = UIColor.secondarySystemFill
        contentView.layer.cornerRadius = r
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        contentView.addSubview(imageView)

        innerShadowLayer.fillRule = .evenOdd
        innerShadowLayer.fillColor = UIColor.black.cgColor
        innerShadowLayer.shadowColor = UIColor(white: 0.45, alpha: 1).cgColor
        innerShadowLayer.shadowOpacity = 0.34
        innerShadowLayer.shadowRadius = 4.5
        innerShadowLayer.shadowOffset = .zero
        contentView.layer.addSublayer(innerShadowLayer)

        subtleBorderLayer.fillColor = UIColor.clear.cgColor
        subtleBorderLayer.strokeColor = UIColor(white: 0.65, alpha: 0.35).cgColor
        subtleBorderLayer.lineWidth = 1
        contentView.layer.addSublayer(subtleBorderLayer)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            setHovered(true)
        case .ended, .cancelled, .failed:
            setHovered(false)
        default:
            break
        }
    }

    private func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        layer.zPosition = hovered ? 12 : 0
        UIView.animate(withDuration: 0.18, delay: 0,
                       usingSpringWithDamping: 0.76, initialSpringVelocity: 0.4,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = hovered ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if requestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
        isHovered = false
        layer.zPosition = 0
        transform = .identity
        representedAssetIdentifier = nil
        imageView.image = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds
        let r = ImagePickerGridView.tileCornerRadius
        let outer = UIBezierPath(rect: contentView.bounds.insetBy(dx: -16, dy: -16))
        let inner = UIBezierPath(roundedRect: contentView.bounds, cornerRadius: r)
        outer.append(inner)
        innerShadowLayer.frame = contentView.bounds
        innerShadowLayer.path = outer.cgPath
        subtleBorderLayer.frame = contentView.bounds
        subtleBorderLayer.path = UIBezierPath(
            roundedRect: contentView.bounds.insetBy(dx: 0.5, dy: 0.5),
            cornerRadius: r).cgPath
    }
}

/// Dashed rounded box with Photos icon opening Apple's native PHPickerViewController.
private final class PhotoLibraryTileCell: UICollectionViewCell {
    static let reuseID = "PhotoLibraryTileCell"
    private let dashedBorder = CAShapeLayer()
    private let iconView = UIImageView()
    private var isHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let r = ImagePickerGridView.tileCornerRadius
        contentView.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.06)
                : UIColor.black.withAlphaComponent(0.035)
        }
        contentView.layer.cornerRadius = r
        contentView.clipsToBounds = true

        dashedBorder.fillColor = UIColor.clear.cgColor
        dashedBorder.lineWidth = 1.6
        dashedBorder.lineDashPattern = [5, 4]
        dashedBorder.lineCap = .round
        contentView.layer.addSublayer(dashedBorder)

        iconView.image = UIImage(named: "B03ImageGreen", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal) ??
            UIImage(systemName: "photo.on.rectangle.angled",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium))
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = AppTheme.ink.withAlphaComponent(0.82)
        contentView.addSubview(iconView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            setHovered(true)
        case .ended, .cancelled, .failed:
            setHovered(false)
        default:
            break
        }
    }

    private func setHovered(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        layer.zPosition = hovered ? 12 : 0
        UIView.animate(withDuration: 0.18, delay: 0,
                       usingSpringWithDamping: 0.76, initialSpringVelocity: 0.4,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = hovered ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        layer.zPosition = 0
        transform = .identity
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = max(1, ImagePickerGridView.tileCornerRadius - 1)
        let inset = contentView.bounds.insetBy(dx: 1.2, dy: 1.2)
        dashedBorder.frame = contentView.bounds
        dashedBorder.path = UIBezierPath(roundedRect: inset, cornerRadius: r).cgPath
        dashedBorder.strokeColor = AppTheme.ink.withAlphaComponent(0.38).cgColor
        iconView.frame = contentView.bounds.insetBy(dx: 14, dy: 14)
    }
}

// MARK: - Image Tool Settings (V91 #4: Locked Images 2-Column Square Grid)

/// Interactive unlock pill with smooth hover lift, border glow, and spring press feedback.
private final class LockedImageUnlockButton: AccessoryButton {
    private let iconView = UIImageView()
    private let titleLbl = UILabel()
    private let greenTint = UIColor(red: 0.18, green: 0.65, blue: 0.32, alpha: 1)

    init(title: String = "Entsperren", icon: UIImage?) {
        super.init(frame: .zero)
        highlightsSurface = false
        layer.cornerRadius = 15
        layer.borderWidth = 1
        clipsToBounds = true

        iconView.image = icon
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleLbl.text = title
        titleLbl.font = AppTheme.futuraDemi(12.5)
        titleLbl.textColor = greenTint
        titleLbl.textAlignment = .center
        titleLbl.isUserInteractionEnabled = false
        addSubview(titleLbl)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
        applyVisualState(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:icon:)") }

    override var isHighlighted: Bool {
        didSet { applyVisualState(animated: true) }
    }

    override var isPencilHovered: Bool {
        didSet { applyVisualState(animated: true) }
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    private func applyVisualState(animated: Bool) {
        let active = isHighlighted
        let hovered = isPencilHovered
        let bg: UIColor
        let border: UIColor
        let scale: CGFloat
        if active {
            bg = greenTint.withAlphaComponent(0.28)
            border = greenTint.withAlphaComponent(0.60)
            scale = 0.94
        } else if hovered {
            bg = greenTint.withAlphaComponent(0.22)
            border = greenTint.withAlphaComponent(0.42)
            scale = 1.03
        } else {
            bg = greenTint.withAlphaComponent(0.13)
            border = greenTint.withAlphaComponent(0.22)
            scale = 1.0
        }
        let apply = {
            self.backgroundColor = bg
            self.layer.borderColor = border.cgColor
            self.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0,
                           usingSpringWithDamping: 0.78, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        let iconS: CGFloat = 14
        let textW = titleLbl.sizeThatFits(CGSize(width: bounds.width, height: h)).width
        let gap: CGFloat = 5
        let total = iconS + gap + textW
        let startX = max(6, (bounds.width - total) * 0.5)
        iconView.frame = CGRect(x: startX, y: (h - iconS) * 0.5, width: iconS, height: iconS)
        titleLbl.frame = CGRect(x: startX + iconS + gap, y: 0,
                                width: min(textW + 2, max(1, bounds.width - startX - iconS - gap - 4)),
                                height: h)
    }
}

/// Settings panel inside the Bilder window: section header "Gesperrte Bilder",
/// description below, and a clean 2-per-row square thumbnail grid showing ONLY
/// each square image and its interactive "Entsperren" button underneath (V91 #4).
public final class ImageToolSettingsView: UIView {
    public struct LockedItem {
        public let strokeID: UUID
        public let assetID: UUID?
        public let cropRect: CGRect?
        public let indexLabel: String
    }

    public var onUnlock: ((UUID) -> Void)?
    public var onUnlockAll: (() -> Void)?

    private let sectionTitleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let scrollView = UIScrollView()
    private let emptyContainer = UIView()
    private let emptyIconView = UIImageView()
    private let emptyTitleLabel = UILabel()
    private let emptyHintLabel = UILabel()
    private let unlockAllButton = LockedImageUnlockButton(
        title: "Alle entsperren",
        icon: ImageToolSettingsView.scaledAsset("B01UnlockGreen", size: 16)
    )
    private var tileViews: [UIView] = []
    private var items: [LockedItem] = []

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        sectionTitleLabel.text = "Gesperrte Bilder"
        sectionTitleLabel.font = AppTheme.futuraDemi(16)
        sectionTitleLabel.textColor = AppTheme.ink
        addSubview(sectionTitleLabel)

        subtitleLabel.text = "Gesperrte Bilder liegen im Hintergrund und lassen sich nicht auswählen."
        subtitleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.textColor = AppTheme.muted
        subtitleLabel.numberOfLines = 2
        addSubview(subtitleLabel)

        scrollView.backgroundColor = .clear
        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = false
        addSubview(scrollView)

        unlockAllButton.layer.cornerRadius = 18
        unlockAllButton.addTarget(self, action: #selector(unlockAllTapped), for: .touchUpInside)
        unlockAllButton.isHidden = true
        addSubview(unlockAllButton)

        emptyContainer.backgroundColor = .clear
        addSubview(emptyContainer)

        emptyIconView.image = UIImage(named: "B01UnlockGreen", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal) ??
            UIImage(systemName: "lock.open",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 32, weight: .regular))
        emptyIconView.tintColor = AppTheme.muted
        emptyIconView.contentMode = .scaleAspectFit
        emptyContainer.addSubview(emptyIconView)

        emptyTitleLabel.text = "Keine gesperrten Bilder"
        emptyTitleLabel.font = AppTheme.futuraDemi(15)
        emptyTitleLabel.textColor = AppTheme.ink
        emptyTitleLabel.textAlignment = .center
        emptyContainer.addSubview(emptyTitleLabel)

        emptyHintLabel.text = "Wähle ein Bild mit dem Lasso und tippe im …-Menü auf „Sperren“."
        emptyHintLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        emptyHintLabel.textColor = AppTheme.muted
        emptyHintLabel.textAlignment = .center
        emptyHintLabel.numberOfLines = 0
        emptyContainer.addSubview(emptyHintLabel)
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    public func reload(lockedStrokes: [InkStroke]) {
        items = lockedStrokes.enumerated().map { idx, stroke in
            LockedItem(strokeID: stroke.id,
                       assetID: stroke.imageAssetID,
                       cropRect: stroke.imageCropRect,
                       indexLabel: "Bild \(idx + 1)")
        }
        tileViews.forEach { $0.removeFromSuperview() }
        tileViews.removeAll()

        let empty = items.isEmpty
        emptyContainer.isHidden = !empty
        scrollView.isHidden = empty
        unlockAllButton.isHidden = items.count < 2

        for (index, item) in items.enumerated() {
            let tile = makeTile(for: item, tag: index)
            scrollView.addSubview(tile)
            tileViews.append(tile)
        }
        setNeedsLayout()
    }

    private func makeTile(for item: LockedItem, tag: Int) -> UIView {
        let card = UIView()
        card.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.07)
                : UIColor.black.withAlphaComponent(0.04)
        }
        card.layer.cornerRadius = 14
        card.layer.borderWidth = 0.75
        card.layer.borderColor = AppTheme.border.cgColor
        card.clipsToBounds = true

        let thumb = UIImageView()
        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.layer.cornerRadius = 10
        thumb.backgroundColor = UIColor.secondarySystemFill
        if let assetID = item.assetID {
            thumb.image = ImageAssetStore.shared.displayImage(for: assetID, cropRect: item.cropRect)
        }
        thumb.tag = 101
        card.addSubview(thumb)

        let button = LockedImageUnlockButton(
            title: "Entsperren",
            icon: Self.scaledAsset("B01UnlockGreen", size: 14)
        )
        button.tag = tag
        button.addTarget(self, action: #selector(unlockRowTapped(_:)), for: .touchUpInside)
        button.accessibilityIdentifier = "unlockButton"
        card.addSubview(button)
        return card
    }

    private static func scaledAsset(_ name: String, size: CGFloat) -> UIImage? {
        guard let raw = UIImage(named: name, in: GoodNotesEngineResources.bundle, compatibleWith: nil) else { return nil }
        let target = CGSize(width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            raw.draw(in: CGRect(origin: .zero, size: target))
        }.withRenderingMode(.alwaysOriginal)
    }

    @objc private func unlockRowTapped(_ sender: UIButton) {
        guard items.indices.contains(sender.tag) else { return }
        onUnlock?(items[sender.tag].strokeID)
    }

    @objc private func unlockAllTapped() {
        onUnlockAll?()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 14
        let contentW = max(120, bounds.width - pad * 2)

        sectionTitleLabel.frame = CGRect(x: pad, y: 2, width: contentW, height: 22)
        let subSize = subtitleLabel.sizeThatFits(CGSize(width: contentW, height: 60))
        subtitleLabel.frame = CGRect(x: pad, y: sectionTitleLabel.frame.maxY + 4,
                                     width: contentW, height: subSize.height)
        let bodyTop = subtitleLabel.frame.maxY + 12

        if !emptyContainer.isHidden {
            emptyContainer.frame = CGRect(x: 0, y: bodyTop, width: bounds.width,
                                          height: max(0, bounds.height - bodyTop))
            let hintSize = emptyHintLabel.sizeThatFits(CGSize(width: contentW - 16, height: 100))
            let totalH = 38 + 10 + 22 + 8 + hintSize.height
            var y = max(12, (emptyContainer.bounds.height - totalH) * 0.44)
            emptyIconView.frame = CGRect(x: (bounds.width - 42) / 2, y: y, width: 42, height: 38)
            y += 48
            emptyTitleLabel.frame = CGRect(x: pad, y: y, width: contentW, height: 22)
            y += 30
            emptyHintLabel.frame = CGRect(x: pad + 8, y: y, width: contentW - 16, height: hintSize.height)
            return
        }

        let footerH: CGFloat = unlockAllButton.isHidden ? 0 : 48
        scrollView.frame = CGRect(x: 0, y: bodyTop,
                                  width: bounds.width,
                                  height: max(0, bounds.height - bodyTop - footerH))
        let colGap: CGFloat = 10
        let rowGap: CGFloat = 10
        let tileW = floor((contentW - colGap) * 0.5)
        let innerPad: CGFloat = 8
        let thumbSide = max(44, tileW - innerPad * 2)
        let btnH: CGFloat = 32
        let tileH = innerPad + thumbSide + 8 + btnH + innerPad

        for (index, card) in tileViews.enumerated() {
            let col = index % 2
            let row = index / 2
            let x = pad + CGFloat(col) * (tileW + colGap)
            let y = 2 + CGFloat(row) * (tileH + rowGap)
            card.frame = CGRect(x: x, y: y, width: tileW, height: tileH)
            card.viewWithTag(101)?.frame = CGRect(x: innerPad, y: innerPad,
                                                  width: thumbSide, height: thumbSide)
            if let button = card.subviews.first(where: { $0.accessibilityIdentifier == "unlockButton" }) as? AccessoryButton {
                button.setRestingFrame(CGRect(x: innerPad, y: innerPad + thumbSide + 8,
                                              width: thumbSide, height: btnH))
            }
        }
        let rows = (tileViews.count + 1) / 2
        let totalHeight = rows > 0 ? (2 + CGFloat(rows) * tileH + CGFloat(max(0, rows - 1)) * rowGap + 8) : 0
        scrollView.contentSize = CGSize(width: bounds.width, height: totalHeight)
        let needsScroll = scrollView.contentSize.height > scrollView.bounds.height + 1
        scrollView.isScrollEnabled = needsScroll
        scrollView.alwaysBounceVertical = needsScroll
        if !unlockAllButton.isHidden {
            let btnW = min(contentW, 196)
            unlockAllButton.setRestingFrame(CGRect(x: (bounds.width - btnW) / 2,
                                                   y: bounds.height - footerH + 6,
                                                   width: btnW, height: 36))
        }
    }
}
