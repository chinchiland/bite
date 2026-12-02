import Foundation

/// What the bodies wear: nothing but their fat marked in dots, bare skin, or a tee and jeans.
enum BodyOutfit: String, CaseIterable, Identifiable {
    case fat, body, clothes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fat: tr("Fat map")
        case .body: tr("Body")
        case .clothes: tr("Clothes")
        }
    }

    /// The number the shader knows it by.
    var code: Float {
        switch self {
        case .fat: 0
        case .body: 1
        case .clothes: 2
        }
    }
}

/// How the body is drawn: in ink, the way a comic is. One clean line around every form, two flat
/// tones of skin split where the light stops, the eyes two strokes, and the fat printed over it
/// in amber dots that grow where it is thick, the dots of Bite's ring. Colors are sRGB, 0 to 1,
/// and go to the screen as they are: nothing here is lit, so nothing needs a tone curve.
/// Foundation only: the app's Metal shader and the preview tool both draw from these numbers.
struct BodyInk {
    /// The skin tones on offer, lightest to deepest.
    static let tones: [UInt32] = [0xE8C2A4, 0xD5A17C, 0xB07552, 0x85532F, 0x5C3A22]

    var skin: SIMD3<Float>
    /// The ink of every line and of the eyes.
    var line = BodyInk.rgb(0x1A171C)
    /// The fat's dots.
    var fat = BodyInk.rgb(BodyInk.fatHex)
    var briefs = BodyInk.rgb(0x272A30)
    var tee = BodyInk.rgb(0xF1EEE7)
    var jeans = BodyInk.rgb(0x40598C)
    /// In Glass the figure is cut out of the dark with a pale edge, like a sticker; on Paper its
    /// own line is enough.
    var edge: SIMD3<Float>?

    /// The amber the fat is printed in, the same on the body and on every bar that counts it.
    static let fatHex: UInt32 = 0xF29A1F
    static let edgeHex: UInt32 = 0xF5F0E6

    init(tone: Int, cutOut: Bool) {
        skin = BodyInk.rgb(BodyInk.tones[min(max(tone, 0), BodyInk.tones.count - 1)])
        edge = cutOut ? BodyInk.rgb(BodyInk.edgeHex) : nil
    }

    /// A flat color's shadow side: a little darker, a little redder, the way skin shades.
    static func shade(_ color: SIMD3<Float>) -> SIMD3<Float> { color * SIMD3(0.87, 0.79, 0.77) }

    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 255) / 255, Float((hex >> 8) & 255) / 255, Float(hex & 255) / 255)
    }

    /// Where the light comes from: front, up and to the left.
    static let key = Rig.unit(SIMD3(-6, 8, 7))
    /// The light's edge: skin facing the light more than this is lit.
    static let terminator: Float = 0.06
    /// Cloth's edge sits further round: a tee shades at its side, never at each small form under it.
    static let clothTerminator: Float = -0.12
    /// A surface turned further from the eye than this is drawn as line.
    static let contour: Float = 0.17
    /// Past the wrist that much of the line goes: fingers are too fine for all of it.
    static let handFade: Float = 0.7
    /// The dots: none under this much fat, full size at that much, and how much of its cell a
    /// full dot fills. They never touch, so a belly stays a pattern and never a blot.
    static let dotFrom: Float = 0.1
    static let dotFull: Float = 0.62
    static let dotSize: Float = 0.38
    /// The line sits this far behind the skin, in the mesh's units (3 cm), so it shows around
    /// every form and never through a mouth, a nostril or the gaps between toes.
    static let lineBack: Float = 0.3

    /// The line's width, in points, for a picture this many points tall: it thins with the
    /// picture, but never to a hair.
    static func line(height: Float) -> Float { max(height * 0.0029, 0.8) }

    /// The dot grid's pitch, in points, for a picture this tall.
    static func pitch(height: Float) -> Float { max(height * 0.0135, 1.6) }

    /// How far past the line the pale edge stands, in points: about 3 on the stage, and on a
    /// small body thin enough to stay an edge and never a frame.
    static func edge(height: Float) -> Float { max(height * 0.0076, 1.3) }
}
