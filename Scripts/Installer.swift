import AppKit

let version = CommandLine.arguments[1]

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: alpha)
}
func draw(_ scale: Int) {
    let width = 660, height = 392
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:width*scale, pixelsHigh:height*scale,
        bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB,
        bytesPerRow:0, bitsPerPixel:0)!
    rep.size = NSSize(width:width, height:height)
    let ctx = NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let gc = ctx.cgContext
    gc.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let area = NSRect(x:0,y:0,width:width,height:height)
    NSGradient(colors:[color(0xe7edff),color(0xf6f8ff),color(0xf8faff)])!.draw(in:area,angle:90)
    func aura(_ x:CGFloat, _ y:CGFloat, _ r:CGFloat, _ shade:Int, _ alpha:CGFloat) {
        let midpoint = CGPoint(x:x,y:y)
        NSGradient(colors:[color(shade,alpha), color(shade,0)])!.draw(fromCenter:midpoint, radius:0,toCenter:midpoint,radius:r,options:[])
    }
    aura(-48,-50,360,0x46dffd,0.58)
    aura(717,47,345,0x9483ff,0.45)
    aura(330,418,285,0x8889ff,0.18)
    for i in 0..<3 {
        let u = CGFloat(i)
        let ribbon = NSBezierPath()
        ribbon.move(to: .init(x:-10,y:111-u*19))
        ribbon.curve(to:.init(x:684,y:82+u*21),controlPoint1:.init(x:225,y:-50+u*25),controlPoint2:.init(x:408,y:89-u*27))
        ribbon.line(to:.init(x:681,y:-1));ribbon.line(to:.init(x:-10,y:-1));ribbon.close()
        NSGradient(colors:[color(0x51e8ff,0.11),color(0xfffffd,0.004),color(0xb7a6ff,0.09)])!.draw(in:ribbon,angle:0)
    }
    func label(_ value:String, y: CGFloat, size:CGFloat, weight:NSFont.Weight, ink:Int, spacing:CGFloat) {
        let font = NSFont.systemFont(ofSize:size,weight:weight)
        let str = NSAttributedString(string:value,attributes:[.font:font,.foregroundColor:color(ink),.kern:spacing])
        let d = str.size()
        str.draw(at: CGPoint(x:(660-d.width)/2,y:392-y-d.height/2))
    }
    let notch = NSBezierPath()
    notch.move(to:.init(x:245,y:393))
    notch.curve(to:.init(x:258,y:380),controlPoint1:.init(x:256,y:393),controlPoint2:.init(x:258,y:389))
    notch.curve(to:.init(x:286,y:356),controlPoint1:.init(x:259,y:362),controlPoint2:.init(x:267,y:356))
    notch.line(to:.init(x:374,y:356))
    notch.curve(to:.init(x:402,y:380),controlPoint1:.init(x:393,y:356),controlPoint2:.init(x:401,y:362))
    notch.curve(to:.init(x:415,y:393),controlPoint1:.init(x:402,y:389),controlPoint2:.init(x:404,y:393))
    notch.close()
    gc.saveGState()
    gc.setShadow(offset:CGSize(width:0,height:-4),blur:12,color:color(0x445bb9,0.3).cgColor)
    color(0x07091b).setFill();notch.fill()
    gc.restoreGState()
    NSGradient(colors:[color(0x060819),color(0x14172c)])!.draw(in:notch,angle:90)
    gc.saveGState()
    gc.setShadow(offset:.zero,blur:7,color:color(0xc3d7ff,0.7).cgColor)
    NSColor.white.set()
    for x in [320,335] {
        NSBezierPath(roundedRect:NSRect(x:x,y:370,width:5,height:11),xRadius:2.5,yRadius:2.5).fill()
    }
    gc.restoreGState()
    label("Luma",y:78,size:36,weight:.bold,ink:0x141735,spacing:-1.3)
    label("Drag Luma to Applications to install.",y:115,size:16,weight:.medium,ink:0x464b70,spacing:-0.25)
    let arrow = NSBezierPath()
    arrow.move(to:.init(x:304,y:176));arrow.line(to:.init(x:356,y:176))
    arrow.move(to:.init(x:343,y:189));arrow.line(to:.init(x:356,y:176));arrow.line(to:.init(x:343,y:163))
    arrow.lineWidth = 4;arrow.lineCapStyle = .round;arrow.lineJoinStyle = .round
    color(0x5b62d6).setStroke();arrow.stroke()
    label("\(version)    ·    Apple silicon MacBook with a notch    ·    macOS 15+",y:354,size:12,weight:.medium,ink:0x535a7c,spacing:0.05)
    NSGraphicsContext.restoreGraphicsState()
    let output = URL(fileURLWithPath: scale == 1 ? "Install.png" : "Install@2x.png")
    try! rep.representation(using:.png,properties:[:])!.write(to: output)
}
draw(1)
draw(2)
