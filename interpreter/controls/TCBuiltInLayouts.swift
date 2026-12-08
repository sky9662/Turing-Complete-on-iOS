// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import Foundation

enum TCBuiltInLayouts {
    static let primary = "builtin.turing.primary"
    static let legacy = "builtin.turing"
    static func contains(_ id: String) -> Bool { id == primary || id == legacy }
    // Relative placement from the user's landscape layout. The original
    // built-in keeps its stable ID, so an update never replaces existing edits.
    static func items(_ id: String) -> [BCDTouchItem]? {
        func key(_ a: BCDTouchAction, _ x: Double, _ y: Double, _ s: Double = 0.8) -> BCDTouchItem {
            BCDTouchItem(id: UUID(), x: x, y: y, scale: s, action: a)
        }
        if id == primary {
            return [key(.key(0x1b),0.063,0.143),key(.key(0x11),0.063,0.317),
                key(.key(0x10),0.160,0.317),key(.keyboard,0.935,0.174),
                key(.key(0x75),0.837,0.335),key(.key(0x0d),0.935,0.335),
                key(.mouseLeft,0.066,0.568),key(.mouseRight,0.160,0.568),
                key(.mouseLeft,0.839,0.553),key(.mouseRight,0.936,0.553),
                key(.keyStick(.wasd),0.335,0.904)]
        }
        guard id == legacy else { return nil }
        return [key(.key(0x1b),0.045,0.10),key(.key(0x09),0.045,0.22),
            key(.key(0x10),0.045,0.65),key(.key(0x11),0.045,0.78),
            key(.key(0x12),0.12,0.78),key(.key(0x20),0.22,0.88),
            key(.key(0x0d),0.93,0.27),key(.key(0x75),0.93,0.40),
            key(.mouseLeft,0.91,0.72,1.2),key(.mouseRight,0.82,0.87,1.1),
            key(.keyboard,0.93,0.11),key(.keyStick(.wasd),0.12,0.48,1.2)]
    }
}
