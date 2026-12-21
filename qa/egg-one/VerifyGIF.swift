// Check what an independent ImageIO decoder sees, including every frame's alpha.
import ImageIO
import Foundation
let file = URL(fileURLWithPath:CommandLine.arguments[1])
let source = CGImageSourceCreateWithURL(file as CFURL,nil)!
let frames = CGImageSourceGetCount(source)
precondition(frames==66)
let info = CGImageSourceCopyProperties(source,nil)! as NSDictionary
let props = info[kCGImagePropertyGIFDictionary] as! NSDictionary
precondition((props[kCGImagePropertyGIFLoopCount] as! NSNumber).intValue==0)
var duration = 0.0
var ink = [Int]()
for i in 0..<frames {
    autoreleasepool {
        let entry = CGImageSourceCopyPropertiesAtIndex(source,i,nil)! as NSDictionary
        let meta = entry[kCGImagePropertyGIFDictionary] as! NSDictionary
        let delay = (meta[kCGImagePropertyGIFUnclampedDelayTime] as! NSNumber).doubleValue
        precondition(abs(delay-0.04)<0.000001)
        duration += delay
        let image = CGImageSourceCreateImageAtIndex(source,i,nil)!
        let n = 420
        precondition(image.width == n && image.height == n)
        let ctx = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,
                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image,in:CGRect(x:0,y:0,width:n,height:n))
        let pixels = ctx.data!.assumingMemoryBound(to:UInt8.self)
        let filled = stride(from:3,to:n*n*4,by:4).reduce(0) { $0 + (pixels[$1] > 0 ? 1:0) }
        precondition(filled < n*n*2/3)
        ink.append(filled)
    }
}
precondition(ink.first==0 && ink.last==0 && ink[21]>50000 && ink[60]<ink[45])
print("PASS 420x420, frames",frames,"loop forever, duration",duration,"seconds. Visible pixels by frame:",ink)
