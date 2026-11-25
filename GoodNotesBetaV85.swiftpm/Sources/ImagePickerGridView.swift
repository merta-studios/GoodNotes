import Photos
import PhotosUI
import UniformTypeIdentifiers
import UIKit

/// V85 (#22): Recent Photos grid for the Bilder popover window.
/// Shows 4 thumbnails per row, 4.5 visible rows to cue vertical scrolling,
/// up to 51 recent non-GIF/non-video images (12 full rows + 3 in row 13),
/// followed immediately by a rounded dashed Photos picker tile (slot 4 of row 13).
final class ImagePickerGridView: UIView, UICollectionViewDataSource,
                                 UICollectionViewDelegateFlowLayout {
    static let columns: Int = 4
    static let maxRecentPhotos: Int = 51 // 12 full rows (48) + 3 photos in row 13
    static let spacing: CGFloat = 8
    static let horizontalPadding: CGFloat = 14

    var onSelectImage: ((UIImage) -> Void)?
    var onOpenSystemPicker: (() -> Void)?

    private let layout = UICollectionViewFlowLayout()
    private let collectionView: UICollectionView
    private let statusLabel = UILabel()
    private let imageManager = PHCachingImageManager()
    private var assets: [PHAsset] = []
    private var hasLoadedOnce = false
    private var isFetchingImage = false

    /// Exact grid viewport height for 4.5 visible rows at a given popover width.
    static func preferredGridHeight(forContentWidth width: CGFloat) -> CGFloat {
        let usable = max(120, width - horizontalPadding * 2)
        let side = floor((usable - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return side * 4.5 + spacing * 4 + 4
    }

    override init(frame: CGRect) {
        layout.scrollDirection = .vertical
        layout.minimumInteritemSpacing = Self.spacing
        layout.minimumLineSpacing = Self.spacing
        layout.sectionInset = UIEdgeInsets(top: 4, left: Self.horizontalPadding,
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

        statusLabel.font = AppTheme.futuraDemi(12)
        statusLabel.textColor = AppTheme.muted
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.isHidden = true
        addSubview(statusLabel)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let statusHeight: CGFloat = statusLabel.isHidden ? 0 : 34
        collectionView.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                      height: max(0, bounds.height - statusHeight))
        statusLabel.frame = CGRect(x: 16, y: bounds.height - statusHeight,
                                   width: max(0, bounds.width - 32), height: statusHeight)
        layout.invalidateLayout()
        updateScrollEnabled()
    }

    private func updateScrollEnabled() {
        collectionView.layoutIfNeeded()
        let needsScroll = collectionView.collectionViewLayout.collectionViewContentSize.height >
            collectionView.bounds.height + 1
        collectionView.isScrollEnabled = needsScroll
        collectionView.alwaysBounceVertical = needsScroll
        if !needsScroll && collectionView.contentOffset.y != 0 {
            collectionView.contentOffset = .zero
        }
    }

    func reloadRecentPhotos() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            statusLabel.isHidden = true
            fetchAssetsAsync()
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] newStatus in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if newStatus == .authorized || newStatus == .limited {
                        self.statusLabel.isHidden = true
                        self.fetchAssetsAsync()
                    } else {
                        self.assets = []
                        self.statusLabel.text = "Tippe auf das Foto-Symbol, um Bilder auszuwählen."
                        self.statusLabel.isHidden = false
                        self.collectionView.reloadData()
                        self.setNeedsLayout()
                    }
                }
            }
        default:
            assets = []
            statusLabel.text = "Tippe auf das Foto-Symbol, um Bilder auszuwählen."
            statusLabel.isHidden = false
            collectionView.reloadData()
            setNeedsLayout()
        }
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
                self.hasLoadedOnce = true
                self.collectionView.reloadData()
                self.updateScrollEnabled()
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
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        assets.count + 1 // Recent photos (max 51) + 1 dashed Photos picker tile
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.item == assets.count {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: PhotoLibraryTileCell.reuseID, for: indexPath) as! PhotoLibraryTileCell
            return cell
        }
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PhotoThumbnailCell.reuseID, for: indexPath) as! PhotoThumbnailCell
        let asset = assets[indexPath.item]
        cell.representedAssetIdentifier = asset.localIdentifier
        cell.imageView.image = nil
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let side = cellSideLength() * scale
        let reqOpts = PHImageRequestOptions()
        reqOpts.deliveryMode = .opportunistic
        reqOpts.resizeMode = .fast
        reqOpts.isNetworkAccessAllowed = true
        let targetAssetID = asset.localIdentifier
        cell.requestID = imageManager.requestImage(
            for: asset,
            targetSize: CGSize(width: side, height: side),
            contentMode: .aspectFill,
            options: reqOpts
        ) { [weak cell] image, _ in
            guard let image else { return }
            DispatchQueue.main.async {
                guard let cell, cell.representedAssetIdentifier == targetAssetID else { return }
                cell.imageView.image = image
            }
        }
        return cell
    }

    // MARK: UICollectionViewDelegate
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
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

    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let side = cellSideLength()
        return CGSize(width: side, height: side)
    }
}

/// Square rounded thumbnail cell: centered aspect-fill + soft light-gray inner shadow.
private final class PhotoThumbnailCell: UICollectionViewCell {
    static let reuseID = "PhotoThumbnailCell"
    let imageView = UIImageView()
    private let innerShadowLayer = CAShapeLayer()
    private let subtleBorderLayer = CAShapeLayer()
    var representedAssetIdentifier: String?
    var requestID: PHImageRequestID = PHInvalidImageRequestID

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor.secondarySystemFill
        contentView.layer.cornerRadius = 10
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        contentView.addSubview(imageView)

        // Crisp light-gray inner shadow framed inside the rounded corners.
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
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func prepareForReuse() {
        super.prepareForReuse()
        if requestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
        representedAssetIdentifier = nil
        imageView.image = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds
        let r: CGFloat = 10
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.06)
                : UIColor.black.withAlphaComponent(0.035)
        }
        contentView.layer.cornerRadius = 10
        contentView.clipsToBounds = true

        dashedBorder.fillColor = UIColor.clear.cgColor
        dashedBorder.lineWidth = 1.6
        dashedBorder.lineDashPattern = [5, 4]
        dashedBorder.lineCap = .round
        contentView.layer.addSublayer(dashedBorder)

        let cfg = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        iconView.image = UIImage(systemName: "photo.on.rectangle.angled", withConfiguration: cfg)
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = AppTheme.ink.withAlphaComponent(0.82)
        contentView.addSubview(iconView)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = contentView.bounds.insetBy(dx: 1.2, dy: 1.2)
        dashedBorder.frame = contentView.bounds
        dashedBorder.path = UIBezierPath(roundedRect: inset, cornerRadius: 9).cgPath
        dashedBorder.strokeColor = AppTheme.ink.withAlphaComponent(0.38).cgColor
        iconView.frame = contentView.bounds.insetBy(dx: 14, dy: 14)
    }
}
