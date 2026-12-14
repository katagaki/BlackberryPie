import SceneKit
import simd

private typealias F3 = SIMD3<Float>

private struct Rand {
    var state: UInt64 = 0x2545_F491_4F6C_DD1D
    mutating func next() -> Float {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Float(state & 0xffffff) / 16_777_216
    }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
    mutating func pick(_ n: Int) -> Int { min(Int(next() * Float(n)), n - 1) }
}

private func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

private struct MeshBuilder {
    var vertices: [Float] = []
    var indices: [UInt32] = []
    var count: UInt32 { UInt32(vertices.count / 9) }

    mutating func add(_ p: F3, _ n: F3, _ c: F3) {
        vertices += [p.x, p.y, p.z, n.x, n.y, n.z, c.x, c.y, c.z]
    }

    mutating func tube(_ points: [F3], _ radii: [Float], color: F3) {
        let sides = 7
        let base = count
        var side = F3(1, 0, 0)
        for i in 0..<points.count {
            let tangent = simd_normalize(points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)] + F3(0, 1e-7, 0))
            var u = side - tangent * simd_dot(side, tangent)
            if simd_length(u) < 0.05 { u = simd_cross(tangent, F3(0, 0, 1)) }
            u = simd_normalize(u)
            side = u
            let v = simd_cross(tangent, u)
            for s in 0..<sides {
                let a = 2 * Float.pi * Float(s) / Float(sides)
                let n = u * cos(a) + v * sin(a)
                add(points[i] + n * radii[i], n, color)
            }
        }
        for i in 0..<UInt32(points.count - 1) {
            for s in 0..<UInt32(sides) {
                let a = base + i * UInt32(sides) + s, b = base + i * UInt32(sides) + (s + 1) % UInt32(sides)
                let c = a + UInt32(sides), d = b + UInt32(sides)
                indices += [a, b, c, b, d, c]
            }
        }
    }

    mutating func blob(_ center: F3, radius: Float, along: F3, stretch: Float, color: F3) {
        let rings = 5, segs = 8
        let axis = simd_length(along) > 1e-5 ? simd_normalize(along) : F3(0, 1, 0)
        let helper: F3 = abs(axis.y) < 0.9 ? F3(0, 1, 0) : F3(1, 0, 0)
        let u = simd_normalize(simd_cross(helper, axis)), v = simd_cross(axis, u)
        let wide = radius / stretch.squareRoot(), long = radius * stretch
        let base = count
        for j in 0...rings {
            let a = Float.pi * Float(j) / Float(rings)
            for i in 0..<segs {
                let b = 2 * Float.pi * Float(i) / Float(segs)
                let l = F3(sin(a) * cos(b), cos(a), sin(a) * sin(b))
                add(center + (u * l.x + v * l.z) * wide + axis * (l.y * long), simd_normalize(u * l.x + v * l.z + axis * (l.y / stretch)), color)
            }
        }
        for j in 0..<UInt32(rings) {
            for i in 0..<UInt32(segs) {
                let a = base + j * UInt32(segs) + i, b = base + j * UInt32(segs) + (i + 1) % UInt32(segs)
                let c = a + UInt32(segs), d = b + UInt32(segs)
                indices += [a, c, b, b, c, d]
            }
        }
    }

    func geometry(_ material: SCNMaterial) -> SCNGeometry? {
        if indices.isEmpty { return nil }
        let data = vertices.withUnsafeBufferPointer { Data(buffer: $0) }
        let n = vertices.count / 9
        func source(_ semantic: SCNGeometrySource.Semantic, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(
                data: data, semantic: semantic, vectorCount: n, usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: 4, dataOffset: offset, dataStride: 36)
        }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [source(.vertex, 0), source(.normal, 12), source(.color, 24)], elements: [element])
        geometry.materials = [material]
        return geometry
    }
}

