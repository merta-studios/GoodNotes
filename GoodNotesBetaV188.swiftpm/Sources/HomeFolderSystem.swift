import UIKit

// MARK: - V188 (#13, #14, #16): Home Folder Model, Persistence, Graphic, Modal & Chevron Menu

/// Sort order inside the Home Screen Filter menu. Persisted across launches & returns to Home.
enum HomeDocumentSort: String, CaseIterable {
    case lastModified = "Letzte Änderung"
    case oldest = "Älteste"
    case alphabet = "Alphabet"
    case kind = "Art"

    private static let defaultsKey = "goodnotes.home.sortOrder"

    static var persisted: HomeDocumentSort {
        get {
            guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
                  let val = HomeDocumentSort(rawValue: raw) else {
                return .lastModified
            }
            return val
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }
}

/// Persisted folder metadata (V188 #14: folders only — no notebooks/documents persisted yet).
struct HomeFolderItem: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var colorHex: String
    var iconName: String?
    var parentID: UUID?
    let createdAt: Date
    var updatedAt: Date

    static let defaultColorHex = "6EC35E" // Built-in standard palette green
    static let maxNameLength = 50
}

/// Built-in 21-item folder icon catalogue (`7 columns × 3 rows`): slot 0 = no icon + 20 SF Symbols.
enum HomeFolderIconCatalog {
    static let items: [String?] = [
        nil,
        "book.closed.fill",
        "graduationcap.fill",
        "briefcase.fill",
        "star.fill",
        "heart.fill",
        "lightbulb.fill",
        "pencil",
        "doc.text.fill",
        "function",
        "atom",
        "globe.europe.africa.fill",
        "music.note",
        "paintbrush.fill",
        "camera.fill",
        "calendar",
        "checklist",
        "house.fill",
        "leaf.fill",
        "airplane",
        "archivebox.fill",
    ]
}

// MARK: - Persistent JSON Folder Store (Application Support)

@MainActor
final class HomeFolderStore {
    static let shared = HomeFolderStore()

    private(set) var allFolders: [HomeFolderItem] = []
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = base.appendingPathComponent("GoodNotesAdvanced", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("home_folders_v1.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            allFolders = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([HomeFolderItem].self, from: data) {
            allFolders = decoded
        } else {
            allFolders = []
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(allFolders) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func sanitizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= HomeFolderItem.maxNameLength { return trimmed }
        return String(trimmed.prefix(HomeFolderItem.maxNameLength))
    }

    func folder(withID id: UUID) -> HomeFolderItem? {
        allFolders.first(where: { $0.id == id })
    }

    func childCount(of id: UUID) -> Int {
        allFolders.filter { $0.parentID == id }.count
    }

    func folders(in parentID: UUID?, sortedBy sort: HomeDocumentSort) -> [HomeFolderItem] {
        let subset = allFolders.filter { $0.parentID == parentID }
        switch sort {
        case .lastModified:
            return subset.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .oldest:
            return subset.sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .alphabet:
            return subset.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.createdAt < $1.createdAt
            }
        case .kind:
            // All currently persisted items are folders; group cleanly and alphabetize within kind.
            return subset.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.updatedAt > $1.updatedAt
            }
        }
    }

    @discardableResult
    func createFolder(name: String,
                      colorHex: String,
                      iconName: String?,
                      parentID: UUID?) -> HomeFolderItem {
        let now = Date()
        let clean = Self.sanitizedName(name)
        let item = HomeFolderItem(
            id: UUID(),
            name: clean.isEmpty ? "Ordner" : clean,
            colorHex: colorHex.uppercased().replacingOccurrences(of: "#", with: ""),
            iconName: iconName,
            parentID: parentID,
            createdAt: now,
            updatedAt: now
        )
        allFolders.append(item)
        touchParent(parentID, at: now)
        save()
        return item
    }

    func updateFolder(id: UUID, name: String, colorHex: String, iconName: String?) {
        guard let idx = allFolders.firstIndex(where: { $0.id == id }) else { return }
        let clean = Self.sanitizedName(name)
        guard !clean.isEmpty else { return }
        let now = Date()
        allFolders[idx].name = clean
        allFolders[idx].colorHex = colorHex.uppercased().replacingOccurrences(of: "#", with: "")
        allFolders[idx].iconName = iconName
        allFolders[idx].updatedAt = now
        save()
    }

    func renameFolder(id: UUID, to rawName: String) {
        guard let idx = allFolders.firstIndex(where: { $0.id == id }) else { return }
        let clean = Self.sanitizedName(rawName)
        guard !clean.isEmpty, clean != allFolders[idx].name else { return }
        allFolders[idx].name = clean
        allFolders[idx].updatedAt = Date()
        save()
    }

    /// Moves all direct child folders of `id` up into `folder.parentID` ("Inhalte raus").
    @discardableResult
    func unpackFolderContents(id: UUID) -> Int {
        guard let folder = folder(withID: id) else { return 0 }
        let destinationParent = folder.parentID
        let now = Date()
        var moved = 0
        for i in allFolders.indices where allFolders[i].parentID == id {
            allFolders[i].parentID = destinationParent
            allFolders[i].updatedAt = now
            moved += 1
        }
        if moved > 0 {
            if let selfIdx = allFolders.firstIndex(where: { $0.id == id }) {
                allFolders[selfIdx].updatedAt = now
            }
            touchParent(destinationParent, at: now)
            save()
        }
        return moved
    }

    /// Deletes a folder and all nested descendant folders (no real trash bin yet in V188).
    func deleteFolderRecursively(id: UUID) {
        let parentOfDeleted = folder(withID: id)?.parentID
        var toRemove: Set<UUID> = [id]
        var added = true
        while added {
            added = false
            for f in allFolders {
                if let p = f.parentID, toRemove.contains(p), !toRemove.contains(f.id) {
                    toRemove.insert(f.id)
                    added = true
                }
            }
        }
        allFolders.removeAll { toRemove.contains($0.id) }
        touchParent(parentOfDeleted, at: Date())
        save()
    }

    func canMoveFolder(id: UUID, into targetParentID: UUID?) -> Bool {
        guard let moving = folder(withID: id) else { return false }
        if moving.parentID == targetParentID { return false }
        if targetParentID == id { return false }
        // Prevent dropping a folder into any of its own descendants.
        var cursor = targetParentID
        var guardSteps = allFolders.count + 2
        while let cid = cursor, guardSteps > 0 {
            guardSteps -= 1
            if cid == id { return false }
            cursor = folder(withID: cid)?.parentID
        }
        return true
    }

    @discardableResult
    func moveFolder(id: UUID, into targetParentID: UUID?) -> Bool {
        guard canMoveFolder(id: id, into: targetParentID),
              let idx = allFolders.firstIndex(where: { $0.id == id }) else { return false }
        let now = Date()
        let oldParent = allFolders[idx].parentID
        allFolders[idx].parentID = targetParentID
        allFolders[idx].updatedAt = now
        touchParent(oldParent, at: now)
        touchParent(targetParentID, at: now)
        save()
        return true
    }

    /// Counts all descendant folders for confirmation dialog messaging.
    func totalDescendantCount(of id: UUID) -> Int {
        var visited: Set<UUID> = [id]
        var added = true
        while added {
            added = false
            for f in allFolders {
                if let p = f.parentID, visited.contains(p), !visited.contains(f.id) {
                    visited.insert(f.id)
                    added = true
                }
            }
        }
        return max(0, visited.count - 1)
    }

    private func touchParent(_ parentID: UUID?, at date: Date) {
        guard let parentID, let idx = allFolders.firstIndex(where: { $0.id == parentID }) else { return }
        allFolders[idx].updatedAt = date
    }
}

// MARK: - Rich 3D Gradient Folder Graphic View (V188 #13 & #14)

