import Foundation
import simd

let args = CommandLine.arguments
guard args.count > 1 else {
    print("usage: pieforge <output-dir>")
    exit(1)
}
let started = Date()

func f(_ x: Float) -> String {
    let r = (x * 1_000_000).rounded() / 1_000_000
    return r == r.rounded() ? String(Int(r)) : "\(r)"
}

func texturedMaterial(_ root: String, _ name: String, prefix: String, clearcoat: Float = 0) -> String {
    let m = "\(root)/Materials/\(name)"
    func texture(_ node: String, _ file: String, _ space: String, _ output: String, extra: String = "") -> String {
        """
                    def Shader "\(node)"
                    {
                        uniform token info:id = "UsdUVTexture"
                        asset inputs:file = @textures/\(prefix)_\(file).jpg@
                        float2 inputs:st.connect = <\(m)/Primvar.outputs:result>
                        token inputs:sourceColorSpace = "\(space)"\(extra)
                        token inputs:wrapS = "clamp"
                        token inputs:wrapT = "clamp"
                        \(output)
                    }


        """
    }
    return """
            def Material "\(name)"
            {
                token outputs:surface.connect = <\(m)/Surface.outputs:surface>

                def Shader "Surface"
                {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor.connect = <\(m)/Albedo.outputs:rgb>
                    float inputs:roughness.connect = <\(m)/Roughness.outputs:r>
                    normal3f inputs:normal.connect = <\(m)/Normal.outputs:rgb>
                    float inputs:occlusion.connect = <\(m)/Occlusion.outputs:r>
                    float inputs:clearcoat = \(clearcoat)
                    float inputs:clearcoatRoughness = 0.03
                    float inputs:metallic = 0
                    token outputs:surface
                }

                def Shader "Primvar"
                {
                    uniform token info:id = "UsdPrimvarReader_float2"
                    string inputs:varname = "st"
                    float2 outputs:result
                }


    """
        + texture("Albedo", "albedo", "sRGB", "float3 outputs:rgb")
        + texture("Roughness", "roughness", "raw", "float outputs:r")
        + texture("Occlusion", "occlusion", "raw", "float outputs:r")
        + texture(
            "Normal", "normal", "raw", "float3 outputs:rgb",
            extra: "\n                float4 inputs:scale = (2, 2, 2, 2)\n                float4 inputs:bias = (-1, -1, -1, -1)")
        + "        }\n\n\n"
}

func berryMaterial(_ root: String, _ name: String, roughness: Float, clearcoat: Float) -> String {
    let m = "\(root)/Materials/\(name)"
    return """
            def Material "\(name)"
            {
                token outputs:surface.connect = <\(m)/Surface.outputs:surface>

                def Shader "Surface"
                {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor.connect = <\(m)/Albedo.outputs:rgb>
                    float inputs:roughness = \(roughness)
                    float inputs:clearcoat = \(clearcoat)
                    float inputs:clearcoatRoughness = 0.06
                    float inputs:metallic = 0
                    token outputs:surface
                }

                def Shader "Primvar"
                {
                    uniform token info:id = "UsdPrimvarReader_float2"
                    string inputs:varname = "st"
                    float2 outputs:result
                }

                def Shader "Albedo"
                {
                    uniform token info:id = "UsdUVTexture"
                    asset inputs:file = @textures/berry_palette.png@
                    float2 inputs:st.connect = <\(m)/Primvar.outputs:result>
                    token inputs:sourceColorSpace = "sRGB"
                    token inputs:wrapS = "clamp"
                    token inputs:wrapT = "clamp"
                    float3 outputs:rgb
                }
            }


    """
}

func plainMaterial(
    _ root: String, _ name: String, color: String, roughness: Float, clearcoat: Float, opacity: Float = 1, ior: Float = 1.5,
    metallic: Float = 0
) -> String {
    """
            def Material "\(name)"
            {
                token outputs:surface.connect = <\(root)/Materials/\(name)/Surface.outputs:surface>

                def Shader "Surface"
                {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor = \(color)
                    float inputs:roughness = \(roughness)
                    float inputs:clearcoat = \(clearcoat)
                    float inputs:clearcoatRoughness = 0.04
                    float inputs:opacity = \(opacity)
                    float inputs:ior = \(ior)
                    float inputs:metallic = \(metallic)
                    token outputs:surface
                }
            }


    """
}

func usdMatrix(_ m: simd_float4x4) -> String {
    let c = m.columns
    let t = simd_make_float3(c.3) * 0.01
    func row(_ v: SIMD4<Float>) -> String { "(\(f(v.x)), \(f(v.y)), \(f(v.z)), 0)" }
    return "( \(row(c.0)), \(row(c.1)), \(row(c.2)), (\(f(t.x)), \(f(t.y)), \(f(t.z)), 1) )"
}

