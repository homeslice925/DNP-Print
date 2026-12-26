import AppKit

enum ChartMode: String, CaseIterable {
    case raw = "Device RGB", base = "Base ICC", adjusted = "Adjusted ICC"
}
struct RGB: Equatable {
    var r: Int
    var g: Int
    var b: Int
    init(_ r: Int, _ g: Int, _ b: Int) { self.r = r; self.g = g; self.b = b }
    init(_ gray: Int) { self.init(gray, gray, gray) }
    var channels: [Int] { [r, g, b] }
    var text: String { "\(r)  \(g)  \(b)" }
    var color: CGColor { CGColor(colorSpace: ColorEngine.sRGB, components: [CGFloat(r)/255, CGFloat(g)/255, CGFloat(b)/255, 1])! }
    func adding(_ level: Int) -> RGB {
        let v = channels.map { min(255, max(0, $0 + level)) }
        return RGB(v[0], v[1], v[2])
    }
}

struct Tone: Equatable, Codable {
    var midtones = 0
    var shadows = 0
    var red = 0
    var green = 0
    var blue = 0
    static let lift = Tone(midtones: 14, shadows: 9)
    var label: String { "M\(midtones) S\(shadows) R\(red) G\(green) B\(blue)" }

    // Two monotone power curves, with pinned black and white. The first
    // curve affects only shadows, preserving separation near paper white.
    func tables() -> [UInt16] {
        var values = [UInt16]()
        values.reserveCapacity(3 * 65536)
        let dark = exp(-Double(shadows)/100)
        for channel in [red, green, blue] {
            let power = exp(-Double(midtones + channel)/100)
            for i in 0...65535 {
                let x = Double(i)/65535
                let y = x < 0.55 ? 0.55 * pow(x/0.55, dark) : x
                values.append(UInt16(clamping: Int((pow(y, power) * 65535).rounded())))
            }
        }
        return values
    }
}

struct ColorPlan: Equatable, Codable {
    static let folder = URL(fileURLWithPath: "/Library/Printers/DNP/DNP-DS.bundle/Contents/icc/DS620")
    static let standard = folder.appendingPathComponent("DS620_cAM.icc")
    var url: URL = ColorPlan.standard
    var tone = Tone()
    var name: String { url.deletingPathExtension().lastPathComponent }
    var summary: String { name + (tone == Tone() ? "" : "  ·  " + tone.label) }
    static var profiles: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return [standard] + files.filter { ["icc","icm"].contains($0.pathExtension.lowercased()) && $0.path != standard.path }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func data() throws -> Data {
        guard url.isFileURL, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 128 && size < 32_000_000, let data = try? Data(contentsOf: url) else {
            throw PrintError("Can’t read \(url.lastPathComponent). Choose an available DS620 ICC profile.")
        }
        return data
    }
    func adjustedICC(_ original: Data) throws -> Data {
        let table = tone.tables()
        let capacity = original.count + 65536
        var output = Data(count: capacity)
        var length = UInt32(capacity)
        let ok = original.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { out in
                dnpEditICC(input.baseAddress, UInt32(original.count), table, "DNP Print \(name) \(tone.label)",
                           out.baseAddress, &length)
            }
        }
        guard ok && length <= capacity else {
            throw PrintError("Choose a DNP v2 RGB printer profile with 16-bit output tables. Display profiles and unsupported ICC layouts can’t be edited.")
        }
        output.count = Int(length)
        return output
    }
}

struct Observation: Equatable {
    let id: String
    let expected: RGB
    let matched: RGB
}

final class ColorEngine {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let format = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    private let forward: UnsafeMutableRawPointer?
    private let reverse: UnsafeMutableRawPointer
    private let originalForward: UnsafeMutableRawPointer
    let mode: ChartMode

    init(_ plan: ColorPlan, mode: ChartMode = .adjusted) throws {
        self.mode = mode
        let base = try plan.data()
        let output = mode == .adjusted && plan.tone != Tone() ? try plan.adjustedICC(base) : base
        func make(_ data: Data, proof: Bool) -> UnsafeMutableRawPointer? {
            data.withUnsafeBytes { dnpOpenTransform($0.baseAddress, UInt32(data.count), proof) }
        }
        let a = make(base, proof: true), b = make(base, proof: false)
        let c = mode == .raw ? nil : make(output, proof: false)
        guard let a, let b, mode == .raw || c != nil else {
            dnpCloseTransform(a); dnpCloseTransform(b); dnpCloseTransform(c)
            throw PrintError("This is not a usable RGB printer profile. Choose a DS620 ICC or ICM file.")
        }
        reverse = a; originalForward = b; forward = c
    }
    deinit { dnpCloseTransform(forward); dnpCloseTransform(reverse); dnpCloseTransform(originalForward) }

    func device(_ rgb: RGB, base: Bool = false) -> RGB {
        var out = [UInt8](repeating: 0, count: 3)
        dnpConvert(base ? originalForward : forward, rgb.channels.map(UInt8.init) + [255], &out, 1)
        return RGB(Int(out[0]),Int(out[1]),Int(out[2]))
    }
    func appearance(_ rgb: RGB) -> RGB {
        var out = [UInt8](repeating: 0, count: 4)
        dnpConvert(reverse, device(rgb).channels.map(UInt8.init), &out, 1)
        return RGB(Int(out[0]),Int(out[1]),Int(out[2]))
    }

    // Work backwards from matched screen colors. Fit a power correction
    // in device RGB, separately by channel. Anchor the fit to the original
    // profile so an exact visual match gives zero correction.
    func estimate(_ samples: [Observation]) -> Tone {
        var sum = [Double](repeating: 0, count: 3), weight = sum
        for sample in samples {
            let target = device(sample.expected, base: true).channels
            let observed = device(sample.matched, base: true).channels
            for c in 0..<3 where target[c] > 5 && target[c] < 250 {
                let x = Double(max(2,min(253,observed[c]))) / 255
                let y = Double(target[c]) / 255
                let w = y * (1 - y)
                sum[c] += w * min(55,max(-55,100 * log(log(x) / log(y))))
                weight[c] += w
            }
        }
        let fitted = (0..<3).map { weight[$0] > 0 ? Int((sum[$0]/weight[$0]).rounded()) : 0 }
        let mid = min(45,max(-45,Int((Double(fitted.reduce(0,+))/3).rounded())))
        func cast(_ i: Int) -> Int { min(25, max(-25, fitted[i] - mid)) }
        return Tone(midtones: mid, red: cast(0), green: cast(1), blue: cast(2))
    }

    static func canvas(width: Int, height: Int) throws -> CGContext {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: sRGB, bitmapInfo: format) else {
            throw PrintError("Couldn’t allocate the print image.")
        }
        return ctx
    }
    func pixels(_ ctx: CGContext) throws -> [UInt8] {
        guard let data = ctx.data else { throw PrintError("The image is empty.") }
        let count = ctx.width * ctx.height
        var out = [UInt8](repeating: 0, count: count * 3)
        dnpConvert(forward, data.assumingMemoryBound(to: UInt8.self), &out, UInt32(count))
        return out
    }
    func proof(_ image: CGImage) throws -> CGImage {
        let ctx = try Self.canvas(width: image.width, height: image.height)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(RGB(255).color); ctx.fill(bounds)
        ctx.draw(image, in: bounds)
        let rgb = try pixels(ctx)
        dnpConvert(reverse, rgb, ctx.data!.assumingMemoryBound(to: UInt8.self), UInt32(image.width * image.height))
        guard let result = ctx.makeImage() else { throw PrintError("Couldn’t prepare the soft proof.") }
        return result
    }
}
