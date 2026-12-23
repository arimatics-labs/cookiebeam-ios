import SwiftUI

struct TcfRGB: Equatable {
    let red: Double; let green: Double; let blue: Double
    var luminance: Double {
        func linear(_ channel: Double) -> Double { channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    var valid: Bool { [red, green, blue].allSatisfy { $0.isFinite && (0...1).contains($0) } }
    var color: Color { Color(red: red, green: green, blue: blue) }
}
struct TcfPalette {
    let foreground: TcfRGB; let background: TcfRGB
    static let standard = TcfPalette(foreground: .init(red: 1, green: 1, blue: 1), background: .init(red: 0, green: 0, blue: 0))
    var contrast: Double { (max(foreground.luminance, background.luminance) + 0.05) / (min(foreground.luminance, background.luminance) + 0.05) }
    var compliant: TcfPalette { foreground.valid && background.valid && contrast >= 5 ? self : .standard }
}
struct TcfActionStyle: ButtonStyle {
    var palette = TcfPalette.standard
    func makeBody(configuration: Configuration) -> some View {
        TcfActionLabel(label: configuration.label, pressed: configuration.isPressed, palette: palette)
    }
}
/// Equal styling for every action. On tvOS a custom style loses the system focus effect, so the
/// focused action gets the same visible ring as a pressed one (focused/unfocused contrast).
private struct TcfActionLabel<Label: View>: View {
    let label: Label
    let pressed: Bool
    let palette: TcfPalette
    @Environment(\.isFocused) private var focused
    var body: some View {
        label.font(.body.weight(.semibold))
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 12).padding(.vertical, 4)
            .foregroundColor(palette.compliant.foreground.color)
            .background(palette.compliant.background.color)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray, lineWidth: pressed || focused ? 3 : 0))
    }
}
