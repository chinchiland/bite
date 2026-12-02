import MetalKit
import UIKit
import simd

private struct BodyUniforms {
    var viewProjection: simd_float4x4
    var model: simd_float4x4
    var camera: SIMD4<Float>
    var look: SIMD4<Float>
    var metrics: SIMD4<Float>
    var skin: SIMD4<Float>
    var line: SIMD4<Float>
    var fat: SIMD4<Float>
    var briefs: SIMD4<Float>
    var tee: SIMD4<Float>
    var jeans: SIMD4<Float>
    var hems: SIMD4<Float>
}

private struct BodyPass {
    var color = SIMD4<Float>(0, 0, 0, 1)
    /// How far the body is swollen along its normals, 1 at the far end of depth, 1 set back from the eye.
    var shape = SIMD4<Float>(0, 0, 0, 0)
}

/// One picture of a body: its ink, what it wears, and how big it stands on screen, which sets
/// the weight of its line and the size of its dots.
struct BodyDrawing {
    var ink: BodyInk
    var outfit: BodyOutfit
    /// The picture's height in points.
    var height: Float
    /// How far the fat's dots have grown, 0 to 1: they grow in when the fat map is put on.
    var dots: Float = 1
}

/// What every drawing of a body shares: the device, the pipelines, the depth states and the
/// buffers that never change. Made once, off the main thread, the first time a body is drawn.
final class BodyGPU {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let mesh: BodyMesh
    private let body: MTLRenderPipelineState
    private let flat: MTLRenderPipelineState
    private let shadow: MTLRenderPipelineState
    private let solid: MTLDepthStencilState
    private let floor: MTLDepthStencilState
    private let indices: MTLBuffer
    private let cloth: [Sex: MTLBuffer]
    private let eyes: MTLBuffer
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    static let depthFormat = MTLPixelFormat.depth32Float
    static let samples = 4
    /// Why there is no Metal body, for the debug build to say: a step's name, then the system's words.
    private(set) static var failure: String?

    private static func fail(_ step: String, _ words: String...) {
        failure = ([step] + words).joined(separator: ": ")
    }

