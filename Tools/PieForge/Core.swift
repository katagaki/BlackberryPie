import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

typealias V3 = SIMD3<Float>
typealias V2 = SIMD2<Float>
let PI = Float.pi

@inline(__always) func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func mix(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
@inline(__always) func mix(_ a: V2, _ b: V2, _ t: Float) -> V2 { a + (b - a) * t }
@inline(__always) func clamp01(_ x: Float) -> Float { min(max(x, 0), 1) }
@inline(__always) func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = clamp01((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}

@inline(__always) func hashU(_ x: Int32, _ y: Int32, _ z: Int32) -> UInt32 {
    var h = UInt32(bitPattern: x) &* 0x8da6_b343
    h ^= UInt32(bitPattern: y) &* 0xd816_3841
    h ^= UInt32(bitPattern: z) &* 0xcb1a_b31f
    h ^= h >> 13
    h = h &* 0x5bd1_e995
    h ^= h >> 15
    h = h &* 0x2c1b_3c6d
    h ^= h >> 12
    return h
}

@inline(__always) func hash01(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
    Float(hashU(x, y, z) & 0xffffff) * (1.0 / 16_777_215.0)
}

func vnoise(_ p: V3) -> Float {
    let f0 = p.rounded(.down)
    let x = Int32(f0.x), y = Int32(f0.y), z = Int32(f0.z)
    var f = p - f0
    f = f * f * (V3(repeating: 3) - 2 * f)
    let a = mix(hash01(x, y, z), hash01(x + 1, y, z), f.x)
    let b = mix(hash01(x, y + 1, z), hash01(x + 1, y + 1, z), f.x)
    let c = mix(hash01(x, y, z + 1), hash01(x + 1, y, z + 1), f.x)
    let d = mix(hash01(x, y + 1, z + 1), hash01(x + 1, y + 1, z + 1), f.x)
    return mix(mix(a, b, f.y), mix(c, d, f.y), f.z)
}

func fbm(_ p: V3, _ octaves: Int) -> Float {
    var amp: Float = 0.5, sum: Float = 0, norm: Float = 0
    var q = p
    for _ in 0..<octaves {
        sum += amp * vnoise(q)
        norm += amp
        amp *= 0.5
        q = q * 2.03 + V3(17.1, 9.2, 5.7)
    }
    return sum / norm
}

func worley(_ p: V3) -> (dist: Float, id: Float) {
    let f0 = p.rounded(.down)
    let bx = Int32(f0.x), by = Int32(f0.y), bz = Int32(f0.z)
    var best: Float = 9
    var bestID: Float = 0
    for dz in Int32(-1)...1 {
        for dy in Int32(-1)...1 {
            for dx in Int32(-1)...1 {
                let cx = bx + dx, cy = by + dy, cz = bz + dz
                let o = V3(hash01(cx, cy, cz), hash01(cy, cz, cx &+ 31), hash01(cz, cx, cy &+ 57))
                let d = simd_length_squared(V3(Float(cx), Float(cy), Float(cz)) + o - p)
                if d < best {
                    best = d
                    bestID = hash01(cx &+ 11, cy &+ 5, cz &+ 3)
                }
            }
        }
    }
    return (best.squareRoot(), bestID)
}

func worley2(_ p: V3) -> (f1: Float, f2: Float, id: Float) {
    let f0 = p.rounded(.down)
    let bx = Int32(f0.x), by = Int32(f0.y), bz = Int32(f0.z)
    var best: Float = 9, second: Float = 9
    var bestID: Float = 0
    for dz in Int32(-1)...1 {
        for dy in Int32(-1)...1 {
            for dx in Int32(-1)...1 {
                let cx = bx + dx, cy = by + dy, cz = bz + dz
                let o = V3(hash01(cx, cy, cz), hash01(cy, cz, cx &+ 31), hash01(cz, cx, cy &+ 57))
                let d = simd_length_squared(V3(Float(cx), Float(cy), Float(cz)) + o - p)
                if d < best {
                    second = best
                    best = d
                    bestID = hash01(cx &+ 11, cy &+ 5, cz &+ 3)
                } else if d < second {
                    second = d
                }
            }
        }
    }
    return (best.squareRoot(), second.squareRoot(), bestID)
}

struct RNG {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678 }
    mutating func next() -> Float {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z & 0xffffff) / 16_777_216.0
    }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
}

struct Sample {
    var color: V3
    var rough: Float
    var height: Float
    var ao: Float = 1
}

