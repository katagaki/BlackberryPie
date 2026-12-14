import Foundation
import simd

let boardTop: Float = 1.8
let boardRadius: Float = 17.5
let pitch: Float = 3.7
let stripHW: Float = 0.95
let stripHT: Float = 0.16
let stripRC: Float = 0.11
let weaveAmp: Float = 0.21
let clipRadius: Float = 10.95
let fillRadius: Float = 10.6
let stripCenters: [Float] = (0..<6).map { (Float($0) - 2.5) * pitch }
let paletteColumns = 16
let berrySpots: [(Float, Float)] = [(15.1, 34), (15.7, 45.5), (15.0, 57), (15.3, 204), (15.5, 216)]

func polar(_ r: Float, _ deg: Float, _ y: Float) -> V3 {
    let a = deg * PI / 180
    return V3(cos(a) * r, y, sin(a) * r)
}

func nearestStrip(_ c: Float) -> Float {
    var best = Float.infinity
    for k in stripCenters { best = min(best, abs(c - k)) }
    return best
}

func dome(_ x: Float, _ z: Float) -> Float {
    let r2 = (x * x + z * z) / (10.8 * 10.8)
    return boardTop + 5.05 + 1.25 * (1 - min(r2, 1.2))
}

func flatten(_ s: Float) -> Float { s * (1.5 - 0.5 * s * s) }
func weaveX(_ i: Int, _ x: Float) -> Float { (i % 2 == 0 ? 1 : -1) * flatten(cos(PI * (x - stripCenters[0]) / pitch)) }
func weaveZ(_ j: Int, _ z: Float) -> Float { (j % 2 == 0 ? -1 : 1) * flatten(cos(PI * (z - stripCenters[0]) / pitch)) }
func weaveFade(_ x: Float, _ z: Float) -> Float { smooth(10.9, 9.8, hypot(x, z)) }

func stripBottom(_ x: Float, _ z: Float) -> Float {
    var best = Float.infinity
    let fade = weaveFade(x, z)
    for i in 0..<6 {
        if abs(z - stripCenters[i]) < stripHW + 0.08 {
            best = min(best, dome(x, z) + weaveAmp * weaveX(i, x) * fade - stripHT)
        }
        if abs(x - stripCenters[i]) < stripHW + 0.08 {
            best = min(best, dome(x, z) + weaveAmp * weaveZ(i, z) * fade - stripHT)
        }
    }
    return best
}

func gapDistance(_ x: Float, _ z: Float) -> Float {
    var dx = Float.infinity, dz = Float.infinity
    for c in stripCenters {
        dx = min(dx, abs(x - c))
        dz = min(dz, abs(z - c))
    }
    return hypot(max(stripHW - dx, 0), max(stripHW - dz, 0))
}

func jamLumps(_ x: Float, _ z: Float) -> (open: Float, mound: Float, cell: Float) {
    let inner = min(nearestStrip(x), nearestStrip(z)) - stripHW
    let open = smooth(-0.05, 0.55, inner)
    let warp = V3(fbm(V3(x * 0.7, 1, z * 0.7), 2), 0, fbm(V3(x * 0.7, 6, z * 0.7), 2)) * 0.8
    let w = worley(V3(x * 0.95, 2.5, z * 0.95) + warp)
    return (open, smooth(0.78, 0.15, w.dist), w.id)
}

func jamY(_ x: Float, _ z: Float) -> Float {
    let l = jamLumps(x, z)
    let swell = 0.07 * (fbm(V3(x * 0.55, 3.3, z * 0.55), 3) * 2 - 1)
    return dome(x, z) - 0.47 + swell + l.open * (0.13 + 0.2 * l.mound)
}

let crustStops: [(Float, V3)] = [
    (0.00, V3(0.94, 0.86, 0.69)),
    (0.25, V3(0.90, 0.75, 0.50)),
    (0.45, V3(0.82, 0.60, 0.33)),
    (0.63, V3(0.67, 0.43, 0.20)),
    (0.82, V3(0.47, 0.27, 0.11)),
    (1.00, V3(0.26, 0.13, 0.055)),
]

func crustShade(pos: V3, done d0: Float, gloss: Float, stain: Float, seed: Float, streak: V3) -> Sample {
    let nMid = fbm(pos * 2.6 + V3(seed, 0, 0), 3)
    let nHi = fbm(pos * 9, 3)
    let nFine = vnoise(pos * 21)
    let mottle = fbm(pos * 1.3 + V3(0, seed, 4), 4)
    let brush = fbm(streak + V3(seed, 0, 0), 3)
    let warp = V3(fbm(pos * 1.9, 2), fbm(pos * 1.9 + V3(5, 1, 2), 2), fbm(pos * 1.9 + V3(2, 7, 9), 2))
    let flakes = worley2(pos * 2.7 + warp * 1.6 + V3(seed, 0, 0))
    let cell = worley(pos * 1.7 + V3(0, seed, 0))
    let blister = smooth(0.4, 0.1, cell.dist) * smooth(0.72, 0.9, cell.id) * gloss
    let wash = gloss * smooth(0.36, 0.62, brush)
    let plate = (flakes.id - 0.5) * gloss
    var d = d0 + 0.30 * (mottle - 0.5) + 0.16 * (nMid - 0.5) + 0.08 * (nHi - 0.5)
    d += 0.06 * plate + 0.22 * blister + 0.12 * (wash - 0.5 * gloss)
    var c = ramp(d, crustStops)
    c *= 0.92 + 0.16 * nFine
    let crack = smooth(0.05, 0.0, flakes.f2 - flakes.f1) * smooth(0.35, 0.75, d) * smooth(0.4, 0.62, nMid) * gloss
    c = mix(c, ramp(d - 0.3, crustStops), 0.5 * crack)
    let flour = smooth(0.58, 0.85, fbm(pos * 6 + V3(8, 2, 1), 3)) * smooth(0.62, 0.25, d) * 0.55
    c = mix(c, V3(0.96, 0.93, 0.86), flour)
    var rough = mix(0.84, 0.36, wash * smooth(0.25, 0.6, d)) + 0.1 * (nHi - 0.5) + 0.12 * flour
    var h = 0.02 * nMid + 0.012 * nHi + 0.004 * nFine + 0.07 * blister + 0.012 * plate - 0.018 * crack
    if stain > 0 {
        let jam = mix(V3(0.36, 0.05, 0.17), V3(0.16, 0.015, 0.07), nMid)
        c = mix(c, jam, stain * 0.92)
        rough = mix(rough, 0.14, stain)
        h = mix(h, 0.02 + 0.01 * nMid, stain)
    }
    return Sample(color: c, rough: rough, height: h)
}

struct StripSample {
    var pos: V3
    var lat0: Float
    var h0: Float
    var along: Float
    var weave: Float
}

struct Strip {
    let alongX: Bool
    let index: Int
    let center: Float
    let seed: Float

