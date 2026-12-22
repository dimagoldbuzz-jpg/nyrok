import MetalKit
import SwiftUI

struct GlobePlace: Equatable {
    var lat: Double
    var lon: Double
    var country: String?
    var city: String?
    var span: Double
}

enum GlobePulse {
    case still
    case busy
    case live
}

struct GlobeUniforms {
    var rotation = matrix_identity_float3x3
    var center = SIMD2<Float>()
    var viewport = SIMD2<Float>()
    var fill = SIMD4<Float>()
    var city = SIMD2<Float>()
    var radius: Float = 1
    var distance: Float = 4
    var scale: Float = 1
    var stroke: Float = 1
    var phase: Float = 0
    var power: Float = 0
    var reveal: Float = 0
    var size: Float = 0
}

enum GlobeShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Point { packed_float3 position; float start; };
    struct Uniforms {
        float3x3 rotation; float2 center; float2 viewport; float4 fill; float2 city;
        float radius; float distance; float scale; float stroke; float phase; float power; float reveal; float size;
    };
    struct Land { float4 position [[position]]; float clip [[clip_distance]] [1]; };
    struct Out { float4 position [[position]]; float2 uv; float4 color; float edge; };
    constant float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };

    float step_visible(float size) { return size > 0.05 ? 1.0 : 0.0; }

    float4 place(float2 point, constant Uniforms &u) {
        float2 clip = point / u.viewport * 2.0 - 1.0;
        return float4(clip.x, -clip.y, 0, 1);
    }

    vertex Out lineVertex(uint id [[vertex_id]], uint index [[instance_id]], const device Point *points [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        Point first = points[index];
        Point second = points[index + 1];
        float3 a = u.rotation * float3(first.position);
        float3 b = u.rotation * float3(second.position);
        Out out;
        out.color = u.fill;
        out.uv = float2(0, corners[id].y);
        float width = u.stroke * u.scale * 0.5 + 0.7;
        out.edge = min(0.9, 1.4 / width);
        out.position = float4(2, 2, 2, 1);
        if (second.start > 0.5 || a.z < 0.3 || b.z < 0.3) { return out; }
        float2 from = u.center + float2(a.x, -a.y) * u.radius * (u.distance - 1.0) / (u.distance - a.z);
        float2 to = u.center + float2(b.x, -b.y) * u.radius * (u.distance - 1.0) / (u.distance - b.z);
        float2 along = to - from;
        float size = length(along);
        along = size > 0.001 ? along / size : float2(1, 0);
        float2 end = corners[id].x < 0 ? from : to;
        out.position = place(end + along * corners[id].x * width * 0.4 + float2(-along.y, along.x) * corners[id].y * width, u);
        return out;
    }

    vertex Land landVertex(uint id [[vertex_id]], const device packed_float3 *points [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        float3 p = u.rotation * float3(points[id]);
        float w = (u.distance - p.z) / (u.distance - 1.0);
        Land out;
        out.position = place(u.center + float2(p.x, -p.y) * u.radius / w, u) * w;
        out.clip[0] = p.z - 0.3;
        return out;
    }

    fragment float4 landFragment(constant Uniforms &u [[buffer(1)]]) {
        return u.fill;
    }

    fragment float4 waveFragment(float4 at [[position]], constant Uniforms &u [[buffer(1)]]) {
        const float step = 7.0;
        const float rise = step * 0.8660254;
        float2 q = (at.xy - u.city) / u.scale;
        float row = round(q.y / rise);
        float front = u.phase * 190.0;
        float fade = 1.3 * u.power * (1.0 - u.phase) * min(1.0, u.phase * 8.0);
        float breath = 0.1 * u.power * sin(u.phase * 6.2831853);
        float cover = 0.0;
        for (int k = -1; k <= 1; k++) {
            float y = row + float(k);
            float shift = fmod(abs(y), 2.0) * step * 0.5;
            float2 dot = float2(round((q.x - shift) / step) * step + shift, y * rise);
            float far = length(dot);
            float glow = exp(-far / 40.0);
            float ring = (far - front) / 15.0;
            float size = min(3.2, (0.7 + 2.3 * glow) * (1.0 + breath * glow) + fade * exp(-ring * ring));
            size *= smoothstep(0.0, 40.0, u.reveal - far);
            cover = max(cover, saturate((size - length(q - dot)) * u.scale + 0.5) * step_visible(size));
        }
        return float4(u.fill.rgb * cover, cover);
    }

    vertex Out dotVertex(uint id [[vertex_id]], constant Uniforms &u [[buffer(1)]]) {
        float size = u.size * u.scale + 1.0;
        Out out;
        out.uv = corners[id];
        out.color = u.fill;
        out.edge = min(0.9, 1.4 / size);
        out.position = place(u.city + corners[id] * size, u);
        return out;
    }

    fragment float4 discFragment(Out in [[stage_in]]) {
        float cover = 1.0 - smoothstep(1.0 - in.edge, 1.0, length(in.uv));
        float alpha = in.color.a * cover;
        return float4(in.color.rgb * alpha, alpha);
    }
    """
}

final class GlobeCanvas: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate {
    private struct Flight {
        let from: SIMD3<Double>
        let to: SIMD3<Double>
        let angle: Double
        let startZoom: Double
        let endZoom: Double
        let dip: Double
        let begin: CFTimeInterval
        let duration: Double
    }

    private var commands: MTLCommandQueue?
    private var landPipeline: MTLRenderPipelineState?
    private var linePipeline: MTLRenderPipelineState?
    private var wavePipeline: MTLRenderPipelineState?
    private var dotPipeline: MTLRenderPipelineState?
    private var land: MTLBuffer?
    private var landIndex: MTLBuffer?
    private var landCount = 0
    private var fills: [Range<Int>] = []
    private var lines: MTLBuffer?
    private var lineCount = 0
    private var codes: [String: Int] = [:]
    private var lat = 48.0
    private var lon = 24.0
    private var zoom = 1.0
    private var spin = CGPoint.zero
    private var flight: Flight?
    private var link: CADisplayLink?
    private var place: GlobePlace?
    private let labels = GlobeLabels()
    var centerY: CGFloat = 0.42 { didSet { setNeedsDisplay() } }
    var pulse = GlobePulse.still { didSet { if pulse != oldValue { run() } } }
    private var phase = 0.0
    private var power = 0.0
    private var reveal = 0.0
    private var drawn: [Double] = []

    init() {
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        isPaused = true
        enableSetNeedsDisplay = true
        delegate = self
        build()
        labels.isUserInteractionEnabled = false
        addSubview(labels)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        let home = UITapGestureRecognizer(target: self, action: #selector(goHome))
        home.numberOfTapsRequired = 2
        pan.maximumNumberOfTouches = 2
        for gesture in [pan, pinch, home] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
        isAccessibilityElement = true
        accessibilityLabel = "Карта"
    }

    required init(coder: NSCoder) { fatalError() }

    private func build() {
        guard let device, let library = try? device.makeLibrary(source: GlobeShader.source, options: nil) else { return }
        commands = device.makeCommandQueue()
        func pipeline(_ name: String, _ paint: String) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: name)
            descriptor.fragmentFunction = library.makeFunction(name: paint)
            let color = descriptor.colorAttachments[0]
            color?.pixelFormat = colorPixelFormat
            color?.isBlendingEnabled = true
            color?.sourceRGBBlendFactor = .one
            color?.sourceAlphaBlendFactor = .one
            color?.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        landPipeline = pipeline("landVertex", "landFragment")
        wavePipeline = pipeline("landVertex", "waveFragment")
        linePipeline = pipeline("lineVertex", "discFragment")
        dotPipeline = pipeline("dotVertex", "discFragment")
        codes = Dictionary(uniqueKeysWithValues: Places.shared.countries.enumerated().map { ($1.c, $0) })
        buildLand(device)
        buildLines(device)
    }

    private static func file(_ name: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: "bin", subdirectory: "map").flatMap { try? Data(contentsOf: $0) }
    }

    private static func point(_ bytes: UnsafeRawBufferPointer, _ offset: Int) -> SIMD3<Float> {
        let lat = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / 100
        let lon = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + 2, as: Int16.self))) / 100
        return SIMD3<Float>(GlobeMath.vector(lat, lon))
    }

    private func buildLand(_ device: MTLDevice) {
        guard let data = GlobeCanvas.file("land") else { return }
        data.withUnsafeBytes { bytes in
            func number(_ offset: Int) -> Int { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
            let corners = number(0)
            let triangles = number(4)
            var packed: [Float] = []
            packed.reserveCapacity(corners * 3)
            for index in 0..<corners {
                let p = GlobeCanvas.point(bytes, 8 + index * 4)
                packed.append(p.x)
                packed.append(p.y)
                packed.append(p.z)
            }
            let start = 8 + corners * 4
            guard triangles > 0, let base = bytes.baseAddress else { return }
            land = device.makeBuffer(bytes: packed, length: packed.count * 4)
            landIndex = device.makeBuffer(bytes: base + start, length: triangles * 12)
            landCount = triangles
            var first = 0
            for index in 0..<codes.count {
                let count = number(start + triangles * 12 + index * 4)
                fills.append(first..<(first + count))
                first += count
            }
        }
    }

    private func buildLines(_ device: MTLDevice) {
        guard let data = GlobeCanvas.file("borders") else { return }
        var packed: [Float] = []
        packed.reserveCapacity(data.count / 6 * 4)
        data.withUnsafeBytes { bytes in
            for index in 0..<(bytes.count / 6) {
                let p = GlobeCanvas.point(bytes, index * 6)
                packed.append(p.x)
                packed.append(p.y)
                packed.append(p.z)
                packed.append(Float(bytes[index * 6 + 5]))
            }
        }
        lineCount = packed.count / 4
        guard lineCount > 1 else { return }
        lines = device.makeBuffer(bytes: packed, length: packed.count * 4)
    }

    private var radius: CGFloat { hypot(bounds.width / 2, bounds.height * max(centerY, 1 - centerY)) / 0.68 * zoom }
    private var middle: CGPoint { CGPoint(x: bounds.midX, y: bounds.height * centerY) }

    func show(_ target: GlobePlace?, animated: Bool) {
        guard target != place else { return }
        place = target
        labels.place = target
        guard let target else { setNeedsDisplay(); return }
        spin = .zero
        reveal = 0
        let end = max(1, min(2.6, 14 / max(target.span, 0.1)))
        let from = GlobeMath.vector(lat, lon)
        let to = GlobeMath.vector(target.lat, target.lon)
        let angle = acos(max(-1, min(1, simd_dot(from, to))))
        if !animated || UIAccessibility.isReduceMotionEnabled {
            (lat, lon, zoom) = (target.lat, target.lon, end)
            flight = nil
            reveal = 2000
            run()
            return
        }
        let dip = (1 - 1 / max(1, min(zoom, end))) * min(1, angle / 0.4)
        flight = Flight(from: from, to: to, angle: angle, startZoom: zoom, endZoom: end, dip: dip,
                        begin: CACurrentMediaTime(), duration: 1.2 + 1.5 * min(1, angle / 2))
        run()
    }

    private var isWaving: Bool { pulse != .still && !UIAccessibility.isReduceMotionEnabled }

    private func run() {
        guard link == nil, window != nil else { return }
        link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }

    private func rest() {
        link?.invalidate()
        link = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { rest() } else { run() }
        setNeedsDisplay()
    }

    @objc private func step(_ link: CADisplayLink) {
        let time = min(0.1, link.targetTimestamp - link.timestamp)
        var isMoving = true
        if let flight {
            let t = min(1, max(0, (CACurrentMediaTime() - flight.begin) / flight.duration))
            let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            let position = GlobeMath.slerp(flight.from, flight.to, flight.angle, e)
            (lat, lon) = GlobeMath.angles(position)
            zoom = exp(log(flight.startZoom) + (log(flight.endZoom) - log(flight.startZoom)) * e) * (1 - flight.dip * sin(.pi * e))
            if t > 0.7 { reveal += time * 320 }
            if t >= 1 { self.flight = nil }
        } else if abs(spin.x) + abs(spin.y) > 4 {
            turn(spin.x * time, spin.y * time)
            let decay = pow(0.04, time)
            spin.x *= decay
            spin.y *= decay
        } else {
            isMoving = false
        }
        if flight == nil, reveal < 2000 {
            reveal += time * 320
            isMoving = true
        }
        power += ((isWaving ? 1 : 0) - power) * min(1, time * 4)
        if !isWaving, power < 0.01 { power = 0 }
        if power > 0 { phase = (phase + time / (pulse == .busy ? 1.4 : 2.8)).truncatingRemainder(dividingBy: 1) }
        if !isMoving, power == 0 { rest() }
        let speed: Float = isMoving ? 120 : 30
        if link.preferredFrameRateRange.preferred != speed {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(speed, 60), maximum: speed, preferred: speed)
        }
        setNeedsDisplay()
    }

    private func turn(_ dx: CGFloat, _ dy: CGFloat) {
        let degrees = 180 / (.pi * Double(radius))
        lon = GlobeMath.wrap(lon - Double(dx) * degrees / max(0.25, cos(lat * .pi / 180)))
        lat = max(-80, min(80, lat + Double(dy) * degrees))
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { flight = nil; spin = .zero }
        let move = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        turn(move.x, move.y)
        if gesture.state == .ended {
            spin = gesture.velocity(in: self)
            run()
        }
        setNeedsDisplay()
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { flight = nil; spin = .zero }
        zoom = max(1, min(6, zoom * gesture.scale))
        gesture.scale = 1
        setNeedsDisplay()
    }

    @objc private func goHome() {
        let target = place
        place = nil
        show(target, animated: true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    override func layoutSubviews() {
        super.layoutSubviews()
        labels.frame = bounds
        setNeedsDisplay()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsDisplay()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let sea = GlobeCanvas.color(dark ? 0x0E0F12 : 0xE4E6EB)
        clearColor = MTLClearColor(red: Double(sea.x), green: Double(sea.y), blue: Double(sea.z), alpha: 1)
        guard bounds.width > 0, let landPipeline, let wavePipeline, let linePipeline, let dotPipeline, let land, let landIndex, let lines,
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = commands?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = drawableSize.width / bounds.width
        let rotation = GlobeMath.rotation(lat, lon)
        let city = place.flatMap { GlobeMath.project(rotation * SIMD3<Float>(GlobeMath.vector($0.lat, $0.lon)), middle, radius) }
        var u = GlobeUniforms()
        u.rotation = rotation
        u.center = SIMD2(Float(middle.x * scale), Float(middle.y * scale))
        u.viewport = SIMD2(Float(drawableSize.width), Float(drawableSize.height))
        u.radius = Float(radius * scale)
        u.scale = Float(scale)
        u.phase = Float(phase)
        u.power = Float(power)
        u.reveal = Float(reveal)
        func push() {
            encoder.setVertexBytes(&u, length: MemoryLayout<GlobeUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&u, length: MemoryLayout<GlobeUniforms>.stride, index: 1)
        }
        func fill(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: range.count * 3, indexType: .uint32, indexBuffer: landIndex, indexBufferOffset: range.lowerBound * 12)
        }
        encoder.setRenderPipelineState(landPipeline)
        encoder.setVertexBuffer(land, offset: 0, index: 0)
        u.fill = GlobeCanvas.color(dark ? 0x1A1C20 : 0xF6F7F9)
        push()
        fill(0..<landCount)
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(lines, offset: 0, index: 0)
        u.fill = GlobeCanvas.color(dark ? 0x3A3E46 : 0xC3C7CF)
        u.stroke = 0.8
        push()
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: lineCount - 1)
        if let city {
            u.city = SIMD2(Float(city.x * scale), Float(city.y * scale))
            if let index = place?.country.flatMap({ codes[$0] }), fills.indices.contains(index) {
                encoder.setRenderPipelineState(wavePipeline)
                encoder.setVertexBuffer(land, offset: 0, index: 0)
                u.fill = GlobeCanvas.color(dark ? 0xE8EAEE : 0x23252A)
                push()
                fill(fills[index])
            }
            encoder.setRenderPipelineState(dotPipeline)
            u.fill = GlobeCanvas.color(dark ? 0xFFFFFF : 0x000000)
            u.size = 4.4
            push()
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        let state = [lat, lon, zoom, bounds.width, bounds.height, dark ? 1 : 0, place?.lat ?? 100, place?.lon ?? 200]
        guard state != drawn else { return }
        drawn = state
        labels.update(rotation: rotation, center: middle, radius: radius, zoom: zoom)
    }

    private static func color(_ hex: UInt32) -> SIMD4<Float> {
        SIMD4(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255, 1)
    }
}

enum GlobeMath {
    static let distance = 4.0

    static func vector(_ lat: Double, _ lon: Double) -> SIMD3<Double> {
        let a = lat * .pi / 180
        let b = lon * .pi / 180
        return SIMD3(cos(a) * sin(b), sin(a), cos(a) * cos(b))
    }

    static func angles(_ p: SIMD3<Double>) -> (Double, Double) {
        (asin(max(-1, min(1, p.y))) * 180 / .pi, atan2(p.x, p.z) * 180 / .pi)
    }

    static func rotation(_ lat: Double, _ lon: Double) -> simd_float3x3 {
        let a = Float(lat * .pi / 180)
        let b = Float(lon * .pi / 180)
        let turn = simd_float3x3(rows: [SIMD3(cos(b), 0, -sin(b)), SIMD3(0, 1, 0), SIMD3(sin(b), 0, cos(b))])
        let tilt = simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, cos(a), -sin(a)), SIMD3(0, sin(a), cos(a))])
        return tilt * turn
    }

    static func slerp(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ angle: Double, _ t: Double) -> SIMD3<Double> {
        guard angle > 1e-6, .pi - angle > 1e-6 else { return t < 0.5 ? a : b }
        return (a * sin((1 - t) * angle) + b * sin(t * angle)) / sin(angle)
    }

    static func smooth(_ low: Double, _ high: Double, _ x: Double) -> Double {
        let t = max(0, min(1, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    static func wrap(_ lon: Double) -> Double {
        lon > 180 ? lon - 360 : lon < -180 ? lon + 360 : lon
    }

    static func townRank(_ zoom: Double) -> Double { zoom < 1.7 ? 0 : log2(zoom / 1.7) * 3 + 1 }

    static func project(_ p: SIMD3<Float>, _ center: CGPoint, _ radius: CGFloat) -> CGPoint? {
        guard Double(p.z) > 1 / distance + 0.12 else { return nil }
        let w = CGFloat((distance - Double(p.z)) / (distance - 1))
        return CGPoint(x: center.x + CGFloat(p.x) * radius / w, y: center.y - CGFloat(p.y) * radius / w)
    }
}

final class GlobeLabels: UIView {
    private enum Kind: Int {
        case town
        case country
        case chosen

        var font: UIFont {
            switch self {
            case .town: return .systemFont(ofSize: 11)
            case .country: return .systemFont(ofSize: 13, weight: .medium)
            case .chosen: return .systemFont(ofSize: 15, weight: .bold)
            }
        }

        func color(_ dark: Bool) -> UIColor {
            switch self {
            case .town: return UIColor(hex: dark ? 0x8E939D : 0x7A7E88)
            case .country: return UIColor(hex: dark ? 0xC9CCD3 : 0x4A4D55)
            case .chosen: return UIColor(hex: dark ? 0xFFFFFF : 0x000000)
            }
        }
    }

    private struct Item {
        let key: String
        let text: String
        let position: SIMD3<Float>
        let kind: Kind
        let span: Double
        let rank: Int
        let size: CGSize
        let code: String

        init(_ key: String, _ text: String, _ lat: Double, _ lon: Double, _ kind: Kind, code: String, span: Double = 0, rank: Int = 0) {
            self.key = key
            self.text = text
            self.kind = kind
            self.span = span
            self.rank = rank
            self.code = code
            position = SIMD3<Float>(GlobeMath.vector(lat, lon))
            let measured = (text as NSString).size(withAttributes: [.font: kind.font])
            size = CGSize(width: ceil(measured.width) + 1, height: ceil(measured.height))
        }
    }

    private let countries: [Item]
    private let cities: [Item]
    private var pool: [String: UILabel] = [:]
    private var chosen: Item?
    var place: GlobePlace? {
        didSet {
            chosen = place.flatMap { place in
                guard let name = place.city ?? Places.shared.country(place.country)?.n else { return nil }
                return Item("chosen \(name)", name, place.lat, place.lon, .chosen, code: place.country ?? "")
            }
        }
    }

    init() {
        countries = Places.shared.countries.map { Item("c" + $0.c, $0.n, $0.lat, $0.lon, .country, code: $0.c, span: $0.s * .pi / 180) }.sorted { $0.span > $1.span }
        cities = Places.shared.cities.filter { $0.r <= 6 }.enumerated().map { Item("t\($0)", $1.n, $1.lat, $1.lon, .town, code: $1.c, rank: $1.r) }
        super.init(frame: .zero)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(rotation: simd_float3x3, center: CGPoint, radius: CGFloat, zoom: Double) {
        let dark = traitCollection.userInterfaceStyle == .dark
        var taken: [CGRect] = []
        var kept = Set<String>()
        let area = bounds.insetBy(dx: -140, dy: -60)
        func put(_ item: Item) {
            guard let point = GlobeMath.project(rotation * item.position, center, radius), area.contains(point) else { return }
            var origin = CGPoint(x: point.x - item.size.width / 2, y: point.y - item.size.height / 2)
            if item.kind == .chosen { origin.y = point.y + 11 }
            if item.kind == .town { origin.x = point.x + 7 }
            let frame = CGRect(origin: origin, size: item.size)
            let space = frame.insetBy(dx: -5, dy: -2)
            if taken.contains(where: { $0.intersects(space) }) { return }
            taken.append(frame)
            if item.kind == .chosen { taken.append(CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)) }
            guard frame.intersects(bounds) else { return }
            kept.insert(item.key)
            let label = pool[item.key] ?? make(item)
            label.frame = frame
            paint(label, item.kind, dark)
        }
        if let chosen { put(chosen) }
        for item in countries where item.code != chosen?.code {
            let size = CGFloat(item.span) * radius
            if size < 44 { break }
            if item.size.width < size * 1.7 { put(item) }
        }
        let rank = Int(GlobeMath.townRank(zoom).rounded(.down))
        for city in cities {
            if city.rank > rank { break }
            if city.text != chosen?.text { put(city) }
        }
        for (key, label) in pool where !kept.contains(key) {
            pool[key] = nil
            UIView.animate(withDuration: 0.2, animations: { label.alpha = 0 }, completion: { _ in label.removeFromSuperview() })
        }
    }

    private func make(_ item: Item) -> UILabel {
        let label = item.kind == .town ? TownLabel() : UILabel()
        label.text = item.text
        label.font = item.kind.font
        label.layer.shadowOffset = .zero
        label.layer.shadowRadius = 2
        label.layer.shadowOpacity = 1
        label.alpha = 0
        pool[item.key] = label
        insertSubview(label, at: 0)
        UIView.animate(withDuration: 0.2) { label.alpha = 1 }
        return label
    }

    private func paint(_ label: UILabel, _ kind: Kind, _ dark: Bool) {
        let tag = dark ? 1 : 2
        guard label.tag != tag else { return }
        label.tag = tag
        label.textColor = kind.color(dark)
        label.layer.shadowColor = UIColor(hex: dark ? 0x1A1C20 : 0xF6F7F9).cgColor
        (label as? TownLabel)?.dot.backgroundColor = label.textColor
    }
}

private final class TownLabel: UILabel {
    let dot = UIView(frame: CGRect(x: -7, y: 5.5, width: 3, height: 3))

    override init(frame: CGRect) {
        super.init(frame: frame)
        dot.layer.cornerRadius = 1.5
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError() }
}

struct Globe: UIViewRepresentable {
    let place: GlobePlace?
    let pulse: GlobePulse
    let centerY: CGFloat

    func makeUIView(context: Context) -> GlobeCanvas {
        let view = GlobeCanvas()
        view.centerY = centerY
        view.pulse = pulse
        view.show(place, animated: false)
        return view
    }

    func updateUIView(_ view: GlobeCanvas, context: Context) {
        view.pulse = pulse
        view.show(place, animated: true)
    }
}