func ramp(_ t: Float, _ stops: [(Float, V3)]) -> V3 {
    if t <= stops[0].0 { return stops[0].1 }
    for i in 1..<stops.count where t <= stops[i].0 {
        let k = (t - stops[i - 1].0) / (stops[i].0 - stops[i - 1].0)
        return mix(stops[i - 1].1, stops[i].1, k)
    }
    return stops[stops.count - 1].1
}

struct Rect {
    var x: Int, y: Int, w: Int, h: Int
    var size: Int
    func map(_ a: Float, _ b: Float) -> V2 {
        V2((Float(x) + a * Float(w)) / Float(size), (Float(y) + b * Float(h)) / Float(size))
    }
}

func linspace(_ n: Int) -> [Float] { (0...n).map { Float($0) / Float(n) } }

struct Mesh {
    var name: String
    var material: String
    var group = "Pie"
    var pos: [V3] = []
    var nrm: [V3] = []
    var uv: [V2] = []
    var idx: [UInt32] = []

    init(_ name: String, material: String) {
        self.name = name
        self.material = material
    }

    mutating func addGrid(
        us: [Float], vs: [Float], wrapU: Bool, flip: Bool = false,
        fallbackNormal: V3 = V3(0, 1, 0), rect: Rect,
        uvMap: ((Float, Float, V3) -> (Float, Float))? = nil,
        _ surface: (Float, Float) -> V3
    ) {
        let nu = us.count, nv = vs.count
        var grid = [V3](repeating: .zero, count: nu * nv)
        for j in 0..<nv {
            for i in 0..<nu { grid[j * nu + i] = surface(us[i], vs[j]) }
        }
        let base = UInt32(pos.count)
        for j in 0..<nv {
            for i in 0..<nu {
                var i0 = i - 1, i1 = i + 1
                if wrapU {
                    if i0 < 0 { i0 = nu - 2 }
                    if i1 > nu - 1 { i1 = 1 }
                } else {
                    i0 = max(i0, 0)
                    i1 = min(i1, nu - 1)
                }
                let j0 = max(j - 1, 0), j1 = min(j + 1, nv - 1)
                let du = grid[j * nu + i1] - grid[j * nu + i0]
                let dv = grid[j1 * nu + i] - grid[j0 * nu + i]
                var n = simd_cross(du, dv)
                let len = simd_length(n)
                n = len > 1e-9 ? n / len : fallbackNormal
                if flip { n = -n }
                let p = grid[j * nu + i]
                pos.append(p)
                nrm.append(n)
                if let uvMap {
                    let (a, b) = uvMap(us[i], vs[j], p)
                    uv.append(rect.map(a, b))
                } else {
                    uv.append(rect.map(us[i], vs[j]))
                }
            }
        }
        for j in 0..<(nv - 1) {
            for i in 0..<(nu - 1) {
                let a = base + UInt32(j * nu + i), b = a + 1
                let c = a + UInt32(nu) + 1, d = a + UInt32(nu)
                if simd_length_squared(grid[j * nu + i] - grid[(j + 1) * nu + i + 1]) < 1e-14 { continue }
                if flip {
                    idx += [a, c, b, a, d, c]
                } else {
                    idx += [a, b, c, a, c, d]
                }
            }
        }
    }
}

final class Atlas {
    let size: Int
    let albedo: UnsafeMutablePointer<UInt8>
    let rough: UnsafeMutablePointer<UInt8>
    let occlusion: UnsafeMutablePointer<UInt8>
    let normal: UnsafeMutablePointer<UInt8>
    let height: UnsafeMutablePointer<Float>

    init(size: Int, fill: V3) {
        self.size = size
        let n = size * size
        albedo = .allocate(capacity: n * 4)
        rough = .allocate(capacity: n)
        occlusion = .allocate(capacity: n)
        normal = .allocate(capacity: n * 4)
        height = .allocate(capacity: n)
        for i in 0..<n {
            albedo[i * 4] = UInt8(fill.x * 255)
            albedo[i * 4 + 1] = UInt8(fill.y * 255)
            albedo[i * 4 + 2] = UInt8(fill.z * 255)
            albedo[i * 4 + 3] = 255
            rough[i] = 150
            occlusion[i] = 255
            normal[i * 4] = 128
            normal[i * 4 + 1] = 128
            normal[i * 4 + 2] = 255
            normal[i * 4 + 3] = 255
            height[i] = 0
        }
    }

    func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Rect { Rect(x: x, y: y, w: w, h: h, size: size) }

