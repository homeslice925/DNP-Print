import AppKit
import CoreText

struct Patch: Identifiable, Equatable {
    let id: String
    let rgb: RGB
}

enum ColorChart {
    static let rows: [[Patch]] = {
        let colors = [
            [0,8,16,24,32,48,64,80,96,112].map(RGB.init),
            [128,144,160,176,192,208,224,236,248,255].map(RGB.init),
            [RGB(255,0,0), RGB(255,118,0), RGB(255,220,0), RGB(120,196,0), RGB(0,255,0),
             RGB(0,210,152), RGB(0,255,255), RGB(0,115,255), RGB(0,0,255), RGB(255,0,255)],
            [RGB(68,42,33), RGB(103,67,48), RGB(134,83,63), RGB(167,105,74), RGB(190,135,110),
             RGB(205,153,129), RGB(225,174,149), RGB(237,193,164), RGB(243,208,185), RGB(251,228,207)],
            [RGB(108,35,48), RGB(210,74,71), RGB(219,156,65), RGB(95,115,57), RGB(38,91,75),
             RGB(42,125,143), RGB(94,161,214), RGB(42,58,107), RGB(113,81,154), RGB(195,105,158)]
        ]
        return zip(["A","B","C","D","E"], colors).map { row, values in
            values.enumerated().map { Patch(id: row + String($0.offset+1), rgb: $0.element) }
        }
    }()
    static let middle = rows[1][0]

    static func settings(for job: Settings) -> Settings {
        var chart = job
        chart.copies = 1
        chart.size = job.roll == .medium ? .medium : job.roll == .large && job.size == .large ? .large : .small
        return chart
    }

    // Draw in a six-by-four reference frame. The same patch IDs appear on the screen.
    static func draw(_ ctx: CGContext, settings: Settings, plan: ColorPlan, mode: ChartMode, page: CGSize) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(RGB(255).color)
        ctx.fill(CGRect(origin: .zero, size: page))
        ctx.translateBy(x: page.width/2, y: page.height/2)
        if !page.landscape { ctx.rotate(by: .pi/2) }
        let scale = settings.size.inches.height/6
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -216, y: -144)
        let ink = RGB(34).color
        func text(_ title: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false,
                  center: Bool = false, maxWidth: CGFloat = 400) {
            let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [
                .font: font, .foregroundColor: ink
            ]))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            ctx.saveGState()
            ctx.translateBy(x: center ? x - width/2 : x, y: y)
            ctx.scaleBy(x: min(1, maxWidth/max(1,width)), y: 1)
            ctx.textMatrix = .identity; ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        text("DS620A   /   \(mode.rawValue)", 15, 262, 12.5, bold: true)
        let info = "\(settings.size.fileLabel)    \(settings.finish.rawValue)    \(settings.quality.rawValue)"
        text(info, 275, 263, 8.3, bold: true, maxWidth: 142)
        let detail = mode == .raw ? "Unprofiled RGB   /   No app correction" :
            mode == .base ? plan.name + "   /   No correction" : plan.summary
        text(detail, 15, 249, 8)
        for (r, row) in rows.enumerated() {
            for (c, patch) in row.enumerated() {
                let x = 15 + CGFloat(c) * 40.5, y = 211 - CGFloat(r) * 43.5
                let area = CGRect(x: x, y: y, width: 37, height: 29)
                ctx.setFillColor(patch.rgb.color)
                ctx.fill(area)
                ctx.setStrokeColor(RGB(190).color); ctx.setLineWidth(0.25); ctx.stroke(area)
                let label = patch.id + (r < 2 ? " · \(patch.rgb.r)" : "")
                text(label, x+18.5, y-8.4, 6.8, bold: true, center: true)
            }
        }
        text("A  Shadows      B  Midtones & highlights      C  Saturated      D  Skin tones      E  Muted", 15, 13, 7.5)
    }
    static func referencePDF(_ file: URL, settings: Settings) throws {
        var page = CGRect(origin: .zero, size: settings.size.inches.swapped.scaled(72))
        guard let ctx = CGContext(file as CFURL, mediaBox: &page, nil) else { throw PrintError("Couldn’t save the reference chart.") }
        ctx.beginPage(mediaBox: &page)
        draw(ctx, settings: settings, plan: ColorPlan(), mode: .raw, page: page.size)
        ctx.endPage(); ctx.closePDF()
        try Document.verify(file, count: 1)
    }
}
