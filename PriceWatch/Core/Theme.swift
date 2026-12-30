//
//  Theme.swift
//  PriceWatch
//
//  Shared look with GSA: neutral grey or black canvas, Geist, large tight prices,
//  and colour surfaces that take their colour from the package shown on them.
//

import CoreText
import SwiftUI

// MARK: - Colour helpers

extension Color {
    init(light: UIColor, dark: UIColor) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: alpha
        )
    }

    /// Same colour space the GSA stylesheet uses, so surfaces match the website.
    convenience init(oklch lightness: Double, _ chroma: Double, _ hue: Double) {
        let radians = hue * .pi / 180
        let a = chroma * cos(radians), b = chroma * sin(radians)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        func encode(_ v: Double) -> CGFloat {
            let c = min(max(v, 0), 1)
            return CGFloat(c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055)
        }
        self.init(
            red: encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            green: encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
            alpha: 1
        )
    }
}

// MARK: - Tokens (values from GSA's suche.html)

extension Color {
    static let pwCanvas = Color(light: UIColor(hex: 0xf5f5f7), dark: .black)
    static let pwSurface = Color(light: .white, dark: UIColor(hex: 0x1c1c1e))
    static let pwInk = Color(light: UIColor(hex: 0x1d1d1f), dark: UIColor(hex: 0xf5f5f7))
    static let pwMuted = Color(light: UIColor(hex: 0x6b6b72), dark: UIColor(hex: 0xa1a1a8))
    static let pwLine = Color(light: UIColor(hex: 0xe3e3e8), dark: UIColor(hex: 0x323236))
    static let pwFill = Color(light: UIColor(hex: 0xe9e9ee), dark: UIColor(hex: 0x2a2a2d))
    /// Prices going down, savings.
    static let pwDown = Color(light: UIColor(hex: 0x0a7d43), dark: UIColor(hex: 0x4cd787))
    /// Prices going up, errors, destructive actions.
    static let pwUp = Color(light: UIColor(hex: 0xc8372d), dark: UIColor(hex: 0xff7b70))
    /// Text on a surface filled with the accent colour.
    static let pwOnAccent = Color(light: .white, dark: UIColor(hex: 0x0c1410))
}

// MARK: - Themes

struct AccentTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let hue: Double
    let chroma: Double

    var color: Color {
        Color(light: UIColor(oklch: 0.50, chroma, hue), dark: UIColor(oklch: 0.79, chroma, hue))
    }

    static let all: [AccentTheme] = [
        AccentTheme(id: "gsa", name: "GSA Grün", hue: 155, chroma: 0.13),
        AccentTheme(id: "ozean", name: "Ozean", hue: 245, chroma: 0.13),
        AccentTheme(id: "lavendel", name: "Lavendel", hue: 295, chroma: 0.14),
        AccentTheme(id: "beere", name: "Beere", hue: 355, chroma: 0.15),
        AccentTheme(id: "kuerbis", name: "Kürbis", hue: 50, chroma: 0.12),
        AccentTheme(id: "graphit", name: "Graphit", hue: 260, chroma: 0.01),
    ]
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Wie iPhone"
        case .light: "Hell"
        case .dark: "Dunkel"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    @Published var accentId: String {
        didSet { UserDefaults.standard.set(accentId, forKey: "pw.theme.accent") }
    }
    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "pw.theme.appearance") }
    }

    var accent: AccentTheme { AccentTheme.all.first { $0.id == accentId } ?? AccentTheme.all[0] }

    private init() {
        accentId = UserDefaults.standard.string(forKey: "pw.theme.accent") ?? "gsa"
        appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "pw.theme.appearance") ?? "") ?? .system
    }
}

// MARK: - Type

private final class BundleToken {}

