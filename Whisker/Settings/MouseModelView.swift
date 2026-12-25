import RealityKit
import SwiftUI

/// A mouse to rotate by dragging, with buttons to click.
struct MouseModelView: View {
    let url: URL
    let controls: [Control]
    let selection: UInt16?
    let held: Set<UInt16>
    let turning: Set<Mouse.Wheel>
    let onSelect: (UInt16) -> Void

    @State private var scene = MouseScene()
    @State private var hovered: UInt16?
    @State private var yaw = -0.75
    @State private var pitch = 0.6
    @State private var zoom = 1.0
    @GestureState private var drag = CGSize.zero
    @GestureState private var pinch = 1.0
    @State private var isPointerInside = false
    @State private var scrollMonitor: Any?

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            await scene.load(url)
            content.add(scene.root)
            scene.content = content
            scene.show(selection: selection, hovered: hovered, held: held, turning: turning)
        } update: { _ in
            scene.rotate(
                yaw: yaw + drag.width * 0.01,
                pitch: Self.limit(pitch + drag.height * 0.01),
                zoom: min(max(zoom * pinch, 0.6), 2.2)
            )
            scene.show(selection: selection, hovered: hovered, held: held, turning: turning)
        } placeholder: {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The camera fits the height, so a narrow view needs a smaller mouse. Set directly, as `update` does not run after loading.
        .onGeometryChange(for: Double.self) { $0.size.width / max($0.size.height, 1) } action: { scene.fit = min(1, $0) }
        .gesture(
            DragGesture(minimumDistance: 4)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded {
                    yaw += $0.translation.width * 0.01
                    pitch = Self.limit(pitch + $0.translation.height * 0.01)
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { zoom = min(max(zoom * $0.magnification, 0.6), 2.2) }
        )
        .simultaneousGesture(
            SpatialTapGesture().onEnded { if let id = scene.control(at: $0.location) { onSelect(id) } }
        )
        .onContinuousHover { phase in
            if case .active(let point) = phase {
                hovered = scene.control(at: point)
                isPointerInside = true
            } else {
                hovered = nil
                isPointerInside = false
            }
        }
        // SwiftUI has no scroll gesture.
        .onAppear { scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: scrolled) }
        .onDisappear { if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) } }
        .onChange(of: selection) { _, id in turn(to: id) }
        .overlay(alignment: .bottom) {
            Text(caption).font(.callout).padding(.horizontal, 12).padding(.vertical, 6).glassEffect().padding(12)
        }
        // The list next to the model offers the same buttons to VoiceOver and the keyboard.
        .accessibilityHidden(true)
    }

    private var caption: String {
        if turning.contains(.thumb) { return "Thumb wheel" }
        if turning.contains(.main) { return "Scroll wheel" }
        if hovered == Control.thumbWheelRight && held.isEmpty { return "Thumb wheel" }
        let pressed = controls.first { held.contains($0.id) }
        return (pressed ?? controls.first { $0.id == hovered })?.name ?? "Click a button to change it, scroll to zoom. Actions are off here."
    }

    private func scrolled(_ event: NSEvent) -> NSEvent? {
        // An open dropdown is a child window and scrolls its own list.
        guard isPointerInside, event.scrollingDeltaY != 0, event.window?.parent == nil else { return event }
        // Turning the wheel up zooms in, with and without natural scrolling.
        let up = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        // One notch of a wheel arrives as 0.1 to 13 lines, depending on its speed, so every notch counts the same.
        let step = event.hasPreciseScrollingDeltas ? min(max(up * 0.004, -0.1), 0.1) : up > 0 ? 0.1 : -0.1
        zoom = min(max(zoom * exp(step), 0.6), 2.2)
        return nil
    }

    private static func limit(_ pitch: Double) -> Double { min(max(pitch, -1.4), 1.5) }

    /// Rotates a button that was picked in the list to the front, unless it is already visible.
    private func turn(to id: UInt16?) {
        guard let id, hovered != id, let target = scene.view(of: id) else { return }
        let start = (yaw, pitch)
        // The short way around.
        let end = (start.0 + remainder(target.yaw - start.0, 2 * .pi), target.pitch)
        Task {
            for step in 1...24 {
                let t = Double(step) / 24, eased = t * t * (3 - 2 * t)
                yaw = start.0 + (end.0 - start.0) * eased
                pitch = start.1 + (end.1 - start.1) * eased
                try? await Task.sleep(for: .milliseconds(12))
            }
        }
    }
}

@MainActor
private final class MouseScene {
    let root = Entity()
    var content: RealityViewCameraContent?

    var fit = 1.0 {
        didSet { scale() }
    }

    private let pivot = Entity()
    private var zoom = 1.0
    private var parts: [UInt16: [ModelEntity]] = [:]
    private var materials: [ObjectIdentifier: [any RealityKit.Material]] = [:]
    private var shown: (selection: UInt16?, hovered: UInt16?, held: Set<UInt16>, turning: Set<Mouse.Wheel>) = (nil, nil, [], [])

