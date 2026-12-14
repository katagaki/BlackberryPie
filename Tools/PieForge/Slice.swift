import Foundation
import simd

let cutAngle1: Float = -15
let cutAngle2: Float = 35
let bisectorAngle: Float = 10
let upAxis = V3(0, 1, 0)
let plateCenter = polar(31, bisectorAngle, 0)
let plateWell: Float = 0.55

func radial(_ deg: Float) -> V3 { polar(1, deg, 0) }
func tangent(_ deg: Float) -> V3 {
    let a = deg * PI / 180
    return V3(-sin(a), 0, cos(a))
}

let wedgeM1 = -tangent(cutAngle1)
let wedgeM2 = tangent(cutAngle2)
func inWedge(_ p: V3) -> Bool { simd_dot(p, wedgeM1) < 0 && simd_dot(p, wedgeM2) < 0 }

let shellOuter: [V2] = [V2(0, 0.83), V2(4, 0.83), V2(8.05, 0.83), V2(8.75, 1.08), V2(9.85, 2.66), V2(10.85, 4.5), V2(11.2, 4.95)]
let shellInner: [V2] = [V2(0, 1.13), V2(4, 1.13), V2(7.75, 1.13), V2(8.4, 1.3), V2(9.52, 2.78), V2(10.5, 4.5), V2(10.85, 4.95)]

struct RadialProfile {
    var rs: [Float] = []
    var ys: [Float] = []

    init(_ control: [V2], from: Float = 0, to: Float = 1) {
        var pts = (0...320).map { catmull(control, mix(from, to, Float($0) / 320)) }
        pts.sort { $0.x < $1.x }
        rs = pts.map { $0.x }
        ys = pts.map { $0.y }
    }

    func y(_ r: Float) -> Float {
        if r <= rs[0] { return ys[0] }
        if r >= rs[rs.count - 1] { return ys[ys.count - 1] }
        var lo = 0, hi = rs.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if rs[mid] <= r { lo = mid } else { hi = mid }
        }
        return mix(ys[lo], ys[hi], (r - rs[lo]) / max(rs[hi] - rs[lo], 1e-6))
    }
}

let shellOuterY = RadialProfile(shellOuter)
let shellInnerY = RadialProfile(shellInner)
let dishInnerY = RadialProfile(dishProfile, from: 12 / dishSegments, to: 1)

struct CutSeg {
    var a: V3
    var b: V3
    var n: V3
}

struct PKey: Hashable {
    var x: Int32, y: Int32, z: Int32
    init(_ p: V3) {
        x = Int32((p.x * 4000).rounded())
        y = Int32((p.y * 4000).rounded())
        z = Int32((p.z * 4000).rounded())
    }
}

extension Mesh {
    mutating func append(_ o: Mesh) {
        let base = UInt32(pos.count)
        pos += o.pos
        nrm += o.nrm
        uv += o.uv
        idx += o.idx.map { $0 + base }
    }

    func clipped(_ n: V3) -> (Mesh, [CutSeg]) {
        var out = Mesh(name, material: material)
        out.group = group
        let d = pos.map { simd_dot($0, n) }
        var remap = [Int32](repeating: -1, count: pos.count)
        var edges: [UInt64: UInt32] = [:]
        var segs: [CutSeg] = []

        func vertex(_ i: UInt32) -> UInt32 {
            if remap[Int(i)] >= 0 { return UInt32(remap[Int(i)]) }
            let k = out.pos.count
            out.pos.append(pos[Int(i)])
            out.nrm.append(nrm[Int(i)])
            out.uv.append(uv[Int(i)])
            remap[Int(i)] = Int32(k)
            return UInt32(k)
        }
        func cut(_ i: UInt32, _ j: UInt32) -> UInt32 {
            let key = UInt64(min(i, j)) << 32 | UInt64(max(i, j))
            if let k = edges[key] { return k }
            let t = d[Int(i)] / (d[Int(i)] - d[Int(j)])
            let k = UInt32(out.pos.count)
            out.pos.append(mix(pos[Int(i)], pos[Int(j)], t))
            let nn = mix(nrm[Int(i)], nrm[Int(j)], t)
            out.nrm.append(simd_length(nn) > 1e-6 ? simd_normalize(nn) : nrm[Int(i)])
            out.uv.append(mix(uv[Int(i)], uv[Int(j)], t))
            edges[key] = k
            return k
        }

        var t = 0
        while t < idx.count {
            let v0 = idx[t], v1 = idx[t + 1], v2 = idx[t + 2]
            t += 3
            let a = d[Int(v0)] <= 0, b = d[Int(v1)] <= 0, c = d[Int(v2)] <= 0
            if !a && !b && !c { continue }
            if a && b && c {
                out.idx += [vertex(v0), vertex(v1), vertex(v2)]
                continue
            }
            let v = [v0, v1, v2], inside = [a, b, c]
            var poly: [UInt32] = [], cuts: [UInt32] = []
            for k in 0..<3 {
                let cur = v[k], nxt = v[(k + 1) % 3]
                if inside[k] {
                    poly.append(vertex(cur))
                    if !inside[(k + 1) % 3] {
                        let q = cut(cur, nxt)
                        poly.append(q)
                        cuts.append(q)
                    }
                } else if inside[(k + 1) % 3] {
                    let q = cut(nxt, cur)
                    poly.append(q)
                    cuts.append(q)
                }
            }
            out.idx += [poly[0], poly[1], poly[2]]
            if poly.count == 4 { out.idx += [poly[0], poly[2], poly[3]] }
            if cuts.count == 2 {
                var fn = simd_cross(pos[Int(v1)] - pos[Int(v0)], pos[Int(v2)] - pos[Int(v0)])
                let len = simd_length(fn)
                fn = len > 1e-12 ? fn / len : upAxis
                segs.append(CutSeg(a: out.pos[Int(cuts[0])], b: out.pos[Int(cuts[1])], n: fn))
            }
        }
        return (out, segs)
    }
}

