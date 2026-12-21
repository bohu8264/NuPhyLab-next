import CoreGraphics
import Foundation
import ImageIO

enum EggExpression: String, CaseIterable {
    case cheer, sleep, dizzy, shock, smile, grin, smug, laugh, blank, sob
}

// Shared, top-left coordinates in a 920-point stage. The desktop compositor and
// the offline GIF renderer evaluate the same pose, including the two separate arms.
final class EggOneArt {
    static let duration = 2.64
    static let exitStart = 2.21
    struct Sprite {
        let image: CGImage
        let size: CGSize
        let pivot: CGPoint
    }
    struct Pose {
        var point: CGPoint
        var rotation: Double
        var scale = 1.0
        var opacity = 1.0
        // Only separated mouth artwork changes its opening. Head proportions stay fixed.
        var opening = 1.0
    }
    let sprites: [Sprite]
    let expression: EggExpression

    init?(directory: URL, expression:EggExpression = .cheer) {
        self.expression=expression
        func frame(_ name: String) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(directory.appendingPathComponent(name) as CFURL, nil)
                else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
        }
        if expression != .cheer {
            guard let image=frame(expression.rawValue+".png"),
                  let layers=Self.expressionLayers(image,expression) else {return nil}
            sprites=layers
            return
        }
        guard let rest = frame("rest.png"), let cheer = frame("cheer.png") else { return nil }
        // Rasterize only the small clipped parts once. Never resample the large
        // texture or compute a path mask on a display refresh.
        func part(_ image:CGImage, _ x:Double, _ rect:CGRect, _ pivot:CGPoint, _ path:CGPath? = nil) -> Sprite? {
            let ratio = Double(image.height)/1024
            guard let c = Self.bitmap(Int(rect.width*ratio),Int(rect.height*ratio)) else {return nil}
            c.scaleBy(x:ratio,y:-ratio)
            c.translateBy(x:-rect.minX,y:-rect.maxY)
            if let path {c.addPath(path); c.clip()}
            c.translateBy(x:x,y:1024)
            c.scaleBy(x:1,y:-1)
            c.draw(image,in:CGRect(x:0,y:0,width:Double(image.width)/ratio,height:1024))
            guard let output = c.makeImage() else {return nil}
            return Sprite(image:output,size:rect.size,pivot:CGPoint(x:pivot.x-rect.minX,y:pivot.y-rect.minY))
        }
        guard let head = part(rest,-15,CGRect(x:-15,y:47,width:671,height:977),CGPoint(x:325,y:585)),
              let tuft = part(rest,-15,CGRect(x:286,y:0,width:70,height:50),CGPoint(x:325,y:55)),
              let left = part(cheer,0,CGRect(x:100,y:638,width:200,height:328),CGPoint(x:155,y:905),Self.arm(left:true)),
              let right = part(cheer,0,CGRect(x:350,y:628,width:220,height:350),CGPoint(x:495,y:905),Self.arm(left:false)),
              let eye = Self.star(inner:true), let gold = Self.star(inner:false) else {return nil}
        sprites = [head,tuft,left,right,eye,eye] + Array(repeating:gold,count:Self.sparks.count)
    }
    private static func bitmap(_ w:Int,_ h:Int)->CGContext? {
        CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                  space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    private static func star(inner:Bool)->Sprite? {
        guard let c = bitmap(160,160) else {return nil}
        c.translateBy(x:80,y:80)
        c.scaleBy(x:72*0.76,y:72)
        for white in (inner ? [true] : [false,true]) {
            if white && !inner {c.scaleBy(x:0.57,y:0.57)}
            c.move(to:CGPoint(x:0,y:-1))
            for (cx,cy,ex,ey) in [(0.10,-0.095,1.0,0.0),(0.10,0.095,0.0,1.0),(-0.10,0.095,-1.0,0.0),(-0.10,-0.095,0.0,-1.0)] {
                c.addQuadCurve(to:CGPoint(x:ex,y:ey),control:CGPoint(x:cx,y:cy))
            }
            c.closePath()
            c.setFillColor(red:1,green:white ? 1:0.83,blue:white ? 0.93:0.29,alpha:1)
            c.setStrokeColor(red:white ? 1:0.97,green:white ? 1:0.60,blue:white ? 0.72:0.12,alpha:1)
            c.setLineWidth(white ? 0.05:0.075)
            c.drawPath(using:.fillStroke)
        }
        guard let image=c.makeImage() else {return nil}
        return Sprite(image:image,size:CGSize(width:160,height:160),pivot:CGPoint(x:80,y:80))
    }

    // Trace the original silhouettes so each elbow can follow its own arc without
    // double-exposing the hair, ribbon or facial details during the anticipation.
    private static func arm(left: Bool) -> CGPath {
        let p = CGMutablePath()
        func curve(_ ax:Double,_ ay:Double,_ bx:Double,_ by:Double,_ x:Double,_ y:Double) {
            p.addCurve(to:CGPoint(x:x,y:y),control1:CGPoint(x:ax,y:ay),control2:CGPoint(x:bx,y:by))
        }
        if left {
            p.move(to:CGPoint(x:225,y:770))
            curve(220,759,199,715,202,699)
            curve(204,688,221,664,233,660)
            curve(237,658,240,659,244,660)
            curve(254,655,263,655,268,668)
            curve(269,673,276,670,277,677)
            curve(278,682,275,686,273,687)
            curve(277,690,279,700,279,704)
            curve(284,711,288,733,269,733)
            curve(272,750,280,771,271,786)
            curve(250,820,176,944,136,947)
            curve(129,930,107,839,136,826)
            curve(163,813,204,788,225,770)
        } else {
            p.move(to:CGPoint(x:425,y:759))
            curve(436,735,449,707,445,690)
            curve(442,665,412,641,390,655)
            curve(381,649,375,658,372,669)
            curve(364,671,366,679,370,684)
            curve(368,689,368,695,369,698)
            curve(362,706,364,722,378,725)
            curve(369,747,362,765,380,792)
            curve(416,849,482,952,528,961)
            curve(540,920,552,846,531,838)
            curve(493,817,428,778,425,759)
        }
        p.closeSubpath()
        return p
    }

    private func smooth(_ v: Double) -> Double {
        let u = min(1,max(0,v))
        return u*u*(3-2*u)
    }
    private func pulse(_ t:Double,_ at:Double,_ width:Double) -> Double {
        let x = (t-at)/width
        return exp(-x*x)
    }

    // Arrive with a little momentum, slow into the rebound and accelerate
    // through the bottom edge. Placement previews share the same departure.
    private func rise(_ t:Double, _ duration:Double) -> Double {
        let u=min(1,max(0,t/duration))
        return 1-(1-u)*(1-u)*(1+1.45*u)
    }
    private func departure(_ t:Double) -> Double {
        let u=min(1,max(0,(t-Self.exitStart)/0.39))
        return u*u*(1.35-0.35*u)
    }
    private func visibility(_ t:Double, _ reduced:Bool) -> Double {
        if reduced {return smooth(t/0.14)*smooth((Self.duration-t)/0.2)}
        return smooth(t/0.15)*smooth((Self.duration-0.04-t)/0.22)
    }

    private static let sparks:[(Double,Double,Double,Double)] = [
        (-25,299,0.63,46),(31,183,0.75,27),(673,337,1.02,52),(715,248,1.13,22),
        (-14,395,1.52,27),(590,73,1.72,29)
    ]

    func poses(at t:Double, reduced:Bool=false, accent:Double?=nil, spread:Double=0) -> [Pose] {
        if expression != .cheer {return expressionPoses(t,reduced:reduced,accent:accent)}
        // A single rise. The old two smoothsteps stopped at 32% for 30 ms
        // and decelerated to zero on both sides of that pause.
        let up = rise(t,0.535)
        let exit = departure(t)
        let hit = pulse(t,0.85,0.1) + 0.8*pulse(t,1.23,0.105)
        let extra = accent.map { pulse($0,0.115,0.068) - 0.25*pulse($0,0.23,0.08) } ?? 0
        let bounce = 55*pulse(t,0.54,0.082) - 19*pulse(t,0.68,0.074) + 26*hit
            + 8*pulse(t,1.83,0.25) + 24*pulse(t,2.2,0.087) + 35*extra
        let tilt = reduced ? 0 : -0.054*pulse(t,0.33,0.26) + 0.026*pulse(t,0.75,0.17)
            - 0.052*pulse(t,1.39,0.25) + 0.044*pulse(t,1.92,0.3) - 0.04*exit
        let origin = reduced ? CGPoint(x:460,y:679) : CGPoint(x:460+9*sin(5*t),y:677+855*(1-up+exit)-bounce)
        let fade = visibility(t,reduced)
        let body = CGAffineTransform(translationX:origin.x,y:origin.y).rotated(by:tilt).translatedBy(x:-325,y:-585)
        func point(_ x:Double,_ y:Double)->CGPoint { CGPoint(x:x,y:y).applying(body) }
        let flick = reduced ? 0 : 0.16*sin(21*t)*(pulse(t,0.67,0.28)+hit+extra)+0.05*sin(7*t)
        var parts = [Pose(point:origin,rotation:tilt,opacity:fade),
                     Pose(point:point(325,55),rotation:tilt+flick,opacity:fade)]
        for left in [true,false] {
            let f = t - (left ? 0 : 0.054)
            let sign:Double = left ? 1 : -1
            let rise = reduced ? 1 : smooth((f-0.54)/0.24) - smooth((f-2.05)/0.30)
            let pump = reduced ? 0 : 39*pulse(f,0.81,0.095) - 24*pulse(f,1.01,0.10)
                + 32*pulse(f,1.19,0.091) + 9*sin(8*f)*pulse(f,1.58,0.43) + extra*32
            let x = (left ? 155.0:495.0) - sign*20*(1-rise)
            let rotation = tilt+sign*(0.27*(1-rise)+pump*0.0013-tilt*0.6)
            parts.append(Pose(point:point(x,905+262*(1-rise)-pump),rotation:rotation,opacity:fade*smooth(rise*5)))
        }
        let sparkle = reduced ? 0 : min(1,max(0,hit+extra+0.76*pulse(t,1.84,0.121)))
        for x in [234.0,415.0] {
            parts.append(Pose(point:point(x,408),rotation:tilt+0.04*sin(17*t),scale:(9+24*sparkle)/72,opacity:0.92*sparkle*fade))
        }
        for (x,y,delay,size) in Self.sparks {
            let dt = (t-delay)/0.52
            let u = (!reduced && dt>=0 && dt<1) ? sin(.pi*dt) : 0
            let offset = (x<325 ? -1:1) * spread * (0.12+0.63*min(1,max(0,dt)))
            parts.append(Pose(point:point(x+offset,y-62*dt),rotation:tilt+dt*0.31-0.12,
                              scale:max(0.001,size*u/72),opacity:u*fade))
        }
        return parts
    }

    func draw(in c:CGContext, side:CGFloat, time t:Double, reduced:Bool = false, accent:Double? = nil) {
        guard t >= 0, t < Self.duration else {return}
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x:0,y:side)
        c.scaleBy(x:side/920,y:-side/920)
        c.clip(to:CGRect(x:0,y:0,width:920,height:920))
        c.interpolationQuality = .medium
        for (sprite,pose) in zip(sprites,poses(at:t,reduced:reduced,accent:accent)) where pose.opacity>0 {
            c.saveGState()
            c.translateBy(x:pose.point.x,y:pose.point.y)
            c.rotate(by:pose.rotation)
            c.scaleBy(x:pose.scale,y:-pose.scale*pose.opening)
            c.setAlpha(pose.opacity)
            c.draw(sprite.image,in:CGRect(x:-sprite.pivot.x,y:sprite.pivot.y-sprite.size.height,
                                         width:sprite.size.width,height:sprite.size.height))
            c.restoreGState()
        }
    }
}


