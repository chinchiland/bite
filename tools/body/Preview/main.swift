// Draws the body the way the app does, without a Mac: the same mesh, rig, poses and ink, through
// a small software rasterizer, into a PPM picture. For checking a pose, a hand or the look in
// seconds on Linux or WSL, before the simulator shows the real thing.
//
//   tools/body/preview.sh out.ppm [key=value ...]
//
//   sex=male|female  h=165  now=85:30  goal=72:15     the two bodies (kilos:body fat)
//   move=stand|strike|hips|walk|flex  t=0.275          the pose, and the moment of it
//   outfit=fat|body|clothes  tone=0...4  look=glass|paper
//   w=786 hpx=850                                      the picture, in points (drawn at 3x, then shrunk)
//   single=now|goal                                    one body, framed like a thumbnail
//   yaw=0                                              degrees the bodies are turned
//   zoom=hand.L:3.2                                    frame a bone's head instead, this many units tall
//   grip=0.5                                           close both hands this far, whatever the pose
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: preview <body.bin> <out.ppm> [key=value ...]")
    exit(1)
}
var options: [String: String] = [:]
for a in arguments.dropFirst(3) {
    if let i = a.firstIndex(of: "=") { options[String(a[..<i])] = String(a[a.index(after: i)...]) }
}
func option(_ key: String, _ fallback: String) -> String { options[key] ?? fallback }
func numbers(_ key: String, _ fallback: String) -> BodyNumbers {
    let parts = option(key, fallback).split(separator: ":").compactMap { Double($0) }
    return BodyNumbers(kg: parts.first ?? 80, fat: parts.count > 1 ? parts[1] : 20)
}

// MARK: Matrices, the camera

struct Mat4 {
    var c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>

    func apply(_ v: SIMD4<Float>) -> SIMD4<Float> { c0 * v.x + c1 * v.y + c2 * v.z + c3 * v.w }

    static func * (a: Mat4, b: Mat4) -> Mat4 { Mat4(c0: a.apply(b.c0), c1: a.apply(b.c1), c2: a.apply(b.c2), c3: a.apply(b.c3)) }

    static func perspective(fov: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
        let y = 1 / tan(fov / 2), x = y / aspect, z = far / (near - far)
        return Mat4(c0: SIMD4(x, 0, 0, 0), c1: SIMD4(0, y, 0, 0), c2: SIMD4(0, 0, z, -1), c3: SIMD4(0, 0, z * near, 0))
    }

    static func lookAt(eye: SIMD3<Float>, center: SIMD3<Float>) -> Mat4 {
        let f = Rig.unit(center - eye), s = Rig.unit(Rig.cross(f, SIMD3(0, 1, 0))), u = Rig.cross(s, f)
        func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
        return Mat4(c0: SIMD4(s.x, u.x, -f.x, 0), c1: SIMD4(s.y, u.y, -f.y, 0), c2: SIMD4(s.z, u.z, -f.z, 0), c3: SIMD4(-dot(s, eye), -dot(u, eye), dot(f, eye), 1))
    }
}

// MARK: The picture

/// What a pixel knows of the surface under it.
struct Surface {
    var world = SIMD3<Float>(0, 0, 0)
    var normal = SIMD3<Float>(0, 0, 1)
    /// Height at rest, place along the arm of its side, weight on the arms, height over the neckline.
    var cloth = SIMD4<Float>(0, 0, 0, -1)
    var fat: Float = 0
    var eye: Float = 0

    static func mix(_ a: Surface, _ b: Surface, _ c: Surface, _ w: SIMD3<Float>) -> Surface {
        Surface(
            world: a.world * w.x + b.world * w.y + c.world * w.z,
            normal: a.normal * w.x + b.normal * w.y + c.normal * w.z,
            cloth: a.cloth * w.x + b.cloth * w.y + c.cloth * w.z,
            fat: a.fat * w.x + b.fat * w.y + c.fat * w.z,
            eye: a.eye * w.x + b.eye * w.y + c.eye * w.z
        )
    }
}