final class SliceShow {
    private struct Info: Decodable {
        struct Grid: Decodable {
            let nx: Int, nz: Int
            let x0: Float, z0: Float, cell: Float
        }
        struct Strand: Decodable {
            let p: [Float]
            let wall: Int
            let r: Float
            let snap: Float
        }
        struct Drip: Decodable {
            let p: [Float]
            let delay: Float
            let r: Float
        }
        let fps: Int, frames: Int
        let duration: Float
        let groups: [String]
        let grid: Grid
        let times: [String: Float]
        let angles: [Float]
        let knifeTip: [Float]
        let contacts: [[[Float]]]
        let strands: [Strand]
        let drips: [Drip]
    }

    private struct Crumb {
        var p: F3, v: F3
        var axis: F3, angle: Float, spin: Float
        var size: F3, color: F3
        var state = 0
        var local = F3.zero
    }

    private struct Drop {
        var p: F3, v: F3
        var radius: Float
    }

    private struct Splat {
        var center: F3
        var ring: [F3]
        var height: Float
        var born: Float
    }

    private struct Strand {
        let anchor: F3
        let hidden: F3
        let radius: Float
        let snap: Float
        var broken = false
        var breakTime: Float = 0
        var breakLength: Float = 0
        var breakDir = F3(0, 1, 0)
    }

    private struct Pendant {
        let anchor: F3
        let start: Float
        let radius: Float
        var released = 0
    }

    let duration: Float
    private let info: Info
    private let floats: [Float]
    private let trackNodes: [SCNNode?]
    private let heightBase: Int
    private let crumbNode = SCNNode()
    private let jamNode = SCNNode()
    private let crumbMaterial = SCNMaterial()
    private let jamMaterial = SCNMaterial()
    private let jamColor = F3(1, 1, 1)
    private var rand = Rand()
    private var time: Float = -1
    private var crumbs: [Crumb] = []
    private var drops: [Drop] = []
    private var splats: [Splat] = []
    private var strands: [Strand] = []
    private var pendants: [Pendant] = []
    private var emitDebt: Float = 0
    private var tipDrips = 0

    init(json: URL, tracks: URL, root: SCNNode) throws {
        info = try JSONDecoder().decode(Info.self, from: Data(contentsOf: json))
        let data = try Data(contentsOf: tracks)
        floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        duration = info.duration
        heightBase = info.groups.count * info.frames * 12
        root.enumerateHierarchy { node, _ in node.removeAllAnimations() }
        trackNodes = info.groups.map { root.childNode(withName: $0, recursively: true) }

        crumbMaterial.lightingModel = .physicallyBased
        crumbMaterial.diffuse.contents = NSColor.white
        crumbMaterial.roughness.contents = 0.8
        jamMaterial.lightingModel = .physicallyBased
        jamMaterial.diffuse.contents = NSColor(srgbRed: 0.36, green: 0.03, blue: 0.13, alpha: 1)
        jamMaterial.roughness.contents = 0.1
        jamMaterial.clearCoat.contents = 1.0
        jamMaterial.clearCoatRoughness.contents = 0.03
        for node in [crumbNode, jamNode] {
            node.castsShadow = true
            root.addChildNode(node)
        }
        reset()
        update(time: 0, delta: 0)
    }

    func reset() {
        rand = Rand()
        time = -1
        crumbs = []
        drops = []
        splats = []
        emitDebt = 0
        tipDrips = 0
        strands = info.strands.map {
            let out = wallNormal($0.wall)
            let p = F3($0.p[0], $0.p[1], $0.p[2])
            return Strand(anchor: p + out * 0.002, hidden: p + out * 0.002, radius: $0.r, snap: $0.snap)
        }
        pendants = info.drips.map { Pendant(anchor: F3($0.p[0], $0.p[1], $0.p[2]), start: at("lift") + $0.delay, radius: $0.r) }
    }

    private func at(_ key: String) -> Float { info.times[key] ?? 0 }

    private func radial(_ k: Int) -> F3 {
        let a = info.angles[k] * .pi / 180
        return F3(cos(a), 0, sin(a))
    }

    private func wallNormal(_ k: Int) -> F3 {
        let a = info.angles[k] * .pi / 180
        return F3(-sin(a), 0, cos(a)) * (k == 0 ? 1 : -1)
    }

