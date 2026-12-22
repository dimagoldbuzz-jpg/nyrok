import MetalKit
import SwiftUI

struct GlobePlace: Equatable {
    var lat: Double
    var lon: Double
    var country: String?
    var city: String?
    var span: Double
}

struct GlobeUniforms {
    var rotation = matrix_identity_float3x3
    var center = SIMD2<Float>()
    var viewport = SIMD2<Float>()
    var land = SIMD4<Float>()
    var active = SIMD4<Float>()
    var town = SIMD4<Float>()
    var line = SIMD4<Float>()
    var radius: Float = 1
    var distance: Float = 4
    var far: Float = 1
    var near: Float = 0
    var selected: Float = -1
    var rank: Float = 0
    var scale: Float = 1
    var stroke: Float = 1
}

enum GlobeShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Dot { packed_float3 position; float country; float level; };
    struct Point { packed_float3 position; float start; };
    struct Uniforms {
        float3x3 rotation; float2 center; float2 viewport; float4 land; float4 active; float4 town; float4 line;
        float radius; float distance; float far; float near; float selected; float rank; float scale; float stroke;
    };
    struct Out { float4 position [[position]]; float2 uv; float4 color; float edge; };
    constant float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };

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
        out.color = u.line;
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

    vertex Out dotVertex(uint id [[vertex_id]], uint index [[instance_id]], const device Dot *dots [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        Dot dot = dots[index];
        float3 n = u.rotation * float3(dot.position);
        bool town = dot.level > 1.5;
        float alpha = town ? smoothstep(dot.level - 2.5, dot.level - 1.5, u.rank) : (dot.level < 0.5 ? u.far : u.near);
        float facing = step(0.3, n.z);
        float size = town ? 2.1 * u.scale / u.radius : (dot.level < 0.5 ? 0.0023 : 0.0014);
        float3 side = normalize(cross(n, abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0)));
        float3 up = cross(side, n);
        float3 point = n + (side * corners[id].x + up * corners[id].y) * size;
        float w = (u.distance - point.z) / (u.distance - 1.0);
        Out out;
        out.uv = corners[id];
        out.position = place(u.center + float2(point.x, -point.y) * u.radius / w, u);
        bool chosen = !town && abs(dot.country - u.selected) < 0.5;
        out.color = town ? u.town : (chosen ? u.active : u.land);
        out.color.a *= alpha * facing;
        out.edge = min(0.9, 1.0 / max(size * u.radius / w, 0.5));
        if (out.color.a < 0.004) { out.position = float4(2, 2, 2, 1); }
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
    private var linePipeline: MTLRenderPipelineState?
    private var dotPipeline: MTLRenderPipelineState?
    private var dots: MTLBuffer?
    private var lines: MTLBuffer?
    private var lineCount = 0
    private var outlines: [Int: Range<Int>] = [:]
    private var nearCount = 0
    private var landCount = 0
    private var dotCount = 0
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
    var isOnline = false { didSet { if isOnline != oldValue { labels.isOnline = isOnline; setNeedsDisplay() } } }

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
        func pipeline(_ name: String) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: name)
            descriptor.fragmentFunction = library.makeFunction(name: "discFragment")
            let color = descriptor.colorAttachments[0]
            color?.pixelFormat = colorPixelFormat
            color?.isBlendingEnabled = true
            color?.sourceRGBBlendFactor = .one
            color?.sourceAlphaBlendFactor = .one
            color?.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        linePipeline = pipeline("lineVertex")
        dotPipeline = pipeline("dotVertex")
        guard let url = Bundle.main.url(forResource: "dots", withExtension: "bin", subdirectory: "map"), let data = try? Data(contentsOf: url) else { return }
        codes = Dictionary(uniqueKeysWithValues: Places.shared.countries.enumerated().map { ($1.c, $0) })
        var packed: [Float] = []
        data.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count - 5, by: 6) {
                let lat = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / 100
                let lon = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + 2, as: Int16.self))) / 100
                let level = bytes[offset + 5]
                if level == 0 { nearCount += 1 }
                landCount += 1
                append(lat, lon, Float(bytes[offset + 4]), Float(level))
            }
        }
        for city in Places.shared.cities { append(city.lat, city.lon, Float(codes[city.c] ?? -1), Float(2 + city.r)) }
        func append(_ lat: Double, _ lon: Double, _ country: Float, _ level: Float) {
            let p = SIMD3<Float>(GlobeMath.vector(lat, lon))
            packed += [p.x, p.y, p.z, country, level]
        }
        dotCount = packed.count / 5
        dots = device.makeBuffer(bytes: packed, length: packed.count * 4)
        buildLines(device)
    }

    private func buildLines(_ device: MTLDevice) {
        guard let url = Bundle.main.url(forResource: "borders", withExtension: "bin", subdirectory: "map"), let data = try? Data(contentsOf: url) else { return }
        var packed: [Float] = []
        packed.reserveCapacity(data.count / 6 * 4)
        data.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count - 5, by: 6) {
                let lat = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / 100
                let lon = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + 2, as: Int16.self))) / 100
                let p = SIMD3<Float>(GlobeMath.vector(lat, lon))
                packed += [p.x, p.y, p.z, Float(bytes[offset + 5])]
                let country = Int(bytes[offset + 4])
                outlines[country] = (outlines[country]?.lowerBound ?? lineCount)..<(lineCount + 1)
                lineCount += 1
            }
        }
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
        let end = max(1, min(2.6, 14 / max(target.span, 0.1)))
        let from = GlobeMath.vector(lat, lon)
        let to = GlobeMath.vector(target.lat, target.lon)
        let angle = acos(max(-1, min(1, simd_dot(from, to))))
        if !animated || UIAccessibility.isReduceMotionEnabled {
            (lat, lon, zoom) = (target.lat, target.lon, end)
            flight = nil
            setNeedsDisplay()
            return
        }
        let dip = (1 - 1 / max(1, min(zoom, end))) * min(1, angle / 0.4)
        flight = Flight(from: from, to: to, angle: angle, startZoom: zoom, endZoom: end, dip: dip,
                        begin: CACurrentMediaTime(), duration: 1.2 + 1.5 * min(1, angle / 2))
        run()
    }

    private func run() {
        guard link == nil else { return }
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
        if window == nil { rest() } else if flight != nil { run() }
        setNeedsDisplay()
    }

    @objc private func step(_ link: CADisplayLink) {
        if let flight {
            let t = min(1, max(0, (CACurrentMediaTime() - flight.begin) / flight.duration))
            let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            let position = GlobeMath.slerp(flight.from, flight.to, flight.angle, e)
            (lat, lon) = GlobeMath.angles(position)
            zoom = exp(log(flight.startZoom) + (log(flight.endZoom) - log(flight.startZoom)) * e) * (1 - flight.dip * sin(.pi * e))
            if t >= 1 { self.flight = nil }
        } else if abs(spin.x) + abs(spin.y) > 4 {
            let time = link.targetTimestamp - link.timestamp
            turn(spin.x * time, spin.y * time)
            let decay = pow(0.04, time)
            spin.x *= decay
            spin.y *= decay
        } else {
            rest()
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
        let back = GlobeCanvas.color(dark ? 0x0E0F12 : 0xEFEFF4)
        clearColor = MTLClearColor(red: Double(back.x), green: Double(back.y), blue: Double(back.z), alpha: 1)
        guard bounds.width > 0, let linePipeline, let dotPipeline, let dots, let lines, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = commands?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = drawableSize.width / bounds.width
        var u = GlobeUniforms()
        u.rotation = GlobeMath.rotation(lat, lon)
        u.center = SIMD2(Float(middle.x * scale), Float(middle.y * scale))
        u.viewport = SIMD2(Float(drawableSize.width), Float(drawableSize.height))
        u.radius = Float(radius * scale)
        u.scale = Float(scale)
        u.near = Float(GlobeMath.smooth(1.25, 1.8, zoom))
        u.far = 1 - Float(GlobeMath.smooth(1.4, 2, zoom))
        u.rank = Float(GlobeMath.townRank(zoom))
        u.selected = Float(place?.country.flatMap { codes[$0] } ?? -1)
        u.land = GlobeCanvas.color(dark ? 0x3F434B : 0xC3C6CE)
        u.active = GlobeCanvas.color(dark ? 0xB4B9C4 : 0x6A6E78)
        u.town = GlobeCanvas.color(dark ? 0xC9CCD3 : 0x565A63)
        u.line = GlobeCanvas.color(dark ? 0x737883 : 0x9094A0)
        encoder.setVertexBytes(&u, length: MemoryLayout<GlobeUniforms>.stride, index: 1)
        encoder.setRenderPipelineState(dotPipeline)
        encoder.setVertexBuffer(dots, offset: 0, index: 0)
        if u.far > 0.01 { encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: nearCount) }
        if u.near > 0.01 { drawRange(encoder, nearCount, landCount - nearCount) }
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(lines, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: lineCount - 1)
        if let outline = outlines[Int(u.selected)], outline.count > 1 {
            u.line = GlobeCanvas.color(0x0088FF)
            u.stroke = 1.8
            encoder.setVertexBytes(&u, length: MemoryLayout<GlobeUniforms>.stride, index: 1)
            encoder.setVertexBufferOffset(outline.lowerBound * 16, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: outline.count - 1)
        }
        encoder.setRenderPipelineState(dotPipeline)
        encoder.setVertexBuffer(dots, offset: 0, index: 0)
        if u.rank > -0.5 { drawRange(encoder, landCount, dotCount - landCount) }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        labels.update(rotation: u.rotation, center: middle, radius: radius, zoom: zoom, isMoving: flight != nil)
    }

    private func drawRange(_ encoder: MTLRenderCommandEncoder, _ start: Int, _ count: Int) {
        encoder.setVertexBufferOffset(start * 20, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        encoder.setVertexBufferOffset(0, index: 0)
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

    static func townRank(_ zoom: Double) -> Double { log2(max(zoom, 1)) * 2.6 + 1 }

    static func project(_ p: SIMD3<Float>, _ center: CGPoint, _ radius: CGFloat) -> CGPoint? {
        guard Double(p.z) > 1 / distance + 0.12 else { return nil }
        let w = CGFloat((distance - Double(p.z)) / (distance - 1))
        return CGPoint(x: center.x + CGFloat(p.x) * radius / w, y: center.y - CGFloat(p.y) * radius / w)
    }
}

final class GlobeLabels: UIView {
    private struct Item {
        let text: String
        let position: SIMD3<Float>
        let isCountry: Bool
        let weight: Double
        let width: CGFloat
    }

    private let countries: [Item]
    private let cities: [(item: Item, rank: Int)]
    private var pool: [String: UILabel] = [:]
    private let marker = UIView()
    private let ring = UIView()
    var place: GlobePlace?
    var isOnline = false

    init() {
        let countryFont = GlobeLabels.font(true)
        let cityFont = GlobeLabels.font(false)
        func width(_ text: String, _ font: UIFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        var people: [String: Int] = [:]
        for city in Places.shared.cities { people[city.c, default: 0] += city.p }
        countries = Places.shared.countries.map {
            Item(text: $0.n, position: SIMD3<Float>(GlobeMath.vector($0.lat, $0.lon)), isCountry: true, weight: Double(people[$0.c] ?? 0), width: width($0.n, countryFont))
        }.sorted { $0.weight > $1.weight }
        cities = Places.shared.cities.map {
            (Item(text: $0.n, position: SIMD3<Float>(GlobeMath.vector($0.lat, $0.lon)), isCountry: false, weight: Double($0.p), width: width($0.n, cityFont)), $0.r)
        }
        super.init(frame: .zero)
        clipsToBounds = true
        ring.bounds.size = CGSize(width: 22, height: 22)
        ring.layer.cornerRadius = 11
        marker.bounds.size = CGSize(width: 10, height: 10)
        marker.layer.cornerRadius = 5
        marker.layer.borderWidth = 2
        addSubview(ring)
        addSubview(marker)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func font(_ isCountry: Bool) -> UIFont { .systemFont(ofSize: isCountry ? 13 : 11, weight: isCountry ? .semibold : .regular) }

    func update(rotation: simd_float3x3, center: CGPoint, radius: CGFloat, zoom: Double, isMoving: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var taken: [CGRect] = []
        var kept = Set<String>()
        placeMarker(rotation, center, radius, dark, &taken)
        let safe = window?.safeAreaInsets ?? .zero
        let visible = bounds.inset(by: UIEdgeInsets(top: safe.top + 56, left: 8, bottom: safe.bottom + 152, right: 8))
        func put(_ item: Item, _ limit: Int) -> Bool {
            guard kept.count < limit else { return false }
            let turned = rotation * item.position
            guard let point = GlobeMath.project(turned, center, radius) else { return true }
            let height: CGFloat = item.isCountry ? 17 : 14
            let origin = CGPoint(x: item.isCountry ? point.x - item.width / 2 : point.x + 6, y: point.y - height / 2)
            let frame = CGRect(origin: origin, size: CGSize(width: ceil(item.width) + 1, height: height))
            guard visible.contains(frame), !taken.contains(where: { $0.intersects(frame.insetBy(dx: -5, dy: -3)) }) else { return true }
            let key = (item.isCountry ? "c" : "t") + item.text
            guard kept.insert(key).inserted else { return true }
            taken.append(frame)
            let label = pool[key] ?? make(key, item)
            label.frame = frame
            label.textColor = UIColor(hex: item.isCountry ? (dark ? 0xE4E6EA : 0x2B2D33) : (dark ? 0xA6AAB3 : 0x5C606A))
            label.layer.shadowColor = UIColor(hex: dark ? 0x0E0F12 : 0xEFEFF4).cgColor
            label.alpha = min(1, max(0, (CGFloat(turned.z) - 0.4) * 5))
            return true
        }
        if !isMoving {
            for item in countries where !put(item, 12) { break }
            let rank = Int(GlobeMath.townRank(zoom).rounded(.down))
            if rank >= 0 {
                for city in cities {
                    if city.rank > rank || !put(city.item, 26) { break }
                }
            }
        }
        for (key, label) in pool where !kept.contains(key) {
            label.removeFromSuperview()
            pool[key] = nil
        }
        CATransaction.commit()
    }

    private func make(_ key: String, _ item: Item) -> UILabel {
        let label = UILabel()
        label.text = item.text
        label.font = GlobeLabels.font(item.isCountry)
        label.layer.shadowOffset = .zero
        label.layer.shadowRadius = 2
        label.layer.shadowOpacity = 1
        pool[key] = label
        insertSubview(label, at: 0)
        return label
    }

    private func placeMarker(_ rotation: simd_float3x3, _ center: CGPoint, _ radius: CGFloat, _ dark: Bool, _ taken: inout [CGRect]) {
        guard let place, let point = GlobeMath.project(rotation * SIMD3<Float>(GlobeMath.vector(place.lat, place.lon)), center, radius) else {
            marker.isHidden = true
            ring.isHidden = true
            return
        }
        let color = isOnline ? UIColor(hex: 0x0088FF) : UIColor(hex: dark ? 0x9A9EA7 : 0x686C74)
        marker.isHidden = false
        ring.isHidden = !isOnline
        marker.center = point
        ring.center = point
        marker.backgroundColor = color
        marker.layer.borderColor = UIColor.white.cgColor
        ring.backgroundColor = color.withAlphaComponent(0.22)
        taken.append(CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
    }
}

struct Globe: UIViewRepresentable {
    let place: GlobePlace?
    let isOnline: Bool
    let centerY: CGFloat

    func makeUIView(context: Context) -> GlobeCanvas {
        let view = GlobeCanvas()
        view.centerY = centerY
        view.isOnline = isOnline
        view.show(place, animated: false)
        return view
    }

    func updateUIView(_ view: GlobeCanvas, context: Context) {
        view.isOnline = isOnline
        view.show(place, animated: true)
    }
}