    init?(mesh: BodyMesh) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            BodyGPU.fail("device")
            return nil
        }
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: BodyShader.source, options: nil)
        } catch {
            BodyGPU.fail("shader", error.localizedDescription)
            return nil
        }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.rasterSampleCount = BodyGPU.samples
            d.depthAttachmentPixelFormat = BodyGPU.depthFormat
            let color = d.colorAttachments[0]!
            color.pixelFormat = BodyGPU.pixelFormat
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            do {
                return try device.makeRenderPipelineState(descriptor: d)
            } catch {
                BodyGPU.fail("pipeline", vertex, error.localizedDescription)
                return nil
            }
        }
        func depth(write: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = .less
            d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)
        }
        guard let body = pipeline("bodyVertex", "bodyFragment"), let flat = pipeline("bodyVertex", "flatFragment"),
              let shadow = pipeline("shadowVertex", "shadowFragment"),
              let solid = depth(write: true), let floor = depth(write: false),
              let indices = mesh.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
              let eyes = mesh.eye.map({ Float($0 > 0 ? 1 : 0) }).withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else { return nil }
        var cloth: [Sex: MTLBuffer] = [:]
        for sex in [Sex.male, .female] {
            let band = mesh.band[sex] ?? [], along = mesh.reach[sex] ?? [], neck = mesh.neck[sex] ?? []
            guard band.count == mesh.count, along.count == mesh.count, neck.count == mesh.count else { return nil }
            var values = [Float](repeating: 0, count: mesh.count * 4)
            for v in 0..<mesh.count {
                values[v * 4] = band[v]
                values[v * 4 + 1] = along[v]
                values[v * 4 + 2] = mesh.arm[v]
                values[v * 4 + 3] = neck[v]
            }
            cloth[sex] = values.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
        }
        self.device = device
        self.queue = queue
        self.body = body
        self.flat = flat
        self.shadow = shadow
        self.solid = solid
        self.floor = floor
        self.indices = indices
        self.cloth = cloth
        self.eyes = eyes
        self.mesh = mesh
    }

    /// Nil where there is no Metal or no body in the bundle: the screen then draws flat figures.
    static let shared: BodyGPU? = {
        guard let mesh = BodyMesh.shared else {
            BodyGPU.fail("mesh")
            return nil
        }
        return BodyGPU(mesh: mesh)
    }()

    func buffer(floats count: Int) -> MTLBuffer? {
        device.makeBuffer(length: count * MemoryLayout<Float>.stride, options: .storageModeShared)
    }

    /// The camera every body is framed by, so their sizes compare: the whole height with some
    /// air, and enough width for the widest pose. `reach` is half the height it frames.
    struct Camera {
        let viewProjection: simd_float4x4
        let eye: SIMD3<Float>
        let reach: Float
    }

    func camera(aspect: Float, fill: Float = 1.24, width: Float = 0.56) -> Camera {
        let fov: Float = 16 * .pi / 180, fit = mesh.span * fill
        let reach = max(fit / 2, fit * width / 2 / aspect), distance = reach / tan(fov / 2)
        let y = mesh.mid + mesh.span * 0.02, eye = SIMD3<Float>(0, y, distance)
        return Camera(viewProjection: Self.perspective(fov: fov, aspect: aspect, near: 1, far: 400) * Self.lookAt(eye: eye, center: SIMD3(0, y, 0)), eye: eye, reach: reach)
    }

    static func perspective(fov: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fov / 2), x = y / aspect, z = far / (near - far)
        return simd_float4x4(columns: (SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }

    static func lookAt(eye: SIMD3<Float>, center: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye), s = simd_normalize(simd_cross(f, SIMD3(0, 1, 0))), u = simd_cross(s, f)
        return simd_float4x4(columns: (
            SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
            SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)
        ))
    }

    static func turn(_ degrees: Float) -> simd_float4x4 {
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        return simd_float4x4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1)))
    }

    /// One body into an encoder whose viewport is set: on Paper its shadow on the floor, then the
    /// body, its line, and in Glass the pale edge it is cut out with.
    func encode(_ encoder: MTLRenderCommandEncoder, _ drawing: BodyDrawing, camera: Camera, turned degrees: Float, pixelsTall: Float,
                positions: MTLBuffer, normals: MTLBuffer, fat: MTLBuffer, sex: Sex) {
        let ink = drawing.ink
        // A point on screen in the mesh's units, and in pixels.
        let unit = 2 * camera.reach / max(drawing.height, 1), pixel = pixelsTall / max(drawing.height, 1)
        let line = BodyInk.line(height: drawing.height)
        // A hem is as wide as the line around the body: half of it, in body heights and in arm lengths.
        let tall = mesh.height[sex] ?? mesh.span, hem = 0.5 * line * unit / max(tall, 1e-3)
        var uniforms = BodyUniforms(
            viewProjection: camera.viewProjection, model: BodyGPU.turn(degrees), camera: SIMD4(camera.eye, 0),
            look: SIMD4(drawing.outfit.code, sex == .female ? 1 : 0, 1, drawing.dots),
            metrics: SIMD4(line * pixel, BodyInk.pitch(height: drawing.height) * pixel, drawing.height > 200 ? 1 : 0, BodyInk.lineBack),
            skin: SIMD4(ink.skin, 1), line: SIMD4(ink.line, 1), fat: SIMD4(ink.fat, 1),
            briefs: SIMD4(ink.briefs, 1), tee: SIMD4(ink.tee, 1), jeans: SIMD4(ink.jeans, 1),
            hems: SIMD4(hem, hem / max(mesh.armShare[sex] ?? 0.27, 0.01), 0, 0)
        )
        let uniformsSize = MemoryLayout<BodyUniforms>.stride, passSize = MemoryLayout<BodyPass>.stride
        // The mesh winds counter-clockwise seen from outside, as MakeHuman's does.
        encoder.setFrontFacing(.counterClockwise)
        if ink.edge == nil {
            var place = SIMD4<Float>(mesh.span * 0.18, mesh.span * 0.065, mesh.feet + 0.02, 0)
            encoder.setRenderPipelineState(shadow)
            encoder.setDepthStencilState(floor)
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&uniforms, length: uniformsSize, index: 4)
            encoder.setVertexBytes(&place, length: MemoryLayout<SIMD4<Float>>.stride, index: 5)
            encoder.setFragmentBytes(&uniforms, length: uniformsSize, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.setDepthStencilState(solid)
        encoder.setVertexBuffer(positions, offset: 0, index: 0)
        encoder.setVertexBuffer(normals, offset: 0, index: 1)
        encoder.setVertexBuffer(fat, offset: 0, index: 2)
        encoder.setVertexBuffer(cloth[sex], offset: 0, index: 3)
        encoder.setVertexBytes(&uniforms, length: uniformsSize, index: 4)
        encoder.setVertexBuffer(eyes, offset: 0, index: 5)
        encoder.setFragmentBytes(&uniforms, length: uniformsSize, index: 0)
        func pass(_ pipeline: MTLRenderPipelineState, _ cull: MTLCullMode, _ values: BodyPass) {
            var values = values
            encoder.setRenderPipelineState(pipeline)
            encoder.setCullMode(cull)
            encoder.setVertexBytes(&values, length: passSize, index: 6)
            encoder.setFragmentBytes(&values, length: passSize, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indices.count, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0)
        }
        pass(body, .back, BodyPass())
        pass(flat, .front, BodyPass(color: SIMD4(ink.line, 1), shape: SIMD4(line * unit, 0, 1, 0)))
        if let edge = ink.edge {
            pass(flat, .front, BodyPass(color: SIMD4(edge, 1), shape: SIMD4((line + BodyInk.edge(height: drawing.height)) * unit, 1, 0, 0)))
        }
    }
}

