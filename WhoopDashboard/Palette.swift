import SwiftUI
import UIKit

/// Chart colours, stepped separately for light and dark mode.
enum Palette {
    static let series1 = Color(light: 0x257DE0, dark: 0x338CED)   // blue
    static let series2 = Color(light: 0xF47230, dark: 0xE76624)   // orange
    static let series3 = Color(light: 0x00B894, dark: 0x00A888)   // aqua
    static let good = Color(light: 0x0AAC23, dark: 0x0AAC23)
    static let warning = Color(light: 0xFBB315, dark: 0xFBB315)
    static let critical = Color(light: 0xDC3C3D, dark: 0xDC3C3D)
    static let goodText = Color(light: 0x006C10, dark: 0x53C556)
    static let badText = Color(light: 0xB8282A, dark: 0xEB6263)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum Fmt {
    static func num(_ v: Double?, _ digits: Int = 0) -> String {
        guard let v else { return "–" }
        return v.formatted(.number.precision(.fractionLength(digits)))
    }

    /// 7.25 -> "7:15"
    static func hm(_ hours: Double?) -> String {
        guard let hours else { return "–" }
        let total = Int((hours * 60).rounded())
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func weekday(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}
