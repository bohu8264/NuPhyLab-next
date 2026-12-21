import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct Export {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let expression = CommandLine.arguments.count > 3 ? EggExpression(rawValue:CommandLine.arguments[3])! : .cheer
        let art = EggOneArt(directory:directory,expression:expression)!
        let n = 420, count = Int((EggOneArt.duration * 25).rounded())
        let space = CGColorSpace(name:CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let sheet = CGContext(data:nil,width:n*3,height:n*3,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:info)!
        sheet.setFillColor(red:0.96,green:0.96,blue:0.97,alpha:1)
        sheet.fill(CGRect(x:0,y:0,width:n*3,height:n*3))
        let stream = OutputStream(url:output.appendingPathComponent("frames.rgba"),append:false)!
        stream.open()
        defer {stream.close()}
        for i in 0..<count {
            autoreleasepool {
                let ctx = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:4*n,space:space,bitmapInfo:info)!
                art.draw(in:ctx,side:CGFloat(n),time:Double(i)/25.0)
                if let cell = [5,10,14,17,21,26,31,45,60].firstIndex(of:i) {
                    let rect = CGRect(x:cell%3*n,y:(2-cell/3)*n,width:n,height:n)
                    if cell%2 != 0 {
                        sheet.setFillColor(red:0.15,green:0.16,blue:0.20,alpha:1)
                        sheet.fill(rect)
                    }
                    sheet.draw(ctx.makeImage()!,in:rect)
                }
                let data = ctx.data!.assumingMemoryBound(to:UInt8.self)
                let length = n*n*4
                var done = 0
                while done < length {
                    let wrote = stream.write(data.advanced(by:done),maxLength:length-done)
                    precondition(wrote > 0)
                    done += wrote
                }
            }
        }
        let file = output.appendingPathComponent("motion.png")
        let writer = CGImageDestinationCreateWithURL(file as CFURL,UTType.png.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(writer,sheet.makeImage()!,nil)
        precondition(CGImageDestinationFinalize(writer))
        print("Rendered",count,"frames")
    }
}