final class HomeFolderGraphicView: UIView {
    var colorHex: String = HomeFolderItem.defaultColorHex {
        didSet {
            if oldValue != colorHex { updateVisuals() }
        }
    }
    var iconName: String? {
        didSet {
            if oldValue != iconName { updateIcon() }
        }
    }

    private let shadowLayer = CALayer()
    private let backGradient = CAGradientLayer()
    private let backMask = CAShapeLayer()
    private let backBorderLayer = CAShapeLayer()
    private let lipHighlightLayer = CAShapeLayer()
    private let frontGradient = CAGradientLayer()
    private let frontMask = CAShapeLayer()
    private let frontBorderLayer = CAShapeLayer()
    private let frontTopGlossLayer = CAShapeLayer()
    private let iconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false

        shadowLayer.shadowColor = UIColor.black.cgColor
        shadowLayer.shadowOffset = CGSize(width: 0, height: 6)
        shadowLayer.shadowRadius = 11
        shadowLayer.shadowOpacity = 0.16
        layer.addSublayer(shadowLayer)

        backGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        backGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        backGradient.mask = backMask
        layer.addSublayer(backGradient)

        backBorderLayer.fillColor = UIColor.clear.cgColor
        backBorderLayer.lineWidth = 0.75
        layer.addSublayer(backBorderLayer)

        lipHighlightLayer.fillColor = UIColor.white.withAlphaComponent(0.32).cgColor
        layer.addSublayer(lipHighlightLayer)

        frontGradient.startPoint = CGPoint(x: 0.35, y: 0.0)
        frontGradient.endPoint = CGPoint(x: 0.65, y: 1.0)
        frontGradient.mask = frontMask
        layer.addSublayer(frontGradient)

        frontTopGlossLayer.fillColor = UIColor.clear.cgColor
        frontTopGlossLayer.lineWidth = 1.15
        layer.addSublayer(frontTopGlossLayer)

        frontBorderLayer.fillColor = UIColor.clear.cgColor
        frontBorderLayer.lineWidth = 0.75
        layer.addSublayer(frontBorderLayer)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateVisuals()
        }
        updateVisuals()
        updateIcon()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private static func shiftedColor(_ color: UIColor, brightnessDelta: CGFloat, saturationDelta: CGFloat = 0) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            let ns = s < 0.02 ? s : max(0, min(1, s + saturationDelta))
            let nb = max(0, min(1, b + brightnessDelta))
            return UIColor(hue: h, saturation: ns, brightness: nb, alpha: a)
        }
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
        color.getRed(&r, green: &g, blue: &bl, alpha: &a)
        return UIColor(
            red: max(0, min(1, r + brightnessDelta)),
            green: max(0, min(1, g + brightnessDelta)),
            blue: max(0, min(1, bl + brightnessDelta)),
            alpha: a
        )
    }

    private static func relativeLuminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    private func updateVisuals() {
        let base = PenPalette.color(colorHex)
        let lum = Self.relativeLuminance(base)
        let dark = traitCollection.userInterfaceStyle == .dark

        // Darker rich top/back tab behind the front flap.
        let backTop: UIColor
        let backBot: UIColor
        let frontTop: UIColor
        let frontMid: UIColor
        let frontBot: UIColor

        if lum > 0.90 {
            // White / near-white folder: subtle pearl gradient + clearly darker silver tab.
            backTop = Self.shiftedColor(base, brightnessDelta: -0.14)
            backBot = Self.shiftedColor(base, brightnessDelta: -0.22)
            frontTop = base
            frontMid = Self.shiftedColor(base, brightnessDelta: -0.025)
            frontBot = Self.shiftedColor(base, brightnessDelta: -0.085)
        } else if lum < 0.18 {
            // Very dark / black folder: rich graphite sheen so depth & tab remain crisp.
            backTop = Self.shiftedColor(base, brightnessDelta: -0.05)
            backBot = Self.shiftedColor(base, brightnessDelta: -0.10)
            frontTop = Self.shiftedColor(base, brightnessDelta: 0.16)
            frontMid = Self.shiftedColor(base, brightnessDelta: 0.06)
            frontBot = Self.shiftedColor(base, brightnessDelta: -0.04)
        } else {
            // Vibrant colored folders: noticeably darker sculpted tab + rich vertical gradient.
            backTop = Self.shiftedColor(base, brightnessDelta: -0.14, saturationDelta: 0.08)
            backBot = Self.shiftedColor(base, brightnessDelta: -0.25, saturationDelta: 0.12)
            frontTop = Self.shiftedColor(base, brightnessDelta: 0.13, saturationDelta: -0.06)
            frontMid = base
            frontBot = Self.shiftedColor(base, brightnessDelta: -0.13, saturationDelta: 0.10)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backGradient.colors = [backTop.cgColor, backBot.cgColor]
        frontGradient.colors = [frontTop.cgColor, frontMid.cgColor, frontBot.cgColor]
        frontGradient.locations = [0.0, 0.48, 1.0]

        let rimStroke: UIColor
        if lum > 0.85 {
            rimStroke = dark ? UIColor.white.withAlphaComponent(0.24) : UIColor.black.withAlphaComponent(0.14)
        } else if lum < 0.20 {
            rimStroke = UIColor.white.withAlphaComponent(dark ? 0.22 : 0.14)
        } else {
            rimStroke = UIColor.black.withAlphaComponent(dark ? 0.22 : 0.08)
        }
        backBorderLayer.strokeColor = rimStroke.cgColor
        frontBorderLayer.strokeColor = rimStroke.cgColor
        frontTopGlossLayer.strokeColor = UIColor.white.withAlphaComponent(lum > 0.88 ? 0.72 : (lum < 0.20 ? 0.20 : 0.34)).cgColor
        lipHighlightLayer.fillColor = UIColor.white.withAlphaComponent(lum > 0.88 ? 0.0 : (lum < 0.20 ? 0.10 : 0.18)).cgColor
        shadowLayer.shadowOpacity = dark ? 0.36 : (lum > 0.88 ? 0.12 : 0.17)
        CATransaction.commit()

        updateIconTint(luminance: lum)
    }

    private func updateIconTint(luminance lum: CGFloat) {
        // V188 (#13): Small, neutral gray icon centered on the front flap of the folder.
        if lum < 0.32 {
            iconView.tintColor = UIColor(white: 0.78, alpha: 0.74)
        } else if lum > 0.82 {
            iconView.tintColor = UIColor(white: 0.48, alpha: 0.72)
        } else {
            iconView.tintColor = UIColor(white: 0.28, alpha: 0.44)
        }
    }

    private func updateIcon() {
        guard let name = iconName, !name.isEmpty else {
            iconView.image = nil
            iconView.isHidden = true
            return
        }
        let cfg = UIImage.SymbolConfiguration(pointSize: 32, weight: .semibold)
        iconView.image = UIImage(systemName: name, withConfiguration: cfg)?.withRenderingMode(.alwaysTemplate)
        iconView.isHidden = false
        updateIconTint(luminance: Self.relativeLuminance(PenPalette.color(colorHex)))
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 8, h > 8 else { return }

        // Keep iconic Apple-like folder aspect ratio (width : height ≈ 1.24 : 1) centered in bounds.
        let targetAspect: CGFloat = 1.24
        let fw: CGFloat
        let fh: CGFloat
        if w / h > targetAspect {
            fh = h
            fw = fh * targetAspect
        } else {
            fw = w
            fh = fw / targetAspect
        }
        let ox = (w - fw) * 0.5
        let oy = (h - fh) * 0.5
        let rect = CGRect(x: ox, y: oy, width: fw, height: fh)

        let r = min(fw, fh) * 0.135
        let tabR = r * 0.82
        let tabW = fw * 0.415
        let shoulderW = fw * 0.095
        let tabDrop = fh * 0.145
        let frontTopY = oy + fh * 0.215
        let botY = rect.maxY

        // 1. Back panel + raised left rounded tab with smooth S-curve shoulder.
        let backPath = UIBezierPath()
        backPath.move(to: CGPoint(x: ox, y: oy + tabR))
        backPath.addQuadCurve(to: CGPoint(x: ox + tabR, y: oy),
                              controlPoint: CGPoint(x: ox, y: oy))
        backPath.addLine(to: CGPoint(x: ox + tabW - tabR * 0.7, y: oy))
        backPath.addCurve(
            to: CGPoint(x: ox + tabW + shoulderW, y: oy + tabDrop),
            controlPoint1: CGPoint(x: ox + tabW + shoulderW * 0.22, y: oy),
            controlPoint2: CGPoint(x: ox + tabW + shoulderW * 0.34, y: oy + tabDrop)
        )
        backPath.addLine(to: CGPoint(x: rect.maxX - r, y: oy + tabDrop))
        backPath.addQuadCurve(to: CGPoint(x: rect.maxX, y: oy + tabDrop + r),
                              controlPoint: CGPoint(x: rect.maxX, y: oy + tabDrop))
        backPath.addLine(to: CGPoint(x: rect.maxX, y: botY - r))
        backPath.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: botY),
                              controlPoint: CGPoint(x: rect.maxX, y: botY))
        backPath.addLine(to: CGPoint(x: ox + r, y: botY))
        backPath.addQuadCurve(to: CGPoint(x: ox, y: botY - r),
                              controlPoint: CGPoint(x: ox, y: botY))
        backPath.close()

        // 2. Front flap body (rounded continuous rectangle).
        let frontRect = CGRect(x: ox, y: frontTopY, width: fw, height: botY - frontTopY)
        let frontPath = UIBezierPath(roundedRect: frontRect, cornerRadius: r)

        // 3. Delicate crisp sheet lip peek just above front top edge.
        let lipInset = fw * 0.045
        let lipH = max(1.8, fh * 0.032)
        let lipRect = CGRect(x: ox + lipInset, y: frontTopY - lipH * 0.55,
                             width: fw - lipInset * 2, height: lipH)
        let lipPath = UIBezierPath(roundedRect: lipRect, cornerRadius: lipH * 0.5)

        // 4. Inner top specular rim highlight along front flap top edge.
        let glossPath = UIBezierPath()
        glossPath.move(to: CGPoint(x: ox + r * 0.55, y: frontTopY + 0.9))
        glossPath.addLine(to: CGPoint(x: rect.maxX - r * 0.55, y: frontTopY + 0.9))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = frontPath.cgPath
        shadowLayer.shadowRadius = max(5, fh * 0.11)
        shadowLayer.shadowOffset = CGSize(width: 0, height: max(2.5, fh * 0.055))

        backGradient.frame = bounds
        backMask.frame = bounds
        backMask.path = backPath.cgPath
        backBorderLayer.frame = bounds
        backBorderLayer.path = backPath.cgPath

        lipHighlightLayer.frame = bounds
        lipHighlightLayer.path = lipPath.cgPath

        frontGradient.frame = frontRect
        let localFront = UIBezierPath(roundedRect: CGRect(origin: .zero, size: frontRect.size), cornerRadius: r)
        frontMask.frame = frontGradient.bounds
        frontMask.path = localFront.cgPath

        frontBorderLayer.frame = bounds
        frontBorderLayer.path = frontPath.cgPath
        frontTopGlossLayer.frame = bounds
        frontTopGlossLayer.path = glossPath.cgPath
        CATransaction.commit()

        if !iconView.isHidden {
            // Small centered icon on the front flap.
            let iconSide = round(frontRect.height * 0.36)
            iconView.frame = CGRect(
                x: round(frontRect.midX - iconSide * 0.5),
                y: round(frontRect.midY - iconSide * 0.5 + 1),
                width: iconSide,
                height: iconSide
            )
        }
    }
}