private extension EggOneArt {
    // Registration in the supplied 2048 px textures. Only details with
    // clear space around them are separated from the original illustration.
    static func expressionLayers(_ image:CGImage,_ kind:EggExpression) -> [Sprite]? {
        guard image.height==2048,let base=bitmap(image.width,image.height) else {return nil}
        base.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        let width=Double(image.width)/2
        let size=CGSize(width:width,height:1024)
        var details=[Sprite]()
        // The drawings use solid cheek / eye colours under the selected details.
        // Sample those colours rather than painting a fixed colour across the face.
        func lift(_ rect:CGRect, spiral:Bool=false) -> Bool {
            guard let crop=image.cropping(to:rect),crop.width==Int(rect.width),crop.height==Int(rect.height),
                  let layer=bitmap(crop.width,crop.height),let pixels=layer.data else {return false}
            layer.draw(crop,in:CGRect(origin:.zero,size:rect.size))
            let data=pixels.assumingMemoryBound(to:UInt8.self)
            let paper=(0..<3).map{CGFloat(data[(crop.height/2)*layer.bytesPerRow+$0])/255}
            base.setFillColor(red:paper[0],green:paper[1],blue:paper[2],alpha:1)
            func cover(_ x:Int,_ y:Int,_ w:Int,_ h:Int) {
                base.fill(CGRect(x:Int(rect.minX)+x,y:image.height-Int(rect.minY)-y-h,width:w,height:h))
            }
            if spiral {
                // Pick out the ink only. Exclude the fringe above the eye and
                // the pale blue hatching below it, even as the spiral turns.
                let left=rect.minX<800
                for y in 0..<crop.height {
                    var start:Int?
                    for x in 0...crop.width {
                        let i=y*layer.bytesPerRow+x*4
                        let fringe=left
                            ? (x<16 && y<54 || x<61 && y<27 || x<71 && y<13 || x>168 && y*2<x-162)
                            : (x<25 && y<45 || x*3>630+y && y<70 || x<130 && y<14 && y*2<x-101)
                        let hatching=left && (x<9 && y>172 || x>80 && y>212 || (84...96).contains(x) && y>203)
                        let ink=x<crop.width && !fringe && !hatching && data[i]<252 && data[i+2]<=data[i+1]
                            && Int(data[i])-Int(data[i+1])<28
                        if ink {
                            if start==nil {start=x}
                            let a=min(255,(252-Int(data[i]))*255/214)
                            if a<255 {
                                for k in 0..<3 {data[i+k]=UInt8(max(0,Int(data[i+k])-Int(paper[k]*CGFloat(255-a))))}
                                data[i+3]=UInt8(a)
                            }
                        } else {
                            if let first=start {cover(first,y,x-first,1);start=nil}
                            if x<crop.width {data[i+3]=0;data[i]=0;data[i+1]=0;data[i+2]=0}
                        }
                    }
                }
                // The fringe overlaps the outer turn. Continue the same
                // stroke under it so a notch does not travel around the eye.
                if !left {
                    for x in 97..<130 {
                        let sample=18*layer.bytesPerRow+x*4
                        for y in (5+(129-x)/5)..<16 {
                            let i=y*layer.bytesPerRow+x*4
                            if data[i+3]==0 {for k in 0...3 {data[i+k]=data[sample+k]}}
                        }
                    }
                }
            } else if kind == .laugh {
                // Leave the sloping cheek hatching and the chin shadow in place.
                // Coordinates follow the mouth outline in the original drawing.
                let lip=CGMutablePath()
                lip.move(to:CGPoint(x:464,y:992))
                lip.addCurve(to:CGPoint(x:627,y:913),control1:CGPoint(x:465,y:933),control2:CGPoint(x:531,y:910))
                lip.addCurve(to:CGPoint(x:808,y:1007),control1:CGPoint(x:705,y:917),control2:CGPoint(x:812,y:950))
                lip.addCurve(to:CGPoint(x:639,y:1128),control1:CGPoint(x:811,y:1073),control2:CGPoint(x:719,y:1128))
                lip.addCurve(to:CGPoint(x:464,y:992),control1:CGPoint(x:539,y:1128),control2:CGPoint(x:465,y:1066))
                lip.closeSubpath()
                base.saveGState()
                base.translateBy(x:0,y:CGFloat(image.height))
                base.scaleBy(x:1,y:-1)
                base.addPath(lip)
                base.fillPath()
                base.restoreGState()
                layer.translateBy(x:-rect.minX,y:rect.maxY)
                layer.scaleBy(x:1,y:-1)
                layer.setBlendMode(.clear)
                layer.addRect(rect)
                layer.addPath(lip)
                layer.fillPath(using:.evenOdd)
            } else {
                cover(0,0,crop.width,crop.height)
            }
            guard let extracted=layer.makeImage() else {return false}
            details.append(Sprite(image:extracted,size:CGSize(width:rect.width/2,height:rect.height/2),
                                  pivot:CGPoint(x:rect.width/4,y:rect.height/4)))
            return true
        }
        switch kind {
        case .sleep:
            guard lift(CGRect(x:536,y:1068,width:148,height:68)), let z=mark(sleep:true) else {return nil}
            details += Array(repeating:z,count:3)
        case .dizzy:
            guard lift(CGRect(x:566,y:653,width:238,height:232),spiral:true),
                  lift(CGRect(x:935,y:610,width:248,height:220),spiral:true),
                  let gold=star(inner:false) else {return nil}
            details += Array(repeating:gold,count:3)
        case .shock:
            guard lift(CGRect(x:474,y:772,width:26,height:36)),
                  lift(CGRect(x:825,y:750,width:26,height:34)),
                  lift(CGRect(x:929,y:923,width:32,height:44)),let bang=mark(sleep:false) else {return nil}
            details.append(bang)
        case .smile:
            guard lift(CGRect(x:460,y:968,width:308,height:64)),
                  let glint=star(inner:true),let heart=accentMark(.heart) else {return nil}
            details += [glint,glint,heart,heart]
        case .grin:
            guard lift(CGRect(x:454,y:940,width:326,height:84)),
                  let glint=star(inner:false) else {return nil}
            details += [glint,glint]
        case .laugh:
            guard lift(CGRect(x:460,y:910,width:352,height:222)),
                  let note=accentMark(.note) else {return nil}
            details += [note,note,note]
        case .smug, .blank:
            guard let eyes=gazeLayers(image,kind,base),
                  let punctuation=kind == .smug ? star(inner:false) : accentMark(.dot) else {return nil}
            details += eyes + Array(repeating:punctuation,count:kind == .smug ? 2 : 3)
        case .sob:
            guard lift(CGRect(x:380,y:710,width:110,height:140)),
                  lift(CGRect(x:736,y:710,width:110,height:140)),let tear=accentMark(.tear) else {return nil}
            details += [tear,tear,tear,tear]
        case .cheer:return nil
        }
        guard let body=base.makeImage() else {return nil}
        return [Sprite(image:body,size:size,pivot:CGPoint(x:width/2,y:585))]+details
    }

