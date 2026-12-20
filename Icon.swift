import AppKit

let dir = CommandLine.arguments[1]+"/ZExp.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
func rgb(_ hex:Int,_ alpha:CGFloat = 1)->NSColor {
    NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
}
func shade(_ shape:NSBezierPath,_ colors:[NSColor],_ angle:CGFloat = 90){
    NSGradient(colors:colors)!.draw(in:shape,angle:angle)
}
func edge(_ shape:NSBezierPath,_ width:CGFloat,_ alpha:CGFloat){
    shape.lineWidth = width
    NSColor.white.withAlphaComponent(alpha).setStroke()
    shape.stroke()
}
func shadow(_ blur:CGFloat,_ dy:CGFloat,_ color:NSColor,_ draw:()->Void){
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    let scale = NSGraphicsContext.current!.cgContext.ctm.a
    s.shadowOffset = NSSize(width:0,height:dy*scale)
    s.shadowBlurRadius = blur*scale
    s.shadowColor = color
    s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}
func icon(_ pixels:Int) {
    let small = pixels <= 32
    let tile = NSBezierPath(roundedRect:NSRect(x:8,y:8,width:84,height:84),xRadius:19,yRadius:19)
    shadow(2,-1.2,rgb(0x0B234C,0.24)){rgb(0xD1DAE5).setFill();tile.fill()}
    shade(tile,[rgb(0xC3CEDC),rgb(0xF1F5FA),rgb(0xFFFFFF)],90)
    edge(tile,0.75,0.96)
    let frost = NSBezierPath(roundedRect:NSRect(x:9.4,y:9.4,width:81.2,height:81.2),xRadius:17.8,yRadius:17.8)
    shade(frost,[rgb(0xEFF6FF,0.78),rgb(0xFFFFFF,0.10)],75)
    edge(frost,0.35,0.8)
    let back = NSBezierPath()
    back.move(to:.init(x:18,y:35))
    back.line(to:.init(x:18,y:68))
    back.curve(to:.init(x:25,y:75),controlPoint1:.init(x:18,y:73),controlPoint2:.init(x:21,y:75))
    back.line(to:.init(x:39,y:75))
    back.curve(to:.init(x:54,y:68),controlPoint1:.init(x:46,y:75),controlPoint2:.init(x:46,y:68))
    back.line(to:.init(x:75,y:68))
    back.curve(to:.init(x:82,y:61),controlPoint1:.init(x:80,y:68),controlPoint2:.init(x:82,y:66))
    back.line(to:.init(x:82,y:35))
    back.close()
    shadow(4,-3,rgb(0x0C366F,0.22)){rgb(0x46C3FA).setFill();back.fill()}
    shade(back,[rgb(0x085ABD),rgb(0x188BEF),rgb(0x71CFFF)],122)
    edge(back,0.7,0.64)
    if !small {
        let paper = NSBezierPath(roundedRect:NSRect(x:23,y:36,width:54,height:28),xRadius:4,yRadius:4)
        shade(paper,[rgb(0x9CCEFF),rgb(0xFFFFFF)])
    }
    let front = NSBezierPath()
    front.move(to:.init(x:16,y:54))
    front.curve(to:.init(x:22,y:60),controlPoint1:.init(x:16,y:58),controlPoint2:.init(x:18.5,y:60))
    front.line(to:.init(x:78,y:60))
    front.curve(to:.init(x:84,y:54),controlPoint1:.init(x:81.5,y:60),controlPoint2:.init(x:84,y:58))
    front.line(to:.init(x:82.5,y:30))
    front.curve(to:.init(x:75,y:23),controlPoint1:.init(x:82.3,y:26),controlPoint2:.init(x:79,y:23))
    front.line(to:.init(x:25,y:23))
    front.curve(to:.init(x:17.5,y:30),controlPoint1:.init(x:21,y:23),controlPoint2:.init(x:17.7,y:26))
    front.close()
    shadow(3.8,-2.7,rgb(0x054B92,0.37)){rgb(0x0F7FE7).setFill();front.fill()}
    shade(front,[rgb(0x0874E3),rgb(0x249BFA),rgb(0x7BDCFF)],90)
    NSGraphicsContext.saveGraphicsState()
    front.addClip()
    let gloss = NSBezierPath(ovalIn:NSRect(x:-14,y:38,width:109,height:42))
    shade(gloss,[rgb(0xF8FFFF,0.04),rgb(0xFFFFFF,0.28)],130)
    let rim = NSBezierPath(roundedRect:NSRect(x:16.1,y:22,width:67.8,height:37.6),xRadius:6,yRadius:6)
    edge(rim,0.76,0.54)
    NSGraphicsContext.restoreGraphicsState()
    edge(front,small ? 1:0.53,0.65)
    // A light relief on the folder face stays legible at Dock scale.
    let mark = NSBezierPath()
    mark.move(to:.init(x:42,y:48.5))
    mark.line(to:.init(x:58,y:48.5))
    mark.line(to:.init(x:42,y:34.5))
    mark.line(to:.init(x:58,y:34.5))
    mark.lineJoinStyle = .round
    mark.lineCapStyle = .round
    mark.lineWidth = small ? 5.6:3.9
    if pixels > 16 {
        shadow(0.9,-0.65,rgb(0x075ABF,0.55)){rgb(0xE6F8FF,0.94).setStroke();mark.stroke()}
    }

}
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let size = n*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(size)/100,y:CGFloat(size)/100)
        icon(size)
        NSGraphicsContext.current = nil
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir+"/icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"))
    }
}
