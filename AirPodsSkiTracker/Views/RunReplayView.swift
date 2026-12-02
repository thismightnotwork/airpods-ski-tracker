import SwiftUI
import SceneKit
import simd
import Observation

/// CADisplayLink retains its target; this proxy holds the coordinator weakly
/// so the coordinator (and its scene) deallocates when SwiftUI removes the view.
private final class ReplayLinkProxy: NSObject {
    private weak var target: ReplayCoordinator?
    init(target: ReplayCoordinator) {
        self.target = target
        super.init()
    }
    @objc func tick(_ link: CADisplayLink) {
        target?.tick(link)
    }
}

@Observable
final class ReplayEngine {
    var isPlaying = false
    var playhead: Double = 0
    var speed: Double = 1
    var duration: Double = 0
    var hasTrack = false
}

/// 3D replay of a recorded run: the GPS track becomes the slope, the skier
/// rides it in time with the recording, and the boots lean with the logged
/// baseline-relative motion.
struct RunReplayView: View {
    let run: Run
    @State private var engine = ReplayEngine()

    var body: some View {
        VStack(spacing: 16) {
            if engine.hasTrack {
                ReplaySceneView(run: run, engine: engine)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 360)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                controls
            } else {
                ContentUnavailableView(
                    "No GPS track",
                    systemImage: "map",
                    description: Text("This run was recorded before track capture was added.")
                )
            }
        }
        .padding()
        .navigationTitle("3D Replay")
        .onDisappear { engine.isPlaying = false }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    if !engine.isPlaying && engine.playhead >= engine.duration {
                        engine.playhead = 0
                    }
                    engine.isPlaying.toggle()
                } label: {
                    Label(engine.isPlaying ? "Pause" : "Play",
                          systemImage: engine.isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Picker("Speed", selection: Binding(
                    get: { engine.speed },
                    set: { engine.speed = $0 }
                )) {
                    Text("1×").tag(1.0)
                    Text("2×").tag(2.0)
                    Text("4×").tag(4.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            Slider(value: Binding(
                get: { engine.playhead },
                set: { engine.playhead = $0 }
            ), in: 0...max(engine.duration, 0.1))
            HStack {
                Text(Self.timeString(engine.playhead))
                Spacer()
                Text(Self.timeString(engine.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private static func timeString(_ t: Double) -> String {
        let s = max(0, Int(t))
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }
}

struct ReplaySceneView: UIViewRepresentable {
    let run: Run
    let engine: ReplayEngine

    func makeCoordinator() -> ReplayCoordinator {
        ReplayCoordinator(run: run, engine: engine)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling2X
        view.isUserInteractionEnabled = false
        view.preferredFramesPerSecond = 30
        context.coordinator.attach()
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}

final class ReplayCoordinator: NSObject {
    let scene = SCNScene()
    private let engine: ReplayEngine
    private var points: [TrackPoint] = []
    private var positions: [SIMD3<Double>] = []
    private var motionLog: [MotionPoint] = []
    /// Motion log pre-split per side (sorted by t) so playback lookups are
    /// O(log n) instead of filtering the whole log every frame.
    private var leftLog: [MotionPoint] = []
    private var rightLog: [MotionPoint] = []
    private var skier = SCNNode()
    private var leanLeft = SCNNode()
    private var leanRight = SCNNode()
    private var leftBoot = SkiBootNode(
        color: UIColor(red: 0.29, green: 0.56, blue: 0.85, alpha: 1),
        podOnSide: -1
    )
    private var rightBoot = SkiBootNode(
        color: UIColor(red: 1.00, green: 0.54, blue: 0.16, alpha: 1),
        podOnSide: 1
    )
    private var cameraNode = SCNNode()
    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval = 0

    init(run: Run, engine: ReplayEngine) {
        self.engine = engine

        super.init()

        decode(run)
        if engine.hasTrack { buildScene() }
    }

    deinit {
        displayLink?.invalidate()
    }

    private func decode(_ run: Run) {
        if let data = run.trackData,
           let pts = try? JSONDecoder().decode([TrackPoint].self, from: data),
           pts.count >= 2 {
            points = pts
            positions = ReplayMath.localPositions(pts)
            engine.duration = pts[pts.count - 1].t
            engine.hasTrack = true
        }
        if let data = run.motionLogData,
           let log = try? JSONDecoder().decode([MotionPoint].self, from: data) {
            motionLog = log.sorted { $0.t < $1.t }
            leftLog = motionLog.filter { $0.side == 0 }
            rightLog = motionLog.filter { $0.side == 1 }
        }
    }

    func attach() {
        guard displayLink == nil, engine.hasTrack else { return }
        // Weak-proxy target so the coordinator can deallocate when SwiftUI
        // removes the view (CADisplayLink retains its raw target).
        let proxy = ReplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(ReplayLinkProxy.tick))
        link.preferredFramesPerSecond = 30
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func tick(_ link: CADisplayLink) {
        let dt = lastFrameTime == 0 ? 0 : link.timestamp - lastFrameTime
        lastFrameTime = link.timestamp
        if engine.isPlaying {
            engine.playhead += dt * engine.speed
            if engine.playhead >= engine.duration {
                engine.playhead = engine.duration
                engine.isPlaying = false
            }
        }
        placeSkier(at: engine.playhead)
    }

    // MARK: Scene construction

    private func buildScene() {
        scene.background.contents = UIColor(red: 0.05, green: 0.09, blue: 0.16, alpha: 1)

        // Slope ribbon: the terrain surface under the run.
        let slope = ReplayMath.ribbon(vertices: positions, width: 14, lift: 0)
        addRibbon(slope, color: UIColor(red: 0.88, green: 0.91, blue: 0.96, alpha: 1))

        // Ski track line riding just above the slope.
        let path = ReplayMath.ribbon(vertices: positions, width: 1.6, lift: 0.08)
        addRibbon(path, color: UIColor(red: 0.25, green: 0.55, blue: 0.95, alpha: 1))

        // Skier: two full ski+boot models that lean with the recorded motion.
        skier = SCNNode()
        leanLeft = SCNNode()
        leanLeft.addChildNode(leftBoot)
        leanRight = SCNNode()
        leanRight.addChildNode(rightBoot)
        skier.addChildNode(leanLeft)
        skier.addChildNode(leanRight)
        skier.isHidden = true
        scene.rootNode.addChildNode(skier)

        // Start/end markers.
        if let first = positions.first { addMarker(at: first, color: .systemGreen) }
        if let lastPos = positions.last { addMarker(at: lastPos, color: .systemRed) }

        // Chase camera + lights.
        let camera = SCNCamera()
        camera.fieldOfView = 55
        camera.zFar = 12000
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 700
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 900
        let sunNode = SCNNode()
        sunNode.light = sun
        sunNode.eulerAngles = SCNVector3(x: -1.0, y: 0.6, z: 0)
        scene.rootNode.addChildNode(sunNode)
    }

    private func addRibbon(_ mesh: (vertices: [SIMD3<Double>], indices: [Int32]), color: UIColor) {
        guard !mesh.vertices.isEmpty else { return }
        let scnVerts = mesh.vertices.map {
            SCNVector3(x: Float($0.x), y: Float($0.y), z: Float($0.z))
        }
        let source = SCNGeometrySource(vertices: scnVerts)
        let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.isDoubleSided = true
        geometry.materials = [material]
        scene.rootNode.addChildNode(SCNNode(geometry: geometry))
    }

    private func addMarker(at p: SIMD3<Double>, color: UIColor) {
        let cone = SCNCone(topRadius: 0.0, bottomRadius: 0.5, height: 1.6)
        let m = SCNMaterial()
        m.diffuse.contents = color
        cone.materials = [m]
        let node = SCNNode(geometry: cone)
        node.position = SCNVector3(x: Float(p.x), y: Float(p.y + 0.8), z: Float(p.z))
        scene.rootNode.addChildNode(node)
    }

    // MARK: Playback

    private func placeSkier(at t: Double) {
        guard let hit = ReplayMath.interpolate(points: points, positions: positions, at: t) else { return }
        let pos = hit.position
        skier.isHidden = false
        // SkiBootNode's pivot is at the ankle with the sole ~0.65 m below, so
        // lift the rig so the boot soles ride on the slope surface.
        skier.position = SCNVector3(x: Float(pos.x), y: Float(pos.y + 0.65), z: Float(pos.z))
        skier.simdOrientation = simd_quatf(angle: Float(hit.heading), axis: simd_float3(0, 1, 0))

        if let l = ReplayMath.nearestIn(leftLog, at: t) {
            leftBoot.applyRelative(l.quat, ghost: false)
        } else {
            leftBoot.applyRelative(Self.identityQuat, ghost: false)
        }
        if let r = ReplayMath.nearestIn(rightLog, at: t) {
            rightBoot.applyRelative(r.quat, ghost: false)
        } else {
            rightBoot.applyRelative(Self.identityQuat, ghost: false)
        }

        // Chase camera: behind and above, looking at the skier.
        let back = simd_double3(-sin(hit.heading), 0, -cos(hit.heading))
        let camPos = pos + back * 9.0 + simd_double3(0, 3.5, 0)
        cameraNode.position = SCNVector3(x: Float(camPos.x), y: Float(camPos.y), z: Float(camPos.z))
        cameraNode.look(at: skier.position)
    }

    private static let identityQuat = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
}