    // The original eyelids sit above each moving pupil. Cut only the opening
    // between them, keeping the drawn outline, fringe and cheek shading intact.
    static func eyes(_ kind:EggExpression) -> [CGRect] {
        let centres:[(Int,Int)] = kind == .smug ? [(511,888),(911,866)] : [(414,825),(802,825)]
        return centres.map { CGRect(x:$0.0-100,y:$0.1-36,width:200,height:72) }
    }
    static func gazeLayers(_ image:CGImage,_ kind:EggExpression,_ base:CGContext) -> [Sprite]? {
        let smug=kind == .smug
        var layers=[Sprite]()
        for rect in eyes(kind) {
            guard let crop=image.cropping(to:rect),let lid=bitmap(200,72),let pupil=bitmap(82,72) else {return nil}
            // Keep the original ink and glint. The upper edge of the cutout
            // stays under the eyelid as the gaze travels along its slope.
            let local=CGRect(origin:.zero,size:rect.size)
            lid.draw(crop,in:local)
            pupil.draw(crop,in:local.offsetBy(dx:-59,dy:0))
            base.setFillColor(red:0.984,green:0.98,blue:0.98,alpha:1)
            base.fill(CGRect(x:rect.minX+50,y:CGFloat(image.height)-rect.maxY+3,width:100,height:66))
            lid.translateBy(x:0,y:72)
            lid.scaleBy(x:1,y:-1)
            lid.setBlendMode(.clear)
            if smug {
                let left=rect.midX<700
                let y:CGFloat=left ? 29:28
                // Continue the small cast shadow under the slanted upper lid.
                base.saveGState()
                base.translateBy(x:rect.minX,y:CGFloat(image.height)-rect.minY)
                base.scaleBy(x:1,y:-1)
                base.setFillColor(red:0.86,green:0.86,blue:0.87,alpha:1)
                base.addLines(between:[CGPoint(x:49,y:y+1),CGPoint(x:141,y:y-4),
                                       CGPoint(x:141,y:y+4),CGPoint(x:49,y:y+9)])
                base.fillPath()
                base.restoreGState()
                lid.addLines(between:[CGPoint(x:12,y:y+4),CGPoint(x:140,y:y-2),
                                      CGPoint(x:140,y:49),CGPoint(x:12,y:54)])
            } else {
                lid.move(to:CGPoint(x:19,y:24))
                lid.addQuadCurve(to:CGPoint(x:181,y:24),control:CGPoint(x:100,y:13))
                lid.addLine(to:CGPoint(x:181,y:53))
                lid.addQuadCurve(to:CGPoint(x:19,y:53),control:CGPoint(x:100,y:59))
            }
            lid.closePath()
            lid.fillPath()
            for canvas in [pupil,lid] {
                guard let part=canvas.makeImage() else {return nil}
                let size=CGSize(width:CGFloat(part.width)/2,height:CGFloat(part.height)/2)
                // The two registration windows use the same centre.
                layers.append(Sprite(image:part,size:size,pivot:CGPoint(x:size.width/2,y:size.height/2)))
            }
        }
        return layers
    }