    func bake(_ r: Rect, metric: (Float, Float), wrapU: Bool = false, margin: Int = 8, _ shade: @escaping (Float, Float) -> Sample) {
        let x0 = max(0, r.x - margin), x1 = min(size, r.x + r.w + margin)
        let y0 = max(0, r.y - margin), y1 = min(size, r.y + r.h + margin)
        let size = self.size
        let albedo = self.albedo, rough = self.rough, height = self.height, normal = self.normal, occlusion = self.occlusion
        DispatchQueue.concurrentPerform(iterations: y1 - y0) { row in
            let py = y0 + row
            let b = clamp01((Float(py - r.y) + 0.5) / Float(r.h))
            for px in x0..<x1 {
                var a = (Float(px - r.x) + 0.5) / Float(r.w)
                if wrapU { a -= a.rounded(.down) } else { a = clamp01(a) }
                let s = shade(a, b)
                let o = py * size + px
                albedo[o * 4] = UInt8(clamp01(s.color.x) * 255)
                albedo[o * 4 + 1] = UInt8(clamp01(s.color.y) * 255)
                albedo[o * 4 + 2] = UInt8(clamp01(s.color.z) * 255)
                rough[o] = UInt8(clamp01(s.rough) * 255)
                occlusion[o] = UInt8(clamp01(s.ao) * 255)
                height[o] = s.height
            }
        }
        let tu = metric.0 / Float(r.w), tv = metric.1 / Float(r.h)
        DispatchQueue.concurrentPerform(iterations: y1 - y0) { row in
            let py = y0 + row
            let pyA = max(py - 1, y0), pyB = min(py + 1, y1 - 1)
            for px in x0..<x1 {
                let pxA = max(px - 1, x0), pxB = min(px + 1, x1 - 1)
                let dhu = (height[py * size + pxB] - height[py * size + pxA]) / (Float(pxB - pxA) * tu)
                let dhv = (height[pyB * size + px] - height[pyA * size + px]) / (Float(max(pyB - pyA, 1)) * tv)
                let n = simd_normalize(V3(-dhu, -dhv, 1))
                let o = (py * size + px) * 4
                normal[o] = UInt8(clamp01(n.x * 0.5 + 0.5) * 255)
                normal[o + 1] = UInt8(clamp01(n.y * 0.5 + 0.5) * 255)
                normal[o + 2] = UInt8(clamp01(n.z * 0.5 + 0.5) * 255)
            }
        }
    }

    func write(_ dir: URL, _ prefix: String, quality: Double) throws {
        try writeImage(rgba: albedo, width: size, height: size, to: dir.appendingPathComponent("\(prefix)_albedo.jpg"), quality: quality)
        try writeImage(rgba: normal, width: size, height: size, to: dir.appendingPathComponent("\(prefix)_normal.jpg"), quality: max(quality, 0.9))
        try writeImage(gray: rough, width: size, height: size, to: dir.appendingPathComponent("\(prefix)_roughness.jpg"), quality: quality)
        try writeImage(gray: occlusion, width: size, height: size, to: dir.appendingPathComponent("\(prefix)_occlusion.jpg"), quality: quality)
    }
}

struct ForgeError: Error { let message: String }

func writeImage(rgba: UnsafeMutablePointer<UInt8>, width: Int, height: Int, to url: URL, quality: Double) throws {
    let flipped = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height * 4)
    defer { flipped.deallocate() }
    for y in 0..<height {
        memcpy(flipped + y * width * 4, rgba + (height - 1 - y) * width * 4, width * 4)
    }
    guard let ctx = CGContext(
        data: flipped, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
        let image = ctx.makeImage()
    else { throw ForgeError(message: "context") }
    try save(image, url, quality)
}

func writeImage(gray: UnsafeMutablePointer<UInt8>, width: Int, height: Int, to url: URL, quality: Double) throws {
    let flipped = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height)
    defer { flipped.deallocate() }
    for y in 0..<height {
        memcpy(flipped + y * width, gray + (height - 1 - y) * width, width)
    }
    guard let ctx = CGContext(
        data: flipped, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
        let image = ctx.makeImage()
    else { throw ForgeError(message: "context") }
    try save(image, url, quality)
}

func save(_ image: CGImage, _ url: URL, _ quality: Double) throws {
    let type = url.pathExtension == "png" ? UTType.png : UTType.jpeg
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        throw ForgeError(message: "destination")
    }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    if !CGImageDestinationFinalize(dest) { throw ForgeError(message: "finalize \(url.lastPathComponent)") }
}
