import SwiftUI
import SceneKit
import simd

/// Live 3D preview: one boot per AirPod, driven by the baseline-relative
/// attitude quaternion. The boots lean/turn as the real boots on the snow do.
struct Boot3DView: UIViewRepresentable {
    let motion: MotionManager

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.backgroundColor = .clear
        // 2× MSAA is plenty at preview scale and much cheaper than 4×.
        view.antialiasingMode = .multisampling2X
        view.isUserInteractionEnabled = false
        view.preferredFramesPerSecond = 30
        context.coordinator.attach()
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(motion: motion)
    }

    final class Coordinator: NSObject {
        let motion: MotionManager
        let scene = SCNScene()
        let leftBoot: SkiBootNode
        let rightBoot: SkiBootNode
        private var displayLink: CADisplayLink?
        private static let identityQuat = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)

        init(motion: MotionManager) {
            self.motion = motion
            leftBoot = SkiBootNode(
                color: UIColor(red: 0.29, green: 0.56, blue: 0.85, alpha: 1),
                podOnSide: -1
            )
            rightBoot = SkiBootNode(
                color: UIColor(red: 1.00, green: 0.54, blue: 0.16, alpha: 1),
                podOnSide: 1
            )
            super.init()
            setupScene()
        }

        deinit {
            displayLink?.invalidate()
        }

        func attach() {
            guard displayLink == nil else { return }
            // Weak-proxy target: CADisplayLink retains its target, so without
            // the proxy the coordinator could never deallocate.
            let proxy = DisplayLinkProxy(target: self)
            let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick))
            link.preferredFramesPerSecond = 30
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        func tick() {
            // Nothing to drive until the buds stream; skips work entirely
            // while the screen idles.
            guard !motion.samples.isEmpty else { return }
            updatePose()
        }

        private func updatePose() {
            applyBoot(leftBoot, side: .left)
            applyBoot(rightBoot, side: .right)
        }

        /// Real pose when this side streams; otherwise estimate from the other
        /// boot (both boots share the same roll plane, so the streaming bud's
        /// baseline-relative attitude is a reasonable stand-in). The estimate
        /// is display-only — it never feeds turn detection or metrics.
        private func applyBoot(_ boot: SkiBootNode, side: BootSide) {
            let other: BootSide = side == .left ? .right : .left
            if let s = motion.latestBySide[side], let b = motion.baselines[side] {
                boot.applyRelative(SkiMetrics.relativeAttitude(current: s.quat, baseline: b.quat), ghost: false)
                return
            }
            if motion.isBudLive(other), let s = motion.latestBySide[other], let b = motion.baselines[other] {
                boot.applyRelative(SkiMetrics.relativeAttitude(current: s.quat, baseline: b.quat), ghost: true)
                return
            }
            boot.applyRelative(Self.identityQuat, ghost: false)
        }

        private func setupScene() {
            scene.background.contents = UIColor.clear

            // Floor: a flat plane is much cheaper than SCNFloor + reflections.
            let floorGeometry = SCNPlane(width: 14, height: 14)
            let floorMaterial = SCNMaterial()
            floorMaterial.diffuse.contents = UIColor(red: 0.05, green: 0.11, blue: 0.21, alpha: 1)
            floorGeometry.materials = [floorMaterial]
            let floorNode = SCNNode(geometry: floorGeometry)
            floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            floorNode.position = SCNVector3(0, -0.72, 0)
            scene.rootNode.addChildNode(floorNode)

            // Boots (toes point forward, +Z)
            let leftNode = SCNNode()
            leftNode.addChildNode(leftBoot)
            leftNode.position = SCNVector3(-1.05, 0, 0)
            scene.rootNode.addChildNode(leftNode)

            let rightNode = SCNNode()
            rightNode.addChildNode(rightBoot)
            rightNode.position = SCNVector3(1.05, 0, 0)
            scene.rootNode.addChildNode(rightNode)

            // Camera
            let camera = SCNCamera()
            camera.fieldOfView = 48
            let cameraNode = SCNNode()
            cameraNode.camera = camera
            cameraNode.position = SCNVector3(0, 1.35, 5.2)
            cameraNode.look(at: SCNVector3(0, -0.15, 0))
            scene.rootNode.addChildNode(cameraNode)

            // Lights
            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.intensity = 550
            let ambientNode = SCNNode()
            ambientNode.light = ambient
            scene.rootNode.addChildNode(ambientNode)

            let directional = SCNLight()
            directional.type = .directional
            directional.intensity = 900
            let directionalNode = SCNNode()
            directionalNode.light = directional
            directionalNode.position = SCNVector3(3, 6, 4)
            directionalNode.look(at: SCNVector3(0, -0.2, 0))
            scene.rootNode.addChildNode(directionalNode)
        }
    }
}