    enum Accent {case heart, note, tear, dot}
    static func accentMark(_ kind:Accent) -> Sprite? {
        guard let c=bitmap(192,192) else {return nil}
        c.scaleBy(x:2,y:2)
        c.setLineJoin(.round)
        c.setLineCap(.round)
        c.setStrokeColor(red:1,green:1,blue:1,alpha:1)
        c.setLineWidth(6)
        switch kind {
        case .heart:
            c.setFillColor(red:1,green:0.39,blue:0.49,alpha:1)
            c.move(to:CGPoint(x:48,y:11))
            c.addCurve(to:CGPoint(x:48,y:71),control1:CGPoint(x:-31,y:65),control2:CGPoint(x:27,y:104))
            c.addCurve(to:CGPoint(x:48,y:11),control1:CGPoint(x:69,y:104),control2:CGPoint(x:127,y:65))
            c.closePath()
            c.drawPath(using:.fillStroke)
            c.setFillColor(red:1,green:0.9,blue:0.86,alpha:1)
            c.fillEllipse(in:CGRect(x:23,y:60,width:9,height:12))
        case .note:
            for outline in [true,false] {
                let color=outline ? CGColor(gray:1,alpha:1) : CGColor(red:0.51,green:0.39,blue:0.84,alpha:1)
                c.setStrokeColor(color)
                c.setFillColor(color)
                c.setLineWidth(outline ? 23:11)
                c.move(to:CGPoint(x:46,y:26))
                c.addLine(to:CGPoint(x:46,y:80))
                c.addQuadCurve(to:CGPoint(x:75,y:54),control:CGPoint(x:73,y:72))
                c.strokePath()
                let extra:CGFloat=outline ? -6:0
                c.fillEllipse(in:CGRect(x:12,y:11,width:39,height:31).insetBy(dx:extra,dy:extra))
            }
        case .tear:
            c.setFillColor(red:0.72,green:0.89,blue:0.98,alpha:1)
            c.setStrokeColor(red:0.41,green:0.59,blue:0.75,alpha:1)
            c.setLineWidth(4)
            c.move(to:CGPoint(x:48,y:88))
            c.addCurve(to:CGPoint(x:48,y:8),control1:CGPoint(x:39,y:67),control2:CGPoint(x:-4,y:13))
            c.addCurve(to:CGPoint(x:48,y:88),control1:CGPoint(x:100,y:13),control2:CGPoint(x:57,y:67))
            c.drawPath(using:.fillStroke)
            c.setFillColor(gray:1,alpha:1)
            c.fillEllipse(in:CGRect(x:32,y:29,width:12,height:17))
        case .dot:
            c.setFillColor(red:0.19,green:0.16,blue:0.18,alpha:1)
            c.setLineWidth(9)
            c.addEllipse(in:CGRect(x:17,y:17,width:62,height:62))
            c.drawPath(using:.fillStroke)
        }
        guard let image=c.makeImage() else {return nil}
        return Sprite(image:image,size:CGSize(width:96,height:96),pivot:CGPoint(x:48,y:48))
    }