// MARK: - Create / Edit Folder Modal Overlay (V188 #13)

final class HomeFolderEditorModalOverlay: UIView, UITextFieldDelegate, UIColorPickerViewControllerDelegate {
    enum Mode {
        case create
        case edit(HomeFolderItem)
    }

    var onSave: ((_ name: String, _ colorHex: String, _ iconName: String?) -> Void)?
    var onCancel: (() -> Void)?
    weak var presenterViewController: UIViewController?

    private let mode: Mode
    private var selectedColorHex: String
    private var selectedIconName: String?
    private var activeTab: Int = 0 // 0 = Farbe (default), 1 = Icon
    private var keyboardOverlap: CGFloat = 0
    private var kbObservers: [NSObjectProtocol] = []

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let confirmButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()

    private let previewFolder = HomeFolderGraphicView()
    private let nameFieldContainer = UIView()
    private let nameField = UITextField()
    private let charCountLabel = UILabel()

    private let switcherContainer = UIView()
    private let switcherThumb = UIView()
    private let colorTabButton = UIButton(type: .custom)
    private let iconTabButton = UIButton(type: .custom)

    private let colorGridContainer = UIView()
    private var colorSwatchButtons: [HomeColorSwatchButton] = []
    private let rainbowButton = HomeRainbowColorButton()

    private let iconGridContainer = UIView()
    private var iconCellButtons: [HomeIconChoiceButton] = []

