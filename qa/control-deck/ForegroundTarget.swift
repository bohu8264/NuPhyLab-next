import AppKit

// This accessory only receives the QA chord; it cannot insert text into other applications.
final class Receiver:NSView {
    override var acceptsFirstResponder:Bool { true }
    let directory:URL
    init(directory:URL){self.directory=directory;super.init(frame:.zero)}
    required init?(coder:NSCoder){nil}
    override func keyDown(with event:NSEvent) {
        if event.keyCode==79 {try? Data("passed".utf8).write(to:directory.appendingPathComponent("passed"),options:.atomic)}
        else {super.keyDown(with:event)}
    }
}
@main struct ForegroundTarget {
    static func main() {
        let args=CommandLine.arguments
        if args.count==3,args[1]=="emit",let expected=Int32(args[2]) {
            // Only the target created by this harness can receive a generated event.
            guard let app=NSRunningApplication(processIdentifier:expected),app.bundleIdentifier=="org.nuphylab.deck-qa-target",
                  let source=CGEventSource(stateID:.privateState) else {exit(2)}
            for down in [true,false] {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier==expected,
                      let event=CGEvent(keyboardEventSource:source,virtualKey:79,keyDown:down) else {exit(3)}
                event.flags=[.maskControl,.maskAlternate];event.post(tap:.cghidEventTap)
                Thread.sleep(forTimeInterval:0.025)
            }
            exit(0)
        }
        guard let flag=args.firstIndex(of:"--deck-qa-root"),args.indices.contains(flag+1) else {exit(1)}
        let app=NSApplication.shared;app.setActivationPolicy(.regular)
        let receiver=Receiver(directory:URL(fileURLWithPath:args[flag+1]))
        let window=NSWindow(contentRect:NSRect(x:100,y:100,width:275,height:85),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title="NuPhy Lab · Control Deck QA";window.contentView=receiver
        window.makeKeyAndOrderFront(nil);window.makeFirstResponder(receiver);app.activate(ignoringOtherApps:true)
        try? Data("ready".utf8).write(to:receiver.directory.appendingPathComponent("ready"))
        withExtendedLifetime(window){app.run()}
    }
}