/// CADisplayLink retains its target; this proxy holds the coordinator weakly
/// so the coordinator (and its scene) deallocates when SwiftUI removes the view.
private final class DisplayLinkProxy: NSObject {
    private weak var target: Boot3DView.Coordinator?
    init(target: Boot3DView.Coordinator) {
        self.target = target
        super.init()
    }
    @objc func tick(_ link: CADisplayLink) {
        target?.tick()
    }
}

/// A detailed ski boot + ski generated from procedural meshes
/// (sidecut, camber, rocker, metal edges, bindings, buckles).
/// The anklePivot node sits at the ankle so rotations read like boot lean/turn.
final class SkiBootNode: SCNNode {
    private let anklePivot = SCNNode()
    private var current = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)

    init(color: UIColor, podOnSide: Float) {
        super.init()
        build(color: color, podOnSide: podOnSide)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func build(color: UIColor, podOnSide: Float) {
        addChildNode(anklePivot)

        let shellColor = color
        let dark = UIColor(red: 0.10, green: 0.13, blue: 0.20, alpha: 1)
        let black = UIColor(white: 0.06, alpha: 1)
        let metal = UIColor(red: 0.82, green: 0.84, blue: 0.88, alpha: 1)
        let white = UIColor(white: 0.96, alpha: 1)

        // MARK: Ski — sidecut + camber + rocker + metal edges
        let ski = meshNode(SkiMesh.ski(), materials: [
            Self.material(shellColor, rough: 0.35),   // top sheet
            Self.material(metal, rough: 0.25),        // metal edges
            Self.material(black, rough: 0.9),         // base
        ])
        ski.position = SCNVector3(0, -0.66, 0.06)
        anklePivot.addChildNode(ski)

        // Bindings
        let toePiece = node(geometry: box(w: 0.20, h: 0.06, l: 0.20, r: 0.02, color: dark))
        toePiece.position = SCNVector3(0, -0.60, 0.18)
        anklePivot.addChildNode(toePiece)

        let heelPiece = node(geometry: box(w: 0.19, h: 0.055, l: 0.16, r: 0.02, color: dark))
        heelPiece.position = SCNVector3(0, -0.605, -0.26)
        anklePivot.addChildNode(heelPiece)

        // MARK: Boot shell (lofted mesh)
        let shell = meshNode(BootMesh.shell(), materials: [
            Self.material(shellColor, rough: 0.45)
        ])
        anklePivot.addChildNode(shell)

        // Cuff around the shin (tilted forward like a real flexing cuff)
        let cuff = meshNode(BootMesh.cuff(), materials: [
            Self.material(shellColor, rough: 0.45)
        ])
        cuff.eulerAngles = SCNVector3(0.14, 0, 0)
        anklePivot.addChildNode(cuff)

        // Tongue
        let tongue = node(geometry: box(w: 0.20, h: 0.36, l: 0.07, r: 0.03, color: shellColor))
        tongue.position = SCNVector3(0, -0.16, 0.155)
        tongue.eulerAngles = SCNVector3(-0.30, 0, 0)
        anklePivot.addChildNode(tongue)

        // Buckles on the outer side of the cuff (tilt with it)
        for y in [0.06, 0.145, 0.225] {
            let buckle = node(geometry: box(w: 0.028, h: 0.024, l: 0.05, r: 0.008, color: metal))
            buckle.position = SCNVector3(podOnSide * 0.135, Float(y), -0.14)
            cuff.addChildNode(buckle)
        }

        // Power strap band at the top of the cuff
        let strap = node(geometry: cylinder(radius: 0.135, height: 0.035, color: white))
        strap.position = SCNVector3(0, 0.27, -0.14)
        cuff.addChildNode(strap)

        // AirPod marker strapped to the cuff.
        let pod = node(geometry: sphere(r: 0.085, color: .white))
        pod.position = SCNVector3(podOnSide * 0.20, 0.10, -0.12)
        anklePivot.addChildNode(pod)

        let podStrap = node(geometry: cylinder(radius: 0.012, height: 0.30, color: dark))
        podStrap.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        podStrap.position = SCNVector3(podOnSide * 0.20, 0.10, -0.12)
        anklePivot.addChildNode(podStrap)
    }

    /// Smoothly drives the boot toward the sample's baseline-relative attitude.
    func apply(sample: BootSample?, baseline: BootBaseline?) {
        var target = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        if let s = sample, let b = baseline {
            target = SkiMetrics.relativeAttitude(current: s.quat, baseline: b.quat)
        }
        applyRelative(target, ghost: false)
    }

    /// Drives the boot toward a ready-made relative attitude.
    /// `ghost` renders the boot translucent — used for the estimated pose of a
    /// boot whose bud isn't currently streaming (display-only guess).
    func applyRelative(_ target: simd_quatd, ghost: Bool) {
        current = SkiMetrics.slerp(current, target, t: 0.3)
        let v = current.vector
        anklePivot.simdOrientation = simd_quatf(
            ix: Float(v.x), iy: Float(v.y), iz: Float(v.z), r: Float(v.w)
        )
        anklePivot.opacity = ghost ? 0.45 : 1.0
    }

    // MARK: Geometry helpers

    private static func material(_ color: UIColor, rough: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.roughness.contents = rough
        m.isDoubleSided = true
        return m
    }

    /// Wraps a pure-math MeshData into an SCNGeometry node.
    private func meshNode(_ mesh: MeshData, materials: [SCNMaterial]) -> SCNNode {
        let verts = mesh.positions.map {
            SCNVector3(Float($0.x), Float($0.y), Float($0.z))
        }
        let norms = mesh.normals.map {
            SCNVector3(Float($0.x), Float($0.y), Float($0.z))
        }
        let sources = [
            SCNGeometrySource(vertices: verts),
            SCNGeometrySource(normals: norms),
        ]
        let elements = mesh.groups.map {
            SCNGeometryElement(indices: $0, primitiveType: .triangles)
        }
        let geometry = SCNGeometry(sources: sources, elements: elements)
        geometry.materials = materials
        return SCNNode(geometry: geometry)
    }

    private func material(_ color: UIColor) -> SCNMaterial {
        Self.material(color, rough: 0.6)
    }

    private func box(w: CGFloat, h: CGFloat, l: CGFloat, r: CGFloat, color: UIColor) -> SCNGeometry {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: r)
        g.materials = [material(color)]
        return g
    }

    private func cylinder(radius: CGFloat, height: CGFloat, color: UIColor) -> SCNGeometry {
        let g = SCNCylinder(radius: radius, height: height)
        g.materials = [material(color)]
        return g
    }

    private func sphere(r: CGFloat, color: UIColor) -> SCNGeometry {
        let g = SCNSphere(radius: r)
        g.materials = [material(color)]
        return g
    }

    private func node(geometry: SCNGeometry) -> SCNNode {
        SCNNode(geometry: geometry)
    }
}
