import SwiftUI

/// The colours of the app, one for each appearance. The dark ones are the Android app's; the light ones
/// have the same hues with enough contrast on white. Backgrounds and text are the system's.
struct Paint: ShapeStyle {
    var light: Color
    var dark: Color

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.colorScheme == .dark ? dark : light).resolve(in: environment)
    }
}

extension ShapeStyle where Self == Paint {
    /// The accent, also `AccentColor` of the app's assets.
    static var loom: Paint { Paint(light: Color(hex: 0x146C5A), dark: Color(hex: 0x8AF0D3)) }
    /// Text on `loom`.
    static var onLoom: Paint { Paint(light: .white, dark: Color(hex: 0x092920)) }
    /// The ground of what is selected or connected.
    static var loomTint: Paint { Paint(light: Color(hex: 0xDDF3EC), dark: Color(hex: 0x15302D)) }
    static var lavender: Paint { Paint(light: Color(hex: 0x5B53C6), dark: Color(hex: 0xBAB5FF)) }
    /// Something needs the person.
    static var caution: Paint { Paint(light: Color(hex: 0x8A4B00), dark: Color(hex: 0xFFCD99)) }
    static var cautionTint: Paint { Paint(light: Color(hex: 0xFFEEDB), dark: Color(hex: 0x2A2721)) }
    /// The ground of a card, a step above the screen's.
    static var raised: Paint { Paint(light: Color(hex: 0xEEF2F5), dark: Color(hex: 0x1C2630)) }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}
