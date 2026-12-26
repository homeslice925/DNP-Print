import AppKit
import UniformTypeIdentifiers

extension Checks {
    static func photoChecks() throws {
        func make(_ gray: Int) throws -> Photo {
            let canvas = try ColorEngine.canvas(width: 320, height: 480)
            canvas.setFillColor(RGB(gray).color)
            canvas.fill(CGRect(x:0,y:0,width:320,height:480))
            let file = path("tone-\(gray).png")
            let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString,1,nil)!
            CGImageDestinationAddImage(output,canvas.makeImage()!,nil)
            precondition(CGImageDestinationFinalize(output))
            return try Photo(url:file)
        }
        let night = try make(50), day = try make(164), dim = try make(90)
        let manual = try night.adjusted(.rich)
        let batch = try Comparison.adjustBatch([night,day,dim,manual])
        precondition(batch[0].adjustment.shadows > batch[2].adjustment.shadows && batch[2].adjustment.shadows > 0)
        precondition(batch[0].adjustment.yellow == 0 && batch[1].adjustment == .init() && batch[3].adjustment == .rich)
        let repeated = try Comparison.adjustBatch(batch)
        precondition(repeated.map(\.adjustment) == batch.map(\.adjustment))
        let compare = try Comparison(night)
        let sheet = try compare.sheet(.rich, Settings(copies: 4))
        precondition(sheet.width == 1800 && sheet.height == 1200)
        let image = try batch[0].original()
        let canvas = try ColorEngine.canvas(width:1,height:1)
        canvas.draw(image,in:CGRect(x:0,y:0,width:1,height:1))
        let pixel = canvas.data!.assumingMemoryBound(to: UInt8.self)
        precondition(pixel[0] > 50 && pixel[0] == pixel[1] && pixel[1] == pixel[2])
        print("Verified exposure-dependent batch lift, bright and manual exclusions, neutral grays and comparison sheet")
    }
}
