import AppKit
import Metal
import MetalKit
import QuartzCore
import SwiftUI

/// The living stage: several slowly turning, blurred copies of the cover flowing through a
/// domain-warped field (the method Apple Music's background uses), tinted by the song's mood
/// and swelling with the bass. Drawn on the GPU with a shader compiled at launch, so no Xcode
/// is needed to build Aura. If Metal is unavailable, falls back to motion artwork.
struct FluidStage: View {
    var dim: Double = 0

    var body: some View {
        if FluidRenderer.isAvailable {
            FluidMetalView(dim: dim)
        } else {
            MotionArtwork(dim: dim, blur: 40)
        }
    }
}

private struct FluidMetalView: NSViewRepresentable {
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var audio: AudioAnalyzer
    @EnvironmentObject private var mood: MoodEngine
    @EnvironmentObject private var director: StageDirector

    let dim: Double

    final class Coordinator { var renderer: FluidRenderer? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        guard let device = FluidRenderer.device, let renderer = FluidRenderer(device: device) else {
            return NSView()
        }
        let view = StageMTKView(frame: .zero, device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.delegate = renderer
        renderer.audio = audio
        renderer.mood = mood
        renderer.director = director
        context.coordinator.renderer = renderer
        push(renderer, view: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let renderer = context.coordinator.renderer, let view = nsView as? StageMTKView else { return }
        push(renderer, view: view)
    }

    private func push(_ r: FluidRenderer, view: StageMTKView) {
        r.palette = nowPlaying.palette
        r.moodMix = settings.moodMix
        r.dim = dim
        r.setArtwork(nowPlaying.artwork)
        let saver = settings.isSavingPower
        view.preferredFramesPerSecond = saver ? 30 : 60
        // The field is soft by nature, so it renders at reduced resolution and is scaled up.
        view.renderScale = saver ? 0.35 : 0.55
    }
}

/// MTKView that renders below screen resolution (the content is blurry anyway).
final class StageMTKView: MTKView {
    var renderScale: CGFloat = 0.55 {
        didSet { if oldValue != renderScale { resize(bounds.size) } }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resize(newSize)
    }

    private func resize(_ size: NSSize) {
        let scale = (window?.backingScaleFactor ?? 2) * renderScale
        drawableSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resize(bounds.size)
    }
}

/// Uniforms, laid out to match `U` in the shader (two float4, then twelve floats = 80 bytes).
private struct FluidUniforms {
    var c1: SIMD4<Float>
    var c2: SIMD4<Float>
    var time: Float
    var aspect: Float
    var bass: Float
    var energy: Float
    var beat: Float
    var mixT: Float
    var reveal: Float
    var dim: Float
    var tint: Float
    var sat: Float
    var pad0: Float = 0
    var pad1: Float = 0
}

final class FluidRenderer: NSObject, MTKViewDelegate {
    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()

    /// Compiled once per launch. nil if the shader can't be built on this Mac.
    private static let pipeline: MTLRenderPipelineState? = {
        guard let gpu = FluidRenderer.device else { return nil }
        do {
            let library = try gpu.makeLibrary(source: FluidRenderer.shaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "aura_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "aura_fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try gpu.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Aura: living stage shader unavailable: \(error)")
            return nil
        }
    }()

    static var isAvailable: Bool { FluidRenderer.pipeline != nil }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var textureA: MTLTexture
    private var textureB: MTLTexture
    private var mixStart: CFTimeInterval = 0
    private weak var currentImage: NSImage?
    private var hasImage = false
    private var clock: Double = 0
    private var lastFrame = CACurrentMediaTime()

    weak var audio: AudioAnalyzer?
    weak var mood: MoodEngine?
    weak var director: StageDirector?
    var palette: Palette = .default
    var moodMix: Double = 0.4
    var dim: Double = 0

    init?(device: MTLDevice) {
        guard let pipeline = FluidRenderer.pipeline, let queue = device.makeCommandQueue(),
              let blank = FluidRenderer.solidTexture(device: device) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        textureA = blank
        textureB = blank
        super.init()
    }

    /// New cover: the old one stays as texture A and cross-dissolves into the new one over 1.2 s.
    func setArtwork(_ image: NSImage?) {
        guard let image else { return }
        if hasImage, image === currentImage { return }
        guard let texture = FluidRenderer.texture(from: image, device: device, queue: queue) else { return }
        textureA = hasImage ? textureB : texture
        textureB = texture
        currentImage = image
        hasImage = true
        mixStart = CACurrentMediaTime()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0, now - lastFrame))
        lastFrame = now
        _ = director?.stageTime(now)
        let speed = director?.speedNow ?? 1
        let m = mood?.snapshot() ?? MoodEngine.Snapshot()
        clock += dt * m.speed * speed
        let snap = audio?.snapshot() ?? AudioAnalyzer.Snapshot(level: 0, bass: 0, beatPulse: 0)

        let introT = min(1, max(0, (now - (director?.introStart ?? 0)) / 1.4))
        let reveal = director?.reduceMotion == true ? 1 : StageDirector.easeOut(introT)
        let pause = max(0, min(1, (1 - speed) / 0.7))
        let colors = ColorEngine.stage(palette: palette, mood: m, moodMix: moodMix)
        let size = view.drawableSize