func cutLoops(_ segs: [CutSeg]) -> [[V3]] {
    var adj: [PKey: [Int]] = [:]
    for (i, s) in segs.enumerated() {
        adj[PKey(s.a), default: []].append(i)
        adj[PKey(s.b), default: []].append(i)
    }
    var used = [Bool](repeating: false, count: segs.count)
    var out: [[V3]] = []
    for start in 0..<segs.count where !used[start] {
        used[start] = true
        var chain = [segs[start].a, segs[start].b]
        for pass in 0..<2 {
            while true {
                let tail = chain[chain.count - 1]
                guard let next = adj[PKey(tail)]?.first(where: { !used[$0] }) else { break }
                used[next] = true
                let s = segs[next]
                chain.append(PKey(s.a) == PKey(tail) ? s.b : s.a)
            }
            if pass == 0 { chain.reverse() }
        }
        if chain.count >= 3 { out.append(chain) }
    }
    return out
}

func addCap(_ m: inout Mesh, _ segs: [CutSeg], normal: V3, uv: (V3) -> V2) {
    for var loop in cutLoops(segs) {
        if PKey(loop[0]) == PKey(loop[loop.count - 1]) { loop.removeLast() }
        if loop.count < 3 { continue }
        let c = loop.reduce(V3.zero, +) / Float(loop.count)
        let base = UInt32(m.pos.count)
        m.pos.append(c)
        m.nrm.append(normal)
        m.uv.append(uv(c))
        for p in loop {
            m.pos.append(p)
            m.nrm.append(normal)
            m.uv.append(uv(p))
        }
        let n = UInt32(loop.count)
        for i in 0..<n {
            let p = loop[Int(i)], q = loop[Int((i + 1) % n)]
            let facing = simd_dot(simd_cross(p - c, q - c), normal)
            if abs(facing) < 1e-9 { continue }
            if facing > 0 {
                m.idx += [base, base + 1 + i, base + 1 + (i + 1) % n]
            } else {
                m.idx += [base, base + 1 + (i + 1) % n, base + 1 + i]
            }
        }
    }
}

func addKerf(_ m: inout Mesh, _ segs: [CutSeg], inward: V3) {
    for s in segs where s.n.y > 0.35 {
        var along = inward - s.n * simd_dot(inward, s.n)
        let len = simd_length(along)
        if len < 0.2 { continue }
        along /= len
        let lift = s.n * 0.012
        let w0 = 0.03 + 0.06 * vnoise(s.a * 5), w1 = 0.03 + 0.06 * vnoise(s.b * 5)
        var quad = [s.a + lift, s.b + lift, s.b + lift + along * w1, s.a + lift + along * w0]
        if simd_dot(simd_cross(quad[1] - quad[0], quad[2] - quad[0]), s.n) < 0 { quad.swapAt(1, 3) }
        let base = UInt32(m.pos.count)
        for p in quad {
            m.pos.append(p)
            m.nrm.append(s.n)
            m.uv.append(V2(0.5, 0.5))
        }
        m.idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    }
}

struct WedgeParts {
    var pie: Mesh
    var slice: Mesh
    var pieCuts: [[CutSeg]]
    var sliceCuts: [[CutSeg]]
}

func splitWedge(_ m: Mesh) -> WedgeParts {
    let d1 = radial(cutAngle1)
    let (a, sa) = m.clipped(-wedgeM1)
    let (n, sn) = m.clipped(wedgeM1)
    let (b, sb) = n.clipped(-wedgeM2)
    let (s, ss) = n.clipped(wedgeM2)
    var pie = a
    pie.append(b)
    var slice = s
    slice.name = "Slice" + m.name
    slice.group = "Slice"
    let front: (CutSeg) -> Bool = { simd_dot($0.a + $0.b, d1) >= 0 }
    let sliceFront = sn.filter { front($0) && simd_dot($0.a + $0.b, wedgeM2) < 0.002 }
    return WedgeParts(pie: pie, slice: slice, pieCuts: [sa.filter(front), sb], sliceCuts: [sliceFront, ss])
}

func splitLoose(_ m: Mesh) -> (pie: Mesh, slice: Mesh) {
    var parent = [Int32](0..<Int32(m.pos.count))
    func find(_ i: Int32) -> Int32 {
        var r = i
        while parent[Int(r)] != r { r = parent[Int(r)] }
        var k = i
        while parent[Int(k)] != r {
            let next = parent[Int(k)]
            parent[Int(k)] = r
            k = next
        }
        return r
    }
    var t = 0
    while t < m.idx.count {
        let a = find(Int32(m.idx[t])), b = find(Int32(m.idx[t + 1])), c = find(Int32(m.idx[t + 2]))
        parent[Int(b)] = a
        parent[Int(c)] = a
        t += 3
    }
    let n = m.pos.count
    var count = [Int32](repeating: 0, count: n)
    var sum = [V3](repeating: .zero, count: n)
    var anyIn = [Bool](repeating: false, count: n), anyOut = [Bool](repeating: false, count: n)
    var root = [Int32](repeating: 0, count: n)
    for i in 0..<n {
        let r = Int(find(Int32(i)))
        root[i] = Int32(r)
        count[r] += 1
        sum[r] += m.pos[i]
        if inWedge(m.pos[i]) { anyIn[r] = true } else { anyOut[r] = true }
    }
    var cls = [UInt8](repeating: 0, count: n)
    for r in 0..<n where count[r] > 0 {
        if anyIn[r] && anyOut[r] {
            cls[r] = count[r] > 60 ? 2 : (inWedge(sum[r] / Float(count[r])) ? 1 : 0)
        } else {
            cls[r] = anyIn[r] ? 1 : 0
        }
    }
    var parts = [Mesh(m.name, material: m.material), Mesh("Slice" + m.name, material: m.material), Mesh(m.name, material: m.material)]
    parts[1].group = "Slice"
    var remap = [Int32](repeating: -1, count: n)
    t = 0
    while t < m.idx.count {
        let k = Int(cls[Int(root[Int(m.idx[t])])])
        for j in 0..<3 {
            let i = Int(m.idx[t + j])
            if remap[i] < 0 {
                remap[i] = Int32(parts[k].pos.count)
                parts[k].pos.append(m.pos[i])
                parts[k].nrm.append(m.nrm[i])
                parts[k].uv.append(m.uv[i])
            }
            parts[k].idx.append(UInt32(remap[i]))
        }
        t += 3
    }
    if !parts[2].idx.isEmpty {
        let w = splitWedge(parts[2])
        parts[0].append(w.pie)
        parts[1].append(w.slice)
    }
    return (parts[0], parts[1])
}

