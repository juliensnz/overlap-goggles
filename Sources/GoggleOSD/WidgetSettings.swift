import Foundation

/// Where the lap widget sits on the goggles' panel: a corner or the middle of an edge. The centre is kept clear.
public enum WidgetAnchor: String, CaseIterable, Codable, Sendable, Identifiable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    public var id: Self { self }

    /// 0 left, 1 centre, 2 right.
    public var column: Int {
        switch self {
        case .topLeft, .left, .bottomLeft: return 0
        case .top, .bottom: return 1
        case .topRight, .right, .bottomRight: return 2
        }
    }

    /// 0 top, 1 middle, 2 bottom.
    public var row: Int {
        switch self {
        case .topLeft, .top, .topRight: return 0
        case .left, .right: return 1
        case .bottomLeft, .bottom, .bottomRight: return 2
        }
    }

    public static func at(column: Int, row: Int) -> WidgetAnchor? {
        allCases.first { $0.column == column && $0.row == row }
    }

    public var label: String {
        switch self {
        case .topLeft: return "Top left"
        case .top: return "Top"
        case .topRight: return "Top right"
        case .left: return "Left"
        case .right: return "Right"
        case .bottomLeft: return "Bottom left"
        case .bottom: return "Bottom"
        case .bottomRight: return "Bottom right"
        }
    }
}

/// How much the widget shows. The pane size follows (multiples of 16: macroblocks never straddle colour and alpha).
public enum WidgetLayout: String, CaseIterable, Codable, Sendable, Identifiable {
    case compact, standard, extended
    public var id: Self { self }

    public var label: String {
        switch self {
        case .compact: return "Compact"
        case .standard: return "Standard"
        case .extended: return "Extended"
        }
    }
}

/// The pane sizes, the card plus a 16 px clear margin that holds the pop and the glow.
public enum WidgetPane {
    public static let margin = 16
    public static let compact = (width: 400, height: 80)
    public static let standard = (width: 640, height: 176)
    public static let extended = (width: 640, height: 240)
    /// After the race: grows once (a new Configure, out of the race).
    public static let summary = (width: 640, height: 336)
}

/// An anchor and a distance from the panel edge.
public struct WidgetPlacement: Equatable, Codable, Sendable {
    public static let marginRange = 24...160
    public var anchor: WidgetAnchor
    /// Panel pixels from the panel edge to the pane (the card is 16 px further in).
    public var margin: Int

    public init(anchor: WidgetAnchor = .top, margin: Int = 40) {
        self.anchor = anchor
        self.margin = margin
    }

    /// The pane's top-left corner on the panel for a pane of this size, kept inside the panel and on even pixels.
    public func origin(width: Int, height: Int, panelWidth: Int = BridgeProtocol.panelWidth,
                       panelHeight: Int = BridgeProtocol.panelHeight) -> (x: Int, y: Int) {
        let m = min(max(margin, Self.marginRange.lowerBound), Self.marginRange.upperBound)
        func place(_ index: Int, _ size: Int, _ panel: Int) -> Int {
            let v = index == 0 ? m : index == 1 ? (panel - size) / 2 : panel - size - m
            return min(max(0, v), max(0, panel - size)) & ~1
        }
        return (place(anchor.column, width, panelWidth), place(anchor.row, height, panelHeight))
    }
}

/// Everything the Mac lets the pilot choose about the widget.
public struct WidgetSettings: Equatable, Codable, Sendable {
    public var placement = WidgetPlacement()
    public var layout = WidgetLayout.standard
    public var showBestChip = true
    public var showGhostBar = true
    /// Extended only.
    public var showPack = true
    /// No pop, shine, glow or mint card on a PB. The lap result and its colours stay.
    public var calm = false
    /// Card opacity, 0.4…0.7.
    public var cardOpacity = 0.55

    public init() {}

    public static let opacityRange = 0.4...0.7

    /// The pane size for this layout, or the summary's once the race is over.
    public func paneSize(summary: Bool) -> (width: Int, height: Int) {
        if summary { return WidgetPane.summary }
        switch layout {
        case .compact: return WidgetPane.compact
        case .standard: return WidgetPane.standard
        case .extended: return WidgetPane.extended
        }
    }
}

/// Where DJI's own OSD draws on the panel. Its plane is above ours, so the widget should stay clear of it.
/// An example layout (voltage and timer bottom left, link bottom right, status at the top corners): check yours.
public struct DJIOSDZone: Equatable, Sendable {
    public var name: String
    public var x, y, width, height: Int

    public static let example = [
        DJIOSDZone(name: "top left", x: 0, y: 0, width: 340, height: 80),
        DJIOSDZone(name: "top right", x: 1760, y: 0, width: 160, height: 80),
        DJIOSDZone(name: "bottom left", x: 0, y: 940, width: 260, height: 140),
        DJIOSDZone(name: "bottom right", x: 1460, y: 1000, width: 460, height: 80),
    ]

    /// The zones the card (the pane without its clear margin) overlaps.
    public static func overlapping(paneX: Int, paneY: Int, width: Int, height: Int,
                                   zones: [DJIOSDZone] = example) -> [DJIOSDZone] {
        let m = WidgetPane.margin
        let (l, t, r, b) = (paneX + m, paneY + m, paneX + width - m, paneY + height - m)
        return zones.filter { l < $0.x + $0.width && r > $0.x && t < $0.y + $0.height && b > $0.y }
    }
}
