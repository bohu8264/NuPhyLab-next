import AppKit
import WebKit

@MainActor private final class DeckWebBridge:NSObject,WKScriptMessageHandlerWithReply {
    let deck:ControlDeck,port:Int
    init(_ deck:ControlDeck,port:Int){self.deck=deck;self.port=port}
    func userContentController(_ c:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping(Any?,String?)->Void) {
        guard message.frameInfo.isMainFrame,let u=message.frameInfo.request.url,u.host=="127.0.0.1",u.port==port,let body=message.body as? [String:Any] else {replyHandler(nil,"Unexpected origin");return}
        deck.handle(body,reply:replyHandler)
    }
}
@MainActor enum DeckWebCheck {
    static func run(url:URL,language:String,directory:URL) async throws {
        let suite="test.deck.web."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let deck=ControlDeck(directory:dir,defaults:defaults,systemInput:false)
        deck.english=language=="en"; deck.setAdded(true)
        defer {deck.setAdded(false);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:dir)}
        deck.configuration={AIConfiguration(provider:.deepSeek,model:"Test model")}
        deck.request={ _,_,_ in #"{"recommended":false,"edits":[{"kind":"card","id":"qa","action":"screenshot","key":"F19"}]}"# }
        let cfg=WKWebViewConfiguration();cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.addScriptMessageHandler(DeckWebBridge(deck,port:url.port!),contentWorld:.page,name:"controlDeck")
        let web=WKWebView(frame:NSRect(x:0,y:0,width:1070,height:760),configuration:cfg)
        let w=NSPanel(contentRect:web.frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        w.contentView=web;w.ignoresMouseEvents=true;w.setFrameOrigin(.init(x:-2400,y:-2000));w.orderBack(nil)
        defer {w.orderOut(nil)}
        func wait(_ expr:String) async throws {
            for _ in 0..<150 {
                if (try? await web.evaluateJavaScript(expr)) as? Bool == true { return }
                try await Task.sleep(for:.milliseconds(75))
            }
            let debug=(try? await web.evaluateJavaScript("JSON.stringify({focus:document.activeElement?.tagName,dialog:!!document.querySelector('[role=dialog]'),visible:document.visibilityState})")) as? String ?? ""
            fputs("Web check state: "+debug+"\n",stderr)
            throw ControlDeckChecks.Failure(label:"Web \(language) failed "+expr)
        }
        func click(_ selector:String) async throws {
            try await wait("!!document.querySelector('\(selector):not(:disabled)')")
            _=try await web.evaluateJavaScript("document.querySelector('\(selector)').click();true")
        }
        web.load(URLRequest(url:url))
        try await wait("document.documentElement.lang==='\(language)' && !!document.querySelector('.feature-center-link, .sidebar-bottom nav:first-child button')")
        try await click("[role=dialog] .modal-close")
        try await wait("!document.querySelector('[role=dialog]')")
        try await click(".feature-center-link")
        try await click(".feature-card[data-feature=control-deck] .feature-add")
        try await wait("!!document.querySelector('.feature-card[data-feature=control-deck] .feature-remove')")
        try await click(".feature-card[data-feature=control-deck] .feature-card-actions button:first-child")
        try await wait("!!document.querySelector('.deck-page textarea') && document.querySelectorAll('.deck-card').length===6")
        try await click(".deck-header [role=switch]")
        try ControlDeckChecks.check(deck.enabled,"WebKit feature switch reaches native host / "+language)
        _=try await web.evaluateJavaScript("let q=document.querySelector('.deck-assistant textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(q,'F19 screenshot');q.dispatchEvent(new Event('input',{bubbles:true}));true")
        try await click(".deck-assistant [type=submit]")
        try await wait("document.querySelectorAll('.deck-card').length===7")
        try ControlDeckChecks.check(deck.config.cards["qa"]?.binding==DeckBinding.parse("F19"),"WebKit AI commit visible on cards / "+language)
        let shot=try await web.takeSnapshot(configuration:nil)
        if let data=shot.tiffRepresentation,let img=NSBitmapImageRep(data:data) {
            try img.representation(using:.png,properties:[:])?.write(to:directory.appendingPathComponent("ControlDeck-"+language+".png"))
        }
        try await click(".deck-tabs button:nth-child(2)")
        try await wait("document.querySelectorAll('.deck-catalog-item').length>40")
        try await click(".deck-catalog-item")
        try await wait("!!document.querySelector('.deck-editor select')")
        try ControlDeckChecks.check(true,"Action-first card editor / "+language)
        try await click(".deck-tabs button:nth-child(3)")
        try await wait("document.querySelectorAll('.deck-page input[type=checkbox]').length>=3")
        try ControlDeckChecks.check(true,"Scenes read shared settings / "+language)
        try await click(".deck-tabs button:nth-child(4)")
        try await wait("!!Array.from(document.querySelectorAll('.deck-page button')).find(b=>b.textContent.includes('\(language=="en" ? "Undo":"撤销")'))")
        try ControlDeckChecks.check(true,"Restartable native history visible / "+language)
        _=try await web.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nuphylab:navigate',{detail:'control-deck-bind'}));true")
        try await wait("!!document.querySelector('.deck-field-actions input')")
        try ControlDeckChecks.check(true,"Device-first edit entry / "+language)
        _=try await web.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nuphylab:navigate',{detail:'control-deck-ai'}));true")
        try await wait("document.activeElement===document.querySelector('.deck-assistant textarea')")
        try ControlDeckChecks.check(true,"Notch and panel AI entry focuses prompt / "+language)
    }
}