func orientedGrid(
    _ name: String, material: String, group: String, us: [Float], vs: [Float], rect: Rect, facing: V3,
    uvMap: ((Float, Float, V3) -> (Float, Float))? = nil, _ surface: (Float, Float) -> V3
) -> Mesh {
    var m = Mesh(name, material: material)
    m.group = group
    m.addGrid(us: us, vs: vs, wrapU: false, rect: rect, uvMap: uvMap, surface)
    if simd_dot(m.nrm.reduce(V3.zero, +), facing) < 0 {
        m = Mesh(name, material: material)
        m.group = group
        m.addGrid(us: us, vs: vs, wrapU: false, flip: true, rect: rect, uvMap: uvMap, surface)
    }
    return m
}

func pastryShade(_ a: Float, _ b: Float) -> Sample {
    let rho = a * 13.2, y = boardTop + b * 6.4
    let p = V3(rho, y, 0)
    let n = fbm(p * 3.1, 3)
    let layers = sin(y * 24 + 11 * fbm(V3(rho * 0.8, y * 2.1, 2), 3))
    var c = mix(V3(0.93, 0.85, 0.67), V3(0.82, 0.68, 0.47), clamp01(0.75 * n + 0.1 * (layers * 0.5 + 0.5)))
    let air = worley(V3(rho * 4.5, y * 10, 3))
    let pocket = smooth(0.34, 0.12, air.dist) * smooth(0.45, 0.8, air.id)
    c = mix(c, V3(0.58, 0.40, 0.21), 0.6 * pocket)
    let skin = smooth(0.07, 0.0, y - boardTop - shellOuterY.y(rho)) * smooth(11.3, 10.9, rho)
    c = mix(c, V3(0.70, 0.47, 0.22), 0.8 * skin)
    let top = dome(rho, 0) - 0.3
    let bottom = boardTop + shellInnerY.y(rho)
    let ragged = 0.08 * (fbm(p * 5, 2) - 0.5)
    let under = smooth(0.26, 0.04, y - top + ragged) * smooth(-0.2, -0.05, y - top) * smooth(10.9, 10.3, rho)
    let soak = smooth(0.16, 0.02, bottom - y + ragged) * smooth(-0.05, 0.02, bottom - y) * smooth(10.95, 10.6, rho)
    let stain = max(under, soak)
    c = mix(c, mix(V3(0.34, 0.05, 0.15), V3(0.20, 0.02, 0.09), n), 0.88 * stain)
    let rough = mix(0.82, 0.25, stain)
    let h = 0.01 * layers * (1 - stain) + 0.03 * n + 0.012 * fbm(p * 11, 2) - 0.045 * pocket
    return Sample(color: c, rough: rough, height: h, ao: 1 - 0.35 * pocket)
}

func wallField(_ rho: Float, _ y: Float, _ seed: Float) -> (berry: Float, id: Float, drupe: Float, pip: Float) {
    let q = V3(rho * 0.62, y * 0.8, seed)
    let warp = V3(fbm(q * 1.7 + V3(3, 0, 0), 3), fbm(q * 1.7 + V3(0, 5, 0), 3), 0) * 1.1
    let w = worley(q + warp)
    let ragged = 0.12 * (fbm(V3(rho * 3.1, y * 3.1, seed + 6), 2) - 0.5)
    let berry = smooth(0.52, 0.36, w.dist + ragged) * smooth(0.2, 0.36, w.id)
    let d = worley(V3(rho * 3.6, y * 3.6, seed + 9) + warp)
    let s = worley(V3(rho * 8, y * 8, seed + 4))
    return (berry, w.id, smooth(0.2, 0.46, d.dist), smooth(0.2, 0.1, s.dist) * smooth(0.72, 0.86, s.id))
}

func wallHeights(_ deg: Float, _ rho: Float) -> (Float, Float) {
    let d = radial(deg)
    return (boardTop + shellInnerY.y(rho) - 0.03, jamY(d.x * rho, d.z * rho))
}

func wallPoint(_ deg: Float, _ a: Float, _ b: Float, seed: Float, out: V3) -> V3 {
    let rho = a * fillRadius
    let (y0, y1) = wallHeights(deg, rho)
    let y = mix(y0, y1, b)
    let f = wallField(rho, y, seed)
    let taper = smooth(0, 0.07, a) * smooth(1.0, 0.93, b)
    let slump = 0.11 * sin(PI * b) * (0.3 + 1.3 * fbm(V3(rho * 0.9, y * 0.9, seed + 2), 2))
    return radial(deg) * rho + V3(0, y, 0) + out * (taper * (0.03 + slump + 0.13 * f.berry * (1 - 0.4 * f.drupe)))
}

func wallShade(_ deg: Float, _ a: Float, _ b: Float, seed: Float) -> Sample {
    let rho = a * fillRadius
    let (y0, y1) = wallHeights(deg, rho)
    let y = mix(y0, y1, b)
    let f = wallField(rho, y, seed)
    let n = fbm(V3(rho * 2.2, y * 2.2, seed), 3)
    let lo = fbm(V3(rho * 0.5, y * 0.7, seed + 5), 3)
    var c = mix(V3(0.12, 0.006, 0.04), V3(0.34, 0.022, 0.08), n)
    c = mix(c, V3(0.5, 0.045, 0.11), 0.55 * smooth(0.45, 0.75, lo))
    c = mix(c, V3(0.07, 0.006, 0.035), 0.6 * smooth(0.5, 0.25, lo))
    let flesh = mix(V3(0.04, 0.01, 0.055), V3(0.40, 0.07, 0.19), f.drupe * (0.45 + 0.55 * f.id))
    c = mix(c, flesh, f.berry)
    c = mix(c, V3(0.54, 0.37, 0.25), 0.7 * f.pip)
    c = mix(c, V3(0.42, 0.07, 0.17), 0.35 * smooth(0.9, 1.0, b))
    let rough = 0.05 + 0.12 * f.berry * f.drupe + 0.14 * f.pip + 0.06 * lo
    let h = 0.09 * f.berry * (1 - 0.6 * f.drupe) + 0.02 * f.pip + 0.02 * n + 0.03 * lo
    let ao = mix(0.5, 1, smooth(0, 0.45, b)) * mix(0.75, 1, smooth(0, 0.15, a)) * (0.82 + 0.18 * f.berry)
    c *= 0.6 + 0.4 * ao
    return Sample(color: c, rough: rough, height: h, ao: ao)
}