    private func matrix(_ group: Int, _ t: Float) -> simd_float4x4 {
        let x = min(max(t, 0), duration) * Float(info.fps)
        let i = min(Int(x), info.frames - 2)
        let k = x - Float(i)
        let a = (group * info.frames + i) * 12
        func v(_ o: Int) -> Float { floats[a + o] + (floats[a + 12 + o] - floats[a + o]) * k }
        return simd_float4x4(
            SIMD4(v(0), v(1), v(2), 0), SIMD4(v(3), v(4), v(5), 0), SIMD4(v(6), v(7), v(8), 0), SIMD4(v(9), v(10), v(11), 1))
    }

    private func ground(_ x: Float, _ z: Float, before: Bool) -> Float {
        let g = info.grid
        let fx = (x - g.x0) / g.cell - 0.5, fz = (z - g.z0) / g.cell - 0.5
        guard fx >= 0, fz >= 0, fx < Float(g.nx - 1), fz < Float(g.nz - 1) else { return 0 }
        let i = Int(fx), j = Int(fz)
        let kx = fx - Float(i), kz = fz - Float(j)
        let base = heightBase + (before ? 0 : g.nx * g.nz) + j * g.nx + i
        let a = floats[base] + (floats[base + 1] - floats[base]) * kx
        let b = floats[base + g.nx] + (floats[base + g.nx + 1] - floats[base + g.nx]) * kx
        return a + (b - a) * kz
    }

    private func onSlice(_ p: F3) -> Bool {
        simd_dot(p, wallNormal(0)) > 0 && simd_dot(p, wallNormal(1)) > 0 && simd_length(F3(p.x, 0, p.z)) < 0.128
    }

    private func apply(_ m: simd_float4x4, _ p: F3) -> F3 { simd_make_float3(m * SIMD4(p.x, p.y, p.z, 1)) }

    func update(time t: Float, delta: Float) {
        if t < time { reset() }
        let dt = min(max(delta, 0), 1.0 / 30)
        time = t
        for (k, node) in trackNodes.enumerated() { node?.simdTransform = matrix(k, t) }
        let slice = matrix(0, t), earlier = matrix(0, t - 1.0 / 60)
        let knife = matrix(1, t)
        if dt > 0 {
            emit(t, dt, knife)
            stepCrumbs(t, dt, slice)
            stepStrands(t, slice, earlier)
            stepPendants(t, slice, earlier)
            stepDrops(t, dt)
        }
        rebuild(t, slice, earlier)
    }

    private func spawnCrumb(_ p: F3, _ v: F3, big: Float = 1) {
        if crumbs.count > 900 { return }
        let palette: [F3] = [F3(0.62, 0.40, 0.17), F3(0.50, 0.29, 0.11), F3(0.72, 0.54, 0.29), F3(0.36, 0.19, 0.07), F3(0.66, 0.45, 0.2)]
        let sugar = rand.next() < 0.1
        let s = (sugar ? rand.range(0.0003, 0.0006) : rand.range(0.0004, 0.0012) * (rand.next() < 0.1 ? 2 : 1)) * big
        let axis = simd_normalize(F3(rand.range(-1, 1), rand.range(-1, 1), rand.range(-1, 1)) + F3(0.01, 0, 0))
        crumbs.append(Crumb(
            p: p, v: v, axis: axis, angle: rand.range(0, 6), spin: rand.range(-30, 30),
            size: F3(s * rand.range(0.7, 1.4), s * rand.range(0.25, 0.7), s * rand.range(0.7, 1.4)),
            color: sugar ? F3(0.9, 0.89, 0.85) : palette[rand.pick(palette.count)] * rand.range(0.8, 1.1)))
    }