final class Canvas {
    let width: Int, height: Int
    /// Premultiplied color and alpha, four numbers a pixel.
    var color: [Float]
    var depth: [Float]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        color = [Float](repeating: 0, count: width * height * 4)
        depth = [Float](repeating: 1, count: width * height)
    }

    enum Faces { case front, back }

    /// Triangles into a part of the picture. Front faces wind counter-clockwise, as in the mesh.
    func draw(clip: [SIMD4<Float>], surfaces: [Surface], indices: [UInt16], faces: Faces, in view: (x: Int, y: Int, w: Int, h: Int), far: Bool = false, writesDepth: Bool = true, shade: (Surface, SIMD2<Float>) -> SIMD4<Float>) {
        var t = 0
        while t + 2 < indices.count {
            defer { t += 3 }
            let ia = Int(indices[t]), ib = Int(indices[t + 1]), ic = Int(indices[t + 2])
            let a = clip[ia], b = clip[ib], c = clip[ic]
            guard a.w > 0.01, b.w > 0.01, c.w > 0.01 else { continue }
            let na = SIMD3(a.x, a.y, a.z) / a.w, nb = SIMD3(b.x, b.y, b.z) / b.w, nc = SIMD3(c.x, c.y, c.z) / c.w
            let area = (nb.x - na.x) * (nc.y - na.y) - (nb.y - na.y) * (nc.x - na.x)
            if faces == .front ? area <= 0 : area >= 0 { continue }
            func screen(_ n: SIMD3<Float>) -> SIMD2<Float> { SIMD2(Float(view.x) + (n.x * 0.5 + 0.5) * Float(view.w), Float(view.y) + (1 - (n.y * 0.5 + 0.5)) * Float(view.h)) }
            let pa = screen(na), pb = screen(nb), pc = screen(nc)
            let x0 = max(Int(min(pa.x, pb.x, pc.x).rounded(.down)), view.x), x1 = min(Int(max(pa.x, pb.x, pc.x).rounded(.up)), view.x + view.w - 1)
            let y0 = max(Int(min(pa.y, pb.y, pc.y).rounded(.down)), view.y), y1 = min(Int(max(pa.y, pb.y, pc.y).rounded(.up)), view.y + view.h - 1)
            guard x0 <= x1, y0 <= y1 else { continue }
            let whole = (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
            guard abs(whole) > 1e-9 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                    let wa = ((pb.x - p.x) * (pc.y - p.y) - (pb.y - p.y) * (pc.x - p.x)) / whole
                    let wb = ((pc.x - p.x) * (pa.y - p.y) - (pc.y - p.y) * (pa.x - p.x)) / whole
                    let wc = 1 - wa - wb
                    guard wa >= 0, wb >= 0, wc >= 0 else { continue }
                    let z = far ? 0.9999 : wa * na.z + wb * nb.z + wc * nc.z
                    let at = y * width + x
                    guard z < depth[at] else { continue }
                    // The eye sees more of what is near: weights divided by each corner's distance.
                    var w = SIMD3(wa / a.w, wb / b.w, wc / c.w)
                    w /= w.sum()
                    let out = shade(Surface.mix(surfaces[ia], surfaces[ib], surfaces[ic], w), p)
                    guard out.w > 0 else { continue }
                    let k = at * 4, keep = 1 - out.w
                    color[k] = out.x * out.w + color[k] * keep
                    color[k + 1] = out.y * out.w + color[k + 1] * keep
                    color[k + 2] = out.z * out.w + color[k + 2] * keep
                    color[k + 3] = out.w + color[k + 3] * keep
                    if writesDepth { depth[at] = z }
                }
            }
        }
    }

    /// The picture shrunk by a whole factor over a ground color, as a binary PPM.
    func ppm(shrink: Int, ground: SIMD3<Float>) -> Data {
        let w = width / shrink, h = height / shrink
        var bytes = [UInt8](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            for x in 0..<w {
                var sum = SIMD4<Float>(0, 0, 0, 0)
                for dy in 0..<shrink {
                    for dx in 0..<shrink {
                        let k = ((y * shrink + dy) * width + x * shrink + dx) * 4
                        sum += SIMD4(color[k], color[k + 1], color[k + 2], color[k + 3])
                    }
                }
                sum /= Float(shrink * shrink)
                let out = SIMD3(sum.x, sum.y, sum.z) + ground * (1 - sum.w)
                for i in 0..<3 { bytes[(y * w + x) * 3 + i] = UInt8(min(max(out[i] * 255, 0), 255).rounded()) }
            }
        }
        var data = Data("P6\n\(w) \(h)\n255\n".utf8)
        data.append(contentsOf: bytes)
        return data
    }
}