let plateProfile: [V2] = [
    V2(0, 0.12), V2(5.4, 0.12), V2(5.8, 0), V2(6.6, 0), V2(7.0, 0.25), V2(9.4, 0.9), V2(10.9, 1.32), V2(11.15, 1.48),
    V2(11.0, 1.62), V2(9.6, 1.24), V2(7.7, 0.66), V2(7.0, plateWell), V2(3.5, plateWell), V2(0, plateWell),
]

func plateSample(_ u: Float, _ v: Float) -> V3 {
    let theta = 2 * PI * u
    let pr = catmull(plateProfile, v)
    let r = max(pr.x, 0.02)
    return plateCenter + V3(cos(theta) * r, max(pr.y, 0), -sin(theta) * r)
}

func plateShade(_ a: Float, _ b: Float) -> Sample {
    let p = plateSample(a, b)
    let seg = b * Float(plateProfile.count - 1)
    let speck = worley(p * 5.5)
    let nLo = fbm(p * 0.8, 3)
    var c = mix(V3(0.97, 0.95, 0.90), V3(0.93, 0.90, 0.82), nLo)
    let lip = smooth(6.4, 7.3, seg) * smooth(8.9, 8.0, seg)
    c = mix(c, V3(0.62, 0.45, 0.28), 0.55 * lip * (0.5 + 0.5 * nLo))
    let dot = smooth(0.11, 0.05, speck.dist) * smooth(0.5, 0.7, speck.id)
    c = mix(c, V3(0.36, 0.25, 0.16), 0.8 * dot)
    var rough: Float = 0.12 + 0.05 * nLo
    var h: Float = 0.004 * nLo
    let raw = smooth(1.6, 2.0, seg) * smooth(3.4, 3.0, seg)
    if raw > 0 {
        let grit = fbm(p * 22, 3)
        c = mix(c, mix(V3(0.72, 0.60, 0.46), V3(0.60, 0.48, 0.36), grit), raw)
        rough = mix(rough, 0.85, raw)
        h += 0.006 * grit * raw
    }
    let rings = sin(hypot(p.x - plateCenter.x, p.z - plateCenter.z) * 9) * smooth(10.4, 11.5, seg)
    h += 0.0015 * rings
    var ao = mix(0.45, 1, smooth(2.6, 4.6, seg))
    ao *= 1 - 0.25 * smooth(9.4, 10.6, seg) * smooth(11.8, 10.9, seg)
    c *= (0.8 + 0.2 * ao) * 0.84
    return Sample(color: c, rough: rough, height: h, ao: ao)
}

let bladeLength: Float = 17
let bladeWidth: Float = 4.6
let bladeTipY: Float = 2.0
let bladeMid: Float = 2.3

func bladeEdge(_ x: Float) -> Float {
    let u = clamp01((x - 10.5) / 6.5)
    let serration = 0.05 * abs(sin(PI * x / 0.5)) * smooth(0.4, 1.2, x) * smooth(13.5, 11.5, x)
    return bladeTipY * (1 - (1 - u * u).squareRoot()) + serration
}

func bladeSpine(_ x: Float) -> Float {
    let u = clamp01((x - 8) / 9)
    return bladeWidth - (bladeWidth - bladeTipY) * (1 - (1 - u * u).squareRoot())
}

func superPoint(_ ang: Float, _ ry: Float, _ rz: Float, _ power: Float) -> (Float, Float) {
    let c = cos(ang), s = sin(ang)
    let e = 2 / power
    return ((c < 0 ? -1 : 1) * pow(abs(c), e) * ry, (s < 0 ? -1 : 1) * pow(abs(s), e) * rz)
}

func handleSection(_ k: Float, _ ang: Float) -> V3 {
    let x = -3.0 - 11.2 * k
    let cap = clamp01(k / 0.025).squareRoot() * clamp01((1 - k) / 0.07).squareRoot()
    let (y, z) = superPoint(ang, mix(0.74, 1.0, smooth(0, 1, k)) * cap, mix(0.5, 0.64, smooth(0, 1, k)) * cap, 2.6)
    return V3(x, bladeMid + y, 1.3 + 0.3 * k * k + z)
}

func buildKnife(_ serve: Atlas) -> [Mesh] {
    let dummy = Rect(x: 0, y: 0, w: 1, h: 1, size: 1)
    var steel = Mesh("KnifeBlade", material: "Steel")
    steel.group = "Knife"
    let ws: [Float] = [0, 0.02, 0.06, 0.12, 0.2, 0.3, 0.31, 0.45, 0.6, 0.75, 0.88, 0.95, 0.98, 0.995, 1]
    let vs = ws.map { $0 * 0.5 } + ws.reversed().dropFirst().map { 1 - $0 * 0.5 }
    steel.addGrid(us: linspace(340), vs: vs, wrapU: false, rect: dummy) { u, v in
        let x = u * bladeLength
        let w = v <= 0.5 ? v / 0.5 : (1 - v) / 0.5
        let y = mix(bladeEdge(x), bladeSpine(x), w)
        var th = 0.2 * min(1, w / 0.3) * clamp01((1 - w) / 0.05).squareRoot()
        th *= smooth(0, 0.3, x) * smooth(bladeLength, bladeLength - 1.6, x).squareRoot()
        return V3(x, y, (v <= 0.5 ? 0.5 : -0.5) * th)
    }
    steel.addGrid(us: linspace(28), vs: linspace(26), wrapU: true, flip: true, rect: dummy) { u, v in
        let x = 0.7 - 4.0 * v
        let ry = mix(1.75, 0.64, smooth(0, 0.75, v))
        let rz = mix(0.12, 0.44, smooth(0.15, 1, v))
        let (y, z) = superPoint(2 * PI * u, ry, rz, mix(5, 2.4, v))
        return V3(x, bladeMid + y, 1.3 * smooth(0.12, 0.88, v) + z)
    }
    steel.addGrid(us: linspace(28), vs: linspace(10), wrapU: true, flip: true, rect: dummy) { u, v in
        let x = -2.6 - 0.9 * v
        let grow = 1 + 0.12 * sin(PI * v)
        let (y, z) = superPoint(2 * PI * u, 0.79 * grow, 0.55 * grow, 2.6)
        return V3(x, bladeMid + y, 1.3 + z)
    }
    for x in [Float(-6.2), -10.6] {
        for side in [Float(1), -1] {
            let k = (-3.0 - x) / 11.2
            let zc = 1.3 + 0.3 * k * k + side * mix(0.5, 0.64, k) * 0.97
            addEllipsoid(
                &steel, center: V3(x, bladeMid, zc), axis: V3(0, 0, 1), t1: V3(1, 0, 0), t2: V3(0, 1, 0),
                radius: 0.21, half: 0.06, column: 0, v: 0.5)
        }
    }

    let rect = serve.rect(3104, 8, 984, 400)
    var handle = Mesh("KnifeHandle", material: "Serveware")
    handle.group = "Knife"
    handle.addGrid(us: linspace(32), vs: linspace(60), wrapU: true, flip: true, rect: rect) { u, v in
        handleSection(v, 2 * PI * u)
    }
    serve.bake(rect, metric: (5.2, 11.2), wrapU: true) { a, b in
        let p = handleSection(b, 2 * PI * a)
        var s = wood(V3(p.x * 1.4 + 70, p.z * 0.9 + 4, p.y * 0.8 + 31))
        s.color = s.color * V3(0.55, 0.42, 0.36) + V3(0.02, 0.008, 0.004)
        s.rough = 0.24 + 0.3 * (s.rough - 0.46)
        s.height *= 0.4
        return s
    }
    return [steel, handle]
}