    static func mark(sleep:Bool) -> Sprite? {
        guard let c=bitmap(192,192) else {return nil}
        c.setLineCap(.round)
        c.setLineJoin(.round)
        for outline in [true,false] {
            if outline {c.setStrokeColor(red:1,green:1,blue:1,alpha:1)}
            else if sleep {c.setStrokeColor(red:0.38,green:0.43,blue:0.69,alpha:1)}
            else {c.setStrokeColor(red:0.98,green:0.57,blue:0.11,alpha:1)}
            c.setLineWidth((sleep ? 21:29)+(outline ? 13:0))
            if sleep {
                c.addLines(between:[CGPoint(x:46,y:149),CGPoint(x:141,y:149),CGPoint(x:48,y:43),CGPoint(x:148,y:43)])
            } else {
                c.addLines(between:[CGPoint(x:96,y:160),CGPoint(x:96,y:83)])
                c.addLines(between:[CGPoint(x:96,y:33),CGPoint(x:96,y:34)])
            }
            c.strokePath()
        }
        guard let image=c.makeImage() else {return nil}
        return Sprite(image:image,size:CGSize(width:96,height:96),pivot:CGPoint(x:48,y:48))
    }

    func expressionPoses(_ t:Double,reduced:Bool,accent:Double?) -> [Pose] {
        let fade=visibility(t,reduced)
        let beat=reduced ? 0 : accent.map {pulse($0,0.11,0.07)} ?? 0
        let arrival:Double
        switch expression {
        case .sleep:arrival=0.72
        case .smug,.blank:arrival=0.63
        case .shock:arrival=0.45
        default:arrival=0.50
        }
        let u=reduced ? 0 : 1-rise(t,arrival)+departure(t)
        let center=sprites[0].pivot.x
        var tilt=0.0, shift=0.0, lift=0.0
        let nod=pulse(t,1.18,0.29)+0.68*pulse(t,1.98,0.25)
        let startle=pulse(t,0.49,0.105)+0.52*pulse(t,0.79,0.082)
        let wobble=sin(5.5*t-2)
        let giggle=pulse(t,0.61,0.11)+0.84*pulse(t,0.94,0.116)+0.69*pulse(t,1.26,0.13)+0.56*pulse(t,1.74,0.17)
        let sniff=pulse(t,0.68,0.13)+0.76*pulse(t,0.93,0.12)+0.85*pulse(t,1.58,0.16)+0.57*pulse(t,1.83,0.12)
        let lean=smooth((t-0.57)/0.49)-smooth((t-1.72)/0.46)
        if !reduced {
            switch expression {
            case .sleep:
                tilt=0.125*nod-0.042*pulse(t,0.77,0.25)-0.067*beat
                lift=18*pulse(t,0.72,0.19)-48*nod+26*beat
                shift = -14*nod
            case .dizzy:
                tilt=0.135*wobble+0.055*beat
                shift=33*sin(5.5*t-0.95)
                lift=27*sin(11*t+2.4)+20*beat
            case .shock:
                let tremble=sin(53*t)*pulse(t,1.02,0.5)
                tilt=0.03*tremble-0.045*startle+0.036*pulse(t,1.72,0.2)
                shift=12*tremble
                lift=50*startle-31*pulse(t,0.64,0.063)+7*tremble+32*beat
            case .smile:
                tilt = -0.15*lean+0.05*pulse(t,0.48,0.22)+0.035*beat
                shift = -23*lean
                lift=32*pulse(t,0.52,0.13)+13*sin(6*t)*lean+18*beat
            case .grin:
                tilt=0.056*sin(6*t-1)+0.04*beat
                shift=10*sin(6*t)
                lift=20*pulse(t,0.51,0.15)+11*lean+10*sin(19*t)*pulse(t,1.4,0.48)+15*beat
            case .smug:
                tilt = -0.09*lean+0.025*sin(4*t)+0.022*beat
                shift=36*lean-10
                lift=18*pulse(t,0.62,0.18)-24*lean+16*pulse(t,1.62,0.17)+12*beat
            case .laugh:
                tilt=0.08*sin(5.7*t)+0.03*beat
                shift=13*sin(5.7*t)
                lift=49*giggle-12+15*beat
            case .blank:
                tilt=0.054*smooth((t-1.22)/0.27)
                shift = -12*lean
                lift=9*pulse(t,0.64,0.15)-34*smooth((t-1.34)/0.34)+8*beat
            case .sob:
                tilt=0.038*sin(t*6.5)+0.015*sin(29*t)*sniff
                shift=7*sin(29*t)*sniff
                lift=26*pulse(t,0.49,0.13)-28*sniff+14*beat
            case .cheer:break
            }
            lift += 12*pulse(t,2.21,0.095)
        }
        let origin=CGPoint(x:460+shift,y:672+861*u-lift)
        let body=CGAffineTransform(translationX:origin.x,y:origin.y).rotated(by:tilt).translatedBy(x:-center,y:-585)
        func pose(_ x:Double,_ y:Double,_ angle:Double=0,_ scale:Double=1,_ opacity:Double=1)->Pose {
            Pose(point:CGPoint(x:x,y:y).applying(body),rotation:tilt+angle,scale:max(0.001,scale),opacity:opacity*fade)
        }
        var result=[Pose(point:origin,rotation:tilt,opacity:fade)]
        switch expression {
        case .sleep:
            let breath=reduced ? 1:0.74+0.42*pulse(t,0.89,0.26)+0.34*pulse(t,1.73,0.3)
            result.append(pose(305,551,0,breath))
            for i in 0..<3 {
                let age=(t-0.62-0.29*Double(i))/1.04
                let s=smooth(age)
                let a=reduced ? 0 : smooth(age*5)*smooth((1-age)*4)
                result.append(pose(604+91*s+14*sin(7*s),239-242*s,-0.29+0.55*s,0.44+0.52*s,a))
            }
        case .dizzy:
            let turn=reduced ? 0 : 2*Double.pi*(1.12*smooth((t-0.2)/2.27)+0.033*beat)
            let scale=reduced ? 1 : 0.94+0.025*sin(11*t)
            result.append(pose(342.5,384.5,turn,scale))
            result.append(pose(529.5,360,-turn,scale))
            for i in 0..<3 {
                let phi=t*4.9+Double(i)*2*Double.pi/3
                let near=(1+sin(phi))/2
                let a=reduced ? 0 : smooth((t-0.42)*5)*smooth((2.32-t)*6)*(0.36+0.64*near)
                result.append(pose(414+249*cos(phi),85+64*sin(phi),phi*0.44,0.21+0.25*near,a))
            }
        case .shock:
            let glance=reduced ? 0 : -18*pulse(t,1.16,0.12)+17*pulse(t,1.58,0.16)
            let y=reduced ? 0 : -10*startle+3*sin(21*t)*pulse(t,1.23,0.55)
            let scale=reduced ? 1:1-0.35*startle
            result.append(pose(243.5+glance,395+y,0,scale))
            result.append(pose(419+glance,383.5+y,0,scale))
            let drip=reduced ? 0 : smooth((t-0.78)/1.36)
            result.append(pose(472.5-16*drip,472.5+35*drip,0,1+0.25*drip))
            let a=reduced ? 0 : smooth((t-0.35)*8)*smooth((1.22-t)*4)
            result.append(pose(698,130-30*startle,0.35+0.1*startle,0.87+0.52*startle,a))
        case .smile:
            result.append(pose(307,500,0,reduced ? 1:0.86+0.18*lean+0.04*beat))
            for x in [214.0,391.0] {
                let shine=reduced ? 0:pulse(t,0.89,0.13)+0.78*pulse(t,1.65,0.14)
                result.append(pose(x,388,t*0.5,0.21*shine,shine))
            }
            for (i,delay) in [0.68,1.20].enumerated() {
                let age=(t-delay)/1.04, s=smooth(age)
                let a=reduced ? 0:smooth(age*5)*smooth((1-age)*3.8)
                result.append(pose(612+54*s-40*Double(i),276-230*s,0.16+0.18*sin(s*5),0.40+0.58*s,a))
            }
        case .grin:
            let grin=reduced ? 1:smooth((t-0.42)/0.55)-0.12*smooth((t-1.8)/0.28)
            result.append(pose(308.5,491,0,0.72+0.28*grin+0.05*beat))
            for (i,delay) in [1.0,1.31].enumerated() {
                let a=reduced ? 0:pulse(t,delay,0.15)
                result.append(pose(383+22*Double(i),480-29*Double(i),(t-delay)*2,(0.43-0.18*Double(i))*a,a))
            }
        case .laugh:
            let open=reduced ? 1:min(1,0.65+0.38*giggle+0.18*beat)
            var mouth=pose(318,510.5-23*(1-open))
            mouth.opening=open
            result.append(mouth)
            for (i,delay) in [0.49,0.88,1.28].enumerated() {
                let age=(t-delay)/1.02, s=smooth(age),side:Double=i==1 ? -1:1
                let a=reduced ? 0:smooth(age*5)*smooth((1-age)*3.8)
                result.append(pose(center+side*(310+49*sin(s*3.1)),321-244*s,-0.2+0.6*sin(5*s),0.52+0.38*s,a))
            }
        case .smug,.blank:
            let smug=expression == .smug
            let look=smug ? -25*lean+5*beat : -23*smooth((t-0.69)/0.18)+45*smooth((t-1.16)/0.17)-22*smooth((t-1.76)/0.18)
            for eye in Self.eyes(expression) {
                let dx=reduced ? 0:look
                let x=eye.midX/2, y=eye.midY/2
                result.append(pose(x+dx,y-(smug ? dx*0.05:0)))
                result.append(pose(x,y))
            }
            if smug {
                for (i,delay) in [0.99,1.22].enumerated() {
                    let a=reduced ? 0:pulse(t,delay,0.18)
                    result.append(pose(667+36*Double(i),329-64*Double(i),0.5*(t-delay),(0.46-0.18*Double(i))*a,a))
                }
            } else {
                for i in 0..<3 {
                    let age=t-0.67-0.28*Double(i)
                    let a=reduced ? 0:smooth(age/0.16)*smooth((2.18-t)/0.21)
                    result.append(pose(536+46*Double(i),110-13*a-8*pulse(age,0.17,0.1),0,0.39*a,a))
                }
            }
        case .sob:
            let shake=reduced ? 0:sin(22*t)*2.6*sniff
            for x in [217.5,395.5] {
                result.append(pose(x+shake,390+shake,0,reduced ? 1:1-0.092*sniff))
            }
            for (i,delay) in [0.67,0.94,1.56,1.86].enumerated() {
                let left=i%2==0, age=(t-delay)/0.64
                let d=max(0,min(1,age))
                let a=reduced ? 0:smooth(age*6)*smooth((1-age)*4.5)
                result.append(pose((left ? 196:413)+(left ? -1:1)*25*d,(left ? 508:485)+224*d*d,
                                   (left ? 0.15:-0.15)*(1-d),0.28+0.17*d,a))
            }
        case .cheer:break
        }
        return result
    }
}
