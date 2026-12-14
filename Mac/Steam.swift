import Metal
import SceneKit

final class Steam {
    let node = SCNNode()
    private let material = SCNMaterial()

    var amount: Float = 1 {
        didSet { apply() }
    }

    static let keyDirection = SCNVector3(-0.52, 0.74, 0.43)
    static let rimDirection = SCNVector3(0.47, 0.45, -0.76)

    private static let baseY: Float = 0.0865
    private static let height: Float = 0.56
    private static let halfWidth: Float = 0.24

    init(device: MTLDevice) {
        let box = SCNBox(
            width: CGFloat(Steam.halfWidth * 2), height: CGFloat(Steam.height),
            length: CGFloat(Steam.halfWidth * 2), chamferRadius: 0)
        material.lightingModel = .constant
        material.diffuse.contents = NSColor.white
        material.cullMode = .front
        material.blendMode = .alpha
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = true
        material.shaderModifiers = [.fragment: Steam.shader]
        material.setValue(SCNMaterialProperty(contents: Steam.noiseTexture(device: device) as Any), forKey: "noiseTex")
        box.materials = [material]
        let volume = SCNNode(geometry: box)
        volume.position = SCNVector3(0, CGFloat(Steam.baseY + Steam.height / 2), 0)
        volume.castsShadow = false
        volume.renderingOrder = 100
        node.addChildNode(volume)

        apply()
        update(time: 0)
    }

    func update(time: TimeInterval, spin: Double = 0) {
        material.setValue(NSNumber(value: Float(time.truncatingRemainder(dividingBy: 3600))), forKey: "steamTime")
        material.setValue(NSNumber(value: Float(spin)), forKey: "steamSpin")
    }

    private func apply() {
        material.setValue(NSNumber(value: amount), forKey: "steamAmount")
        node.isHidden = amount <= 0.001
    }

