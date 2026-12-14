import AppKit
import SceneKit

enum Studio {
    private static func step(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    private static func softbox(_ lon: Float, _ lat: Float, _ lon0: Float, _ lon1: Float, _ lat0: Float, _ lat1: Float) -> Float {
        var l = lon
        let mid = (lon0 + lon1) / 2
        while l - mid > 180 { l -= 360 }
        while l - mid < -180 { l += 360 }
        let e: Float = 4
        return step(lon0 - e, lon0 + e, l) * step(lon1 + e, lon1 - e, l) * step(lat0 - e, lat0 + e, lat) * step(lat1 + e, lat1 - e, lat)
    }

    static func environment() -> CGImage {
        let width = 1024, height = 512
        var data = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let lon = ((Float(x) + 0.5) / Float(width) - 0.5) * 360
                let lat = (0.5 - (Float(y) + 0.5) / Float(height)) * 180
                var c = SIMD3<Float>(0.030, 0.026, 0.024) * (0.3 + 0.7 * step(-25, 35, lat))
                let grid = 0.82 + 0.18 * step(0.42, 0.5, abs(((lon + 80) / 13.75).truncatingRemainder(dividingBy: 1) - 0.5))
                c += SIMD3<Float>(1.0, 0.93, 0.82) * 11 * softbox(lon, lat, -80, -25, 28, 68) * grid
                c += SIMD3<Float>(0.55, 0.68, 0.9) * 1.6 * softbox(lon, lat, 50, 105, 0, 55)
                c += SIMD3<Float>(1.0, 0.86, 0.72) * 5 * softbox(lon, lat, 150, 205, 16, 40)
                c += SIMD3<Float>(1.0, 0.55, 0.25) * 0.5 * softbox(lon, lat, -150, -110, -5, 20)
                c += SIMD3<Float>(0.9, 0.92, 1.0) * 0.5 * step(68, 88, lat)
                let o = (y * width + x) * 4
                data[o] = c.x
                data[o + 1] = c.y
                data[o + 2] = c.z
            }
        }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let provider = CGDataProvider(data: data.withUnsafeBufferPointer { Data(buffer: $0) } as CFData)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16,
            space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}