    static let segments: [(Float, Int)] = {
        let side = stripHT - stripRC, arc = PI * stripRC / 2, flat = 2 * (stripHW - stripRC)
        return [(side, 1), (arc, 3), (flat, 12), (arc, 3), (2 * side, 1), (arc, 3), (flat, 4), (arc, 3), (side, 1)]
    }()
    static let perimeter: Float = segments.reduce(0) { $0 + $1.0 }
    static let vSamples: [Float] = {
        var out: [Float] = [0]
        var acc: Float = 0
        for (len, n) in segments {
            for k in 1...n { out.append((acc + len * Float(k) / Float(n)) / perimeter) }
            acc += len
        }
        out[out.count - 1] = 1
        return out
    }()
    static let topRange: (Float, Float) = {
        let a = segments[0].0 + segments[1].0
        return (a / perimeter, (a + segments[2].0) / perimeter)
    }()

    var halfLength: Float { (clipRadius * clipRadius - center * center).squareRoot() }

    func section(_ v: Float) -> (Float, Float) {
        let hw = stripHW, ht = stripHT, rc = stripRC
        let side = ht - rc, arc = PI * rc / 2, flat = 2 * (hw - rc)
        var d = v * Strip.perimeter
        if d < side { return (hw, d) }
        d -= side
        if d < arc { let a = d / rc; return (hw - rc + rc * cos(a), ht - rc + rc * sin(a)) }
        d -= arc
        if d < flat { return (hw - rc - d, ht) }
        d -= flat
        if d < arc { let a = PI / 2 + d / rc; return (-(hw - rc) + rc * cos(a), ht - rc + rc * sin(a)) }
        d -= arc
        if d < 2 * side { return (-hw, ht - rc - d) }
        d -= 2 * side
        if d < arc { let a = PI + d / rc; return (-(hw - rc) + rc * cos(a), -(ht - rc) + rc * sin(a)) }
        d -= arc
        if d < flat { return (-(hw - rc) + d, -ht) }
        d -= flat
        if d < arc { let a = 1.5 * PI + d / rc; return ((hw - rc) + rc * cos(a), -(ht - rc) + rc * sin(a)) }
        d -= arc
        return (hw, -(ht - rc) + d)
    }

    func sample(_ u: Float, _ v: Float) -> StripSample {
        let (lat0, h0) = section(v)
        let latBase = center + lat0
        let half = max(clipRadius * clipRadius - latBase * latBase, 0.04).squareRoot()
        let along = (2 * u - 1) * half
        let wander = 0.09 * (vnoise(V3(along * 0.22, seed, 3.1)) * 2 - 1)
        let widen = 1 + 0.07 * (vnoise(V3(along * 0.3, seed, 9.4)) * 2 - 1)
        let edge = smooth(0.6, 1.0, abs(lat0) / stripHW)
        let wheel = 0.03 * (0.45 + vnoise(V3(along * 0.8, seed, 1.7))) * sin(2 * PI * along / 0.42)
        let ragged = 0.035 * (vnoise(V3(along * 5, seed, lat0 < 0 ? 2.5 : 8.5)) - 0.5)
        let flute = (wheel + ragged) * edge * (lat0 < 0 ? -1 : 1)
        let lat = wander + lat0 * widen + flute
        let x: Float, z: Float, w: Float
        if alongX {
            x = along
            z = center + lat
            w = weaveX(index, x)
        } else {
            x = center - lat
            z = along
            w = weaveZ(index, z)
        }
        let fade = weaveFade(x, z)
        let rise = 0.6 + 0.9 * fbm(V3(x * 1.5, seed, z * 1.5), 3)
        let puff: Float = h0 > 0 ? 0.05 * rise * (1 - (lat0 / stripHW) * (lat0 / stripHW)) * (h0 / stripHT) : 0
        let wobble = 0.04 * (fbm(V3(x * 0.9, seed, z * 0.9), 2) - 0.5)
        let sag = -0.03 * (1 - abs(w)) * fade
        let y = dome(x, z) + weaveAmp * w * fade + h0 + puff + wobble + sag
        return StripSample(pos: V3(x, y, z), lat0: lat0, h0: h0, along: along, weave: w * fade)
    }

    func edgeStain(_ s: StripSample) -> Float {
        let sn = vnoise(V3(s.pos.x * 0.5, 4.2, s.pos.z * 0.5))
        let ragged = 0.25 * (fbm(s.pos * 3, 2) - 0.5)
        return smooth(0.58, 0.74, sn) * smooth(0.62, 0.98, abs(s.lat0) / stripHW + ragged)
    }

    func shade(_ a: Float, _ b: Float) -> Sample {
        let s = sample(a, b)
        let qn = abs(s.lat0) / stripHW
        let top = s.h0 / stripHT
        let nLo = fbm(s.pos * 0.55 + V3(seed, 0, 0), 3)
        let r = hypot(s.pos.x, s.pos.z)
        var done = 0.30 + 0.14 * s.weave + 0.34 * smooth(0.5, 1.0, qn) + 0.5 * (nLo - 0.5) + 0.08 * (r / 10)
        let topMask = smooth(-0.5, 0.6, top)
        done = mix(0.12, done, topMask)
        let stain = max(edgeStain(s), smooth(0.2, -0.7, top) * 0.9)
        var out = crustShade(pos: s.pos, done: done, gloss: topMask, stain: stain, seed: seed, streak: V3(s.along * 0.45, s.lat0 * 7, seed))
        let sideMask = (1 - abs(top)) * smooth(0.9, 1.0, qn) * (1 - stain)
        let layers = sin(s.pos.y * 95 + 3 * vnoise(s.pos * 2))
        out.height += 0.02 * layers * sideMask
        out.color = mix(out.color, V3(0.93, 0.82, 0.60) * (0.78 + 0.22 * layers), 0.55 * sideMask)
        out.rough = mix(out.rough, 0.85, sideMask)
        let cross = nearestStrip(alongX ? s.pos.x : s.pos.z) - stripHW
        let under = clamp01(-s.weave)
        var ao = 1 - 0.62 * under * (cross < 0 ? 1 : exp(-cross / 0.24))
        ao *= mix(0.42, 1, topMask)
        ao *= mix(0.55, 1, smooth(10.8, 10.15, r))
        out.ao = ao
        out.color *= 0.7 + 0.3 * ao
        return out
    }
}

struct RimSample {
    var pos: V3
    var wave: Float
    var cphi: Float
    var sphi: Float
    var theta: Float
}

func rimSample(_ u: Float, _ v: Float) -> RimSample {
    let theta = 2 * PI * u, phi = 2 * PI * v
    let ct = cos(theta), st = sin(theta)
    let cp = cos(phi), sp = sin(phi)
    let phase = 26 * theta + 0.6 * sin(3 * theta)
    let wv = cos(phase)
    let ws = (wv < 0 ? -1 : 1) * pow(abs(wv), 0.75)
    let amp = 0.85 + 0.3 * vnoise(V3(ct * 6.5, st * 6.5, 5.2))
    let ro = 0.42 * amp * ws * (0.55 + 0.45 * cp)
    let ho = 0.16 * amp * cos(phase + 1.2) * (0.5 + 0.5 * sp)
    let a = 1.15 * (1 + 0.06 * ws)
    let b: Float = sp >= 0 ? 0.72 : 0.42
    let rr = 11.55 + 0.12 * (vnoise(V3(ct * 1.5, st * 1.5, 2.2)) * 2 - 1)
    let cy = boardTop + 5.32 + 0.08 * (vnoise(V3(ct * 1.2, st * 1.2, 7.7)) * 2 - 1)
    let rad = rr + ro + a * cp
    var p = V3(ct * rad, cy + ho + b * sp, -st * rad)
    let bump = 0.10 * (fbm(p * 1.1, 3) - 0.5) + 0.03 * (fbm(p * 3.4, 2) - 0.5)
    p += V3(ct * cp, sp, -st * cp) * bump
    return RimSample(pos: p, wave: ws, cphi: cp, sphi: sp, theta: theta)
}