func meshPrim(_ mesh: Mesh, root: String, indent: String) -> String {
    var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
    var points = "", normals = "", sts = ""
    points.reserveCapacity(mesh.pos.count * 30)
    for i in 0..<mesh.pos.count {
        let p = mesh.pos[i] * 0.01
        lo = simd_min(lo, p)
        hi = simd_max(hi, p)
        let n = mesh.nrm[i]
        let sep = i == 0 ? "" : ", "
        points += "\(sep)(\(f(p.x)), \(f(p.y)), \(f(p.z)))"
        normals += "\(sep)(\(f((n.x * 1000).rounded() / 1000)), \(f((n.y * 1000).rounded() / 1000)), \(f((n.z * 1000).rounded() / 1000)))"
        sts += "\(sep)(\(f(mesh.uv[i].x)), \(f(mesh.uv[i].y)))"
    }
    let counts = Array(repeating: "3", count: mesh.idx.count / 3).joined(separator: ", ")
    let indices = mesh.idx.map { String($0) }.joined(separator: ", ")
    let lines = [
        "def Mesh \"\(mesh.name)\" (",
        "    prepend apiSchemas = [\"MaterialBindingAPI\"]",
        ")",
        "{",
        "    uniform token subdivisionScheme = \"none\"",
        "    uniform token orientation = \"rightHanded\"",
        "    float3[] extent = [(\(f(lo.x)), \(f(lo.y)), \(f(lo.z))), (\(f(hi.x)), \(f(hi.y)), \(f(hi.z)))]",
        "    int[] faceVertexCounts = [\(counts)]",
        "    int[] faceVertexIndices = [\(indices)]",
        "    point3f[] points = [\(points)]",
        "    normal3f[] primvars:normals = [\(normals)] (",
        "        interpolation = \"vertex\"",
        "    )",
        "    texCoord2f[] primvars:st = [\(sts)] (",
        "        interpolation = \"vertex\"",
        "    )",
        "    rel material:binding = <\(root)/Materials/\(mesh.material)>",
        "}",
        "",
        "",
    ]
    return lines.map { $0.isEmpty ? "" : indent + $0 }.joined(separator: "\n")
}