func addOoze(
    _ m: inout Mesh, origin: V3, dir: V3, side: V3, r0: Float, r1: Float, seed: Float, height: Float,
    baseY: @escaping (Float) -> Float
) {
    let dummy = Rect(x: 0, y: 0, w: 1, h: 1, size: 1)
    let part = orientedGrid("", material: "", group: "", us: linspace(110), vs: linspace(9), rect: dummy, facing: upAxis) { u, v in
        let rho = mix(r0, r1, u)
        let lobes = 0.2 + 1.7 * pow(vnoise(V3(rho * 0.5, seed, 1)), 1.6) + 0.35 * vnoise(V3(rho * 2.3, seed, 4))
        let width = lobes * smooth(0, 0.06, u) * smooth(1, 0.88, u)
        let h = height * pow(max(1 - v * v * v, 0), 0.6) * (0.55 + 0.45 * min(width, 1))
        return origin + dir * rho + side * (-0.15 + (width + 0.15) * v) + V3(0, baseY(rho) + h - 0.004, 0)
    }
    m.append(part)
}

func rotation(_ angle: Float, _ axis: V3) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: angle, axis: axis)) }

func translation(_ t: V3) -> simd_float4x4 {
    var m = matrix_identity_float4x4
    m.columns.3 = SIMD4(t.x, t.y, t.z, 1)
    return m
}

func origin(_ m: simd_float4x4) -> V3 { simd_make_float3(m.columns.3) }

func blend(_ a: simd_float4x4, _ b: simd_float4x4, _ s: Float, arc: Float = 0) -> simd_float4x4 {
    var m = simd_float4x4(simd_slerp(simd_quatf(a), simd_quatf(b), s))
    let o = mix(origin(a), origin(b), s) + V3(0, arc * sin(PI * s), 0)
    m.columns.3 = SIMD4(o.x, o.y, o.z, 1)
    return m
}

func ease(_ u: Float) -> Float { smooth(0, 1, u) }

struct Choreography {
    let lipY = boardTop + 5.05
    let floorY = boardTop + shellOuter[0].y
    let beta: Float = 20.2 * PI / 180
    let carryTilt: Float = 4 * PI / 180
    let yaw: Float = -22 * PI / 180
    let b = radial(bisectorAngle)
    let tb = tangent(bisectorAngle)
    var tiltTable: [Float] = []

    static let approach: Float = 0.5
    static let cut1: Float = 1.6
    static let cut2: Float = 4.6
    static let sawTime: Float = 1.4
    static let rockTime: Float = 0.3
    static let drawTime: Float = 0.4
    static let scoop: Float = 7.9
    static let lift: Float = 9.4
    static let carry: Float = 10.4
    static let lower: Float = 12.0
    static let exit: Float = 12.7
    static let back: Float = 13.6
    static let rest: Float = 14.9
    static let duration: Float = 16

    var pivot: V3 { V3(0, floorY, 0) }

    init() {
        tiltTable = (0...160).map { requiredTilt(Float($0) * 0.1) }
    }

    func frame(_ x: V3, _ y: V3, _ o: V3) -> simd_float4x4 {
        let z = simd_cross(x, y)
        return simd_float4x4(SIMD4(x.x, x.y, x.z, 0), SIMD4(y.x, y.y, y.z, 0), SIMD4(z.x, z.y, z.z, 0), SIMD4(o.x, o.y, o.z, 1))
    }

    func upright(_ deg: Float, _ theta: Float) -> (V3, V3) {
        let d = radial(deg)
        return (-d * cos(theta) - upAxis * sin(theta), upAxis * cos(theta) - d * sin(theta))
    }

    func saw(_ deg: Float, _ u: Float) -> simd_float4x4 {
        let theta: Float = 20 * PI / 180
        let (x, y) = upright(deg, theta)
        let lift = 6.3 * (1 - smooth(0, 1, u))
        let env = smooth(0, 0.1, u) * smooth(1, 0.9, u)
        let rho = 16.2 + 1.2 * sin(2 * PI * 3.5 * u) * env
        let height = lipY + lift - (12.3 - rho) * tan(theta)
        return frame(x, y, radial(deg) * rho + upAxis * height)
    }

    func tipPose(_ deg: Float, _ rho: Float, _ height: Float, _ theta: Float) -> simd_float4x4 {
        let (x, y) = upright(deg, theta)
        return frame(x, y, radial(deg) * rho + upAxis * height - x * bladeLength - y * bladeTipY)
    }

    func clearance(_ rho: Float, _ height: Float) -> Float {
        var theta: Float = 20 * PI / 180
        while theta < 80 * PI / 180 {
            if height - bladeTipY * cos(theta) + tan(theta) * (12.3 - rho - bladeTipY * sin(theta)) >= lipY + 0.05 { break }
            theta += 0.004
        }
        return theta
    }

    func cutPhase(_ deg: Float, _ t: Float, _ t0: Float) -> simd_float4x4 {
        let sawEnd = t0 + Choreography.sawTime, rockEnd = sawEnd + Choreography.rockTime
        if t < sawEnd { return saw(deg, (t - t0) / Choreography.sawTime) }
        let tipY = floorY + 0.05
        let r0: Float = 0.3
        if t < rockEnd {
            return blend(saw(deg, 1), tipPose(deg, r0, tipY, clearance(r0, tipY)), ease((t - sawEnd) / Choreography.rockTime))
        }
        let rho = mix(r0, 5.5, ease((t - rockEnd) / Choreography.drawTime))
        return tipPose(deg, rho, tipY, clearance(rho, tipY))
    }