func rimStain(_ s: RimSample) -> Float {
    let nTheta = vnoise(V3(cos(s.theta) * 2.6, sin(s.theta) * 2.6, 1.3))
    let reach = smooth(0.74, 0.9, nTheta)
    let ragged = 0.35 * (fbm(s.pos * 2.2, 2) - 0.5)
    let inner = smooth(0.1, -0.5, s.cphi + ragged) * smooth(0.42, 0.6, nTheta)
    let spill = smooth(-0.3 + 1.7 * reach, -0.5 + 1.7 * reach, s.cphi + ragged) * reach
    return max(inner, spill) * smooth(-1.0, -0.6, s.sphi - s.cphi * 0.5)
}

func rimShade(_ a: Float, _ b: Float) -> Sample {
    let s = rimSample(a, b)
    let ct = cos(s.theta), st = sin(s.theta)
    let nLo = fbm(s.pos * 0.5 + V3(3, 1, 4), 3)
    let top = smooth(-0.25, 0.7, s.sphi)
    var done = 0.30 + 0.24 * top + 0.20 * s.wave * max(s.cphi, 0) + 0.12 * max(s.cphi, 0) + 0.55 * (nLo - 0.5)
    done = mix(0.10, done, smooth(-0.9, -0.2, s.sphi))
    let stain = rimStain(s)
    var out = crustShade(pos: s.pos, done: done, gloss: smooth(-0.4, 0.3, s.sphi), stain: stain, seed: 40, streak: V3(s.theta * 5.5, s.sphi * 3 + s.cphi * 5, 3))
    var ao = mix(0.4, 1, smooth(-0.9, -0.1, s.sphi))
    ao *= mix(0.6, 1, smooth(-1.0, 0.1, s.cphi + s.sphi))
    ao *= 1 - 0.22 * max(-s.wave, 0) * max(s.cphi, 0)
    out.ao = ao
    out.color *= 0.75 + 0.25 * ao
    return out
}

func jamShade(_ a: Float, _ b: Float) -> Sample {
    let x = (2 * a - 1) * fillRadius, z = (1 - 2 * b) * fillRadius
    let p = V3(x, 0, z)
    let l = jamLumps(x, z)
    let nMid = fbm(p * 2.1, 3)
    let nLo = fbm(p * 0.6 + V3(3, 0, 8), 3)
    let drupe = worley(V3(x * 2.7, 7.5, z * 2.7))
    let bead = smooth(0.62, 0.12, drupe.dist) * l.mound * (0.55 + 0.45 * l.cell)
    let thin = clamp01(0.55 * l.mound + 0.5 * bead + 0.5 * (nLo - 0.5))
    var c = ramp(thin, [
        (0.0, V3(0.10, 0.008, 0.045)), (0.45, V3(0.22, 0.015, 0.075)),
        (0.8, V3(0.36, 0.03, 0.11)), (1.0, V3(0.48, 0.06, 0.15)),
    ])
    c = mix(c, V3(0.09, 0.02, 0.10), 0.35 * smooth(0.5, 0.9, l.cell) * l.mound)
    let seed = worley(V3(x * 7.5, 3.1, z * 7.5))
    let pip = smooth(0.2, 0.09, seed.dist) * smooth(0.62, 0.8, seed.id)
    c = mix(c, V3(0.50, 0.33, 0.22), 0.6 * pip)
    let cell = worley(V3(x * 2.3, 1.5, z * 2.3))
    let foamMask = smooth(0.56, 0.72, fbm(p * 0.7 + V3(9, 0, 2), 2)) * (1 - l.mound)
    let ring = smooth(0.20, 0.30, cell.dist) * smooth(0.42, 0.34, cell.dist)
    c = mix(c, V3(0.58, 0.20, 0.34), ring * foamMask * 0.6)
    let rough = 0.045 + 0.2 * ring * foamMask + 0.05 * nMid + 0.12 * pip
    let h = 0.055 * bead + 0.012 * nMid + 0.02 * pip + 0.03 * ring * foamMask
    var ao: Float = mix(0.3, 1, l.open)
    ao *= mix(0.55, 1, smooth(10.5, 9.9, hypot(x, z)))
    ao *= 0.75 + 0.25 * l.mound
    c *= 0.62 + 0.38 * ao
    return Sample(color: c, rough: rough, height: h, ao: ao)
}

func wood(_ p: V3) -> Sample {
    let pz = (p.z + 40) / 5.8
    let k = pz.rounded(.down)
    let fz = pz - k
    let ki = Int32(k)
    let h1 = hash01(ki, 7, 1), h2 = hash01(ki, 3, 9)
    let cy = -6 - 22 * h1
    let cz = (h2 - 0.5) * 14
    let lz = (fz - 0.5) * 5.8
    let warp = fbm(V3(p.x * 0.06, k * 3.3, lz * 0.25), 3)
    let detail = fbm(V3(p.x * 0.5, p.y * 2, lz * 2 + k * 11), 2)
    let rho = hypot(p.y - cy, lz - cz) + warp * 1.1 + 0.08 * detail
    let ringPos = rho / 0.17
    let fr = ringPos - ringPos.rounded(.down)
    let late = smooth(0.5, 0.93, fr) * smooth(1.0, 0.96, fr)
    let fiber = fbm(V3(p.x * 0.5, p.y * 13, lz * 13 + k * 5), 2)
    let pores = smooth(0.70, 0.9, vnoise(V3(p.x * 1.1, p.y * 22, lz * 22 + k)))
    let light = V3(0.50, 0.33, 0.20), dark = V3(0.22, 0.12, 0.065)
    var c = mix(light, dark, clamp01(0.38 * late + 0.45 * (fiber - 0.5) + 0.2 + 0.3 * h1))
    c *= 1 - 0.35 * pores
    let glue = smooth(0.006, 0.0, min(fz, 1 - fz))
    c *= 1 - 0.45 * glue
    let rough = 0.46 + 0.2 * pores - 0.08 * late + 0.06 * (fiber - 0.5)
    let h = -0.006 * pores - 0.003 * late + 0.002 * fiber - 0.01 * glue
    return Sample(color: c, rough: rough, height: h)
}

let dishProfile: [V2] = [
    V2(0.0, 0.25), V2(7.4, 0.25), V2(7.7, 0.0), V2(8.5, 0.0), V2(8.9, 0.35), V2(10.2, 2.0), V2(11.3, 3.7),
    V2(11.75, 4.35), V2(12.2, 4.5), V2(12.3, 4.75), V2(12.0, 4.95), V2(11.5, 4.9), V2(11.0, 4.5), V2(10.0, 2.6),
    V2(8.9, 1.0), V2(8.2, 0.75), V2(4.0, 0.75), V2(0.0, 0.75),
]
let dishSegments = Float(dishProfile.count - 1)
let dishFlutes: Float = 40