    init(frame: CGRect, mode: Mode) {
        self.mode = mode
        switch mode {
        case .create:
            self.selectedColorHex = HomeFolderItem.defaultColorHex
            self.selectedIconName = nil
        case .edit(let item):
            self.selectedColorHex = item.colorHex.uppercased()
            self.selectedIconName = item.iconName
        }
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        let bgTap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped))
        backdropView.addGestureRecognizer(bgTap)
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.26
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        addSubview(panel)

        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        // Header: top-left Liquid Glass ✕, center title, top-right green Liquid Glass ✓
        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Abbrechen"
        closeButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        panelClip.addSubview(closeButton)

        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        confirmButton.accessibilityLabel = "Speichern"
        confirmButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
        panelClip.addSubview(confirmButton)

        switch mode {
        case .create: titleLabel.text = "Ordner erstellen"
        case .edit: titleLabel.text = "Ordner anpassen"
        }
        titleLabel.font = AppTheme.futuraDemi(18.5)
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        panelClip.addSubview(titleLabel)

        headerDivider.isUserInteractionEnabled = false
        panelClip.addSubview(headerDivider)

        // Live folder preview
        previewFolder.colorHex = selectedColorHex
        previewFolder.iconName = selectedIconName
        panelClip.addSubview(previewFolder)

        // Long name text field (max 50 chars)
        nameFieldContainer.layer.cornerRadius = 14
        nameFieldContainer.layer.cornerCurve = .continuous
        nameFieldContainer.layer.borderWidth = 0.9
        panelClip.addSubview(nameFieldContainer)

        nameField.font = AppTheme.futuraMedium(16.0)
        nameField.placeholder = "Ordnername"
        nameField.clearButtonMode = .whileEditing
        nameField.returnKeyType = .done
        nameField.autocorrectionType = .default
        nameField.autocapitalizationType = .sentences
        nameField.delegate = self
        if case .edit(let item) = mode {
            nameField.text = item.name
        }
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        nameFieldContainer.addSubview(nameField)

        charCountLabel.font = AppTheme.futuraMedium(11.0)
        charCountLabel.textAlignment = .right
        charCountLabel.isUserInteractionEnabled = false
        panelClip.addSubview(charCountLabel)

        // Side-by-side switcher: Farbe (default) | Icon
        switcherContainer.layer.cornerRadius = 12
        switcherContainer.layer.cornerCurve = .continuous
        panelClip.addSubview(switcherContainer)

        switcherThumb.layer.cornerRadius = 9.5
        switcherThumb.layer.cornerCurve = .continuous
        switcherThumb.layer.shadowColor = UIColor.black.cgColor
        switcherThumb.layer.shadowOpacity = 0.10
        switcherThumb.layer.shadowRadius = 4
        switcherThumb.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        switcherThumb.isUserInteractionEnabled = false
        switcherContainer.addSubview(switcherThumb)

        colorTabButton.setTitle("Farbe", for: .normal)
        colorTabButton.titleLabel?.font = AppTheme.futuraDemi(14.0)
        colorTabButton.tag = 0
        colorTabButton.addTarget(self, action: #selector(tabTapped(_:)), for: .touchUpInside)
        switcherContainer.addSubview(colorTabButton)

        iconTabButton.setTitle("Icon", for: .normal)
        iconTabButton.titleLabel?.font = AppTheme.futuraDemi(14.0)
        iconTabButton.tag = 1
        iconTabButton.addTarget(self, action: #selector(tabTapped(_:)), for: .touchUpInside)
        switcherContainer.addSubview(iconTabButton)

        // Built-in, NON-editable default standard palette (PenPalette.standard, 21 colors) + rainbow circle
        panelClip.addSubview(colorGridContainer)
        for hex in PenPalette.standard {
            let btn = HomeColorSwatchButton(hex: hex)
            btn.addTarget(self, action: #selector(swatchTapped(_:)), for: .touchUpInside)
            colorGridContainer.addSubview(btn)
            colorSwatchButtons.append(btn)
        }
        rainbowButton.accessibilityLabel = "Eigene Farbe wählen"
        rainbowButton.addTarget(self, action: #selector(rainbowTapped), for: .touchUpInside)
        colorGridContainer.addSubview(rainbowButton)

        // 21-item Icon grid (7 columns × 3 rows): nil + 20 SF Symbols
        iconGridContainer.isHidden = true
        panelClip.addSubview(iconGridContainer)
        for (idx, sym) in HomeFolderIconCatalog.items.enumerated() {
            let btn = HomeIconChoiceButton(symbolName: sym)
            btn.tag = idx
            btn.addTarget(self, action: #selector(iconTapped(_:)), for: .touchUpInside)
            iconGridContainer.addSubview(btn)
            iconCellButtons.append(btn)
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyTheme()
        }
        observeKeyboard()
        applyTheme()
        syncColorSelection()
        syncIconSelection()
        updateSaveButtonState()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:mode:)") }

    deinit {
        for obs in kbObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func observeKeyboard() {
        let show = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let endRect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let dur = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval) ?? 0.25
            Task { @MainActor [weak self] in
                guard let self else { return }
                let local = self.convert(endRect, from: nil)
                let overlap = max(0, self.bounds.maxY - local.minY)
                self.keyboardOverlap = overlap
                UIView.animate(withDuration: dur, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
        }
        let hide = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let dur = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval) ?? 0.25
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.keyboardOverlap = 0
                UIView.animate(withDuration: dur, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
        }
        kbObservers = [show, hide]
    }

    private func applyTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.borderColor = AppTheme.border.cgColor
        titleLabel.textColor = AppTheme.ink
        headerDivider.backgroundColor = AppTheme.border

        nameFieldContainer.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.black.withAlphaComponent(0.045)
        nameFieldContainer.layer.borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.14)
            : UIColor.black.withAlphaComponent(0.09)).cgColor
        nameField.textColor = AppTheme.ink
        nameField.tintColor = AppTheme.penSelection
        nameField.attributedPlaceholder = NSAttributedString(
            string: "Ordnername",
            attributes: [
                .foregroundColor: dark
                    ? UIColor.white.withAlphaComponent(0.36)
                    : UIColor.black.withAlphaComponent(0.34),
                .font: AppTheme.futuraMedium(16.0)
            ]
        )
        charCountLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.42)
            : UIColor.black.withAlphaComponent(0.38)

        switcherContainer.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.06)
        switcherThumb.backgroundColor = dark
            ? UIColor(white: 0.26, alpha: 1.0)
            : UIColor.white
        updateSwitcherTextColors()

        for b in colorSwatchButtons { b.refreshTheme(dark: dark) }
        rainbowButton.refreshTheme(dark: dark)
        for b in iconCellButtons { b.refreshTheme(dark: dark) }
    }

    private func updateSwitcherTextColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let activeColor = AppTheme.ink
        let inactiveColor = dark
            ? UIColor.white.withAlphaComponent(0.56)
            : UIColor.black.withAlphaComponent(0.52)
        colorTabButton.setTitleColor(activeTab == 0 ? activeColor : inactiveColor, for: .normal)
        iconTabButton.setTitleColor(activeTab == 1 ? activeColor : inactiveColor, for: .normal)
    }

    private func syncColorSelection() {
        let upper = selectedColorHex.uppercased()
        var matchedBuiltIn = false
        for b in colorSwatchButtons {
            let match = (b.hex.uppercased() == upper)
            b.isChosen = match
            if match { matchedBuiltIn = true }
        }
        rainbowButton.isChosen = !matchedBuiltIn
        rainbowButton.customColor = matchedBuiltIn ? nil : PenPalette.color(upper)
        previewFolder.colorHex = upper
    }

    private func syncIconSelection() {
        for b in iconCellButtons {
            b.isChosen = (b.symbolName == selectedIconName)
        }
        previewFolder.iconName = selectedIconName
    }

    private func updateSaveButtonState() {
        let raw = nameField.text ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = !trimmed.isEmpty
        confirmButton.isEnabled = valid
        confirmButton.alpha = valid ? 1.0 : 0.36
        let count = raw.count
        charCountLabel.text = count >= 35 ? "\(count)/\(HomeFolderItem.maxNameLength)" : ""
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        let maxW: CGFloat = min(468, max(312, bounds.width - 36))
        let headerH: CGFloat = 60
        let padH: CGFloat = 24
        let innerW = maxW - padH * 2

        let previewH: CGFloat = 104
        let previewW: CGFloat = 132
        let fieldH: CGFloat = 46
        let switcherH: CGFloat = 38
        let gridH: CGFloat = 166
        let panelH = min(bounds.height - 36, headerH + 18 + previewH + 16 + fieldH + 18 + switcherH + 16 + gridH + 22)

        let availCenterY = (bounds.height - keyboardOverlap) * 0.5
        let clampedY = max(
            max(18, safeAreaInsets.top + 8),
            min(bounds.height - panelH - 18, round(availCenterY - panelH * 0.5))
        )
        panel.frame = CGRect(x: round((bounds.width - maxW) * 0.5), y: clampedY, width: maxW, height: panelH)
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let btnSide: CGFloat = 38
        let btnY = round((headerH - btnSide) * 0.5)
        closeButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: maxW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 62, y: 0, width: max(40, maxW - 124), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: maxW,
                                     height: 1.0 / max(1, traitCollection.displayScale))

        var y = headerH + 18
        let compactScale = panelH < 480 ? 0.80 : 1.0
        let ph = round(previewH * compactScale)
        let pw = round(previewW * compactScale)
        previewFolder.frame = CGRect(x: round((maxW - pw) * 0.5), y: y, width: pw, height: ph)
        y += ph + round(16 * compactScale)

        nameFieldContainer.frame = CGRect(x: padH, y: y, width: innerW, height: fieldH)
        nameField.frame = CGRect(x: 14, y: 0, width: max(40, innerW - 22), height: fieldH)
        charCountLabel.frame = CGRect(x: padH, y: nameFieldContainer.frame.maxY + 2, width: innerW - 4, height: 14)
        y += fieldH + round(18 * compactScale)

        switcherContainer.frame = CGRect(x: padH, y: y, width: innerW, height: switcherH)
        let inset: CGFloat = 3
        let halfW = (innerW - inset * 2) * 0.5
        colorTabButton.frame = CGRect(x: inset, y: inset, width: halfW, height: switcherH - inset * 2)
        iconTabButton.frame = CGRect(x: inset + halfW, y: inset, width: halfW, height: switcherH - inset * 2)
        switcherThumb.frame = CGRect(
            x: inset + CGFloat(activeTab) * halfW,
            y: inset,
            width: halfW,
            height: switcherH - inset * 2
        )
        y += switcherH + round(16 * compactScale)

        let actualGridH = max(116, panelH - y - 18)
        let gridFrame = CGRect(x: padH, y: y, width: innerW, height: actualGridH)
        colorGridContainer.frame = gridFrame
        iconGridContainer.frame = gridFrame

        // Color grid: 8 cols × 3 rows (row 0 = 8 vivid, row 1 = 8 deep, row 2 = 5 neutrals + rainbow centered)
        let cCols = 8
        let cRows = 3
        let cGapX: CGFloat = 10
        let cGapY: CGFloat = 12
        let swatchSide = floor(min(
            (innerW - cGapX * CGFloat(cCols - 1)) / CGFloat(cCols),
            (actualGridH - cGapY * CGFloat(cRows - 1)) / CGFloat(cRows),
            42
        ))
        let totalColorH = swatchSide * CGFloat(cRows) + cGapY * CGFloat(cRows - 1)
        let cStartY = round(max(0, (actualGridH - totalColorH) * 0.5))
        let fullRowW = swatchSide * CGFloat(cCols) + cGapX * CGFloat(cCols - 1)
        let fullStartX = round((innerW - fullRowW) * 0.5)

        let allColorViews: [UIView] = colorSwatchButtons + [rainbowButton]
        for (i, v) in allColorViews.enumerated() {
            let row = i / cCols
            let col = i % cCols
            let itemsInRow = row == 2 ? (allColorViews.count - 16) : cCols
            let rowW = swatchSide * CGFloat(itemsInRow) + cGapX * CGFloat(max(0, itemsInRow - 1))
            let rowStartX = row == 2 ? round((innerW - rowW) * 0.5) : fullStartX
            v.frame = CGRect(
                x: rowStartX + CGFloat(col) * (swatchSide + cGapX),
                y: cStartY + CGFloat(row) * (swatchSide + cGapY),
                width: swatchSide,
                height: swatchSide
            )
        }

        // Icon grid: EXACTLY 7 columns × 3 rows = 21 items (no icon + 20 SF Symbols)
        let iCols = 7
        let iRows = 3
        let iGapX: CGFloat = 8
        let iGapY: CGFloat = 10
        let iCellW = floor((innerW - iGapX * CGFloat(iCols - 1)) / CGFloat(iCols))
        let iCellH = floor(min(46, (actualGridH - iGapY * CGFloat(iRows - 1)) / CGFloat(iRows)))
        let iTotalW = iCellW * CGFloat(iCols) + iGapX * CGFloat(iCols - 1)
        let iTotalH = iCellH * CGFloat(iRows) + iGapY * CGFloat(iRows - 1)
        let iStartX = round((innerW - iTotalW) * 0.5)
        let iStartY = round(max(0, (actualGridH - iTotalH) * 0.5))

        for (i, btn) in iconCellButtons.enumerated() {
            let r = i / iCols
            let c = i % iCols
            btn.frame = CGRect(
                x: iStartX + CGFloat(c) * (iCellW + iGapX),
                y: iStartY + CGFloat(r) * (iCellH + iGapY),
                width: iCellW,
                height: iCellH
            )
        }
    }

    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(translationX: 0, y: 20).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        } completion: { _ in
            if case .create = self.mode {
                self.nameField.becomeFirstResponder()
            }
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        nameField.resignFirstResponder()
        UIView.animate(withDuration: 0.19, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(translationX: 0, y: 12).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    // MARK: - Actions

    @objc private func backdropTapped() {
        if nameField.isFirstResponder {
            nameField.resignFirstResponder()
            return
        }
        cancelTapped()
    }

    @objc private func cancelTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onCancel?()
    }

    @objc private func saveTapped() {
        let clean = HomeFolderStore.sanitizedName(nameField.text ?? "")
        guard !clean.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSave?(clean, selectedColorHex, selectedIconName)
    }

    @objc private func nameChanged() {
        if let text = nameField.text, text.count > HomeFolderItem.maxNameLength {
            nameField.text = String(text.prefix(HomeFolderItem.maxNameLength))
        }
        updateSaveButtonState()
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let swiftRange = Range(range, in: current) else { return true }
        let updated = current.replacingCharacters(in: swiftRange, with: string)
        if updated.count <= HomeFolderItem.maxNameLength { return true }
        let allowed = HomeFolderItem.maxNameLength - (current.count - current[swiftRange].count)
        if allowed > 0 {
            let clipped = String(string.prefix(allowed))
            textField.text = current.replacingCharacters(in: swiftRange, with: clipped)
            updateSaveButtonState()
        }
        return false
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let clean = HomeFolderStore.sanitizedName(textField.text ?? "")
        if !clean.isEmpty {
            saveTapped()
        } else {
            textField.resignFirstResponder()
        }
        return true
    }

    @objc private func tabTapped(_ sender: UIButton) {
        guard activeTab != sender.tag else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        activeTab = sender.tag
        colorGridContainer.isHidden = (activeTab != 0)
        iconGridContainer.isHidden = (activeTab != 1)
        updateSwitcherTextColors()
        let inset: CGFloat = 3
        let halfW = (switcherContainer.bounds.width - inset * 2) * 0.5
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.switcherThumb.frame.origin.x = inset + CGFloat(self.activeTab) * halfW
        }
    }

    @objc private func swatchTapped(_ sender: HomeColorSwatchButton) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectedColorHex = sender.hex.uppercased()
        syncColorSelection()
    }

    @objc private func rainbowTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        nameField.resignFirstResponder()
        guard let host = presenterViewController ?? findNearestViewController() else { return }
        let picker = UIColorPickerViewController()
        picker.title = "Ordnerfarbe"
        picker.supportsAlpha = false
        picker.selectedColor = PenPalette.color(selectedColorHex)
        picker.delegate = self
        if let pop = picker.popoverPresentationController {
            pop.sourceView = rainbowButton
            pop.sourceRect = rainbowButton.bounds
            pop.permittedArrowDirections = .any
        }
        host.present(picker, animated: true)
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                   didSelect color: UIColor,
                                   continuously: Bool) {
        selectedColorHex = PenPalette.hex(color).uppercased()
        syncColorSelection()
    }

    @objc private func iconTapped(_ sender: HomeIconChoiceButton) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectedIconName = sender.symbolName
        syncIconSelection()
    }

    private func findNearestViewController() -> UIViewController? {
        var r: UIResponder? = next
        while let cur = r {
            if let vc = cur as? UIViewController { return vc }
            r = cur.next
        }
        return window?.rootViewController
    }
}

