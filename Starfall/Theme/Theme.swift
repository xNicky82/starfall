import SwiftUI

/// Brand colours that sit outside the Orbit palette.
enum SF {
    static let paper = Color(red: 233/255, green: 233/255, blue: 233/255)
    static let blue  = Color(red: 60/255,  green: 135/255, blue: 237/255)
}

func hashSeed(_ s: String) -> Double {
    Double(s.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 9973 })
}

/// Type: Nanum Myeongjo Bold for titles and names, Albert Sans for everything else.
extension Font {
    static func app(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "AlbertSansRoman-Bold"
        case .semibold: name = "AlbertSansRoman-SemiBold"
        case .medium: name = "AlbertSansRoman-Medium"
        default: name = "AlbertSansRoman-Regular"
        }
        return .custom(name, size: size)
    }
    static func display(_ size: CGFloat) -> Font { .custom("NanumMyeongjoBold", size: size) }
}