    private func emit(_ t: Float, _ dt: Float, _ knife: simd_float4x4) {
        let origin = simd_make_float3(knife.columns.3), edge = simd_make_float3(knife.columns.0)
        for k in 0..<2 {
            let start = at(k == 0 ? "cut1" : "cut2")
            let u = (t - start) / at("saw")
            guard u > 0.05, u < 1.2, !info.contacts[k].isEmpty else { continue }
            let d = radial(k)
            let stroke = cos(2 * Float.pi * 3.5 * u)
            emitDebt += dt * 170 * (0.35 + 0.65 * abs(stroke)) * smooth(1.2, 0.95, u)
            while emitDebt >= 1 {
                emitDebt -= 1
                let c = info.contacts[k][rand.pick(info.contacts[k].count)]
                let p = F3(c[0], c[1], c[2])
                let along = simd_dot(edge, d)
                guard abs(along) > 0.05 else { continue }
                let s = (simd_dot(p, d) - simd_dot(origin, d)) / along
                let blade = origin.y + edge.y * s
                guard s > -0.01, s < 0.172, blade < p.y + 0.003, blade > p.y - 0.02 else { continue }
                let n = wallNormal(k) * (rand.next() < 0.5 ? 1 : -1)
                let v = d * (stroke < 0 ? 1 : -1) * rand.range(0.05, 0.4) + n * rand.range(0.03, 0.3) + F3(0, rand.range(0.2, 0.85), 0)
                spawnCrumb(p + F3(0, 0.001, 0), v)
            }
            let draw = start + at("draw")
            if tipDrips < (k + 1) * 3, t > draw + 0.12 + 0.11 * Float(tipDrips - k * 3) {
                tipDrips += 1
                let tip = apply(knife, F3(info.knifeTip[0], info.knifeTip[1] - 0.004, info.knifeTip[2]))
                drops.append(Drop(p: tip, v: F3(rand.range(-0.05, 0.05), -0.05, rand.range(-0.05, 0.05)), radius: rand.range(0.0014, 0.0022)))
            }
        }
        let pry = t - at("scoop")
        if pry > 0.3, pry < 2.4, rand.next() < dt * 55 {
            let k = rand.pick(2)
            let c = info.contacts[k][rand.pick(info.contacts[k].count)]
            let p = apply(matrix(0, t), F3(c[0], c[1] - rand.range(0, 0.02), c[2]))
            spawnCrumb(p, F3(rand.range(-0.08, 0.08), rand.range(-0.05, 0.15), rand.range(-0.08, 0.08)), big: 1.3)
        }
    }

    private func stepCrumbs(_ t: Float, _ dt: Float, _ slice: simd_float4x4) {
        let before = t < at("lift")
        for i in crumbs.indices {
            if crumbs[i].state == 2 {
                crumbs[i].p = apply(slice, crumbs[i].local)
                continue
            }
            if crumbs[i].state == 1 { continue }
            var c = crumbs[i]
            c.v.y -= 7.5 * dt
            c.v *= 1 - 0.6 * dt
            c.p += c.v * dt
            c.angle += c.spin * dt
            let floor = ground(c.p.x, c.p.z, before: before) + c.size.y
            if c.p.y < floor {
                c.p.y = floor
                if c.v.y < -0.25 {
                    c.v = F3(c.v.x * 0.45, -c.v.y * 0.22, c.v.z * 0.45)
                    c.spin *= 0.4
                } else {
                    c.v = .zero
                    c.spin = 0
                    c.axis = F3(0, 1, 0)
                    if before && onSlice(c.p) {
                        c.state = 2
                        c.local = apply(slice.inverse, c.p)
                    } else {
                        c.state = 1
                    }
                }
            }
            crumbs[i] = c
        }
    }

    private func stepStrands(_ t: Float, _ slice: simd_float4x4, _ earlier: simd_float4x4) {
        guard t >= at("scoop") else { return }
        for i in strands.indices where !strands[i].broken {
            let a = strands[i].anchor, b = apply(slice, strands[i].hidden)
            let length = simd_distance(a, b)
            guard length > strands[i].snap else { continue }
            strands[i].broken = true
            strands[i].breakTime = t
            strands[i].breakLength = length / 2
            strands[i].breakDir = (b - a) / length
            let v = (b - apply(earlier, strands[i].hidden)) * 60 * 0.4
            let mid = (a + b) * 0.5
            drops.append(Drop(p: mid, v: v + F3(rand.range(-0.03, 0.03), 0, rand.range(-0.03, 0.03)), radius: strands[i].radius * rand.range(1.2, 1.7)))
            if rand.next() < 0.5 {
                drops.append(Drop(p: mid + strands[i].breakDir * 0.004, v: v * 1.4, radius: strands[i].radius * 0.8))
            }
        }
    }