func catmull(_ pts: [V2], _ t: Float) -> V2 {
    let n = pts.count - 1
    let f = min(max(t, 0), 1) * Float(n)
    let i = min(Int(f), n - 1)
    let k = f - Float(i)
    let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, n)]
    let k2 = k * k, k3 = k2 * k
    let a = 2 * p1
    let b = (p2 - p0) * k
    let c = (2 * p0 - 5 * p1 + 4 * p2 - p3) * k2
    let d = (3 * p1 - p0 - 3 * p2 + p3) * k3
    return 0.5 * (a + b + c + d)
}

func dishSample(_ u: Float, _ v: Float) -> (pos: V3, wave: Float, amp: Float, seg: Float) {
    let theta = 2 * PI * u
    let seg = v * Float(dishProfile.count - 1)
    var pr = catmull(dishProfile, v)
    let amp = smooth(4.0, 5.0, seg) * smooth(7.4, 6.4, seg)
    let wave = cos(dishFlutes * theta)
    pr.x -= 0.3 * amp * (0.5 - 0.5 * wave)
    pr.x = max(pr.x, 0.02)
    return (V3(cos(theta) * pr.x, boardTop + max(pr.y, 0), -sin(theta) * pr.x), wave, amp, seg)
}

func dishShade(_ a: Float, _ b: Float) -> Sample {
    let s = dishSample(a, b)
    let p = s.pos
    let speck = worley(p * 5.5)
    let nLo = fbm(p * 0.8, 3)
    var c = mix(V3(0.97, 0.95, 0.90), V3(0.93, 0.90, 0.82), nLo)
    let pool = s.amp * (0.5 - 0.5 * s.wave)
    c = mix(c, V3(0.86, 0.79, 0.64), 0.45 * pool)
    let lipBreak = smooth(8.0, 9.0, s.seg) * smooth(10.6, 9.6, s.seg)
    c = mix(c, V3(0.62, 0.45, 0.28), 0.5 * lipBreak * (0.5 + 0.5 * nLo))
    let dot = smooth(0.11, 0.05, speck.dist) * smooth(0.5, 0.7, speck.id)
    c = mix(c, V3(0.36, 0.25, 0.16), 0.8 * dot)
    var rough: Float = 0.12 + 0.05 * nLo
    var h: Float = 0.004 * nLo
    let raw = smooth(4.3, 3.7, s.seg)
    if raw > 0 {
        let grit = fbm(p * 22, 3)
        c = mix(c, mix(V3(0.72, 0.60, 0.46), V3(0.60, 0.48, 0.36), grit), raw)
        rough = mix(rough, 0.85, raw)
        h += 0.006 * grit * raw
    }
    var ao = 1 - 0.55 * smooth(5.6, 7.5, s.seg) * smooth(8.6, 7.8, s.seg)
    ao *= 1 - 0.2 * pool
    ao *= mix(0.5, 1, smooth(3.2, 4.9, s.seg))
    let inside = smooth(12.3, 13.2, s.seg)
    if inside > 0 {
        let smear = smooth(0.3, 0.52, fbm(p * 1.3 + V3(2, 9, 4), 3)) * inside
        c = mix(c, mix(V3(0.42, 0.07, 0.18), V3(0.24, 0.02, 0.09), fbm(p * 4, 2)), 0.75 * smear)
        let grease = smooth(0.5, 0.7, fbm(p * 2.4 + V3(7, 1, 3), 2)) * inside * (1 - smear)
        c = mix(c, V3(0.86, 0.74, 0.5), 0.35 * grease)
        rough = mix(rough, 0.1, smear)
        h += 0.012 * smear
        ao *= mix(1, 0.62, smooth(12.6, 14.6, s.seg))
    }
    c *= 0.8 + 0.2 * ao
    return Sample(color: c, rough: rough, height: h, ao: ao)
}

struct Leaf {
    let origin: V3
    let dir: V3
    let length: Float
    let width: Float
    let seed: Float
    let curl: Float

    func sample(_ u: Float, _ v: Float) -> V3 {
        let s = 2 * v - 1
        let side = simd_cross(V3(0, 1, 0), dir)
        let saw = (u * 13) - (u * 13).rounded(.down)
        let w = width * pow(max(sin(PI * pow(u, 0.75)), 0), 0.9) * (1 + 0.10 * (saw - 0.5) * abs(s))
        let lat = s * w
        let quilt = 0.035 * sin(u * 8 * 2 * PI - abs(s) * 5) * abs(s)
        let h = 0.06 + 0.22 * (lat * lat) / (width * width) * 1.6 + curl * u * u + quilt
            + 0.05 * (vnoise(V3(u * 3, s * 2, seed)) - 0.5)
        return origin + dir * (length * u) + side * lat + V3(0, h, 0)
    }

    func shade(_ a: Float, _ b: Float) -> Sample {
        let s = 2 * b - 1
        let p = sample(a, b)
        let f = a * 8 - abs(s) * 1.5
        let fr = abs(f - f.rounded(.down) - 0.5)
        let lateral = smooth(0.44, 0.5, fr) * smooth(0.02, 0.2, abs(s))
        let midrib = smooth(0.07, 0.0, abs(s))
        let vein = max(lateral * 0.8, midrib)
        let n = fbm(p * 5, 3)
        var c = mix(V3(0.10, 0.25, 0.07), V3(0.20, 0.38, 0.11), n)
        c = mix(c, V3(0.45, 0.58, 0.26), vein * 0.8)
        c *= 0.85 + 0.3 * smooth(0, 1, abs(s))
        return Sample(color: c, rough: 0.42 + 0.2 * n, height: -0.02 * vein + 0.006 * n)
    }
}