    func load(_ url: URL) async {
        guard pivot.children.isEmpty, let model = try? await Entity(contentsOf: url) else { return }
        // Any size of model fills the view.
        let bounds = model.visualBounds(relativeTo: nil)
        let scale = 1 / max(bounds.extents.x, bounds.extents.y, bounds.extents.z)
        model.scale *= scale
        model.position = -bounds.center * scale
        pivot.addChild(model)
        root.addChild(pivot)
        await collect(model, control: nil)

        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 32
        camera.position = [0, 0, 2.1]
        root.addChild(camera)
        if let image = Self.studio(), let environment = try? await EnvironmentResource(equirectangular: image) {
            let light = Entity()
            light.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 1.2))
            root.addChild(light)
            root.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
            receiveLight(model, from: light)
        }
    }

    private func receiveLight(_ entity: Entity, from light: Entity) {
        entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
        for child in entity.children { receiveLight(child, from: light) }
    }

    /// A photo studio as a panorama: grey walls and soft lamps. Directional lights leave black specks on this model.
    private static func studio() -> CGImage? {
        let width = 1024, height = 512
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let space = CGColorSpaceCreateDeviceGray()
        let walls = CGGradient(colorSpace: space, colorComponents: [0.25, 1, 0.42, 1, 0.75, 1], locations: [0, 0.5, 1], count: 3)!
        context.drawLinearGradient(walls, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        let lamp = CGGradient(colorSpace: space, colorComponents: [1, 1, 1, 0.9, 1, 0], locations: [0, 0.55, 1], count: 3)!
        for (x, y, radius) in [(300.0, 390.0, 110.0), (700, 360, 90), (512, 470, 120), (60, 330, 80), (964, 330, 80)] {
            let center = CGPoint(x: x, y: y)
            context.drawRadialGradient(lamp, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
        return context.makeImage()
    }

    /// Finds the parts named after a control ID and makes everything clickable, so hidden parts stay hidden behind the body.
    private func collect(_ entity: Entity, control: UInt16?) async {
        let name = entity.name
        let control = name == "thumbWheel" ? Control.thumbWheelRight : name.hasPrefix("control_") ? UInt16(name.dropFirst(8).prefix(4), radix: 16) ?? control : control
        if let part = entity as? ModelEntity, let mesh = part.model?.mesh {
            materials[ObjectIdentifier(part)] = part.model?.materials
            if let control { parts[control, default: []].append(part) }
            if let shape = try? await ShapeResource.generateStaticMesh(from: mesh) {
                part.collision = CollisionComponent(shapes: [shape])
            }
        }
        for child in entity.children { await collect(child, control: control) }
    }

    func rotate(yaw: Double, pitch: Double, zoom: Double) {
        pivot.orientation = simd_quatf(angle: Float(pitch), axis: [1, 0, 0]) * simd_quatf(angle: Float(yaw), axis: [0, 1, 0])
        self.zoom = zoom
        scale()
    }

    private func scale() { pivot.scale = SIMD3(repeating: Float(zoom * fit)) }

    func control(at point: CGPoint) -> UInt16? {
        guard let hit = content?.hitTest(point: point, in: .local, query: .nearest).first else { return nil }
        return parts.first { $0.value.contains { $0 === hit.entity } }?.key
    }

    /// The rotation that brings a part to the front.
    func view(of id: UInt16) -> (yaw: Double, pitch: Double)? {
        guard let part = parts[id]?.first else { return nil }
        let center = part.visualBounds(relativeTo: pivot).center
        return (-atan2(Double(center.x), max(Double(center.z), 0.05)), 0.55)
    }

    func show(selection: UInt16?, hovered: UInt16?, held: Set<UInt16>, turning: Set<Mouse.Wheel>) {
        guard shown != (selection, hovered, held, turning) else { return }
        shown = (selection, hovered, held, turning)
        // The scroll wheel is also the wheel click button.
        let held = held.union(turning.map { $0 == .main ? 0x0052 : Control.thumbWheelRight })
        for (id, entities) in parts {
            let glow: (color: NSColor, intensity: Float) =
                held.contains(id) ? (.systemGreen, 1.2) : id == selection ? (.controlAccentColor, 0.9) : id == hovered ? (.controlAccentColor, 0.35) : (.black, 0)
            for entity in entities { light(entity, glow.color, intensity: glow.intensity) }
        }
    }

    private func light(_ entity: ModelEntity, _ color: NSColor, intensity: Float) {
        guard let original = materials[ObjectIdentifier(entity)] else { return }
        entity.model?.materials = original.map { material in
            // Always rebuilt: RealityKit keeps the glow when the original material is put back.
            var lit = PhysicallyBasedMaterial()
            if let material = material as? PhysicallyBasedMaterial {
                lit.baseColor = material.baseColor
                lit.roughness = material.roughness
                lit.metallic = material.metallic
                lit.normal = material.normal
            }
            lit.emissiveColor = .init(color: color)
            lit.emissiveIntensity = intensity
            return lit
        }
    }
}