        var u = FluidUniforms(
            c1: ColorEngine.simd(colors.0), c2: ColorEngine.simd(colors.1),
            time: Float(clock), aspect: Float(size.width / max(1, size.height)),
            bass: snap.bass * Float(m.punch) * Float(speed),
            energy: snap.level, beat: snap.beatPulse * Float(m.punch) * Float(speed),
            mixT: Float(min(1, (now - mixStart) / 1.2)),
            reveal: Float(reveal * 1.6), dim: Float(min(0.9, dim + pause * 0.25)),
            tint: hasImage ? 0.28 : 0.9, sat: 1.7)

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<FluidUniforms>.stride, index: 0)
        encoder.setFragmentTexture(textureA, index: 0)
        encoder.setFragmentTexture(textureB, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    // MARK: - Textures

    private static func solidTexture(device: MTLDevice) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var px: [UInt8] = [18, 14, 28, 255]
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return t
    }

    /// 256×256 with a full mip chain: the shader samples high mip levels for a cheap, smooth blur.
    private static func texture(from image: NSImage, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 256
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let ok: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard ok else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        d.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: d) else { return nil }
        pixels.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: side * 4)
        }
        if let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        return texture
    }

    // MARK: - Shader

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 pos [[position]]; float2 uv; };

    struct U {
        float4 c1; float4 c2;
        float time; float aspect; float bass; float energy;
        float beat; float mixT; float reveal; float dim;
        float tint; float sat; float pad0; float pad1;
    };

    vertex VOut aura_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        VOut o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = float2(p.x, 1.0 - p.y);
        return o;
    }

    static float hash21(float2 p) {
        return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
    }

    static float vnoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 w = f * f * (3.0 - 2.0 * f);
        float a = hash21(i);
        float b = hash21(i + float2(1.0, 0.0));
        float c = hash21(i + float2(0.0, 1.0));
        float d = hash21(i + float2(1.0, 1.0));
        return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
    }

    static float fbm(float2 p) {
        float v = 0.0;
        float a = 0.5;
        for (int i = 0; i < 4; i++) {
            v += a * vnoise(p);
            p = p * 2.03 + float2(1.7, 9.2);
            a *= 0.5;
        }
        return v;
    }

    fragment float4 aura_fragment(VOut in [[stage_in]],
                                  constant U& u [[buffer(0)]],
                                  texture2d<float> texA [[texture(0)]],
                                  texture2d<float> texB [[texture(1)]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::mirrored_repeat);
        float2 uv = in.uv;
        float2 p = uv - 0.5;
        p.x *= u.aspect;
        float t = u.time;

        // Domain warp: a slow, liquid flow field.
        float2 q = float2(fbm(p * 1.4 + float2(0.0, t * 0.05)), fbm(p * 1.4 + float2(5.2, 1.3) - float2(t * 0.04, 0.0)));
        float2 r = float2(fbm(p * 1.6 + 3.0 * q + float2(1.7, 9.2) + t * 0.07),
                          fbm(p * 1.6 + 3.0 * q + float2(8.3, 2.8) - t * 0.06));

        float swell = 1.0 + u.bass * 0.07 + u.beat * 0.025;
        float3 col = float3(0.0);
        float weights[3] = { 0.5, 0.3, 0.2 };
        for (int i = 0; i < 3; i++) {
            float fi = float(i);
            float dir = (i == 1) ? -1.0 : 1.0;
            float ang = t * (0.035 + 0.02 * fi) * dir + fi * 2.1;
            float2x2 rot = float2x2(float2(cos(ang), -sin(ang)), float2(sin(ang), cos(ang)));
            // Gentle flow: big soft shapes, not marbling.
            float2 c = rot * (p / (swell * (1.1 + 0.3 * fi))) + (r - 0.5) * (0.22 + 0.08 * fi);
            float2 tuv = c + 0.5;
            float lod = 5.0 + fi * 0.5;
            float3 a = texA.sample(s, tuv, level(lod)).rgb;
            float3 b = texB.sample(s, tuv, level(lod)).rgb;
            col += mix(a, b, u.mixT) * weights[i];
        }

        // Vivid, deep color: saturation boost and a contrast curve.
        float l = dot(col, float3(0.299, 0.587, 0.114));
        col = mix(float3(l), col, u.sat);
        col = clamp(col, 0.0, 1.0);
        col = col * col * (3.0 - 2.0 * col);
        // The mood tint drifts through as large soft clouds.
        float g = fbm(p * 1.1 + q * 1.5 + t * 0.06);
        float3 tint = mix(u.c1.rgb, u.c2.rgb, smoothstep(0.35, 0.65, g));
        col = mix(col, col * 0.6 + tint * 0.5, u.tint);
        col *= 0.85 + 0.22 * u.energy + 0.18 * u.beat;

        // Vignette, dimming, intro reveal and a little grain against banding.
        float vig = smoothstep(0.95, 0.1, length(uv - 0.5) * 1.3);
        col *= mix(0.3, 1.0, vig);
        col *= (1.0 - u.dim);
        float d = length(p);
        col *= 1.0 - smoothstep(u.reveal - 0.2, u.reveal, d);
        col += (hash21(uv * 913.0 + fract(t)) - 0.5) * 0.012;
        return float4(max(col, float3(0.0)), 1.0);
    }
    """
}