// MARK: - Modal Swatch, Rainbow Wheel & Icon Choice Controls

private final class HomeColorSwatchButton: UIControl {
    let hex: String
    var isChosen = false { didSet { updateSelection() } }

    private let ringLayer = CAShapeLayer()
    private let dotLayer = CALayer()
    private var isDark = false

    init(hex: String) {
        self.hex = hex.uppercased()
        super.init(frame: .zero)
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.lineWidth = 2.4
        layer.addSublayer(ringLayer)

        dotLayer.backgroundColor = PenPalette.color(hex).cgColor
        dotLayer.borderWidth = 0.75
        layer.addSublayer(dotLayer)
        accessibilityLabel = "Farbe \(hex)"
    }

    required init?(coder: NSCoder) { fatalError("Use init(hex:)") }

    func refreshTheme(dark: Bool) {
        isDark = dark
        let isWhite = hex == "FFFFFF" || hex == "E3E2DD"
        dotLayer.borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.22)
            : UIColor.black.withAlphaComponent(isWhite ? 0.22 : 0.10)).cgColor
        updateSelection()
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
            }
        }
    }

    private func updateSelection() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.strokeColor = isChosen
            ? (isDark ? UIColor.white.cgColor : UIColor(white: 0.16, alpha: 0.85).cgColor)
            : UIColor.clear.cgColor
        CATransaction.commit()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        let outer = CGRect(x: (bounds.width - side) * 0.5, y: (bounds.height - side) * 0.5, width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.frame = bounds
        ringLayer.path = UIBezierPath(ovalIn: outer.insetBy(dx: 1.4, dy: 1.4)).cgPath
        let inset: CGFloat = isChosen ? 4.8 : 2.2
        let inner = outer.insetBy(dx: inset, dy: inset)
        dotLayer.frame = inner
        dotLayer.cornerRadius = inner.width * 0.5
        CATransaction.commit()
    }
}