    var scoopAxes: (V3, V3, V3) {
        let x = -b * cos(beta) - upAxis * sin(beta)
        return (x, tb, simd_cross(x, tb))
    }

    func scoopPose(_ s: Float) -> simd_float4x4 {
        let (x, y, z) = scoopAxes
        let tip = pivot - z * 0.12 - x * s
        return frame(x, y, tip - x * bladeLength - y * bladeMid)
    }

    func requiredTilt(_ sTip: Float) -> Float {
        var pts: [V2] = (0...80).map {
            let p = catmull(shellOuter, Float($0) / 80)
            return V2(p.x, boardTop + p.y - floorY)
        }
        for r in [Float(11.4), 12.0, 12.75] { pts.append(V2(r, boardTop + 4.9 - floorY)) }
        for step in 0...240 {
            let tau = beta * Float(step) / 240
            var ok = true
            for p in pts {
                let q = V2(p.x * cos(tau) - p.y * sin(tau), p.x * sin(tau) + p.y * cos(tau))
                let along = q.x * cos(beta) + q.y * sin(beta)
                let above = -q.x * sin(beta) + q.y * cos(beta) + 0.02
                if along >= sTip - 0.2 && above < 0 {
                    ok = false
                    break
                }
            }
            if ok { return tau }
        }
        return beta
    }

    func tilt(_ s: Float) -> Float {
        let f = min(max(s / 0.1, 0), 159.999)
        let i = Int(f)
        return mix(tiltTable[i], tiltTable[i + 1], f - Float(i))
    }

    func scoopReach(_ t: Float) -> Float { mix(15, 1.0, ease((t - Choreography.scoop) / (Choreography.lift - Choreography.scoop))) }

    func sliceMatrix(_ p: V3, _ psi: Float, _ tau: Float) -> simd_float4x4 {
        translation(p) * rotation(psi, upAxis) * rotation(tau, tb) * translation(-pivot)
    }

    var landing: V3 {
        let c = simd_quatf(angle: yaw, axis: upAxis).act(b * 6.3)
        return V3(plateCenter.x - c.x, plateWell + 0.02, plateCenter.z - c.z)
    }

    func slice(_ t: Float) -> simd_float4x4 {
        typealias C = Choreography
        if t <= C.scoop { return matrix_identity_float4x4 }
        let tauA = tilt(1.0)
        func pry(_ tau: Float) -> V3 { pivot + (b + upAxis * tan(tau)) * (1.8 * tau / beta) }
        if t < C.lift {
            let tau = tilt(scoopReach(t))
            return sliceMatrix(pry(tau), 0, tau)
        }
        let start = pry(tauA)
        let high = start + upAxis * 7.0 + b * 0.5
        if t < C.carry {
            let u = (t - C.lift) / (C.carry - C.lift)
            return sliceMatrix(mix(start, high, ease(u)), 0, mix(tauA, carryTilt, smooth(0.3, 1, u)))
        }
        let land = landing
        if t < C.lower {
            let u = (t - C.carry) / (C.lower - C.carry)
            var p = mix(high, V3(land.x, high.y, land.z), ease(u))
            p.y += 0.8 * sin(PI * u)
            return sliceMatrix(p, yaw * ease(u), carryTilt)
        }
        if t < C.exit {
            let u = ease((t - C.lower) / (C.exit - C.lower))
            return sliceMatrix(V3(land.x, mix(high.y, land.y + 0.22, u), land.z), yaw, carryTilt)
        }
        let u = (t - C.exit) / (C.back - C.exit)
        let settle = smooth(0.25, 0.9, u)
        return sliceMatrix(V3(land.x, land.y + 0.22 * (1 - settle), land.z), yaw, carryTilt * (1 - settle))
    }

    var restPose: simd_float4x4 {
        frame(-b, tb, plateCenter + tb * 15.5 + b * 2 + upAxis * 0.1)
    }

    func knife(_ t: Float) -> simd_float4x4 {
        typealias C = Choreography
        let a1 = cutAngle1, a2 = cutAngle2
        let drawEnd = C.sawTime + C.rockTime + C.drawTime
        if t < C.approach { return restPose }
        if t < C.cut1 { return blend(restPose, saw(a1, 0), ease((t - C.approach) / (C.cut1 - C.approach)), arc: 5) }
        if t < C.cut1 + drawEnd { return cutPhase(a1, t, C.cut1) }
        let out1 = C.cut1 + drawEnd + 0.45
        if t < out1 { return blend(cutPhase(a1, C.cut1 + drawEnd, C.cut1), saw(a1, 0), ease((t - C.cut1 - drawEnd) / 0.45)) }
        if t < C.cut2 { return blend(saw(a1, 0), saw(a2, 0), ease((t - out1) / (C.cut2 - out1)), arc: 1) }
        if t < C.cut2 + drawEnd { return cutPhase(a2, t, C.cut2) }
        let out2 = C.cut2 + drawEnd + 0.4
        if t < out2 { return blend(cutPhase(a2, C.cut2 + drawEnd, C.cut2), saw(a2, 0), ease((t - C.cut2 - drawEnd) / 0.4)) }
        if t < C.scoop { return blend(saw(a2, 0), scoopPose(15), ease((t - out2) / (C.scoop - out2)), arc: 1.5) }
        if t < C.lift { return scoopPose(scoopReach(t)) }
        let hold = slice(C.lift).inverse * scoopPose(1.0)
        if t < C.exit { return slice(t) * hold }
        let parked = slice(C.exit) * hold
        if t < C.back {
            let u = ease((t - C.exit) / (C.back - C.exit))
            return parked * translation(V3(-19 * u, 0, 0))
        }
        if t < C.rest {
            return blend(parked * translation(V3(-19, 0, 0)), restPose, ease((t - C.back) / (C.rest - C.back)), arc: 4)
        }
        return restPose
    }
}

struct ShowData {
    var fps = 60
    var frames = 0
    var groups: [String] = []
    var tracks: [[simd_float4x4]] = []
    var contacts: [[V3]] = [[], []]
    var strands: [(pos: V3, wall: Int, radius: Float, snap: Float)] = []
    var drips: [(pos: V3, delay: Float, size: Float)] = []
    var heights: [Float] = []
    var nx = 0, nz = 0
    var x0: Float = 0, z0: Float = 0, cell: Float = 0
    var pivot = V3.zero
    var knifeTip = V3.zero
}

