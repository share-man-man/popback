import Foundation
import SwiftData

@Model
final class Pinboard {
    var id: UUID
    var name: String
    var displayOrder: Int
    var createdAt: Date
    /// Optional persisted `PinboardColor` raw token. `nil` resolves to `PinboardColor.defaultColor`
    /// so existing stores migrate automatically without breaking older records.
    var colorName: String?

    @Relationship(deleteRule: .cascade, inverse: \PinboardEntry.pinboard)
    var entries: [PinboardEntry]

    /// Resolved preset color used across tabs, menus, and the pinboard editor.
    var color: PinboardColor {
        get { PinboardColor.resolve(colorName) }
        set { colorName = newValue.rawValue }
    }

    /// Creates a new pinboard with an optional preset color token.
    /// - Parameters:
    ///   - name: User-visible pinboard title.
    ///   - displayOrder: Zero-based horizontal tab order.
    ///   - colorName: Optional persisted `PinboardColor.rawValue`; defaults to `nil` (neutral fallback).
    init(name: String, displayOrder: Int = 0, colorName: String? = nil) {
        self.id = UUID()
        self.name = name
        self.displayOrder = displayOrder
        self.createdAt = Date()
        self.colorName = colorName
        self.entries = []
    }
}
