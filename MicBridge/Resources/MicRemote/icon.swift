import AppKit
let path = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = size*scale
        let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let context = NSGraphicsContext(bitmapImageRep:image)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let rect=NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:192,yRadius:192)
        NSGradient(starting:NSColor(srgbRed:0.03,green:0.10,blue:0.15,alpha:1),ending:NSColor(srgbRed:0.15,green:0.27,blue:0.33,alpha:1))!.draw(in:rect, angle:65)
        for (i,h) in [144,284,472,336,196].enumerated() {
            let bar=NSBezierPath(roundedRect:NSRect(x:CGFloat(238+118*i),y:CGFloat(488-h/2),width:76,height:CGFloat(h)),xRadius:38,yRadius:38)
            NSColor(srgbRed:0.27,green:0.95,blue:0.79,alpha:1).setFill();bar.fill()
        }
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn:NSRect(x:705,y:696,width:96,height:96)).fill()
        NSGraphicsContext.restoreGraphicsState()
        try image.representation(using:.png,properties:[:])!.write(to:path.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