func rasterize(_ meshes: [Mesh], _ h: inout [Float], nx: Int, nz: Int, x0: Float, z0: Float, cell: Float) {
    for m in meshes {
        var t = 0
        while t < m.idx.count {
            let a = m.pos[Int(m.idx[t])], b = m.pos[Int(m.idx[t + 1])], c = m.pos[Int(m.idx[t + 2])]
            t += 3
            let den = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
            if abs(den) < 1e-9 { continue }
            let i0 = max(0, Int((min(a.x, b.x, c.x) - x0) / cell - 0.5)), i1 = min(nx - 1, Int((max(a.x, b.x, c.x) - x0) / cell + 0.5))
            let j0 = max(0, Int((min(a.z, b.z, c.z) - z0) / cell - 0.5)), j1 = min(nz - 1, Int((max(a.z, b.z, c.z) - z0) / cell + 0.5))
            if i1 < i0 || j1 < j0 { continue }
            for j in j0...j1 {
                let z = z0 + (Float(j) + 0.5) * cell
                for i in i0...i1 {
                    let x = x0 + (Float(i) + 0.5) * cell
                    let w0 = ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / den
                    let w1 = ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / den
                    let w2 = 1 - w0 - w1
                    if w0 < -0.02 || w1 < -0.02 || w2 < -0.02 { continue }
                    let y = w0 * a.y + w1 * b.y + w2 * c.y
                    if y > h[j * nx + i] { h[j * nx + i] = y }
                }
            }
        }
    }
}