// MARK: The ink, as the app's shader draws it

/// One pixel of a body. `pitch` is the dot grid's pitch in pixels; `hem` half a hem's width, in
/// body heights and in arm lengths.
func ink(_ s: Surface, at p: SIMD2<Float>, look: BodyInk, outfit: BodyOutfit, female: Bool, eye: SIMD3<Float>, pitch: Float, hem: SIMD2<Float>, detail: Float) -> SIMD4<Float> {
    func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
    func step(_ edge: Float, _ x: Float) -> Float { x > edge ? 1 : 0 }
    func within(_ lo: Float, _ hi: Float, _ x: Float) -> Float { x > lo && x < hi ? 1 : 0 }
    func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
    func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
    func line(_ x: Float, _ at: Float, _ half: Float) -> Float { abs(x - at) < half ? 1 : 0 }

    let v = Rig.unit(eye - s.world)
    var n = Rig.unit(s.normal)
    if dot(n, v) < 0 { n = -n }
    let lit = step(BodyInk.terminator, dot(n, BodyInk.key))
    let band = s.cloth.x, along = s.cloth.y, arm = s.cloth.z, neck = s.cloth.w
    var c = mix(BodyInk.shade(look.skin), look.skin, lit)
    var cover: Float = 0, hems: Float = 0
    if outfit == .clothes {
        let body = 1 - step(0.48, arm)
        let torso = step(0.535, band) * body * (1 - step(0, neck))
        let sleeve = step(0.12, arm) * (1 - step(0.43, along))
        let tee = max(torso, sleeve)
        let jeans = within(0.04, 0.552, band) * body * (1 - tee)
        let soft = step(BodyInk.clothTerminator, dot(n, BodyInk.key))
        c = mix(c, mix(BodyInk.shade(look.tee) * SIMD3(1.04, 1.1, 1.14), look.tee, soft), tee)
        c = mix(c, mix(BodyInk.shade(look.jeans), look.jeans, soft), jeans)
        cover = max(tee, jeans)
        hems = max(line(band, 0.535, hem.x) * body, line(band, 0.04, hem.x) * body)
        hems = max(hems, line(along, 0.43, hem.y) * step(0.5, arm))
        hems = max(hems, line(neck, 0, hem.x) * step(0.7, band) * body)
    } else {
        let off = 1 - step(0.35, arm)
        cover = max(within(0.405, 0.548, band), (female ? 1 : 0) * within(0.664, 0.748, band)) * off
        c = mix(c, mix(look.briefs * 0.8, look.briefs, lit), cover)
    }
    if outfit == .fat {
        let g = p / pitch, q = SIMD2(g.x - g.y, g.x + g.y) * 0.7071
        let cell = SIMD2(q.x - q.x.rounded(.down) - 0.5, q.y - q.y.rounded(.down) - 0.5)
        let radius = BodyInk.dotSize * smooth(BodyInk.dotFrom, BodyInk.dotFull, s.fat).squareRoot()
        let dots = (cell * cell).sum().squareRoot() < radius ? 1 - cover : 0
        c = mix(c, look.fat, dots)
    }
    c = mix(c, look.line, hems)
    // The toes are too small for lines between them: there the contour fades and the outline alone draws the foot.
    // A hand keeps only its finest lines. And on a small picture a face is two eyes, never a mask of lines.
    let face = 1 - (1 - detail) * smooth(0.01, 0.03, neck)
    let hand = step(0.5, arm) * smooth(1.0, 1.1, along)
    c = mix(c, look.line, 1 - step(BodyInk.contour * smooth(0.012, 0.03, band) * face * (1 - BodyInk.handFade * hand), abs(dot(n, v))))
    c = mix(c, look.line, step(0.5, s.eye))
    return SIMD4(c.x, c.y, c.z, 1)
}

// MARK: The scene