private final class HomeRainbowColorButton: UIControl {
    var isChosen = false { didSet { updateSelection() } }
    var customColor: UIColor? { didSet { updateSelection() } }

    private let ringLayer = CAShapeLayer()
    private let conicLayer = CAGradientLayer()
    private let centerDot = CALayer()
    private var isDark = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.lineWidth = 2.4
        layer.addSublayer(ringLayer)

        conicLayer.type = .conic
        conicLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        conicLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        conicLayer.colors = [
            UIColor(red: 1.00, green: 0.24, blue: 0.24, alpha: 1).cgColor,
            UIColor(red: 1.00, green: 0.62, blue: 0.12, alpha: 1).cgColor,
            UIColor(red: 0.98, green: 0.88, blue: 0.18, alpha: 1).cgColor,
            UIColor(red: 0.24, green: 0.82, blue: 0.36, alpha: 1).cgColor,
            UIColor(red: 0.16, green: 0.76, blue: 0.92, alpha: 1).cgColor,
            UIColor(red: 0.26, green: 0.44, blue: 0.98, alpha: 1).cgColor,
            UIColor(red: 0.68, green: 0.32, blue: 0.96, alpha: 1).cgColor,
            UIColor(red: 0.96, green: 0.28, blue: 0.68, alpha: 1).cgColor,
            UIColor(red: 1.00, green: 0.24, blue: 0.24, alpha: 1).cgColor,
        ]
        conicLayer.borderWidth = 0.75
        layer.addSublayer(conicLayer)

        centerDot.isHidden = true
        centerDot.borderWidth = 1.6
        centerDot.borderColor = UIColor.white.cgColor
        layer.addSublayer(centerDot)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func refreshTheme(dark: Bool) {
        isDark = dark
        conicLayer.borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.24)
            : UIColor.black.withAlphaComponent(0.12)).cgColor
        updateSelection()
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
            }
        }
    }

    private func updateSelection() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.strokeColor = isChosen
            ? (isDark ? UIColor.white.cgColor : UIColor(white: 0.16, alpha: 0.85).cgColor)
            : UIColor.clear.cgColor
        if let customColor, isChosen {
            centerDot.isHidden = false
            centerDot.backgroundColor = customColor.cgColor
        } else {
            centerDot.isHidden = true
        }
        CATransaction.commit()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        let outer = CGRect(x: (bounds.width - side) * 0.5, y: (bounds.height - side) * 0.5, width: side, height: side)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.frame = bounds
        ringLayer.path = UIBezierPath(ovalIn: outer.insetBy(dx: 1.4, dy: 1.4)).cgPath
        let inset: CGFloat = isChosen ? 4.8 : 2.2
        let inner = outer.insetBy(dx: inset, dy: inset)
        conicLayer.frame = inner
        conicLayer.cornerRadius = inner.width * 0.5
        let dotSide = inner.width * 0.44
        centerDot.frame = CGRect(x: outer.midX - dotSide * 0.5, y: outer.midY - dotSide * 0.5,
                                 width: dotSide, height: dotSide)
        centerDot.cornerRadius = dotSide * 0.5
        CATransaction.commit()
    }
}

private final class HomeIconChoiceButton: UIControl {
    let symbolName: String?
    var isChosen = false { didSet { updateAppearance() } }

    private let bgView = UIView()
    private let iconView = UIImageView()
    private var isDark = false
    private var isHovered = false

    init(symbolName: String?) {
        self.symbolName = symbolName
        super.init(frame: .zero)

        bgView.layer.cornerRadius = 11
        bgView.layer.cornerCurve = .continuous
        bgView.isUserInteractionEnabled = false
        addSubview(bgView)

        let cfg = UIImage.SymbolConfiguration(pointSize: 17.5, weight: .medium)
        let resolvedName = symbolName ?? "nosign"
        iconView.image = UIImage(systemName: resolvedName, withConfiguration: cfg)?
            .withRenderingMode(.alwaysTemplate)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        accessibilityLabel = symbolName ?? "Kein Icon"
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(symbolName:)") }

    func refreshTheme(dark: Bool) {
        isDark = dark
        updateAppearance()
    }

    override var isHighlighted: Bool {
        didSet { updateAppearance() }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateAppearance() }
        default:
            if isHovered { isHovered = false; updateAppearance() }
        }
    }

    private func updateAppearance() {
        if isChosen {
            bgView.backgroundColor = AppTheme.penSelection.withAlphaComponent(isDark ? 0.28 : 0.16)
            bgView.layer.borderWidth = 1.6
            bgView.layer.borderColor = AppTheme.penSelection.cgColor
            iconView.tintColor = AppTheme.penSelection
        } else {
            let alpha: CGFloat = isHighlighted ? (isDark ? 0.18 : 0.12) : (isHovered ? (isDark ? 0.10 : 0.06) : 0.0)
            bgView.backgroundColor = (isDark ? UIColor.white : UIColor.black).withAlphaComponent(alpha)
            bgView.layer.borderWidth = 0
            bgView.layer.borderColor = UIColor.clear.cgColor
            let muted = symbolName == nil ? 0.45 : 0.78
            iconView.tintColor = (isDark ? UIColor.white : UIColor(white: 0.16, alpha: 1))
                .withAlphaComponent(muted)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bgView.frame = bounds
        let s: CGFloat = min(22, min(bounds.width, bounds.height) * 0.56)
        iconView.frame = CGRect(x: round((bounds.width - s) * 0.5),
                                y: round((bounds.height - s) * 0.5),
                                width: s, height: s)
    }
}

// MARK: - Folder Grid Cell View (V188 #14: Hover, Press, Chevron Menu, Drag & Drop)

final class HomeFolderCellView: UIView, UIDragInteractionDelegate, UIDropInteractionDelegate {
    let folder: HomeFolderItem
    var onOpen: ((HomeFolderItem) -> Void)?
    var onTapChevron: ((HomeFolderItem, UIView) -> Void)?
    var canAcceptDrop: ((_ draggedID: UUID, _ targetID: UUID) -> Bool)?
    var onDropFolder: ((_ draggedID: UUID, _ targetID: UUID) -> Void)?

    private let tileHighlightView = UIView()
    private let bodyControl = UIControl()
    private let graphicView = HomeFolderGraphicView()
    private let nameLabel = UILabel()
    private let chevronButton = UIButton(type: .custom)
    private let chevronHighlight = UIView()

    private var isBodyHovered = false
    private var isBodyPressed = false
    private var isChevronHovered = false
    private var isDropTargetActive = false

    init(folder: HomeFolderItem) {
        self.folder = folder
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        // Resting state: NO background. Light gray hover, darker gray press.
        tileHighlightView.layer.cornerRadius = 18
        tileHighlightView.layer.cornerCurve = .continuous
        tileHighlightView.isUserInteractionEnabled = false
        tileHighlightView.backgroundColor = .clear
        addSubview(tileHighlightView)

        bodyControl.backgroundColor = .clear
        bodyControl.addTarget(self, action: #selector(bodyTouchDown), for: [.touchDown, .touchDragEnter])
        bodyControl.addTarget(self, action: #selector(bodyTouchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        bodyControl.addTarget(self, action: #selector(bodyTapped), for: .touchUpInside)
        bodyControl.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleBodyHover(_:))))
        bodyControl.accessibilityLabel = "Ordner \(folder.name)"
        addSubview(bodyControl)

