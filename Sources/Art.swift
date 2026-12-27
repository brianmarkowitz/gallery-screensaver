import AppKit
let fm=FileManager.default
let out=URL(fileURLWithPath:"Gallery.iconset")
try fm.createDirectory(at:out,withIntermediateDirectories:true)
func color(_ value:Int)->NSColor {
    NSColor(srgbRed:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:1)
}
for s in [16,32,128,256,512] {
    for f in [1,2] {
        let n=s*f
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        let ctx=NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let tile=NSBezierPath(roundedRect:NSRect(x:96,y:96,width:832,height:832),xRadius:188,yRadius:188)
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-10),blur:21,color:NSColor.black.withAlphaComponent(0.30).cgColor)
        color(0x635047).setFill();tile.fill();ctx.restoreGState()
        NSGradient(starting:color(0x423b34),ending:color(0x191917))!.draw(in:tile,angle:-65)
        let mat=NSBezierPath(roundedRect:NSRect(x:150,y:150,width:724,height:724),xRadius:140,yRadius:140)
        NSGradient(starting:color(0xfffefa),ending:color(0xece4d6))!.draw(in:mat,angle:-65)
        let image=NSBezierPath(roundedRect:NSRect(x:230,y:250,width:564,height:544),xRadius:80,yRadius:80)
        image.addClip()
        NSGradient(starting:color(0x4a7c9f),ending:color(0xffd5ab))!.draw(in:image,angle:-90)
        color(0xffe8b4).setFill();NSBezierPath(ovalIn:NSRect(x:560,y:525,width:157,height:157)).fill()
        func hill(_ y:CGFloat,_ y1:CGFloat,_ y2:CGFloat,_ y3:CGFloat,_ hex:Int){
            let path=NSBezierPath();path.move(to:NSPoint(x:220,y:y))
            path.curve(to:NSPoint(x:804,y:y3),controlPoint1:NSPoint(x:423,y:y1),controlPoint2:NSPoint(x:585,y:y2))
            path.line(to:NSPoint(x:804,y:200));path.line(to:NSPoint(x:220,y:200));path.close()
            color(hex).setFill();path.fill()
        }
        hill(519,735,258,565,0xaf6746);hill(480,251,635,463,0x426c67);hill(408,570,218,354,0x163f4b)
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(s)x\(s)\(f==2 ? "@2x" : "").png"
        try rep.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(name))
    }
}