func basis(_ n: V3) -> (V3, V3) {
    let helper: V3 = abs(n.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
    let t = simd_normalize(simd_cross(helper, n))
    return (t, simd_cross(n, t))
}

func paletteUV(_ column: Int, _ v: Float) -> V2 {
    V2((Float(column) + 0.5) / Float(paletteColumns), 1 - (0.02 + 0.96 * v))
}

func addDrupelet(_ m: inout Mesh, center c: V3, normal n: V3, radius r: Float, column: Int, rings: Int, segs: Int) {
    let (t, bt) = basis(n)
    let maxAngle: Float = 2.0
    let squash: Float = 0.92
    let base = UInt32(m.pos.count)
    m.pos.append(c + n * (r * squash))
    m.nrm.append(n)
    m.uv.append(paletteUV(column, 0))
    for i in 1...rings {
        let alpha = maxAngle * Float(i) / Float(rings)
        let sa = sin(alpha), ca = cos(alpha)
        for s in 0..<segs {
            let beta = 2 * PI * Float(s) / Float(segs)
            let dir = t * (sa * cos(beta)) + bt * (sa * sin(beta)) + n * ca
            m.pos.append(c + (t * (sa * cos(beta)) + bt * (sa * sin(beta))) * r + n * (ca * r * squash))
            m.nrm.append(dir)
            m.uv.append(paletteUV(column, Float(i) / Float(rings)))
        }
    }
    let sg = UInt32(segs)
    for s in 0..<sg {
        m.idx += [base, base + 1 + s, base + 1 + (s + 1) % sg]
    }
    for i in 0..<UInt32(rings - 1) {
        let r0 = base + 1 + i * sg, r1 = r0 + sg
        for s in 0..<sg {
            let s1 = (s + 1) % sg
            m.idx += [r0 + s, r1 + s, r1 + s1, r0 + s, r1 + s1, r0 + s1]
        }
    }
}

func addEllipsoid(_ m: inout Mesh, center: V3, axis: V3, t1: V3, t2: V3, radius: Float, half: Float, column: Int, v: Float) {
    let nu = 12, nv = 8
    let base = UInt32(m.pos.count)
    for j in 0...nv {
        let a = PI * Float(j) / Float(nv)
        for i in 0...nu {
            let b = 2 * PI * Float(i) / Float(nu)
            let l = V3(sin(a) * cos(b), cos(a), sin(a) * sin(b))
            m.pos.append(center + t1 * (l.x * radius) + axis * (l.y * half) + t2 * (l.z * radius))
            m.nrm.append(simd_normalize(t1 * (l.x / radius) + axis * (l.y / half) + t2 * (l.z / radius)))
            m.uv.append(paletteUV(column, v))
        }
    }
    for j in 0..<UInt32(nv) {
        for i in 0..<UInt32(nu) {
            let a = base + j * UInt32(nu + 1) + i, b = a + 1, d = a + UInt32(nu + 1), c = d + 1
            m.idx += [a, b, c, a, c, d]
        }
    }
}

func addBerry(
    _ m: inout Mesh, center: V3, axis: V3, length: Float, radius: Float, count: Int, seed: UInt64,
    cooked: Bool, rings: Int, segs: Int, keep: ((V3, Float) -> Bool)? = nil
) {
    var rng = RNG(seed)
    let ax = simd_normalize(axis)
    let (t1, t2) = basis(ax)
    let hl = length / 2
    let p: Float = 1.6
    let area = 4 * PI * pow((pow(radius, 2 * p) + 2 * pow(radius * hl, p)) / 3, 1 / p)
    let baseR = (area / (Float(count) * PI)).squareRoot() * 1.10
    let spin = rng.range(0, 2 * PI)
    var any = false
    for k in 0..<count {
        let zc = 1 - 2 * (Float(k) + 0.5) / Float(count)
        let st = (1 - zc * zc).squareRoot()
        let phi = Float(k) * 2.39996 + spin + rng.range(-0.12, 0.12)
        let egg = 1 + 0.14 * zc - 0.10 * zc * zc
        let lx = radius * egg * st * cos(phi), lz = radius * egg * st * sin(phi), ly = hl * zc
        let nl = simd_normalize(V3(lx / (radius * radius), ly / (hl * hl), lz / (radius * radius)))
        let n = t1 * nl.x + ax * nl.y + t2 * nl.z
        let r = baseR * rng.range(0.86, 1.14) * (1 - 0.3 * smooth(0.55, 1.0, zc))
        let pick = rng.next()
        let column: Int
        if cooked {
            column = 8 + min(Int(pick * 6), 5)
        } else {
            column = pick > 0.965 ? 7 : min(Int(pick * 7.25), 6)
        }
        let c = center + t1 * lx + ax * ly + t2 * lz - n * (r * 0.35)
        if let keep, !keep(c, r) { continue }
        any = true
        addDrupelet(&m, center: c, normal: n, radius: r, column: column, rings: rings, segs: segs)
    }
    if any {
        addEllipsoid(&m, center: center, axis: ax, t1: t1, t2: t2, radius: radius * 0.84, half: hl * 0.84, column: 15, v: 0.5)
    }
    if !cooked {
        let top = center + ax * (hl * 0.93)
        let base = UInt32(m.pos.count)
        let n = 10
        m.pos.append(top + ax * 0.16)
        m.nrm.append(ax)
        m.uv.append(paletteUV(14, 0.15))
        for i in 0..<n {
            let b = 2 * PI * Float(i) / Float(n)
            let rad: Float = i % 2 == 0 ? 0.30 : 0.17
            let d = t1 * cos(b) + t2 * sin(b)
            m.pos.append(top + d * rad + ax * 0.02)
            m.nrm.append(simd_normalize(ax + d * 0.6))
            m.uv.append(paletteUV(14, 0.6))
        }
        for i in 0..<UInt32(n) {
            m.idx += [base, base + 1 + (i + 1) % UInt32(n), base + 1 + i]
        }
    }
}

func addDome(_ m: inout Mesh, center c: V3, radius r: Float) {
    let rings = 4, segs = 10
    let base = UInt32(m.pos.count)
    m.pos.append(c + V3(0, r, 0))
    m.nrm.append(V3(0, 1, 0))
    m.uv.append(V2(0.5, 0.5))
    for i in 1...rings {
        let alpha = (PI / 2) * Float(i) / Float(rings)
        for s in 0..<segs {
            let beta = 2 * PI * Float(s) / Float(segs)
            let d = V3(sin(alpha) * sin(beta), cos(alpha), sin(alpha) * cos(beta))
            m.pos.append(c + d * r)
            m.nrm.append(d)
            m.uv.append(V2(0.5, 0.5))
        }
    }
    let sg = UInt32(segs)
    for s in 0..<sg { m.idx += [base, base + 1 + s, base + 1 + (s + 1) % sg] }
    for i in 0..<UInt32(rings - 1) {
        let r0 = base + 1 + i * sg, r1 = r0 + sg
        for s in 0..<sg {
            let s1 = (s + 1) % sg
            m.idx += [r0 + s, r1 + s, r1 + s1, r0 + s, r1 + s1, r0 + s1]
        }
    }
}

func addCrystal(_ m: inout Mesh, base: V3, normal: V3, size: Float, rng: inout RNG) {
    let tilt = V3(rng.range(-0.35, 0.35), 0, rng.range(-0.35, 0.35))
    let ay = simd_normalize(normal + tilt)
    let (bx, bz) = basis(ay)
    let spin = rng.range(0, 2 * PI)
    let ax = bx * cos(spin) + bz * sin(spin)
    let az = simd_cross(ax, ay)
    let half = V3(size * rng.range(0.7, 1.3), size * rng.range(0.5, 0.9), size * rng.range(0.9, 1.9))
    let shear = V2(rng.range(-0.45, 0.45), rng.range(-0.3, 0.3))
    let center = base + ay * (half.y * 0.5)
    var corners: [V3] = []
    for k in 0..<8 {
        var l = V3(k & 1 == 0 ? -1 : 1, k & 2 == 0 ? -1 : 1, k & 4 == 0 ? -1 : 1)
        l *= V3(rng.range(0.74, 1.18), rng.range(0.8, 1.12), rng.range(0.74, 1.18))
        l.x += shear.x * l.y
        l.z += shear.y * l.y
        corners.append(center + ax * (l.x * half.x) + ay * (l.y * half.y) + az * (l.z * half.z))
    }
    let quads: [[Int]] = [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
    for q in quads {
        for tri in [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] {
            let a = corners[tri[0]]
            var b = corners[tri[1]], c = corners[tri[2]]
            var n = simd_cross(b - a, c - a)
            if simd_dot(n, (a + b + c) / 3 - center) < 0 {
                swap(&b, &c)
                n = -n
            }
            n = simd_normalize(n)
            let i = UInt32(m.pos.count)
            for v in [a, b, c] {
                m.pos.append(v)
                m.nrm.append(n)
                m.uv.append(V2(0.5, 0.5))
            }
            m.idx += [i, i + 1, i + 2]
        }
    }
}

func addBox(_ m: inout Mesh, center: V3, ax: V3, ay: V3, az: V3, half: V3) {
    let faces: [(V3, V3, V3)] = [(ax, ay, az), (-ax, az, ay), (ay, az, ax), (-ay, ax, az), (az, ax, ay), (-az, ay, ax)]
    func extent(_ v: V3) -> Float {
        abs(simd_dot(v, ax)) * half.x + abs(simd_dot(v, ay)) * half.y + abs(simd_dot(v, az)) * half.z
    }
    for (n, u, v) in faces {
        let base = UInt32(m.pos.count)
        let c = center + n * extent(n)
        let eu = u * extent(u), ev = v * extent(v)
        for (su, sv) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
            m.pos.append(c + eu * su + ev * sv)
            m.nrm.append(n)
            m.uv.append(V2(0.5, 0.5))
        }
        m.idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    }
}

func randomFrame(_ rng: inout RNG) -> (V3, V3, V3) {
    let a = simd_normalize(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) + V3(0.01, 0, 0))
    let (b, c) = basis(a)
    return (a, b, c)
}