/// The live stage: now on the left half, goal on the right, posed by one director, each with fat
/// that swings. A body that changes grows into its new shape instead of jumping to it. Three
/// frames in flight, each with its own vertex buffers, so the CPU never writes what the GPU is
/// still reading.
final class BodyStageRenderer: NSObject, MTKViewDelegate {
    private struct Doll {
        /// What is drawn: the body it is, or one on the way from `from` to `to`.
        var live: BodyShape
        var from: BodyShape?
        var to: BodyShape
        var began: CFTimeInterval = 0
        var length: CFTimeInterval = 0
        let positions: [MTLBuffer]
        let normals: [MTLBuffer]
        let fat: [MTLBuffer]
        var jiggle = Jiggle()
    }

    let gpu: BodyGPU
    let director = BodyMotion.Director()
    var outfit: BodyOutfit = .fat
    var ink = BodyInk(tone: 1, cutOut: true)
    /// Reduce Motion: one pose held, no morphing, drawn only when something changes.
    var still = false
    /// Where the bodies face, in degrees.
    private(set) var yaw: Float = 0
    /// Degrees a second the bodies still turn after a finger let go, and where a double tap sends them.
    private var spin: Float = 0
    private var home: Float?
    private var dolls: [Doll?] = [nil, nil]
    /// How far the fat's dots have grown: toward 1 while the fat map is on, toward 0 otherwise.
    private var dots: Float = 0
    private var puffs: [Sex: [Float]] = [:]
    private var ring = 0
    private let inFlight = DispatchSemaphore(value: 3)
    private var last: CFTimeInterval = 0
    private let start = CACurrentMediaTime()

    init(gpu: BodyGPU) {
        self.gpu = gpu
    }

    var isEmpty: Bool { !dolls.contains { $0 != nil } }

