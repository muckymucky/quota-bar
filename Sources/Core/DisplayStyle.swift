import Foundation

/// How the readings look in the menu bar.
public enum MenuBarStyle: String, CaseIterable, Identifiable, Sendable {
    case text, stacked, bars

    public var id: Self { self }

    public var label: String {
        switch self {
        case .text: "Text"
        case .stacked: "Stacked"
        case .bars: "Bars"
        }
    }
}

/// How the readings look in the dropdown.
public enum DropdownStyle: String, CaseIterable, Identifiable, Sendable {
    case detailed, lines, numbers, rings

    public var id: Self { self }

    public var label: String {
        switch self {
        case .detailed: "Detailed"
        case .lines: "Lines"
        case .numbers: "Numbers"
        case .rings: "Rings"
        }
    }
}
