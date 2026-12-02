// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Standalone UI adapter, 2026-12-03. No BCD branding or application dependencies.
import SwiftUI
import UIKit

enum BCDStyle {
    static let ground = Color(red: 0.055, green: 0.045, blue: 0.10)
    static let surface = Color(red: 0.10, green: 0.08, blue: 0.16)
    static let surfaceRaised = Color(red: 0.16, green: 0.12, blue: 0.23)
    static let stroke = Color(red: 0.32, green: 0.26, blue: 0.40)
    static let text = Color.white
    static let textSoft = Color(red: 0.73, green: 0.69, blue: 0.80)
    static let violet = Color(red: 0.52, green: 0.30, blue: 0.92)
    static let fuchsia = Color(red: 0.88, green: 0.30, blue: 0.70)
    static let lavender = Color(red: 0.80, green: 0.70, blue: 0.96)
    static let mint = Color(red: 0.34, green: 0.88, blue: 0.64)
    static let alert = Color(red: 0.98, green: 0.38, blue: 0.42)
    static let onAccent = Color.white
    static var glow: LinearGradient { LinearGradient(colors: [violet, fuchsia], startPoint: .leading, endPoint: .trailing) }
    static func title(_ size: CGFloat = 32) -> Font { .system(size: size, weight: .heavy, design: .rounded) }
    static func heading(_ size: CGFloat = 19) -> Font { .system(size: size, weight: .bold, design: .rounded) }
    static func body(_ size: CGFloat = 16) -> Font { .system(size: size, design: .rounded) }
    static func label(_ size: CGFloat = 15) -> Font { .system(size: size, weight: .semibold, design: .rounded) }
}
struct BCDEyebrow: View {
    let text: String
    var body: some View { Text(text.uppercased()).font(BCDStyle.label(11)).foregroundStyle(BCDStyle.textSoft) }
}
enum BCDTouchFeel {
    static let tint: BCDTouchRGB? = nil
    static let haptics = true
}
// This adapter never offers controller inputs/floating controller sticks.
enum BCDFloatingStick { static func zone(of frame: CGRect) -> CGRect { frame } }
extension View {
    func bcdTouchFocus(_ prefix: String?, _ name: String, radius: CGFloat = 14, action: @escaping () -> Void) -> some View { self }
    func bcdTouchStepper(_ prefix: String?, _ name: String, value: Double, step: @escaping (Int) -> Void) -> some View { self }
}
struct BCDTouchFocusClaim: View {
    let id: String
    var onlyIfLost = false
    var body: some View { EmptyView() }
}
