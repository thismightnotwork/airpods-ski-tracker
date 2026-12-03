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

        /// Drives each boot from the same baseline-relative edge angle the HUD
        /// shows, so the model and the number can never disagree. While one bud
        /// streams, the other boot is drawn as a translucent estimate.
        private func applyBoot(_ boot: SkiBootNode, side: BootSide) {
            let isLeft = side == .left
            let angle = isLeft ? motion.hud.leftAngle : motion.hud.rightAngle
            let estimated = isLeft ? motion.hud.leftEstimated : motion.hud.rightEstimated
            boot.applyLean(angle, ghost: estimated)
        }

        private func setupScene() {
            scene.background.contents = UIColor.clear

            // Snow surface: a flat plane is much cheaper than SCNFloor +
            // reflections. Boot soles sit at y = -0.648, so it sits just under.
            let floorGeometry = SCNPlane(width: 20, height: 20)
            let floorMaterial = SCNMaterial()
            floorMaterial.diffuse.contents = UIColor(red: 0.09, green: 0.15, blue: 0.24, alpha: 1)
            floorMaterial.roughness.contents = 0.95
            floorGeometry.materials = [floorMaterial]
            let floorNode = SCNNode(geometry: floorGeometry)
            floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            floorNode.position = SCNVector3(0, -0.65, 0)
            scene.rootNode.addChildNode(floorNode)

            // Boots (toes point forward, +Z). A ski stance is ~30 cm apart.
            let leftNode = SCNNode()
            leftNode.addChildNode(leftBoot)
            leftNode.position = SCNVector3(-0.28, 0, 0)
            scene.rootNode.addChildNode(leftNode)

            let rightNode = SCNNode()
            rightNode.addChildNode(rightBoot)
            rightNode.position = SCNVector3(0.28, 0, 0)
            scene.rootNode.addChildNode(rightNode)

            // Camera BEHIND the skier (heels side): toes point +Z, so the
            // camera sits at negative Z looking forward over the boots.
            let camera = SCNCamera()
            camera.fieldOfView = 44
            let cameraNode = SCNNode()
            cameraNode.camera = camera
            cameraNode.position = SCNVector3(0, 0.80, -2.30)
            cameraNode.look(at: SCNVector3(0, -0.18, 0))
            scene.rootNode.addChildNode(cameraNode)

            // Key light from behind the camera so the visible side is lit.
            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.intensity = 520
            let ambientNode = SCNNode()
            ambientNode.light = ambient
            scene.rootNode.addChildNode(ambientNode)

            let directional = SCNLight()
            directional.type = .directional
            directional.intensity = 950
            let directionalNode = SCNNode()
            directionalNode.light = directional
            directionalNode.position = SCNVector3(-3, 6, -4)
            directionalNode.look(at: SCNVector3(0, -0.2, 0))
            scene.rootNode.addChildNode(directionalNode)

            let rim = SCNLight()
            rim.type = .directional
            rim.intensity = 450
            rim.color = UIColor(red: 0.55, green: 0.78, blue: 1.0, alpha: 1)
            let rimNode = SCNNode()
            rimNode.light = rim
            rimNode.position = SCNVector3(3, 3, 5)
            rimNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(rimNode)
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

/// A detailed ski boot generated from procedural meshes
/// (shell, cuff, tongue, buckles, power strap, AirPod marker).
/// The anklePivot node sits at the ankle so rotations read like boot lean/turn.
final class SkiBootNode: SCNNode {
    private let anklePivot = SCNNode()
    private var current = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    private var currentLean: Double = 0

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
        let metal = UIColor(red: 0.82, green: 0.84, blue: 0.88, alpha: 1)
        let white = UIColor(white: 0.96, alpha: 1)

        // Boot shell (lofted mesh) — sole at y = -0.648, ankle pivot at y = 0.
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
        // Reset the eased lean so a later applyLean starts from upright
        // instead of lurching from a stale angle.
        currentLean = 0
        current = SkiMetrics.slerp(current, target, t: 0.3)
        let v = current.vector
        anklePivot.simdOrientation = simd_quatf(
            ix: Float(v.x), iy: Float(v.y), iz: Float(v.z), r: Float(v.w)
        )
        anklePivot.opacity = ghost ? 0.45 : 1.0
    }

    /// Leans the boot around its forward (+Z) axis by a signed edge angle.
    /// This is the same number the HUD shows, so the model always matches the
    /// measurement. Positive degrees lean to the skier's right.
    func applyLean(_ degrees: Double, ghost: Bool) {
        let clamped = max(-70.0, min(70.0, degrees))
        let target = clamped * .pi / 180.0
        currentLean += (target - currentLean) * 0.25
        anklePivot.eulerAngles = SCNVector3(0, 0, Float(-currentLean))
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
