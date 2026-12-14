import Metal
import SceneKit

final class PieScene {
    private(set) var target: SCNVector3
    let home: (azimuth: Double, elevation: Double, distance: Double)
    let modelURL: URL
    let show: SliceShow?

    let scene = SCNScene()
    let cameraNode = SCNNode()
    let steam: Steam
    let pieNode = SCNNode()
    private var jamMaterial: SCNMaterial?

    init(modelURL: URL, device: MTLDevice, show files: (json: URL, tracks: URL)? = nil) throws {
        self.modelURL = modelURL
        let wide = files != nil
        target = wide ? SCNVector3(0.14, 0.075, 0.02) : SCNVector3(0, 0.115, 0)
        home = wide ? (12, 26, 1.02) : (32, 18, 1.0)
        let source = try SCNScene(url: modelURL, options: nil)
        let pie = pieNode
        pie.name = "Pie"
        for child in source.rootNode.childNodes { pie.addChildNode(child) }
        scene.rootNode.addChildNode(pie)
        pie.enumerateHierarchy { node, _ in
            node.castsShadow = true
            for material in node.geometry?.materials ?? [] {
                for property in [material.diffuse, material.normal, material.roughness] {
                    property.mipFilter = .linear
                    property.maxAnisotropy = 8
                }
            }
        }

        if let filling = pie.childNode(withName: "Filling", recursively: true),
            let material = filling.geometry?.firstMaterial?.copy() as? SCNMaterial {
            material.shaderModifiers = [.surface: PieScene.simmer]
            material.setValue(NSNumber(value: Float(0)), forKey: "simmerTime")
            filling.geometry?.materials = [material]
            pie.childNode(withName: "SliceFilling", recursively: true)?.geometry?.materials = [material]
            jamMaterial = material
        }
        show = try files.map { try SliceShow(json: $0.json, tracks: $0.tracks, root: pie) }

        steam = Steam(device: device)
        scene.rootNode.addChildNode(steam.node)

        scene.background.contents = NSColor(srgbRed: 0.02, green: 0.018, blue: 0.024, alpha: 1)
        scene.lightingEnvironment.contents = Studio.environment()
        scene.lightingEnvironment.intensity = 0.5

        let table = SCNPlane(width: 30, height: 30)
        let tableMaterial = SCNMaterial()
        tableMaterial.lightingModel = .physicallyBased
        tableMaterial.diffuse.contents = NSColor(srgbRed: 0.03, green: 0.027, blue: 0.03, alpha: 1)
        tableMaterial.roughness.contents = 0.7
        tableMaterial.shaderModifiers = [
            .fragment: """
            #pragma body
            float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
            float k = smoothstep(0.2, 0.8, length(wp.xz));
            _output.color.rgb = mix(_output.color.rgb, float3(0.00155, 0.00139, 0.00186), k);
            float grain = fract(52.9829189 * fract(dot(in.fragmentPosition.xy, float2(0.06711056, 0.00583715)))) - 0.5;
            _output.color.rgb += grain * 0.0006 * (1.0 - k);
            """
        ]
        table.materials = [tableMaterial]
        let tableNode = SCNNode(geometry: table)
        tableNode.eulerAngles.x = -.pi / 2
        tableNode.position.y = -0.0005
        tableNode.castsShadow = false
        scene.rootNode.addChildNode(tableNode)

        func addLight(_ intensity: CGFloat, _ temperature: CGFloat, from position: SCNVector3, softness: CGFloat, map: CGFloat) {
            let light = SCNLight()
            light.type = .directional
            light.intensity = intensity
            light.temperature = temperature
            light.castsShadow = true
            light.shadowMode = .forward
            light.shadowMapSize = CGSize(width: map, height: map)
            light.shadowSampleCount = 32
            light.shadowRadius = softness
            light.shadowBias = 1.2
            light.shadowColor = NSColor(white: 0, alpha: 0.92)
            light.automaticallyAdjustsShadowProjection = false
            light.orthographicScale = wide ? 0.52 : 0.3
            light.zNear = 0.2
            light.zFar = 2.4
            let node = SCNNode()
            node.light = light
            let center = wide ? SCNVector3(0.12, 0.04, 0.02) : SCNVector3(0, 0.04, 0)
            node.position = SCNVector3(center.x + position.x, position.y, center.z + position.z)
            node.look(at: center)
            scene.rootNode.addChildNode(node)
        }
        addLight(1250, 4900, from: Steam.keyDirection, softness: 7, map: 4096)
        addLight(420, 7600, from: Steam.rimDirection, softness: 12, map: 2048)
        addLight(110, 2900, from: SCNVector3(-0.75, 0.22, -0.6), softness: 16, map: 1024)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.02
        camera.zFar = 20
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = -0.15
        camera.bloomIntensity = 0.35
        camera.bloomThreshold = 0.85
        camera.bloomBlurRadius = 10
        camera.screenSpaceAmbientOcclusionIntensity = 1.1
        camera.screenSpaceAmbientOcclusionRadius = 0.006
        camera.screenSpaceAmbientOcclusionBias = 0.002
        camera.screenSpaceAmbientOcclusionDepthThreshold = 0.02
        camera.contrast = 0.08
        camera.vignettingIntensity = 0.5
        camera.vignettingPower = 1.2
        camera.saturation = 1.08
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        placeCamera(azimuth: home.azimuth, elevation: home.elevation, distance: home.distance)
    }

    func update(time: TimeInterval, spin: Double) {
        jamMaterial?.setValue(NSNumber(value: Float(time.truncatingRemainder(dividingBy: 3600))), forKey: "simmerTime")
        steam.update(time: time, spin: spin)
    }

    private static let simmer = """
    #pragma arguments
    float simmerTime;

    #pragma body
    float2 g = _surface.diffuseTexcoord * 21.37;
    float2 cell = floor(g / 0.9);
    float2 f = g / 0.9 - cell;
    float h1 = fract(sin(dot(cell, float2(127.1, 311.7))) * 43758.5453);
    float h2 = fract(sin(dot(cell, float2(269.5, 183.3))) * 43758.5453);
    float phase = fract(simmerTime * (0.22 + 0.3 * h2) + h1 * 7.0);
    float2 d = f - float2(0.3 + 0.4 * h1, 0.3 + 0.4 * h2);
    float r = length(d);
    float swell = smoothstep(0.0, 0.6, phase) * (1.0 - smoothstep(0.72, 0.8, phase)) * step(0.4, h1);
    float rad = 0.08 + 0.24 * phase;
    float2 slope = (r > 0.0001 ? d / r : float2(0.0)) * swell * smoothstep(rad * 1.15, rad * 0.7, r) * smoothstep(0.0, rad * 0.7, r) * 1.8;
    slope += 0.07 * float2(sin(g.y * 3.1 + simmerTime * 1.7), cos(g.x * 2.7 - simmerTime * 1.3));
    _surface.normal = normalize(_surface.normal + _surface.tangent * slope.x + _surface.bitangent * slope.y);
    """

    func retarget(_ point: SCNVector3) { target = point }

    func placeCamera(azimuth: Double, elevation: Double, distance: Double) {
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        let t = target
        cameraNode.position = SCNVector3(
            Double(t.x) + distance * cos(e) * sin(a),
            Double(t.y) + distance * sin(e),
            Double(t.z) + distance * cos(e) * cos(a))
        cameraNode.look(at: t)
    }
}