let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let mesh = try BodyMesh(data: data)
let sex = Sex(rawValue: option("sex", "male")) ?? .male
let frame = BodyFrame(sex: sex, heightCm: Double(option("h", "165")) ?? 165)
let outfit = BodyOutfit(rawValue: option("outfit", "fat")) ?? .fat
let glass = option("look", "glass") == "glass"
let look = BodyInk(tone: Int(option("tone", "0")) ?? 0, cutOut: glass)
let move = BodyMove(rawValue: option("move", "stand")) ?? .stand
let moment = Double(option("t", "0.275")) ?? 0.275
let yaw = (Float(option("yaw", "0")) ?? 0) * .pi / 180
let single = options["single"]
let points = SIMD2(Float(option("w", single == nil ? "353" : "58")) ?? 353, Float(option("hpx", single == nil ? "381" : "125")) ?? 381)
let scale = 3, shrink = 3
let canvas = Canvas(width: Int(points.x) * scale * shrink, height: Int(points.y) * scale * shrink)
let pixel = Float(scale * shrink)

var pose = BodyMotion.held(move, at: moment)
if let until = Double(option("auto", "")) {
    // The cycle as the stage plays it, stepped to a moment: stand, strike, hips, walk, flex, walk.
    let director = BodyMotion.Director()
    var t = 0.0
    while t <= until { pose = director.pose(at: t, breathing: false); t += 1.0 / 30 }
}
if let grip = Float(option("grip", "")) { pose.grip = ["L": grip, "R": grip] }