        graphicView.colorHex = folder.colorHex
        graphicView.iconName = folder.iconName
        bodyControl.addSubview(graphicView)

        nameLabel.text = folder.name
        nameLabel.font = AppTheme.futuraDemi(13.5)
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        bodyControl.addSubview(nameLabel)

        chevronHighlight.layer.cornerRadius = 10
        chevronHighlight.layer.cornerCurve = .continuous
        chevronHighlight.isUserInteractionEnabled = false
        chevronHighlight.alpha = 0
        chevronButton.addSubview(chevronHighlight)

        let cfg = UIImage.SymbolConfiguration(pointSize: 11.0, weight: .bold)
        chevronButton.setImage(UIImage(systemName: "chevron.down", withConfiguration: cfg), for: .normal)
        chevronButton.accessibilityLabel = "Aktionen für \(folder.name)"
        chevronButton.addTarget(self, action: #selector(chevronTapped), for: .touchUpInside)
        chevronButton.addTarget(self, action: #selector(chevronStateChanged), for: [.touchDown, .touchDragEnter, .touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        chevronButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleChevronHover(_:))))
        addSubview(chevronButton)

        // Drag & Drop support: drag folder onto another folder to move it inside.
        let drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        addInteraction(drag)

        let drop = UIDropInteraction(delegate: self)
        addInteraction(drop)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(folder:)") }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        nameLabel.textColor = dark ? UIColor(white: 0.96, alpha: 1) : UIColor(white: 0.12, alpha: 1)
        chevronButton.tintColor = dark ? UIColor.white.withAlphaComponent(0.62) : UIColor.black.withAlphaComponent(0.48)
        chevronHighlight.backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.14 : 0.08)
        updateTileBackground(animated: false)
    }

    private func updateTileBackground(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bgColor: UIColor
        if isBodyPressed {
            // Darker gray press state
            bgColor = dark
                ? UIColor.white.withAlphaComponent(0.18)
                : UIColor.black.withAlphaComponent(0.12)
        } else if isBodyHovered {
            // Light gray hover state
            bgColor = dark
                ? UIColor.white.withAlphaComponent(0.085)
                : UIColor.black.withAlphaComponent(0.055)
        } else {
            // Completely transparent resting state
            bgColor = .clear
        }
        let scale: CGFloat = isBodyPressed ? 0.955 : 1.0
        let targetAlpha: CGFloat = isDropTargetActive ? 0.42 : 1.0
        let apply = {
            self.tileHighlightView.backgroundColor = bgColor
            self.graphicView.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.alpha = targetAlpha
        }
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    @objc private func bodyTouchDown() {
        isBodyPressed = true
        updateTileBackground(animated: true)
    }

    @objc private func bodyTouchUp() {
        isBodyPressed = false
        updateTileBackground(animated: true)
    }

    @objc private func bodyTapped() {
        isBodyPressed = false
        updateTileBackground(animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onOpen?(folder)
    }

    @objc private func handleBodyHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isBodyHovered { isBodyHovered = true; updateTileBackground(animated: true) }
        default:
            if isBodyHovered { isBodyHovered = false; updateTileBackground(animated: true) }
        }
    }