enum GeistFont {
    /// Registered by code because inside AppHub the app's own Info.plist (UIAppFonts) is not used.
    static let isAvailable: Bool = {
        for bundle in [Bundle(for: BundleToken.self), Bundle.main] {
            if let url = bundle.url(forResource: "Geist", withExtension: "ttf")
                ?? bundle.url(forResource: "Geist", withExtension: "ttf", subdirectory: "Fonts") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                break
            }
        }
        return UIFont(name: "Geist-Regular", size: 12) != nil
    }()
}

extension Font {
    /// Geist, scaling with the system text size. Falls back to the system font.
    static func pw(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        GeistFont.isAvailable
            ? .custom("Geist", size: size, relativeTo: style).weight(weight)
            : .system(size: size, weight: weight)
    }
}

// MARK: - Ambient colour surfaces

/// Hue pair and chroma of a colour surface.
struct Ambient: Hashable {
    var hue: Double
    var hue2: Double
    var chroma: Double

    /// Calm placeholder until the picture's own colour is known (same rule as the website).
    static func seeded(_ key: String) -> Ambient {
        let hue = Double(key.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 360)
        return Ambient(hue: hue, hue2: (hue + 40).truncatingRemainder(dividingBy: 360), chroma: 0.05)
    }

    static func list(_ slug: String) -> Ambient {
        switch slug {
        case "blue": Ambient(hue: 250, hue2: 275, chroma: 0.14)
        case "orange": Ambient(hue: 50, hue2: 30, chroma: 0.14)
        case "red": Ambient(hue: 25, hue2: 5, chroma: 0.16)
        case "purple": Ambient(hue: 300, hue2: 275, chroma: 0.15)
        case "teal": Ambient(hue: 195, hue2: 225, chroma: 0.10)
        case "pink": Ambient(hue: 355, hue2: 330, chroma: 0.15)
        case "indigo": Ambient(hue: 275, hue2: 300, chroma: 0.15)
        default: Ambient(hue: 155, hue2: 185, chroma: 0.12)
        }
    }