func addCrumb(_ m: inout Mesh, center: V3, size: Float, uv: V2, rng: inout RNG) {
    let g: Float = 1.618
    let raw: [V3] = [
        V3(-1, g, 0), V3(1, g, 0), V3(-1, -g, 0), V3(1, -g, 0), V3(0, -1, g), V3(0, 1, g),
        V3(0, -1, -g), V3(0, 1, -g), V3(g, 0, -1), V3(g, 0, 1), V3(-g, 0, -1), V3(-g, 0, 1),
    ]
    let tris: [UInt32] = [
        0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
        3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
    ]
    let base = UInt32(m.pos.count)
    let stretch = V3(rng.range(0.7, 1.3), rng.range(0.5, 0.9), rng.range(0.7, 1.3))
    for v in raw {
        let d = simd_normalize(v)
        let k = size * rng.range(0.75, 1.2)
        m.pos.append(center + d * stretch * k)
        m.nrm.append(d)
        m.uv.append(uv)
    }
    m.idx += tris.map { $0 + base }
}

struct PieModel {
    var meshes: [Mesh]
    var pie: Atlas
    var serve: Atlas
    var jam: Atlas
    var cut: Atlas?
    var show: ShowData?
}

func buildPie(sliced: Bool) -> PieModel {
    let pie = Atlas(size: 4096, fill: V3(0.8, 0.6, 0.3))
    let serve = Atlas(size: 4096, fill: V3(0.4, 0.3, 0.2))
    let jam = Atlas(size: 2048, fill: V3(0.1, 0.01, 0.05))
    var meshes: [Mesh] = []
    var rng = RNG(20261214)

    // Board
    do {
        let topRect = serve.rect(8, 8, 2032, 2032)
        let bottomRect = serve.rect(2064, 8, 1016, 1016)
        let edgeRect = serve.rect(8, 2064, 4080, 150)
        let R = boardRadius, bevel: Float = 0.35
        var m = Mesh("Board", material: "Serveware")
        let us = linspace(128)
        m.addGrid(us: us, vs: linspace(14), wrapU: true, rect: topRect, uvMap: { _, _, p in (0.5 + p.x / (2 * R), 0.5 - p.z / (2 * R)) }) { u, v in
            let r = (R - bevel) * (1 - v)
            return V3(cos(2 * PI * u) * r, boardTop, -sin(2 * PI * u) * r)
        }
        m.addGrid(us: us, vs: linspace(4), wrapU: true, fallbackNormal: V3(0, -1, 0), rect: bottomRect, uvMap: { _, _, p in (0.5 + p.x / (2 * R), 0.5 + p.z / (2 * R)) }) { u, v in
            let r = (R - bevel) * v
            return V3(cos(2 * PI * u) * r, 0, -sin(2 * PI * u) * r)
        }
        let edge: (Float, Float) -> V3 = { u, v in
            let total = PI * bevel + (boardTop - 2 * bevel)
            var d = v * total
            var r: Float, y: Float
            let arc = PI * bevel / 2
            if d < arc {
                let a = d / bevel
                r = R - bevel + bevel * sin(a)
                y = bevel - bevel * cos(a)
            } else if d < arc + boardTop - 2 * bevel {
                d -= arc
                r = R
                y = bevel + d
            } else {
                d -= arc + boardTop - 2 * bevel
                let a = d / bevel
                r = R - bevel + bevel * cos(a)
                y = boardTop - bevel + bevel * sin(a)
            }
            return V3(cos(2 * PI * u) * r, y, -sin(2 * PI * u) * r)
        }
        m.addGrid(us: us, vs: linspace(12), wrapU: true, rect: edgeRect, edge)
        meshes.append(m)
        serve.bake(topRect, metric: (2 * R, 2 * R)) { a, b in
            var s = wood(V3((2 * a - 1) * R, boardTop, (1 - 2 * b) * R))
            let x = (2 * a - 1) * R, z = (1 - 2 * b) * R
            let r = hypot(x, z)
            var ao = 1 - 0.72 * smooth(13.3, 8.8, r)
            for spot in berrySpots {
                let q = polar(spot.0, spot.1, 0)
                ao *= 1 - 0.6 * smooth(1.6, 0.3, hypot(x - q.x, z - q.z))
            }
            s.ao = ao
            s.color *= 0.82 + 0.18 * ao
            let ring = fbm(V3(x * 0.6, 0, z * 0.6), 3)
            let spot = smooth(0.66, 0.72, ring) * smooth(13.0, 14.0, r) * smooth(16.5, 15, r)
            let juice = spot * smooth(0.6, 0.8, vnoise(V3(x * 0.21, 8, z * 0.21)))
            s.color = mix(s.color, V3(0.20, 0.02, 0.09), 0.85 * juice)
            s.rough = mix(s.rough, 0.12, juice)
            return s
        }
        serve.bake(bottomRect, metric: (2 * R, 2 * R)) { a, b in
            wood(V3((2 * a - 1) * R, 0, (2 * b - 1) * R))
        }
        serve.bake(edgeRect, metric: (2 * PI * R, boardTop + 0.4), wrapU: true) { a, b in wood(edge(a, b)) }
    }

    // Dish
    do {
        let rect = serve.rect(8, 2240, 4080, 1100)
        var m = Mesh("Dish", material: "Serveware")
        m.addGrid(us: linspace(Int(dishFlutes) * 7), vs: linspace(110), wrapU: true, fallbackNormal: V3(0, -1, 0), rect: rect) { u, v in
            dishSample(u, v).pos
        }
        meshes.append(m)
        serve.bake(rect, metric: (66, 28), wrapU: true, dishShade)
    }

    // Lattice
    var strips: [Strip] = []
    for i in 0..<6 { strips.append(Strip(alongX: true, index: i, center: stripCenters[i], seed: Float(i) * 7.3 + 1)) }
    for j in 0..<6 { strips.append(Strip(alongX: false, index: j, center: stripCenters[j], seed: Float(j) * 5.9 + 50)) }
    for (k, strip) in strips.enumerated() {
        let rect = pie.rect(8, 8 + k * 232, 4080, 216)
        var m = Mesh(String(format: "LatticeStrip%02d", k + 1), material: "Pie")
        let nu = max(48, Int(2 * strip.halfLength / 0.11))
        m.addGrid(us: linspace(nu), vs: Strip.vSamples, wrapU: false, rect: rect) { u, v in strip.sample(u, v).pos }
        meshes.append(m)
        pie.bake(rect, metric: (2 * strip.halfLength, Strip.perimeter)) { a, b in strip.shade(a, b) }
    }

    // Rim
    let rimRect = pie.rect(8, 2800, 4080, 440)
    do {
        var m = Mesh("CrustRim", material: "Pie")
        m.addGrid(us: linspace(26 * 20), vs: linspace(28), wrapU: true, rect: rimRect) { u, v in rimSample(u, v).pos }
        meshes.append(m)
        pie.bake(rimRect, metric: (72.5, 5.8), wrapU: true, rimShade)
    }

    // Jam
    do {
        let rect = jam.rect(8, 8, 2032, 2032)
        var m = Mesh("Filling", material: "Filling")
        m.addGrid(us: linspace(384), vs: linspace(120), wrapU: true, rect: rect, uvMap: { _, _, p in (0.5 + p.x / (2 * fillRadius), 0.5 - p.z / (2 * fillRadius)) }) { u, v in
            let r = fillRadius * v
            let x = cos(2 * PI * u) * r, z = sin(2 * PI * u) * r
            return V3(x, jamY(x, z), z)
        }
        meshes.append(m)
        jam.bake(rect, metric: (2 * fillRadius, 2 * fillRadius), jamShade)
    }

    // Cooked berries in the filling
    do {
        var m = Mesh("FillingBerries", material: "BerryCooked")
        var spots: [(V2, Float)] = []
        for mx in -3...3 {
            for mz in -3...3 {
                let c = V2(Float(mx) * pitch, Float(mz) * pitch)
                if simd_length(c) > 9.7 { continue }
                spots.append((c + V2(rng.range(-0.3, 0.3), rng.range(-0.3, 0.3)), rng.range(-0.86, -0.72)))
                if rng.next() < 0.5 {
                    spots.append((c + V2(rng.range(-0.9, 0.9), rng.range(-0.9, 0.9)), rng.range(-0.95, -0.82)))
                }
            }
        }
        var attempts = 0, extra = 0
        while extra < 12 && attempts < 20000 {
            attempts += 1
            let a = rng.range(0, 2 * PI), r = 10.1 * rng.next().squareRoot()
            let p = V2(cos(a) * r, sin(a) * r)
            if spots.contains(where: { simd_distance($0.0, p) < 1.25 }) { continue }
            spots.append((p, rng.range(-0.95, -0.8)))
            extra += 1
        }
        for (k, spot) in spots.enumerated() {
            let p = spot.0
            let yaw = rng.range(0, 2 * PI)
            let axis = V3(cos(yaw), rng.range(-0.35, 0.35), sin(yaw))
            let center = V3(p.x, jamY(p.x, p.y) + spot.1, p.y)
            addBerry(
                &m, center: center, axis: axis, length: rng.range(1.9, 2.4), radius: rng.range(0.78, 0.9),
                count: 54, seed: UInt64(1000 + k), cooked: true, rings: 4, segs: 8
            ) { c, r in
                if hypot(c.x, c.z) > 10.45 { return false }
                if c.y + r * 0.9 < jamY(c.x, c.z) { return false }
                if gapDistance(c.x, c.z) > 0.5 { return false }
                if c.y + r * 1.05 > stripBottom(c.x, c.z) { return false }
                return true
            }
        }
        meshes.append(m)

        var foam = Mesh("JamFoam", material: "JamFoam")
        for mx in -3...3 {
            for mz in -3...3 {
                let c = V2(Float(mx) * pitch, Float(mz) * pitch)
                if simd_length(c) > 9.7 { continue }
                for _ in 0..<9 {
                    let side = rng.next() < 0.5
                    let edge: Float = (rng.next() < 0.5 ? -1 : 1) * rng.range(0.45, 0.86)
                    let run = rng.range(-0.86, 0.86)
                    let p = c + (side ? V2(edge, run) : V2(run, edge))
                    if spots.contains(where: { simd_distance($0.0, p) < 0.5 && $0.1 > -0.7 }) { continue }
                    let r = rng.range(0.035, 0.11)
                    addDome(&foam, center: V3(p.x, jamY(p.x, p.y) - r * 0.25, p.y), radius: r)
                }
            }
        }
        meshes.append(foam)
    }

    // Fresh berries and leaves on the board
    do {
        for (k, spot) in berrySpots.enumerated() {
            var m = Mesh("FreshBerry\(k + 1)", material: "BerryFresh")
            let radius = rng.range(0.95, 1.08)
            let yaw = rng.range(0, 2 * PI)
            let axis = V3(cos(yaw), rng.range(0.0, 0.3), sin(yaw))
            addBerry(
                &m, center: polar(spot.0, spot.1, boardTop + radius + 0.13), axis: axis,
                length: rng.range(2.5, 2.9), radius: radius, count: 86, seed: UInt64(77 + k),
                cooked: false, rings: 6, segs: 12)
            meshes.append(m)
        }
        let leaves: [(Float, Float, Float, Float)] = [(15.4, 25, 115, 4.4), (15.6, 66, 320, 3.8), (15.3, 195, 120, 4.2)]
        var m = Mesh("Leaves", material: "Pie")
        for (k, l) in leaves.enumerated() {
            let rect = pie.rect(848, 3256 + k * 272, 1400, 256)
            let heading = l.2 * PI / 180
            let leaf = Leaf(
                origin: polar(l.0, l.1, boardTop), dir: V3(cos(heading), 0, sin(heading)), length: l.3,
                width: l.3 * 0.3, seed: Float(k) * 3.1, curl: 0.35 + 0.2 * Float(k))
            let us = linspace(40), vs = linspace(16)
            m.addGrid(us: us, vs: vs, wrapU: false, rect: rect) { u, v in leaf.sample(u, v) }
            m.addGrid(us: us, vs: vs, wrapU: false, flip: true, rect: rect) { u, v in leaf.sample(u, v) - V3(0, 0.02, 0) }
            pie.bake(rect, metric: (l.3, l.3 * 0.6)) { a, b in leaf.shade(a, b) }
        }
        meshes.append(m)
    }

    // Sanding sugar
    do {
        var clear = Mesh("SugarCrystals", material: "Sugar")
        var toasted = Mesh("SugarToasted", material: "SugarToasted")
        func crystal(_ p: V3, _ n: V3) {
            if fbm(p * 0.9 + V3(4, 0, 9), 2) < rng.range(0.36, 0.62) { return }
            let t = rng.next()
            let size = 0.010 + 0.036 * t * t * t
            if rng.next() < 0.14 {
                addCrystal(&toasted, base: p, normal: n, size: size, rng: &rng)
            } else {
                addCrystal(&clear, base: p, normal: n, size: size, rng: &rng)
            }
        }
        for strip in strips {
            let n = Int(2 * strip.halfLength * 32)
            for _ in 0..<n {
                let u = rng.range(0.03, 0.97)
                let v = mix(Strip.topRange.0, Strip.topRange.1, rng.range(0.04, 0.96))
                let s = strip.sample(u, v)
                if hypot(s.pos.x, s.pos.z) > 10.3 || strip.edgeStain(s) > 0.25 { continue }
                crystal(s.pos, V3(0, 1, 0))
            }
        }
        for _ in 0..<3800 {
            let u = rng.next(), v = rng.range(0.07, 0.43)
            let s = rimSample(u, v)
            if rimStain(s) > 0.25 { continue }
            let q = rimSample(u, v + 0.01).pos, r = rimSample(u + 0.001, v).pos
            crystal(s.pos, simd_normalize(simd_cross(r - s.pos, q - s.pos)))
        }
        meshes.append(clear)
        meshes.append(toasted)
    }

    // Crumbs
    do {
        var m = Mesh("Crumbs", material: "Pie")
        for _ in 0..<60 {
            let size = rng.range(0.05, 0.2)
            let p = polar(rng.range(13.4, 16.9), rng.range(0, 360), boardTop + size * 0.45)
            addCrumb(&m, center: p, size: size, uv: rimRect.map(rng.next(), rng.range(0.1, 0.4)), rng: &rng)
        }
        meshes.append(m)
    }

    // Jam that boiled over
    do {
        var m = Mesh("JamDrips", material: "Jam")
        let dummy = Rect(x: 0, y: 0, w: 1, h: 1, size: 1)
        var candidates: [(Float, Float)] = []
        for k in 0..<720 {
            let u = Float(k) / 720
            let n = vnoise(V3(cos(2 * PI * u) * 2.6, sin(2 * PI * u) * 2.6, 1.3))
            candidates.append((n, u))
        }
        candidates.sort { $0.0 > $1.0 }
        var chosen: [Float] = []
        for c in candidates where chosen.count < 4 {
            if chosen.contains(where: { abs($0 - c.1) < 0.03 || abs($0 - c.1) > 0.97 }) { continue }
            chosen.append(c.1)
        }
        func surface(_ u: Float, _ v: Float) -> (V3, V3) {
            let p = dishSample(u, v).pos
            let du = dishSample(u + 0.0005, v).pos - p
            let dv = dishSample(u, v + 0.0005).pos - p
            return (p, simd_normalize(simd_cross(du, dv)))
        }
        for (k, u0) in chosen.enumerated() {
            let reachesBoard = k == 0
            let vTop: Float = 9.6 / dishSegments
            let vEnd: Float = reachesBoard ? 4.15 / dishSegments : rng.range(5.2, 7.2) / dishSegments
            let width = rng.range(0.2, 0.3)
            let seed = rng.range(0, 50)
            let path: (Float) -> (V3, V3, V3, Float) = { t in
                let v = mix(vTop, vEnd, t)
                let u = u0 + 0.0025 * sin(t * 9 + seed) * t
                let (p, n) = surface(u, v)
                let (q, _) = surface(u0 + 0.0025 * sin((t + 0.01) * 9 + seed) * (t + 0.01), mix(vTop, vEnd, t + 0.01))
                let tangent = simd_normalize(q - p)
                let side = simd_normalize(simd_cross(n, tangent))
                var w = width * (0.75 + 0.5 * vnoise(V3(t * 5, seed, 0)))
                if reachesBoard {
                    w *= 1 + 0.9 * smooth(0.85, 1.0, t)
                } else {
                    w *= 1 + 0.8 * smooth(0.7, 0.92, t)
                    w *= (1 - smooth(0.93, 1.0, t)).squareRoot()
                }
                return (p, n, side, max(w, 0.002))
            }
            m.addGrid(us: linspace(64), vs: linspace(10), wrapU: false, flip: true, rect: dummy) { t, a in
                let (p, n, side, w) = path(t)
                let ang = a * PI
                return p + side * (w * cos(ang)) + n * (w * 0.45 * sin(ang) - 0.004)
            }
            if reachesBoard {
                let foot = dishSample(u0, vEnd).pos
                let out = simd_normalize(V3(foot.x, 0, foot.z))
                var pools: [(V3, Float)] = [(V3(foot.x, boardTop, foot.z) + out * 0.75, 1.05)]
                for _ in 0..<5 {
                    let a = rng.range(-1.2, 1.2)
                    let dir = V3(out.x * cos(a) - out.z * sin(a), 0, out.x * sin(a) + out.z * cos(a))
                    pools.append((pools[0].0 + dir * rng.range(1.2, 2.4), rng.range(0.08, 0.22)))
                }
                for (center, size) in pools {
                    let s2 = rng.range(0, 40)
                    m.addGrid(us: linspace(40), vs: linspace(10), wrapU: true, rect: dummy) { a, r in
                        let ang = 2 * PI * a
                        let lobes = 0.72 + 0.5 * vnoise(V3(cos(ang) * 1.3 + s2, sin(ang) * 1.3, s2))
                        let rad = size * lobes * r
                        let h = min(0.07, size * 0.22) * pow(max(1 - r * r * r * r, 0), 0.6)
                        return center + V3(cos(ang) * rad, h, sin(ang) * rad)
                    }
                }
            }
        }
        meshes.append(m)
    }

    var model = PieModel(meshes: meshes, pie: pie, serve: serve, jam: jam)
    if sliced { cutSlice(&model) }
    return model
}