    private static func noiseTexture(device: MTLDevice) -> MTLTexture? {
        let n = 256
        var state: UInt32 = 0x1234_abcd
        var red = [UInt8](repeating: 0, count: n * n)
        for i in 0..<(n * n) {
            state = state &* 1_664_525 &+ 1_013_904_223
            red[i] = UInt8(truncatingIfNeeded: state >> 24)
        }
        var pixels = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let o = (y * n + x) * 4
                pixels[o] = red[y * n + x]
                pixels[o + 1] = red[((y - 17 + n) % n) * n + (x - 37 + n) % n]
            }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: pixels, bytesPerRow: n * 4)
        return texture
    }

    private static let shader = """
    float sn_noise(texture2d<float> t, float3 x) {
        constexpr sampler s(filter::linear, address::repeat);
        float3 p = floor(x);
        float3 f = fract(x);
        f = f * f * (3.0 - 2.0 * f);
        float2 uv = (p.xy + float2(37.0, 17.0) * p.z) + f.xy;
        float2 rg = t.sample(s, (uv + 0.5) / 256.0, level(0.0)).yx;
        return mix(rg.x, rg.y, f.z);
    }

    float steam_density(texture2d<float> t, float3 p, float time, float spin, float detail) {
        float h = p.y;
        float hn = h / \(Steam.height * 100);
        if (h <= 0.0 || hn >= 1.0) { return 0.0; }
        float3 q = p;
        float sway = 1.0 + 7.0 * hn;
        q.x += sway * (sn_noise(t, float3(h * 0.05 - time * 0.11, time * 0.04, 3.7)) - 0.5) * 2.0;
        q.z += sway * (sn_noise(t, float3(7.1, h * 0.05 - time * 0.11, time * 0.04)) - 0.5) * 2.0;
        float r = length(q.xz);
        float radius = mix(10.8, 6.0, smoothstep(0.0, 0.3, hn)) + 13.0 * hn * hn;
        float column = 1.0 - smoothstep(radius * 0.25, radius, r);
        if (column <= 0.0) { return 0.0; }

        float3 a = float3(q.x, h - time * 5.0, q.z);
        float3 w = float3(
            sn_noise(t, a * 0.10 + float3(0.0, time * 0.06, 0.0)),
            sn_noise(t, a * 0.10 + float3(31.4, 0.0, time * 0.06)),
            sn_noise(t, a * 0.10 + float3(time * 0.06, 57.2, 0.0))) - 0.5;
        a += w * (4.0 + 12.0 * hn);
        float n = sn_noise(t, a * 0.15) * 0.5 + sn_noise(t, a * 0.34 + 11.0) * 0.25;
        float norm = 0.75;
        if (detail > 0.5) {
            n += sn_noise(t, a * 0.79 + 23.0) * 0.125 + sn_noise(t, a * 1.83 + 41.0) * 0.0625;
            norm = 0.9375;
        }
        n /= norm;
        float ridge = 1.0 - abs(2.0 * n - 1.0);
        float strands = sn_noise(t, a * 0.21 + float3(5.0, time * 0.05, 9.0));
        float wisp = pow(ridge, 9.0) * smoothstep(0.3, 0.7, strands);
        float puff = smoothstep(0.5, 0.8, n) * 0.5;
        float body = wisp * 1.5 + puff * 0.12;

        float2 o = float2(p.x * cos(spin) - p.z * sin(spin), p.x * sin(spin) + p.z * cos(spin));
        float openings = (0.5 + 0.5 * cos(o.x * 1.69816)) * (0.5 + 0.5 * cos(o.y * 1.69816));
        float source = mix(openings * 2.6, 1.0, smoothstep(0.0, 5.0, h));
        float fade = smoothstep(0.0, 1.2, h) * (1.0 - smoothstep(0.45, 1.0, hn)) * exp(-hn * 1.1);
        return body * column * source * fade;
    }

    #pragma arguments
    texture2d<float> noiseTex;
    float steamTime;
    float steamAmount;
    float steamSpin;

    #pragma transparent
    #pragma body

    float3 ro = scn_frame.inverseViewTransform[3].xyz;
    float3 rd = normalize((scn_frame.inverseViewTransform * float4(_surface.position, 0.0)).xyz);
    float3 bmin = float3(-\(Steam.halfWidth), \(Steam.baseY), -\(Steam.halfWidth));
    float3 bmax = float3(\(Steam.halfWidth), \(Steam.baseY + Steam.height), \(Steam.halfWidth));
    float3 inv = 1.0 / rd;
    float3 ta = (bmin - ro) * inv;
    float3 tb = (bmax - ro) * inv;
    float3 tlo = min(ta, tb);
    float3 thi = max(ta, tb);
    float tn = max(max(max(tlo.x, tlo.y), tlo.z), 0.0);
    float tf = min(min(thi.x, thi.y), thi.z);
    float3 col = float3(0.0);
    float trans = 1.0;
    if (tf > tn) {
        const int steps = 48;
        float dt = (tf - tn) / float(steps);
        float2 px = in.fragmentPosition.xy + 5.588238 * floor(steamTime * 60.0);
        float jitter = fract(sin(dot(px, float2(12.9898, 78.233))) * 43758.5453);
        float t = tn + dt * jitter;
        float3 L = normalize(float3(-0.52, 0.74, 0.43));
        float3 R = normalize(float3(0.47, 0.45, -0.76));
        float ck = dot(rd, L);
        float cr = dot(rd, R);
        float phaseK = 0.55 + 0.45 * (0.1975 / pow(1.49 - 1.4 * ck, 1.5));
        float phaseR = 0.35 + 0.65 * (0.1975 / pow(1.49 - 1.4 * cr, 1.5));
        float3 keyColor = float3(1.0, 0.90, 0.76) * 1.25 * phaseK;
        float3 rimColor = float3(0.72, 0.84, 1.0) * 0.6 * phaseR;
        float3 ambient = float3(0.16, 0.17, 0.21);
        for (int i = 0; i < steps; i++) {
            float3 p = (ro + rd * t - float3(0.0, \(Steam.baseY), 0.0)) * 100.0;
            float d = steam_density(noiseTex, p, steamTime, steamSpin, 1.0) * steamAmount;
            if (d > 0.003) {
                float dk = steam_density(noiseTex, p + L * 1.4, steamTime, steamSpin, 0.0)
                    + steam_density(noiseTex, p + L * 4.0, steamTime, steamSpin, 0.0) * 1.6;
                float dr = steam_density(noiseTex, p + R * 2.2, steamTime, steamSpin, 0.0);
                float shadowK = exp(-dk * steamAmount * 1.5);
                float shadowR = exp(-dr * steamAmount * 2.0);
                float powder = 1.0 - exp(-d * 6.0);
                float3 c = ambient + keyColor * shadowK * (0.55 + 0.45 * powder) + rimColor * shadowR;
                float a = 1.0 - exp(-d * dt * 100.0 * 0.22);
                col += trans * a * c;
                trans *= 1.0 - a;
                if (trans < 0.03) { break; }
            }
            t += dt;
        }
    }
    _output.color = float4(col, 1.0 - trans);
    """
}