    /// A body takes the place at `index`. It grows there from the body that stood before it, or
    /// from `origin` when the place was empty, over `seconds`, after `wait`.
    func set(_ shape: BodyShape, at index: Int, from origin: BodyShape? = nil, over seconds: Double = 0.5, after wait: Double = 0) {
        guard dolls.indices.contains(index) else { return }
        let now = CACurrentMediaTime()
        if var doll = dolls[index] {
            if !still, seconds > 0, doll.live.sex == shape.sex, doll.live.rest.count == shape.rest.count {
                doll.from = doll.live
                doll.began = now + wait
                doll.length = seconds
            } else {
                doll.live = shape
                doll.from = nil
            }
            doll.to = shape
            dolls[index] = doll
            return
        }
        let n = gpu.mesh.count
        let positions = (0..<3).compactMap { _ in gpu.buffer(floats: n * 3) }, normals = (0..<3).compactMap { _ in gpu.buffer(floats: n * 3) }
        let fat = (0..<3).compactMap { _ in gpu.buffer(floats: n) }
        guard positions.count == 3, normals.count == 3, fat.count == 3 else { return }
        var doll = Doll(live: shape, to: shape, positions: positions, normals: normals, fat: fat)
        if let origin, !still, seconds > 0, origin.sex == shape.sex, origin.rest.count == shape.rest.count {
            doll.live = origin
            doll.from = origin
            doll.began = now + wait
            doll.length = seconds
        }
        dolls[index] = doll
    }

    /// Turning under a finger follows it exactly.
    func turn(to degrees: Float) {
        yaw = degrees
        spin = 0
        home = nil
    }

    /// The finger let go at this speed: the bodies coast and settle.
    func coast(at degreesPerSecond: Float) {
        guard !still else { return }
        spin = min(max(degreesPerSecond, -720), 720)
    }

    /// Back to face the front, eased.
    func faceFront() {
        spin = 0
        if still { yaw = 0 } else { home = 0 }
    }

    private func puff(for sex: Sex) -> [Float]? {
        guard outfit == .clothes else { return nil }
        if let known = puffs[sex] { return known }
        let made = Rig.puffs(gpu.mesh, sex: sex)
        puffs[sex] = made
        return made
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard !isEmpty else { return }
        inFlight.wait()
        let now = CACurrentMediaTime(), t = now - start, dt = Float(last > 0 && !still ? min(now - last, 0.05) : 0)
        last = now
        ring = (ring + 1) % 3
        if let home {
            yaw += (home - yaw) * min(1, dt * 9)
            if abs(home - yaw) < 0.2 {
                yaw = home
                self.home = nil
            }
        } else if abs(spin) > 2 {
            yaw += spin * dt
            spin *= exp(-3.4 * dt)
        }
        let grown: Float = outfit == .fat ? 1 : 0
        dots = still ? grown : dots + (grown - dots) * min(1, dt * 9)
        let pose = still ? BodyMotion.held(director.move) : director.pose(at: t)
        let mesh = gpu.mesh, chest = mesh.id["chest"] ?? 0
        for i in dolls.indices {
            guard var doll = dolls[i] else { continue }
            if let from = doll.from {
                let k = doll.length > 0 ? Float(min(max((now - doll.began) / doll.length, 0), 1)) : 1
                if k >= 1 || still {
                    doll.live = doll.to
                    doll.from = nil
                } else {
                    doll.live.blend(from, doll.to, k * k * (3 - 2 * k))
                }
            }
            let m = Rig.pose(doll.live, mesh, pose)
            let swing = doll.jiggle.step(anchor: m[chest].apply(doll.live.joints[chest]), dt: dt)
            Rig.skin(doll.live, mesh, m, puff: puff(for: doll.live.sex), swing: still ? nil : swing,
                     positions: doll.positions[ring].contents().assumingMemoryBound(to: Float.self),
                     normals: doll.normals[ring].contents().assumingMemoryBound(to: Float.self))
            doll.live.fat.withUnsafeBytes { bytes in
                if bytes.count == mesh.count * MemoryLayout<Float>.stride, let from = bytes.baseAddress { memcpy(doll.fat[ring].contents(), from, bytes.count) }
            }
            dolls[i] = doll
        }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = gpu.queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            inFlight.signal()
            return
        }
        let size = view.drawableSize, half = size.width / 2
        let camera = gpu.camera(aspect: Float(half / max(size.height, 1)))
        let drawing = BodyDrawing(ink: ink, outfit: outfit, height: max(Float(view.bounds.height), 1), dots: dots)
        for i in dolls.indices {
            guard let doll = dolls[i] else { continue }
            encoder.setViewport(MTLViewport(originX: Double(i) * half, originY: 0, width: half, height: size.height, znear: 0, zfar: 1))
            gpu.encode(encoder, drawing, camera: camera, turned: yaw, pixelsTall: Float(size.height),
                       positions: doll.positions[ring], normals: doll.normals[ring], fat: doll.fat[ring], sex: doll.live.sex)
        }
        encoder.endEncoding()
        command.present(drawable)
        let semaphore = inFlight
        command.addCompletedHandler { _ in semaphore.signal() }
        command.commit()
    }

    /// Whether anything on the stage is still on its way: a body growing, a turn settling.
    var isMoving: Bool {
        home != nil || abs(spin) > 2 || dolls.contains { $0?.from != nil }
    }
}

