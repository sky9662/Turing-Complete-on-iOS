// SPDX-License-Identifier: GPL-3.0-only
// Render the original vector design directly at every required pixel size.
import AppKit
import CoreGraphics
import Foundation

precondition(CommandLine.arguments.count==2)
let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat,_ a:CGFloat=1)->CGColor { CGColor(red:r/255,green:g/255,blue:b/255,alpha:a) }
for (name,size) in TCAppIcons.files.sorted(by:{$0.key<$1.key}) {
    let output=folder.appendingPathComponent(name)
    precondition(!FileManager.default.fileExists(atPath:output.path))
    let ctx=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
    ctx.setFillColor(color(20,28,44));ctx.fill(CGRect(x:0,y:0,width:1024,height:1024))
    let gradient=CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:[color(20,28,44),color(39,59,79)] as CFArray,locations:[0,1])!
    ctx.drawLinearGradient(gradient,start:CGPoint(x:512,y:0),end:CGPoint(x:512,y:1024),options:[])
    ctx.setFillColor(color(130,156,178,0.15))
    for x in stride(from:112,through:912,by:100) {
        for y in stride(from:112,through:912,by:100) { ctx.fillEllipse(in:CGRect(x:CGFloat(x-4),y:CGFloat(y-4),width:8,height:8)) }
    }
    ctx.setLineCap(.round);ctx.setLineJoin(.round);ctx.setLineWidth(52)
    ctx.setStrokeColor(color(255,215,90))
    for y in [396.0,628.0] {
        ctx.move(to:CGPoint(x:154,y:y));ctx.addLine(to:CGPoint(x:360,y:y));ctx.strokePath()
        ctx.setFillColor(color(255,215,90));ctx.fillEllipse(in:CGRect(x:126,y:y-28,width:56,height:56))
    }
    ctx.move(to:CGPoint(x:744,y:512));ctx.addLine(to:CGPoint(x:892,y:512));ctx.strokePath()
    ctx.setFillColor(color(255,215,90));ctx.fillEllipse(in:CGRect(x:864,y:484,width:56,height:56))
    ctx.beginPath();ctx.move(to:CGPoint(x:344,y:290));ctx.addLine(to:CGPoint(x:516,y:290))
    ctx.addCurve(to:CGPoint(x:754,y:512),control1:CGPoint(x:650,y:290),control2:CGPoint(x:754,y:366))
    ctx.addCurve(to:CGPoint(x:516,y:734),control1:CGPoint(x:754,y:658),control2:CGPoint(x:650,y:734))
    ctx.addLine(to:CGPoint(x:344,y:734));ctx.closePath()
    ctx.setFillColor(color(26,43,60));ctx.drawPath(using:.fillStroke)
    let image=ctx.makeImage()!;precondition(image.width==size && image.height==size)
    let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
    precondition(png.count>=33 && png[25]==2,"App icons must be opaque RGB PNGs")
    try png.write(to:output,options:.withoutOverwriting)
}
let plist=try PropertyListSerialization.data(fromPropertyList:["schema":1,"files":TCAppIcons.files,"info":TCAppIcons.info],format:.xml,options:0)
try plist.write(to:folder.appendingPathComponent("TCAppIcons.plist"),options:.withoutOverwriting)
print("PASS: original vector gate icon rendered as 12 opaque RGB PNG sizes with iPhone/iPad icon metadata")