func export(_ model: PieModel, name: String, to outDir: URL) throws {
    let texDir = outDir.appendingPathComponent("textures")
    try FileManager.default.createDirectory(at: texDir, withIntermediateDirectories: true)
    try model.pie.write(texDir, "pie", quality: 0.86)
    try model.serve.write(texDir, "serveware", quality: 0.84)
    try model.jam.write(texDir, "filling", quality: 0.9)
    try model.cut?.write(texDir, "cut", quality: 0.9)
    let (palette, pw, ph) = berryPalette()
    try writeImage(rgba: palette, width: pw, height: ph, to: texDir.appendingPathComponent("berry_palette.png"), quality: 1)

    let root = "/\(name)"
    let show = model.show
    var out = "#usda 1.0\n(\n    defaultPrim = \"\(name)\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n"
    if let show {
        out += "    startTimeCode = 0\n    endTimeCode = \((show.frames - 1) / 2)\n    timeCodesPerSecond = \(show.fps / 2)\n    framesPerSecond = \(show.fps / 2)\n"
    }
    out += ")\n\ndef Xform \"\(name)\" (\n    kind = \"component\"\n)\n{\n    def Scope \"Materials\"\n    {\n\n"
    out += texturedMaterial(root, "Pie", prefix: "pie")
    out += texturedMaterial(root, "Serveware", prefix: "serveware")
    out += texturedMaterial(root, "Filling", prefix: "filling", clearcoat: 1)
    out += berryMaterial(root, "BerryFresh", roughness: 0.27, clearcoat: 0.6)
    out += berryMaterial(root, "BerryCooked", roughness: 0.12, clearcoat: 1)
    out += plainMaterial(root, "Sugar", color: "(1, 0.99, 0.97)", roughness: 0.05, clearcoat: 1, opacity: 0.5, ior: 1.56)
    out += plainMaterial(root, "SugarToasted", color: "(0.95, 0.7, 0.36)", roughness: 0.1, clearcoat: 1, opacity: 0.75, ior: 1.56)
    out += plainMaterial(root, "Jam", color: "(0.085, 0.006, 0.03)", roughness: 0.2, clearcoat: 0.4)
    out += plainMaterial(root, "JamFoam", color: "(0.24, 0.035, 0.10)", roughness: 0.12, clearcoat: 1)
    if model.cut != nil {
        out += texturedMaterial(root, "CutFilling", prefix: "cut", clearcoat: 1)
        out += plainMaterial(root, "Steel", color: "(0.66, 0.67, 0.69)", roughness: 0.3, clearcoat: 0, metallic: 0.65)
    }
    out += "    }\n\n\n"

    var triangles = 0
    for mesh in model.meshes { triangles += mesh.idx.count / 3 }
    if let show {
        var order: [String] = []
        for mesh in model.meshes where !order.contains(mesh.group) { order.append(mesh.group) }
        for group in order {
            out += "    def Xform \"\(group)\"\n    {\n"
            if let k = show.groups.firstIndex(of: group) {
                out += "        matrix4d xformOp:transform.timeSamples = {\n"
                for frame in stride(from: 0, to: show.frames, by: 2) {
                    out += "            \(frame / 2): \(usdMatrix(show.tracks[k][frame])),\n"
                }
                out += "        }\n        uniform token[] xformOpOrder = [\"xformOp:transform\"]\n\n"
            }
            for mesh in model.meshes where mesh.group == group {
                out += meshPrim(mesh, root: root, indent: "        ")
            }
            out += "    }\n\n\n"
        }
    } else {
        for mesh in model.meshes { out += meshPrim(mesh, root: root, indent: "    ") }
    }
    out += "}\n"
    try out.write(to: outDir.appendingPathComponent("\(name).usda"), atomically: true, encoding: .utf8)
    print("\(name): \(model.meshes.count) meshes, \(triangles) triangles, \(Date().timeIntervalSince(started))s")

    guard let show else { return }
    func v(_ p: V3) -> String { "[\(f(p.x * 0.01)), \(f(p.y * 0.01)), \(f(p.z * 0.01))]" }
    typealias C = Choreography
    var json = "{\n"
    json += "\"fps\": \(show.fps), \"frames\": \(show.frames), \"duration\": \(f(C.duration)),\n"
    json += "\"groups\": [\(show.groups.map { "\"\($0)\"" }.joined(separator: ", "))],\n"
    json += "\"grid\": {\"nx\": \(show.nx), \"nz\": \(show.nz), \"x0\": \(f(show.x0 * 0.01)), \"z0\": \(f(show.z0 * 0.01)), \"cell\": \(f(show.cell * 0.01))},\n"
    json += "\"times\": {\"cut1\": \(f(C.cut1)), \"cut2\": \(f(C.cut2)), \"saw\": \(f(C.sawTime)), \"draw\": \(f(C.sawTime + C.rockTime + C.drawTime)), "
    json += "\"scoop\": \(f(C.scoop)), \"lift\": \(f(C.lift)), \"carry\": \(f(C.carry)), \"lower\": \(f(C.lower)), \"exit\": \(f(C.exit)), \"back\": \(f(C.back))},\n"
    json += "\"angles\": [\(f(cutAngle1)), \(f(cutAngle2))],\n"
    json += "\"pivot\": \(v(show.pivot)), \"knifeTip\": \(v(show.knifeTip)), \"plate\": \(v(plateCenter)),\n"
    json += "\"contacts\": [\(show.contacts.map { "[" + $0.map(v).joined(separator: ", ") + "]" }.joined(separator: ", "))],\n"
    json += "\"strands\": [\(show.strands.map { "{\"p\": \(v($0.pos)), \"wall\": \($0.wall), \"r\": \(f($0.radius * 0.01)), \"snap\": \(f($0.snap * 0.01))}" }.joined(separator: ", "))],\n"
    json += "\"drips\": [\(show.drips.map { "{\"p\": \(v($0.pos)), \"delay\": \(f($0.delay)), \"r\": \(f($0.size * 0.01))}" }.joined(separator: ", "))]\n"
    json += "}\n"
    try json.write(to: outDir.appendingPathComponent("SliceShow.json"), atomically: true, encoding: .utf8)

    var floats: [Float] = []
    floats.reserveCapacity(show.groups.count * show.frames * 12 + show.heights.count)
    for track in show.tracks {
        for m in track {
            let c = m.columns
            floats += [c.0.x, c.0.y, c.0.z, c.1.x, c.1.y, c.1.z, c.2.x, c.2.y, c.2.z, c.3.x * 0.01, c.3.y * 0.01, c.3.z * 0.01]
        }
    }
    floats += show.heights.map { $0 * 0.01 }
    try floats.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: outDir.appendingPathComponent("SliceShow.bin"))
}

let outDir = URL(fileURLWithPath: args[1])
let only = args.count > 2 ? args[2] : "all"
if only != "sliced" {
    try export(buildPie(sliced: false), name: "BlackberryPie", to: outDir.appendingPathComponent("whole"))
}
if only != "whole" {
    try export(buildPie(sliced: true), name: "BlackberryPieSliced", to: outDir.appendingPathComponent("sliced"))
}
