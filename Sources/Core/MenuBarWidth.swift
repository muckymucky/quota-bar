import Foundation

/// How much of the menu bar text shows at once.
public enum MenuBarWidth: Double, CaseIterable, Identifiable, Sendable {
    case quarter = 0.25
    case half = 0.5
    case threeQuarters = 0.75
    case full = 1

    /// Text this narrow is always shown whole.
    private static let alwaysWhole: CGFloat = 192
    private static let narrowest: CGFloat = 96
    /// Keeps the full width just narrower than the text, so it still scrolls.
    private static let hidden: CGFloat = 24

    public var id: Self { self }

    public var label: String {
        switch self {
        case .quarter: "¼"
        case .half: "½"
        case .threeQuarters: "¾"
        case .full: "Full"
        }
    }

    public func visibleWidth(ofText textWidth: CGFloat) -> CGFloat {
        guard textWidth > Self.alwaysWhole else { return textWidth }
        return max(Self.narrowest, min((textWidth * rawValue).rounded(.up), textWidth - Self.hidden))
    }
}