func cutSlice(_ model: inout PieModel) {
    let pie = model.pie, serve = model.serve
    let cut = Atlas(size: 2048, fill: V3(0.2, 0.02, 0.07))
    model.cut = cut
    var rng = RNG(424242)
    let pastryRect = pie.rect(2264, 3264, 1816, 816)
    let shellRect = pie.rect(8, 3256, 824, 824)
    let angles = [cutAngle1, cutAngle2]
    let pieOut = [tangent(cutAngle1), -tangent(cutAngle2)]
    let sliceOut = [wedgeM1, wedgeM2]
    var show = ShowData()

    func pastryUV(_ p: V3, _ k: Int) -> V2 {
        pastryRect.map(clamp01(simd_dot(p, radial(angles[k])) / 13.2), clamp01((p.y - boardTop) / 6.4))
    }

    var out: [Mesh] = []
    var kerfs = (0..<4).map { k -> Mesh in
        var m = Mesh(["KerfPie1", "KerfPie2", "KerfSlice1", "KerfSlice2"][k], material: "Jam")
        m.group = m.name
        return m
    }
    func push(_ m: Mesh) {
        if !m.idx.isEmpty { out.append(m) }
    }
    for m in model.meshes {
        let crust = m.name.hasPrefix("LatticeStrip") || m.name == "CrustRim"
        if crust || m.name == "Filling" {
            var w = splitWedge(m)
            for k in 0..<2 {
                addKerf(&kerfs[k], w.pieCuts[k], inward: -pieOut[k])
                addKerf(&kerfs[2 + k], w.sliceCuts[k], inward: -sliceOut[k])
                if crust {
                    addCap(&w.pie, w.pieCuts[k], normal: pieOut[k]) { pastryUV($0, k) }
                    addCap(&w.slice, w.sliceCuts[k], normal: sliceOut[k]) { pastryUV($0, k) }
                    for s in w.pieCuts[k] where s.n.y > 0.35 { show.contacts[k].append((s.a + s.b) * 0.5) }
                }
            }
            push(w.pie)
            push(w.slice)
        } else if ["FillingBerries", "JamFoam", "SugarCrystals", "SugarToasted"].contains(m.name) {
            let w = splitLoose(m)
            push(w.pie)
            push(w.slice)
        } else {
            out.append(m)
        }
    }
    kerfs.forEach(push)
    pie.bake(pastryRect, metric: (13.2, 6.4), pastryShade)

    do {
        var shell = Mesh("CrustShell", material: "Pie")
        let uvMap: (Float, Float, V3) -> (Float, Float) = { _, _, p in (0.5 + p.x / 23, 0.5 + p.z / 23) }
        shell.addGrid(us: linspace(240), vs: linspace(56), wrapU: true, fallbackNormal: V3(0, -1, 0), rect: shellRect, uvMap: uvMap) { u, v in
            let p = catmull(shellOuter, v)
            return V3(cos(2 * PI * u) * p.x, boardTop + p.y, -sin(2 * PI * u) * p.x)
        }
        shell.addGrid(us: linspace(240), vs: linspace(56), wrapU: true, flip: true, rect: shellRect, uvMap: uvMap) { u, v in
            let p = catmull(shellInner, v)
            return V3(cos(2 * PI * u) * p.x, boardTop + p.y, -sin(2 * PI * u) * p.x)
        }
        let w = splitWedge(shell)
        push(w.pie)
        push(w.slice)
        pie.bake(shellRect, metric: (23, 23)) { a, b in
            let p = V3((a - 0.5) * 23, boardTop + 0.8, (b - 0.5) * 23)
            let r = hypot(p.x, p.z)
            let done = 0.34 + 0.4 * (fbm(p * 0.45 + V3(1, 0, 5), 3) - 0.5) + 0.2 * smooth(7, 11, r)
            var s = crustShade(pos: p, done: done, gloss: 0.15, stain: 0, seed: 71, streak: p * 0.3)
            let docked = worley(V3(p.x * 0.9, 3, p.z * 0.9))
            s.height -= 0.03 * smooth(0.16, 0.06, docked.dist)
            s.rough = 0.8
            return s
        }
    }

    for k in 0..<2 {
        let deg = angles[k]
        let seed = Float(k) * 13.7 + 3
        let wallRect = cut.rect(8, 8 + k * 1016, 2032, 1000)
        for side in 0..<2 {
            let normal = side == 0 ? pieOut[k] : sliceOut[k]
            let group = side == 0 ? "Pie" : "Slice"
            let prefix = side == 0 ? "" : "Slice"
            push(orientedGrid(
                "\(prefix)CutCrust\(k + 1)", material: "Pie", group: group, us: linspace(150), vs: linspace(5), rect: pastryRect,
                facing: normal, uvMap: { _, _, p in
                    (clamp01(simd_dot(p, radial(deg)) / 13.2), clamp01((p.y - boardTop) / 6.4))
                }
            ) { a, b in
                let p = mix(catmull(shellOuter, a), catmull(shellInner, a), b)
                return radial(deg) * p.x + V3(0, boardTop + p.y, 0)
            })
            push(orientedGrid(
                "\(prefix)CutWall\(k + 1)", material: "CutFilling", group: group, us: linspace(170), vs: linspace(70), rect: wallRect,
                facing: normal
            ) { a, b in wallPoint(deg, a, b, seed: seed, out: normal) })
        }
        cut.bake(wallRect, metric: (fillRadius, 4.4)) { a, b in wallShade(deg, a, b, seed: seed) }
        for _ in 0..<13 {
            let rho = rng.range(0.9, 9.8)
            let (y0, y1) = wallHeights(deg, rho)
            let y = mix(y0, y1, rng.range(0.2, 0.95))
            show.strands.append((radial(deg) * rho + V3(0, y, 0), k, rng.range(0.06, 0.16), rng.range(2.0, 9.0)))
        }
        for _ in 0..<5 {
            let rho = rng.range(1.2, 9.4)
            let p = radial(deg) * rho + V3(0, boardTop + shellOuterY.y(rho) + 0.12, 0)
            show.drips.append((p, rng.range(0.1, 2.4), rng.range(0.09, 0.17)))
        }
    }

    let moves = Choreography()
    do {
        var crumbs = Mesh("DishCrumbs", material: "Pie")
        let rimRect = pie.rect(8, 2800, 4080, 440)
        for _ in 0..<34 {
            let size = rng.range(0.04, 0.15)
            let p = polar(rng.range(1.2, 7.6), rng.range(cutAngle1 + 3, cutAngle2 - 3), boardTop + 0.75 + size * 0.4)
            addCrumb(&crumbs, center: p, size: size, uv: rimRect.map(rng.next(), rng.range(0.1, 0.4)), rng: &rng)
        }
        push(crumbs)

        var ooze = Mesh("DishOoze", material: "Jam")
        ooze.group = "DishOoze"
        let floor: (Float) -> Float = { boardTop + dishInnerY.y($0) }
        addOoze(&ooze, origin: .zero, dir: radial(cutAngle1), side: tangent(cutAngle1), r0: 0.3, r1: 8.5, seed: 3.3, height: 0.17, baseY: floor)
        addOoze(&ooze, origin: .zero, dir: radial(cutAngle2), side: -tangent(cutAngle2), r0: 0.3, r1: 8.5, seed: 8.1, height: 0.17, baseY: floor)
        push(ooze)

        let final = moves.slice(Choreography.duration)
        func turned(_ v: V3) -> V3 { simd_make_float3(final * SIMD4(v.x, v.y, v.z, 0)) }
        let apex = origin(final * translation(moves.pivot))
        var puddle = Mesh("PlateOoze", material: "Jam")
        puddle.group = "PlateOoze"
        let well: (Float) -> Float = { _ in plateWell }
        let base = V3(apex.x, 0, apex.z)
        addOoze(&puddle, origin: base, dir: turned(radial(cutAngle1)), side: turned(wedgeM1), r0: 0.4, r1: 8.1, seed: 5.6, height: 0.12, baseY: well)
        addOoze(&puddle, origin: base, dir: turned(radial(cutAngle2)), side: turned(wedgeM2), r0: 0.4, r1: 8.1, seed: 1.9, height: 0.12, baseY: well)
        push(puddle)
    }

    do {
        let rect = serve.rect(8, 3356, 4080, 720)
        var m = Mesh("Plate", material: "Serveware")
        m.group = "Plate"
        m.addGrid(us: linspace(220), vs: linspace(96), wrapU: true, fallbackNormal: V3(0, -1, 0), rect: rect) { u, v in plateSample(u, v) }
        push(m)
        serve.bake(rect, metric: (56, 24), wrapU: true, plateShade)
    }
    buildKnife(serve).forEach(push)

    typealias C = Choreography
    show.frames = Int(C.duration) * show.fps + 1
    show.groups = ["Slice", "Knife", "KerfPie1", "KerfPie2", "KerfSlice1", "KerfSlice2", "DishOoze", "PlateOoze"]
    show.tracks = show.groups.map { _ in [] }
    func squash(_ s: Float, _ y0: Float) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.1.y = s
        m.columns.3.y = y0 * (1 - s)
        return m
    }
    for f in 0..<show.frames {
        let t = Float(f) / Float(show.fps)
        let s = moves.slice(t)
        let sink1 = translation(V3(0, -0.07 * (1 - smooth(C.cut1 + 0.15, C.cut1 + 0.7, t)), 0))
        let sink2 = translation(V3(0, -0.07 * (1 - smooth(C.cut2 + 0.15, C.cut2 + 0.7, t)), 0))
        let frame: [simd_float4x4] = [
            s, moves.knife(t), sink1, sink2, s * sink1, s * sink2,
            squash(max(0.001, smooth(C.lift + 0.2, C.back, t)), boardTop + 0.73),
            squash(max(0.001, smooth(C.exit + 0.3, C.duration - 0.3, t)), plateWell - 0.03),
        ]
        for k in 0..<frame.count { show.tracks[k].append(frame[k]) }
    }
    show.pivot = moves.pivot
    show.knifeTip = V3(bladeLength, bladeTipY, 0)
    for k in 0..<2 where show.contacts[k].count > 220 {
        let step = Float(show.contacts[k].count) / 220
        show.contacts[k] = (0..<220).map { show.contacts[k][Int(Float($0) * step)] }
    }

    show.cell = 0.15
    show.x0 = -19
    show.z0 = -19
    show.nx = 426
    show.nz = 254
    var after = [Float](repeating: 0, count: show.nx * show.nz)
    let ground = out.filter { $0.group == "Pie" || $0.group == "Plate" }
    rasterize(ground, &after, nx: show.nx, nz: show.nz, x0: show.x0, z0: show.z0, cell: show.cell)
    var before = after
    rasterize(out.filter { $0.group == "Slice" }, &before, nx: show.nx, nz: show.nz, x0: show.x0, z0: show.z0, cell: show.cell)
    show.heights = before + after

    model.meshes = out
    model.show = show
}