    private static let pendantPeriod: Float = 1.5

    private func pendantState(_ p: Pendant, _ t: Float) -> (cycle: Int, u: Float) {
        let age = t - p.start
        if age < 0 { return (0, 0) }
        let cycle = Int(age / SliceShow.pendantPeriod)
        return (cycle, min((age - Float(cycle) * SliceShow.pendantPeriod) / 1.0, 1))
    }

    private func stepPendants(_ t: Float, _ slice: simd_float4x4, _ earlier: simd_float4x4) {
        for i in pendants.indices {
            let s = pendantState(pendants[i], t)
            guard s.cycle < 2, s.u >= 1, pendants[i].released <= s.cycle, pendants[i].start + Float(s.cycle) < at("exit") + 0.4 else { continue }
            pendants[i].released = s.cycle + 1
            let size: Float = s.cycle == 0 ? 1 : 0.7
            let a = apply(slice, pendants[i].anchor)
            let v = (a - apply(earlier, pendants[i].anchor)) * 60
            drops.append(Drop(p: a - F3(0, 0.014 * size, 0), v: v * 0.85, radius: pendants[i].radius * 1.3 * size))
        }
    }

    private func stepDrops(_ t: Float, _ dt: Float) {
        let before = t < at("lift")
        var kept: [Drop] = []
        for var d in drops {
            d.v.y -= 7.5 * dt
            d.p += d.v * dt
            let floor = ground(d.p.x, d.p.z, before: before)
            if d.p.y - d.radius > floor {
                kept.append(d)
                continue
            }
            addSplat(F3(d.p.x, floor, d.p.z), d.radius * rand.range(2.2, 3.0), t, before)
            for _ in 0..<rand.pick(4) {
                let a = rand.range(0, 2 * .pi), r = d.radius * rand.range(3.5, 7)
                let x = d.p.x + cos(a) * r, z = d.p.z + sin(a) * r
                addSplat(F3(x, ground(x, z, before: before), z), d.radius * rand.range(0.4, 0.9), t, before)
            }
        }
        drops = kept
    }

    private func addSplat(_ c: F3, _ radius: Float, _ t: Float, _ before: Bool) {
        if splats.count > 260 { splats.removeFirst() }
        let seed = rand.range(0, 20)
        var ring: [F3] = []
        for i in 0..<14 {
            let a = 2 * Float.pi * Float(i) / 14
            let r = radius * (0.72 + 0.3 * sin(a * 3 + seed) + 0.18 * sin(a * 5 + seed * 2.3))
            let x = c.x + cos(a) * r, z = c.z + sin(a) * r
            let y = min(max(ground(x, z, before: before), c.y - radius), c.y + radius)
            ring.append(F3(x, y + 0.0002, z))
        }
        splats.append(Splat(center: c, ring: ring, height: radius * 0.3, born: t))
    }