    @objc private func chevronTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        chevronStateChanged()
        onTapChevron?(folder, chevronButton)
    }

    @objc private func chevronStateChanged() {
        UIView.animate(withDuration: 0.12) {
            self.chevronHighlight.alpha = self.chevronButton.isHighlighted ? 1.0 : (self.isChevronHovered ? 0.75 : 0.0)
        }
    }

    @objc private func handleChevronHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isChevronHovered { isChevronHovered = true; chevronStateChanged() }
        default:
            if isChevronHovered { isChevronHovered = false; chevronStateChanged() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 20, h > 20 else { return }

        tileHighlightView.frame = bounds
        bodyControl.frame = bounds

        let padX: CGFloat = 10
        let padTop: CGFloat = 10
        let labelAreaH: CGFloat = 38
        let gapGraphicLabel: CGFloat = 8
        let graphicMaxH = max(48, h - padTop - gapGraphicLabel - labelAreaH - 6)
        let graphicMaxW = max(56, w - padX * 2 - 4)

        graphicView.bounds = CGRect(x: 0, y: 0, width: graphicMaxW, height: graphicMaxH)
        graphicView.center = CGPoint(x: w * 0.5, y: padTop + graphicMaxH * 0.5)

        let rowTop = padTop + graphicMaxH + gapGraphicLabel
        let chevW: CGFloat = 24
        let chevH: CGFloat = 24
        let gapNameChev: CGFloat = 2
        let maxTextW = max(36, w - padX * 2 - chevW - gapNameChev)
        let measured = nameLabel.sizeThatFits(CGSize(width: maxTextW, height: labelAreaH))
        let textW = min(maxTextW, ceil(measured.width) + 2)
        let textH = min(labelAreaH, max(20, ceil(measured.height)))
        let groupW = textW + gapNameChev + chevW
        let startX = round(max(padX, (w - groupW) * 0.5))

        nameLabel.frame = CGRect(x: startX, y: rowTop, width: textW, height: textH)
        // Align chevron right beside the first line of the folder name (just like sidebar).
        let firstLineCenterY = rowTop + min(textH, 19) * 0.5
        chevronButton.frame = CGRect(
            x: startX + textW + gapNameChev,
            y: round(firstLineCenterY - chevH * 0.5),
            width: chevW,
            height: chevH
        )
        chevronHighlight.frame = chevronButton.bounds.insetBy(dx: 1, dy: 1)
    }

    // MARK: - UIDragInteractionDelegate

    func dragInteraction(_ interaction: UIDragInteraction,
                         itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        let provider = NSItemProvider(object: NSString(string: folder.id.uuidString))
        let item = UIDragItem(itemProvider: provider)
        item.localObject = folder.id
        return [item]
    }

    func dragInteraction(_ interaction: UIDragInteraction,
                         previewForLifting item: UIDragItem,
                         session: UIDragSession) -> UITargetedDragPreview? {
        let params = UIDragPreviewParameters()
        params.backgroundColor = .clear
        return UITargetedDragPreview(view: graphicView, parameters: params)
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        isBodyPressed = false
        updateTileBackground(animated: true)
    }

    // MARK: - UIDropInteractionDelegate

    private func draggedFolderID(from session: UIDropSession) -> UUID? {
        session.localDragSession?.items.first?.localObject as? UUID
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        guard let draggedID = draggedFolderID(from: session) else { return false }
        return canAcceptDrop?(draggedID, folder.id) ?? false
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
        guard let draggedID = draggedFolderID(from: session),
              canAcceptDrop?(draggedID, folder.id) == true else { return }
        // V188 (#14): Dragging onto a folder turns the target folder semi-transparent.
        isDropTargetActive = true
        updateTileBackground(animated: true)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let draggedID = draggedFolderID(from: session),
              canAcceptDrop?(draggedID, folder.id) == true else {
            return UIDropProposal(operation: .cancel)
        }
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        if isDropTargetActive {
            isDropTargetActive = false
            updateTileBackground(animated: true)
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        if isDropTargetActive {
            isDropTargetActive = false
            updateTileBackground(animated: true)
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        isDropTargetActive = false
        updateTileBackground(animated: true)
        guard let draggedID = draggedFolderID(from: session),
              canAcceptDrop?(draggedID, folder.id) == true else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onDropFolder?(draggedID, folder.id)
    }
}

// MARK: - Folder Chevron Speech-Bubble Menu (Inline Rename + Customize + Unpack + Trash)

final class HomeFolderActionMenuOverlay: UIView, UITextFieldDelegate {
    var onRename: ((String) -> Void)?
    var onCustomize: (() -> Void)?
    var onUnpackContents: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private let initialName: String
    private let hasChildren: Bool
    private var didCommitRename = false

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private let renameBox = UIView()
    private let renameField = UITextField()
    private let topDivider = UIView()
    private let customizeButton: HomeMenuRowButton
    private let unpackButton: HomeMenuRowButton
    private let bottomDivider = UIView()
    private let deleteButton: HomeMenuRowButton

    init(frame: CGRect, anchorRect: CGRect, folder: HomeFolderItem, hasChildren: Bool) {
        self.anchorRect = anchorRect
        self.initialName = folder.name
        self.hasChildren = hasChildren
        self.customizeButton = HomeMenuRowButton(title: "Ordner anpassen", symbolName: "slider.horizontal.3", destructive: false)
        self.unpackButton = HomeMenuRowButton(title: "Inhalte raus", symbolName: "folder.badge.minus", destructive: false)
        self.deleteButton = HomeMenuRowButton(title: "In den Papierkorb", symbolName: "trash", destructive: true)
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(backdropTapped)))
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        // Inline rename text field right at the top (matching editor tab context menu).
        renameBox.layer.cornerRadius = 10
        renameBox.layer.cornerCurve = .continuous
        renameBox.layer.borderWidth = 0.8
        bubble.contentView.addSubview(renameBox)

        renameField.text = folder.name
        renameField.font = AppTheme.futuraDemi(14.5)
        renameField.placeholder = "Ordnername"
        renameField.clearButtonMode = .whileEditing
        renameField.returnKeyType = .done
        renameField.delegate = self
        renameBox.addSubview(renameField)

        topDivider.isUserInteractionEnabled = false
        bubble.contentView.addSubview(topDivider)

        customizeButton.addTarget(self, action: #selector(customizeTapped), for: .touchUpInside)
        bubble.contentView.addSubview(customizeButton)

        unpackButton.isEnabled = hasChildren
        unpackButton.alpha = hasChildren ? 1.0 : 0.42
        unpackButton.addTarget(self, action: #selector(unpackTapped), for: .touchUpInside)
        bubble.contentView.addSubview(unpackButton)

        bottomDivider.isUserInteractionEnabled = false
        bubble.contentView.addSubview(bottomDivider)

        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        bubble.contentView.addSubview(deleteButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyTheme()
        }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:anchorRect:folder:hasChildren:)") }

    private func applyTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        renameBox.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.05)
        renameBox.layer.borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.14)
            : UIColor.black.withAlphaComponent(0.09)).cgColor
        renameField.textColor = AppTheme.ink
        renameField.tintColor = AppTheme.penSelection
        let divColor = dark ? UIColor.white.withAlphaComponent(0.12) : UIColor.black.withAlphaComponent(0.09)
        topDivider.backgroundColor = divColor
        bottomDivider.backgroundColor = divColor
        customizeButton.refreshTheme(dark: dark)
        unpackButton.refreshTheme(dark: dark)
        deleteButton.refreshTheme(dark: dark)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds

        let popW: CGFloat = 236
        let pad: CGFloat = 10
        let fieldH: CGFloat = 38
        let rowH: CGFloat = 40
        let divH: CGFloat = 1.0 / max(1, traitCollection.displayScale)
        let bodyH = pad + fieldH + 9 + divH + 5 + rowH * 2 + 5 + divH + 5 + rowH + pad
        let popH = bodyH + 12

        let showAbove = (anchorRect.maxY + 8 + popH > bounds.height - 16) && (anchorRect.minY - 8 - popH >= 16)
        bubble.pointerEdge = showAbove ? .bottom : .top
        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y = showAbove
            ? round(anchorRect.minY - 8 - popH)
            : min(bounds.height - popH - 16, round(anchorRect.maxY + 8))

        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        var ry = pad
        renameBox.frame = CGRect(x: pad, y: ry, width: popW - pad * 2, height: fieldH)
        renameField.frame = CGRect(x: 10, y: 0, width: max(20, renameBox.bounds.width - 14), height: fieldH)
        ry += fieldH + 9
        topDivider.frame = CGRect(x: 10, y: ry, width: popW - 20, height: divH)
        ry += divH + 5
        customizeButton.frame = CGRect(x: 8, y: ry, width: popW - 16, height: rowH)
        ry += rowH
        unpackButton.frame = CGRect(x: 8, y: ry, width: popW - 16, height: rowH)
        ry += rowH + 5
        bottomDivider.frame = CGRect(x: 10, y: ry, width: popW - 20, height: divH)
        ry += divH + 5
        deleteButton.frame = CGRect(x: 8, y: ry, width: popW - 16, height: rowH)
    }

    func presentAnimated() {
        layoutIfNeeded()
        let dy: CGFloat = bubble.pointerEdge == .bottom ? 6 : -6
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: dy).scaledBy(x: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated(commitPendingRename: Bool = true) {
        if commitPendingRename { commitRenameIfChanged() }
        renameField.resignFirstResponder()
        let dy: CGFloat = bubble.pointerEdge == .bottom ? 4 : -4
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(translationX: 0, y: dy).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }

    private func commitRenameIfChanged() {
        guard !didCommitRename else { return }
        let clean = HomeFolderStore.sanitizedName(renameField.text ?? "")
        if !clean.isEmpty && clean != initialName {
            didCommitRename = true
            onRename?(clean)
        }
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let r = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: r, with: string).count <= HomeFolderItem.maxNameLength
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        commitRenameIfChanged()
        onDismiss?()
        return true
    }

    @objc private func backdropTapped() {
        commitRenameIfChanged()
        onDismiss?()
    }

    @objc private func customizeTapped() {
        commitRenameIfChanged()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onCustomize?()
    }

    @objc private func unpackTapped() {
        commitRenameIfChanged()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onUnpackContents?()
    }

    @objc private func deleteTapped() {
        didCommitRename = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDelete?()
    }
}

private final class HomeMenuRowButton: UIControl {
    private let bgView = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let destructive: Bool
    private var isHovered = false

    init(title: String, symbolName: String, destructive: Bool) {
        self.destructive = destructive
        super.init(frame: .zero)

        bgView.layer.cornerRadius = 10
        bgView.layer.cornerCurve = .continuous
        bgView.isUserInteractionEnabled = false
        bgView.alpha = 0
        addSubview(bgView)

        let cfg = UIImage.SymbolConfiguration(pointSize: 14.5, weight: .medium)
        iconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)?.withRenderingMode(.alwaysTemplate)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraMedium(14.5)
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:symbolName:destructive:)") }

    func refreshTheme(dark: Bool) {
        let fg: UIColor = destructive ? .systemRed : AppTheme.ink
        titleLabel.textColor = fg
        iconView.tintColor = destructive ? .systemRed : fg.withAlphaComponent(0.80)
        bgView.backgroundColor = destructive
            ? UIColor.systemRed.withAlphaComponent(dark ? 0.18 : 0.10)
            : (dark ? UIColor.white.withAlphaComponent(0.11) : UIColor.black.withAlphaComponent(0.06))
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight() }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateHighlight() }
        default:
            if isHovered { isHovered = false; updateHighlight() }
        }
    }

    private func updateHighlight() {
        UIView.animate(withDuration: 0.12) {
            self.bgView.alpha = self.isHighlighted ? 1.0 : (self.isHovered ? 0.72 : 0.0)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bgView.frame = bounds
        iconView.frame = CGRect(x: 10, y: round((bounds.height - 18) * 0.5), width: 18, height: 18)
        titleLabel.frame = CGRect(x: 36, y: 0, width: max(20, bounds.width - 46), height: bounds.height)
    }
}