    /// Dominant and second hue of a picture; transparent and grey pixels don't count.
    static func dominant(in image: CGImage) -> Ambient {
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return Ambient(hue: 250, hue2: 270, chroma: 0.03) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        var weight = [Double](repeating: 0, count: 36), count = [Double](repeating: 0, count: 36)
        func linear(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] >= 200 {
            let r = linear(pixels[i]), g = linear(pixels[i + 1]), b = linear(pixels[i + 2])
            let l = cbrt(0.4122 * r + 0.5363 * g + 0.0514 * b)
            let m = cbrt(0.2119 * r + 0.6807 * g + 0.1074 * b)
            let s = cbrt(0.0883 * r + 0.2817 * g + 0.63 * b)
            let lightness = 0.2105 * l + 0.7936 * m - 0.0041 * s
            let a = 1.978 * l - 2.4286 * m + 0.4506 * s
            let bb = 0.0259 * l + 0.7828 * m - 0.8087 * s
            let chroma = hypot(a, bb)
            if chroma > 0.05, lightness > 0.15, lightness < 0.95 {
                let degrees = (atan2(bb, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
                let bin = Int(degrees / 10) % 36
                weight[bin] += chroma
                count[bin] += 1
            }
        }
        let smooth = (0..<36).map { weight[$0] + 0.6 * (weight[($0 + 35) % 36] + weight[($0 + 1) % 36]) }
        let first = smooth.indices.max { smooth[$0] < smooth[$1] }!
        guard smooth[first] >= 1.5, count[first] > 0 else { return Ambient(hue: 250, hue2: 270, chroma: 0.03) }
        let far = smooth.indices.map { min(($0 - first + 36) % 36, (first - $0 + 36) % 36) >= 4 ? smooth[$0] : 0 }
        let second = far.indices.max { far[$0] < far[$1] }!
        let hue = Double(first * 10 + 5)
        let limit = hue > 60 && hue < 130 ? 0.11 : 0.17
        return Ambient(
            hue: hue,
            hue2: far[second] > 0.18 * smooth[first] ? Double(second * 10 + 5) : (hue + 345).truncatingRemainder(dividingBy: 360),
            chroma: max(0.07, min(limit, weight[first] / count[first]))
        )
    }
}

struct AmbientBackground: View {
    let ambient: Ambient
    var center = UnitPoint(x: 0.72, y: 0.3)

    var body: some View {
        EllipticalGradient(
            stops: [
                .init(color: color(0.58, 1, ambient.hue), location: 0),
                .init(color: color(0.43, 0.88, ambient.hue), location: 0.48),
                .init(color: color(0.31, 0.75, ambient.hue2), location: 1),
            ],
            center: center,
            startRadiusFraction: 0,
            endRadiusFraction: 1
        )
    }

    private func color(_ lightness: Double, _ share: Double, _ hue: Double) -> Color {
        Color(uiColor: UIColor(oklch: lightness, ambient.chroma * share, hue))
    }
}

// MARK: - Supermarket chains

enum ChainBrand {
    static func shortName(for slug: String, fallback: String) -> String {
        switch slug.lowercased() {
        case "netto-md", "netto-nord": "Netto"
        case "rewe": "REWE"
        case "edeka": "EDEKA"
        default: fallback
        }
    }

    /// Chains offered for picking when no nearby shops are known yet.
    static let common: [(slug: String, name: String)] = [
        ("rewe", "REWE"), ("lidl", "Lidl"), ("aldi-sued", "ALDI SÜD"), ("edeka", "EDEKA"),
        ("kaufland", "Kaufland"), ("penny", "PENNY"), ("netto-md", "Netto"), ("dm", "dm"),
        ("rossmann", "Rossmann"), ("norma", "NORMA"), ("knuspr", "Knuspr"), ("aldi-nord", "ALDI Nord"),
    ]

    static func name(for slug: String) -> String {
        common.first { $0.slug == slug }?.name ?? slug.capitalized
    }
}

// MARK: - List styling

enum ListStyleOptions {
    /// Color slugs stored in shopping_lists.color.
    static let colorSlugs = ["green", "blue", "orange", "red", "purple", "teal", "pink", "indigo"]

    /// SF Symbol names stored in shopping_lists.icon.
    static let icons = ["cart", "basket", "fork.knife", "house", "leaf", "gift", "pills", "pawprint"]

    /// Spoken name of a color slug (VoiceOver).
    static func colorName(for slug: String) -> String {
        switch slug {
        case "red": "Rot"
        case "green": "Grün"
        case "orange": "Orange"
        case "purple": "Lila"
        case "pink": "Pink"
        case "teal": "Türkis"
        case "indigo": "Indigo"
        default: "Blau"
        }
    }

    /// Spoken name of a list symbol (VoiceOver).
    static func iconName(for symbol: String) -> String {
        switch symbol {
        case "cart": "Einkaufswagen"
        case "basket": "Korb"
        case "fork.knife": "Besteck"
        case "house": "Haus"
        case "gift": "Geschenk"
        case "pills": "Medikamente"
        case "pawprint": "Pfote"
        case "leaf": "Blatt"
        default: symbol
        }
    }
}

// MARK: - Price helpers

/// Formats cents as a localized Euro amount, e.g. 249 -> "2,49 €".
/// The app speaks German whatever language the iPhone uses.
let german = Locale(identifier: "de_DE")

func euroString(cents: Int) -> String {
    (Decimal(cents) / 100).formatted(.currency(code: "EUR"))
}

/// Largest price the database accepts (`price_cents` is a 32-bit integer).
let maxPriceCents = Int(Int32.max)

/// Converts a user-entered Euro amount to cents. Returns nil for negative,
/// non-finite, or too-large values instead of trapping on overflow.
func cents(fromEuros euros: Double) -> Int? {
    let rounded = (euros * 100).rounded()
    guard rounded.isFinite, let value = Int(exactly: rounded), (0...maxPriceCents).contains(value) else {
        return nil
    }
    return value
}
