// Pass one group of registered illustrations followed by the output directory.
// Use --previews <directory> to derive only the small picker thumbnails.
// Keep the original aspect ratio and alpha. Originals remain external.
import Foundation
import ImageIO
import UniformTypeIdentifiers
let args = CommandLine.arguments
let previews = args.count == 3 && args[1] == "--previews"
let directory = URL(fileURLWithPath:args.last!)
let original = ["sleep","dizzy","shock"]
let additions = ["smile","grin","smug","laugh","blank","sob"]
let names: [String]
switch args.count {
case 3 where previews: names = ["cheer"] + original + additions
case 4: names = ["rest","cheer"]
case 5: names = original
case 8: names = additions
default: fatalError("Pass 2, 3 or 6 originals and an output folder, or --previews and a folder.")
}
for (n, name) in names.enumerated() {
    let input = previews ? directory.appendingPathComponent(name+".png") : URL(fileURLWithPath:args[n+1])
    let url = directory.appendingPathComponent(name+(previews ? "-thumb.png":".png"))
    let source = CGImageSourceCreateWithURL(input as CFURL,nil)!
    let texture = CGImageSourceCreateThumbnailAtIndex(source,0,[
        kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceThumbnailMaxPixelSize:previews ? 168:2048
    ] as CFDictionary)!
    let dest = CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(dest,texture,nil)
    precondition(CGImageDestinationFinalize(dest))
    print(name, texture.width, texture.height)
}