/// Still bodies, standing with their fat in dots, drawn into images for the pickers and the
/// chart. One at a time: it reuses its vertex buffers, so callers keep it on one serial queue.
final class BodySnapshotter {
    private let gpu: BodyGPU
    private let positions: MTLBuffer
    private let normals: MTLBuffer
    private let fat: MTLBuffer

    init?(gpu: BodyGPU) {
        let n = gpu.mesh.count
        guard let positions = gpu.buffer(floats: n * 3), let normals = gpu.buffer(floats: n * 3), let fat = gpu.buffer(floats: n) else { return nil }
        self.gpu = gpu
        self.positions = positions
        self.normals = normals
        self.fat = fat
    }

    func image(of shape: BodyShape, ink: BodyInk, size: CGSize, scale: CGFloat) -> UIImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded()), mesh = gpu.mesh
        guard width > 0, height > 0, shape.fat.count == mesh.count else { return nil }
        Rig.skin(shape, mesh, Rig.pose(shape, mesh, BodyMotion.still), puff: nil, swing: nil,
                 positions: positions.contents().assumingMemoryBound(to: Float.self),
                 normals: normals.contents().assumingMemoryBound(to: Float.self))
        shape.fat.withUnsafeBytes { bytes in
            if let from = bytes.baseAddress { memcpy(fat.contents(), from, bytes.count) }
        }
        func texture(_ format: MTLPixelFormat, samples: Int, usage: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.textureType = samples > 1 ? .type2DMultisample : .type2D
            d.sampleCount = samples
            d.storageMode = .private
            d.usage = usage
            return gpu.device.makeTexture(descriptor: d)
        }
        guard let msaa = texture(BodyGPU.pixelFormat, samples: BodyGPU.samples, usage: .renderTarget),
              let resolved = texture(BodyGPU.pixelFormat, samples: 1, usage: [.renderTarget, .shaderRead]),
              let depth = texture(BodyGPU.depthFormat, samples: BodyGPU.samples, usage: .renderTarget),
              let readback = gpu.device.makeBuffer(length: width * height * 4, options: .storageModeShared),
              let command = gpu.queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = msaa
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let camera = gpu.camera(aspect: Float(width) / Float(height), fill: 1.1, width: 0.52)
        gpu.encode(encoder, BodyDrawing(ink: ink, outfit: .fat, height: Float(size.height)), camera: camera, turned: 0, pixelsTall: Float(height),
                   positions: positions, normals: normals, fat: fat, sex: shape.sex)
        encoder.endEncoding()
        guard let blit = command.makeBlitCommandEncoder() else { return nil }
        blit.copy(
            from: resolved, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: readback, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4
        )
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        let data = Data(bytes: readback.contents(), count: width * height * 4)
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: image, scale: scale, orientation: .up)
    }
}