    private func rebuild(_ t: Float, _ slice: simd_float4x4, _ earlier: simd_float4x4) {
        var crumbMesh = MeshBuilder()
        let corners: [F3] = [F3(1, 0, 0), F3(-1, 0, 0), F3(0, 1, 0), F3(0, -1, 0), F3(0, 0, 1), F3(0, 0, -1)]
        let faces: [[Int]] = [[0, 2, 4], [4, 2, 1], [1, 2, 5], [5, 2, 0], [4, 3, 0], [1, 3, 4], [5, 3, 1], [0, 3, 5]]
        for c in crumbs {
            let q = simd_quatf(angle: c.angle, axis: c.axis)
            let points = corners.map { c.p + q.act($0 * c.size) }
            for f in faces {
                var f = f
                var n = simd_normalize(simd_cross(points[f[1]] - points[f[0]], points[f[2]] - points[f[0]]))
                if simd_dot(n, points[f[0]] + points[f[1]] + points[f[2]] - c.p * 3) < 0 {
                    f.swapAt(1, 2)
                    n = -n
                }
                let base = crumbMesh.count
                for k in f { crumbMesh.add(points[k], n, c.color) }
                crumbMesh.indices += [base, base + 1, base + 2]
            }
        }
        crumbNode.geometry = crumbMesh.geometry(crumbMaterial)

        var jam = MeshBuilder()
        let down = F3(0, -1, 0)
        for s in strands where t >= at("scoop") {
            let a = s.anchor, b = apply(slice, s.hidden)
            if !s.broken {
                let length = simd_distance(a, b)
                if length < 0.0025 { continue }
                let thin = s.radius / (1 + length / 0.012).squareRoot()
                let sag = min(0.22 * length, 0.002 + 0.08 * length)
                var points: [F3] = [], radii: [Float] = []
                for i in 0...10 {
                    let k = Float(i) / 10
                    points.append(a + (b - a) * k + down * (sag * 4 * k * (1 - k)))
                    radii.append(thin + (s.radius * 1.25 - thin) * pow(abs(2 * k - 1), 3))
                }
                jam.tube(points, radii, color: jamColor)
            } else {
                let age = t - s.breakTime
                let length = s.breakLength * exp(-age / 0.09) + s.radius * 3.2
                let fall = smooth(0, 0.3, age)
                for (from, dir) in [(a, s.breakDir), (b, -s.breakDir)] {
                    let d = simd_normalize(dir * (1 - fall) + down * (fall + 0.001))
                    var points: [F3] = [], radii: [Float] = []
                    for i in 0...6 {
                        let k = Float(i) / 6
                        points.append(from + d * (length * k))
                        let bead = exp(-pow((k - 0.72) / 0.22, 2))
                        radii.append(s.radius * (1.1 - 0.55 * k + 0.5 * bead) * (k > 0.99 ? 0.05 : 1))
                    }
                    jam.tube(points, radii, color: jamColor)
                }
            }
        }
        for p in pendants {
            let s = pendantState(p, t)
            guard t > p.start, s.cycle < 2 || p.released > 0 else { continue }
            let a = apply(slice, p.anchor)
            let v = (a - apply(earlier, p.anchor)) * 60
            let dir = simd_normalize(down - F3(v.x, 0, v.z) * 1.6)
            let size: Float = s.cycle == 0 ? 1 : 0.7
            let grown = s.cycle < 2 && p.released <= s.cycle
            let length = grown ? 0.003 + 0.013 * size * smooth(0, 1, s.u) : 0.003
            let swell = grown ? 0.5 + 0.7 * s.u : 0.5
            var points: [F3] = [], radii: [Float] = []
            for i in 0...8 {
                let k = Float(i) / 8
                points.append(a + dir * (length * k))
                let bead = exp(-pow((k - 0.8) / 0.2, 2))
                radii.append(p.radius * (0.75 - 0.3 * k + swell * bead) * (k > 0.99 ? 0.05 : 1))
            }
            jam.tube(points, radii, color: jamColor)
        }
        for d in drops {
            jam.blob(d.p, radius: d.radius, along: d.v, stretch: min(1 + simd_length(d.v) * 0.5, 1.9), color: jamColor)
        }
        for s in splats {
            let grow = smooth(0, 0.14, t - s.born) * 0.85 + 0.15
            let base = jam.count
            jam.add(s.center + F3(0, s.height * (1.6 - 0.6 * grow), 0), F3(0, 1, 0), jamColor)
            for p in s.ring {
                let q = s.center + (p - s.center) * F3(grow, 1, grow)
                let out = F3(q.x - s.center.x, 0, q.z - s.center.z)
                jam.add(q, simd_normalize(out * (1 / max(simd_length(out), 1e-5)) + F3(0, 0.7, 0)), jamColor)
            }
            let n = UInt32(s.ring.count)
            for i in 0..<n { jam.indices += [base, base + 1 + (i + 1) % n, base + 1 + i] }
        }
        jamNode.geometry = jam.geometry(jamMaterial)
    }
}
