import AppKit
import Carbon
import ImageIO
import UniformTypeIdentifiers

struct DeckTrack {
    let player:String, state:String, title:String, artist:String, identifier:String
    var description:String { [state,[title,artist].filter { !$0.isEmpty }.joined(separator:" — ")].filter { !$0.isEmpty }.joined(separator:" · ") }
    var coverID:String { [player,identifier,title,artist].joined(separator:"\u{1f}") }
}

extension DeckSystem {
    func currentTrack(ask:Bool) async throws -> DeckTrack {
        let ids=Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let players=[("Music","com.apple.Music"),("Spotify","com.spotify.client")].filter { ids.contains($0.1) }
        guard !players.isEmpty else { throw DeckFault("请先打开音乐或 Spotify。","Open Music or Spotify first.") }
        var fallback:DeckTrack?
        for (player,id) in players {
            let descriptor=NSAppleEventDescriptor(bundleIdentifier:id)
            guard ask || AEDeterminePermissionToAutomateTarget(descriptor.aeDesc,typeWildCard,typeWildCard,false)==noErr else { continue }
            let identifier=player=="Spotify" ? "artwork url":"persistent ID"
            let script="""
            tell application "\(player)"
              set s to player state as text
              if s is "stopped" then return s
              set trackName to (name of current track) as text
              set who to (artist of current track) as text
              set ident to ""
              try
                set ident to (\(identifier) of current track) as text
              end try
              set sep to ASCII character 31
              return s & sep & trackName & sep & who & sep & ident
            end tell
            """
            guard let result=try? await Self.script(script),!result.isEmpty else { continue }
            let parts=result.components(separatedBy:"\u{1f}")
            let track=DeckTrack(player:player,state:parts[0],title:parts.count>1 ? parts[1]:"",artist:parts.count>2 ? parts[2]:"",identifier:parts.count>3 ? parts[3]:"")
            if track.state.lowercased()=="playing" { return track }
            if fallback==nil || track.state.lowercased()=="paused" { fallback=track }
        }
        if let fallback { return fallback }
        throw DeckFault("无法读取在播信息，请检查音乐 App 和 macOS 自动化权限。","Could not read playback. Check the player and macOS Automation access.")
    }
    nonisolated static func coverThumbnail(_ data:Data)->Data? {
        guard data.count<=6_291_456,let source=CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:96]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
        let output=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(output,UTType.jpeg.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
        return CGImageDestinationFinalize(dest) && output.length<=24576 ? output as Data:nil
    }
    func cover(for track:DeckTrack) async ->Data? {
        guard !track.title.isEmpty else { return nil }
        if track.player=="Spotify" {
            guard let url=URL(string:track.identifier),url.scheme=="https",let host=url.host,
                  host=="i.scdn.co" || host.hasSuffix(".spotifycdn.com"),url.user==nil,url.password==nil else { return nil }
            do {
                let session=URLSession(configuration:.ephemeral); defer {session.invalidateAndCancel()}
                let (bytes,response)=try await session.bytes(for:URLRequest(url:url,timeoutInterval:4))
                guard let http=response as? HTTPURLResponse,http.statusCode==200,http.expectedContentLength<=6_291_456 else { return nil }
                var data=Data()
                for try await byte in bytes {
                    guard data.count<6_291_456,!Task.isCancelled else { return nil };data.append(byte)
                }
                return Self.coverThumbnail(data)
            } catch { return nil }
        }
        // Apple's artwork lives in Music. The private temporary directory is removed even if Music exits.
        return await Task.detached(priority:.utility) { () ->Data? in
            let fm=FileManager.default,dir=fm.temporaryDirectory.appendingPathComponent("nuphylab-cover-"+UUID().uuidString)
            do {
                try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                defer { try? fm.removeItem(at:dir) }
                let file=dir.appendingPathComponent("art"),p=Process()
                p.executableURL=URL(fileURLWithPath:"/usr/bin/osascript")
                p.arguments=["-e","""
                on run args
                  tell application id "com.apple.Music"
                    if persistent ID of current track is not item 2 of args then return
                    set imageData to raw data of artwork 1 of current track
                  end tell
                  set writer to open for access (POSIX file (item 1 of args)) with write permission
                  try
                    write imageData to writer
                  end try
                  close access writer
                end run
                """,file.path,track.identifier]
                p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
                try p.run();let end=Date().addingTimeInterval(4)
                while p.isRunning && Date()<end { try await Task.sleep(for:.milliseconds(40)) }
                guard !p.isRunning else { p.terminate();return nil }
                guard p.terminationStatus==0,let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=6_291_456 else { return nil }
                return Self.coverThumbnail(try Data(contentsOf:file))
            } catch { return nil }
        }.value
    }
}