func berryPalette() -> (UnsafeMutablePointer<UInt8>, Int, Int) {
    let cell = 8, w = paletteColumns * cell, h = 64
    let colors: [V3] = [
        V3(0.075, 0.055, 0.13), V3(0.05, 0.04, 0.09), V3(0.10, 0.05, 0.14), V3(0.04, 0.03, 0.07),
        V3(0.06, 0.04, 0.11), V3(0.085, 0.045, 0.12), V3(0.05, 0.035, 0.10), V3(0.32, 0.05, 0.14),
        V3(0.17, 0.02, 0.09), V3(0.23, 0.03, 0.11), V3(0.12, 0.02, 0.08), V3(0.30, 0.04, 0.14),
        V3(0.15, 0.02, 0.10), V3(0.09, 0.015, 0.06), V3(0.42, 0.50, 0.22), V3(0.03, 0.015, 0.035),
    ]
    let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: w * h * 4)
    for y in 0..<h {
        let t = Float(y) / Float(h - 1)
        for x in 0..<w {
            let col = x / cell
            var c = colors[col]
            if col < 14 {
                c *= 1 + 0.9 * smooth(0.4, 0.0, t)
                c *= 1 - 0.88 * smooth(0.5, 1.0, t)
            }
            let o = ((h - 1 - y) * w + x) * 4
            buf[o] = UInt8(clamp01(c.x) * 255)
            buf[o + 1] = UInt8(clamp01(c.y) * 255)
            buf[o + 2] = UInt8(clamp01(c.z) * 255)
            buf[o + 3] = 255
        }
    }
    return (buf, w, h)
}