let bodies: [BodyNumbers] = single == "goal" ? [numbers("goal", "72:15")] : single == "now" ? [numbers("now", "85:30")] : [numbers("now", "85:30"), numbers("goal", "72:15")]
for (index, numbers) in bodies.enumerated() {
    let sliders = frame.sliders(frame.settle(numbers, goal: false))
    let shape = BodyShape(mesh: mesh, sex: sex, muscle: sliders.muscle, weight: sliders.weight, bare: sliders.bare, clothes: outfit == .clothes)
    let bones = Rig.pose(shape, mesh, pose)
    var positions = [Float](repeating: 0, count: mesh.count * 3), normals = [Float](repeating: 0, count: mesh.count * 3)
    let puff = outfit == .clothes ? Rig.puffs(mesh, sex: sex) : nil
    positions.withUnsafeMutableBufferPointer { p in
        normals.withUnsafeMutableBufferPointer { n in
            Rig.skin(shape, mesh, bones, puff: puff, swing: nil, positions: p.baseAddress!, normals: n.baseAddress!)
        }
    }

    // The camera: the stage's, a thumbnail's, or one aimed at a bone.
    let view = (x: index * canvas.width / bodies.count, y: 0, w: canvas.width / bodies.count, h: canvas.height)
    let aspect = Float(view.w) / Float(view.h), fov: Float = 16 * .pi / 180
    // The stage's framing, or a small still picture's: the same numbers as the app's two cameras.
    var fit = mesh.span * (single == nil ? 1.24 : 1.1), middle = SIMD3<Float>(0, mesh.mid + mesh.span * 0.02, 0)
    let wide: Float = single == nil ? 0.56 : 0.52
    var need = max(fit / 2, fit * wide / 2 / aspect)
    if let zoom = options["zoom"] {
        let parts = zoom.split(separator: ":"), bone = mesh.id[String(parts[0])] ?? 0
        fit = Float(parts.count > 1 ? String(parts[1]) : "3") ?? 3
        let c = cos(yaw), s = sin(yaw), at = bones[bone].apply(shape.joints[bone])
        middle = SIMD3(c * at.x + s * at.z, at.y, -s * at.x + c * at.z)
        need = fit / 2
    }
    let eye = middle + SIMD3(0, 0, need / tan(fov / 2))
    let viewProjection = Mat4.perspective(fov: fov, aspect: aspect, near: 1, far: 400) * Mat4.lookAt(eye: eye, center: middle)
    let unitsPerPixel = 2 * need / Float(view.h)

    // Turned about the upright line, then seen.
    let c = cos(yaw), s = sin(yaw)
    func turned(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z) }
    let band = mesh.band[sex] ?? [], along = mesh.reach[sex] ?? [], neck = mesh.neck[sex] ?? []
    var surfaces = [Surface](), clip = [SIMD4<Float>]()
    surfaces.reserveCapacity(mesh.count)
    for v in 0..<mesh.count {
        let world = turned(SIMD3(positions[v * 3], positions[v * 3 + 1], positions[v * 3 + 2]))
        let normal = turned(SIMD3(normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2]))
        surfaces.append(Surface(world: world, normal: normal, cloth: SIMD4(band[v], along[v], mesh.arm[v], neck[v]), fat: shape.fat[v], eye: mesh.eye[v] > 0 ? 1 : 0))
        clip.append(viewProjection.apply(SIMD4(world.x, world.y, world.z, 1)))
    }
    // The line is the body again, a little fatter, back faces only, and set back from the eye, so
    // it shows around every form and never through a mouth, a nostril or the gaps between toes.
    func swollen(_ by: Float) -> [SIMD4<Float>] {
        surfaces.map {
            let p = $0.world + $0.normal * by, back = p + Rig.unit(p - eye) * BodyInk.lineBack
            var out = viewProjection.apply(SIMD4(p.x, p.y, p.z, 1))
            let behind = viewProjection.apply(SIMD4(back.x, back.y, back.z, 1))
            out.z = behind.z / behind.w * out.w
            return out
        }
    }

    // The floor's shadow, the body, its line, and in Glass the pale edge it is cut out with.
    let shown = points.y
    let line = BodyInk.line(height: shown) * pixel * unitsPerPixel, pitch = BodyInk.pitch(height: shown) * pixel
    if !glass {
        let floor = mesh.feet + 0.02, rx = mesh.span * 0.18, rz = mesh.span * 0.065
        let corners: [SIMD2<Float>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)]
        let quad = corners.map { viewProjection.apply(SIMD4($0.x * rx, floor, $0.y * rz, 1)) }
        let marks = corners.map { Surface(world: SIMD3($0.x, $0.y, 0)) }
        canvas.draw(clip: quad, surfaces: marks, indices: [0, 1, 2, 2, 1, 3], faces: .back, in: view, writesDepth: false) { s, _ in
            let d = min((s.world.x * s.world.x + s.world.y * s.world.y).squareRoot(), 1), fade = 1 - d * d * (3 - 2 * d)
            return SIMD4(0, 0, 0, fade * 0.16)
        }
        canvas.draw(clip: quad, surfaces: marks, indices: [0, 1, 2, 2, 1, 3], faces: .front, in: view, writesDepth: false) { s, _ in
            let d = min((s.world.x * s.world.x + s.world.y * s.world.y).squareRoot(), 1), fade = 1 - d * d * (3 - 2 * d)
            return SIMD4(0, 0, 0, fade * 0.16)
        }
    }
    let tall = mesh.height[sex] ?? mesh.span
    let hem = SIMD2(0.5 * line / tall, 0.5 * line / (tall * (mesh.armShare[sex] ?? 0.27)))
    canvas.draw(clip: clip, surfaces: surfaces, indices: mesh.indices, faces: .front, in: view) { s, p in
        ink(s, at: p, look: look, outfit: outfit, female: sex == .female, eye: eye, pitch: pitch, hem: hem, detail: shown > 200 ? 1 : 0)
    }
    canvas.draw(clip: swollen(line), surfaces: surfaces, indices: mesh.indices, faces: .back, in: view) { _, _ in SIMD4(look.line.x, look.line.y, look.line.z, 1) }
    if let edge = look.edge {
        canvas.draw(clip: swollen(line + BodyInk.edge(height: shown) * pixel * unitsPerPixel), surfaces: surfaces, indices: mesh.indices, faces: .back, in: view, far: true) { _, _ in SIMD4(edge.x, edge.y, edge.z, 1) }
    }
}

// The stage's own ground in each look, as the screen paints it behind the bodies.
let ground = glass ? BodyInk.rgb(0x131417) : BodyInk.rgb(0xF4F3EF)
try canvas.ppm(shrink: shrink, ground: ground).write(to: URL(fileURLWithPath: arguments[2]))
print("wrote \(arguments[2])")
