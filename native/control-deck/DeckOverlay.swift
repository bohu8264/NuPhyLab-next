import AppKit
import SwiftUI
import UniformTypeIdentifiers

private final class DeckWindow:NSPanel {
    var dismiss:(()->Void)?
    var handleKey:((NSEvent)->Bool)?
    override func sendEvent(_ event:NSEvent) {
        if event.type == .keyDown,handleKey?(event)==true { return }
        super.sendEvent(event)
    }
    override var canBecomeKey:Bool { true }
    override func cancelOperation(_ sender:Any?) { dismiss?() }
}
@MainActor final class DeckOverlay:NSObject,ObservableObject,NSWindowDelegate {
    unowned let owner:ControlDeck
    private var window:DeckWindow?, cap:NSPanel?, timer:Timer?
    @Published private(set) var items:[Item]=[]
    @Published private(set) var sceneName=""
    @Published private(set) var modelNotice=""
    @Published var group=""
    @Published var query=""
    @Published var expanded=false
    @Published var selection:String?
    @Published private(set) var cover:NSImage?
    private(set) var notch=false, camera=false
    private var sceneID="", signature=""
    var visible:Bool { window?.isVisible==true }
    var searchFocused:Bool { visible && window?.firstResponder is NSTextView }
    struct Item:Identifiable,Equatable {
        let id:String,action:String,name:String,icon:String,key:String,state:String,issue:String,group:String,notch:String,color:String,size:Int
    }
    init(owner:ControlDeck){ self.owner=owner }
    func toggle(notch:Bool) {
        if visible && self.notch==notch { dismissPanel() } else { display(notch:notch) }
    }
    func openGroup(_ id:String) {
        if !visible { display(notch:false) }
        group=id; query=""; if notch && !expanded { setExpanded(true) }
    }
    func beforeAction() {
        if notch || owner.config.scenes[owner.activeScene]?.mode=="temporary" { hide() }
    }
    func display(notch:Bool) {
        guard owner.active,let screen=NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        hide()
        self.notch=notch; group=""; query=""; expanded=false; sceneID=""; signature=""
        let w=DeckWindow(contentRect:.zero,styleMask:notch ? [.borderless,.nonactivatingPanel] : [.titled,.closable,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
        self.window=w; w.delegate=self; w.dismiss={ [weak self] in self?.dismissPanel() }
        w.handleKey={ [weak self] event in self?.handleKey(event) ?? false }
        w.title=owner.englishName; w.isReleasedWhenClosed=false; w.hidesOnDeactivate=false; w.hasShadow=true
        w.level=notch ? NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+2):.floating
        w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]; w.isMovableByWindowBackground = !notch
        if notch {
            w.isOpaque=false; w.backgroundColor = .clear; w.appearance=NSAppearance(named:.darkAqua)
            position(screen:screen)
        } else {
            w.minSize=NSSize(width:320,height:205)
            let area=screen.visibleFrame, key="NuPhyLab.controlDeck.frame.\(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? "")"
            var f=NSRect(x:area.midX-235,y:area.midY-140,width:470,height:280)
            if let saved=owner.defaults.string(forKey:key) {
                let r=NSRectFromString(saved)
                if r.width>=320 && r.height>=205 && area.intersection(r).width>=120 && area.intersection(r).height>=80 { f=r }
            }
            f.size.width=min(area.width,f.width); f.size.height=min(area.height,f.height)
            f.origin.x=min(max(area.minX,f.minX),area.maxX-f.width); f.origin.y=min(max(area.minY,f.minY),area.maxY-f.height)
            w.setFrame(f,display:false)
        }
        w.contentView=NSHostingView(rootView:DeckSurface(model:self))
        w.makeKeyAndOrderFront(nil)
        if !notch { owner.defaults.set(owner.config.scenes[owner.activeScene]?.mode=="pinned",forKey:"NuPhyLab.controlDeck.pinnedOpen") }
        update()
        timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    }
    func setExpanded(_ value:Bool) { expanded=value; if let s=window?.screen { position(screen:s) }; update() }
    private func position(screen:NSScreen) {
        let l=LabNotchLayout.place(on:screen,width:expanded ? 498:350,height:expanded ? 320:130)
        camera=l.hasCameraHousing; window?.setFrame(l.frame,display:true)
        cap?.orderOut(nil); cap=nil
        if let f=l.capFrame {
            let c=NSPanel(contentRect:f,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            c.isOpaque=false; c.backgroundColor = .clear; c.hasShadow=false; c.isReleasedWhenClosed=false
            c.hidesOnDeactivate=false; c.ignoresMouseEvents=true; c.level=window?.level ?? .statusBar; c.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
            c.contentView=SelectionNotchCapView(); c.orderFrontRegardless(); cap=c
        }
    }
    var filtered:[Item] {
        let candidates=query.isEmpty ? items.filter { notch && !expanded || $0.group==group }
            : items.filter { ($0.name+" "+$0.key+" "+$0.state).localizedCaseInsensitiveContains(query) }
        return candidates
    }
    func handleKey(_ event:NSEvent)->Bool {
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return false }
        if event.keyCode==53 { dismissPanel(); return true }
        let text=searchFocused
        let list=filtered.filter { $0.issue.isEmpty }
        guard !list.isEmpty else { return false }
        let index=selection.flatMap { id in list.firstIndex{$0.id==id} }
        if event.keyCode==36 || event.keyCode==76 {
            owner.execute(list[index ?? 0].id);return true
        }
        let cols=notch && !expanded ? 3 : owner.config.scenes[owner.activeScene]?.columns ?? 3
        let delta:[UInt16:Int]=[123:-1,124:1,125:cols,126:-cols]
        guard let move=delta[event.keyCode],(!text || event.keyCode==125 || event.keyCode==126) else { return false }
        selection=list[min(max(0,index.map{$0+move} ?? 0),list.count-1)].id;return true
    }
    func dismissPanel() { owner.defaults.set(false,forKey:"NuPhyLab.controlDeck.pinnedOpen");hide() }
    private func remember() {
        guard !notch,let w=window,let screen=w.screen else { return }
        owner.defaults.set(NSStringFromRect(w.frame),forKey:"NuPhyLab.controlDeck.frame.\(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? "")")
    }
    func windowDidEndLiveResize(_ notification:Notification){ remember() }
    func windowDidMove(_ notification:Notification){ if visible { remember() } }
    func windowWillClose(_ notification:Notification){ dismissPanel() }
    func hide() {
        timer?.invalidate(); timer=nil
        window?.orderOut(nil); cap?.orderOut(nil); cap=nil
        window?.delegate=nil; window?.contentView=nil; window=nil; selection=nil
    }
    func update() {
        guard visible else { return }
        let cfg=owner.config, current=owner.activeScene
        if current != sceneID { group=""; query=""; selection=nil; sceneID=current }
        if !group.isEmpty && cfg.cards[group]==nil { group="" }
        let name=cfg.scenes[current]?.name ?? ""
        let displayName=name.isEmpty ? owner.t("默认场景","Default scene"):name
        if displayName != sceneName { sceneName=displayName }
        let values=owner.liveStates(), planner=owner.planner
        let list=cfg.cards.sorted { ($0.value.order,$0.key)<($1.value.order,$1.key) }.compactMap { id,c -> Item? in
            let inScene=c.scene=="all" || c.scene==current
            let fixed=notch && c.notch=="fixed"
            guard fixed || inScene else { return nil }
            if notch && !expanded && (c.notch=="none" || c.notch=="scene" && !cfg.dynamicNotch) { return nil }
            return Item(id:id,action:c.action,name:planner.title(c),icon:c.icon.isEmpty ? (DeckCatalog.byID[c.action]?.icon ?? "square"):c.icon,
                        key:c.binding.map(planner.binding) ?? "",state:values[c.action] ?? "",issue:owner.issue(c.action,c.argument) ?? "",
                        group:c.group,notch:c.notch,color:c.color,size:c.size)
        }
        if list != items { items=list }; if owner.coverImage !== cover {cover=owner.coverImage}
        if modelNotice != owner.notice { modelNotice=owner.notice }
        if list.contains(where:{["musicInfo","play"].contains($0.action)}) { owner.refreshMedia() }
    }
    func reorder(_ source:String,before target:String) {
        guard source != target,let store=owner.store,owner.config.cards[source]?.group==owner.config.cards[target]?.group else { return }
        var order=items.map(\.id).filter { $0 != source }
        guard let index=order.firstIndex(of:target) else { return }; order.insert(source,at:index)
        do {
            var c=owner.config
            for (i,id) in order.enumerated() { c.cards[id]?.order=i }
            try owner.commit(owner.planner.inspect(c,in:store.file,source:"Panel"))
        } catch { owner.notify(owner.message(error),failed:true) }
    }
}
@MainActor private struct DeckSurface:View {
    @ObservedObject var model:DeckOverlay
    @State private var drag:String?
    var owner:ControlDeck { model.owner }
    var compact:Bool { model.notch && !model.expanded }
    var filtered:[DeckOverlay.Item] { model.filtered }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                if !model.group.isEmpty { Button { model.group=owner.config.cards[model.group]?.group ?? "" } label:{ Image(systemName:"chevron.backward") }.accessibilityLabel(owner.t("返回","Back")) }
                Text(model.group.isEmpty ? model.sceneName:owner.config.cards[model.group]?.name ?? model.sceneName).font(.headline).lineLimit(1)
                Spacer()
                Button { model.hide(); owner.navigate("control-deck-ai") } label:{ Label("AI",systemImage:"sparkles") }
                Button { model.hide(); owner.navigate("control-deck") } label:{ Image(systemName:"slider.horizontal.3") }.accessibilityLabel(owner.t("编辑控制台","Edit Control Deck"))
                if model.notch { Button { model.setExpanded(!model.expanded) } label:{ Image(systemName:model.expanded ? "chevron.up":"chevron.down") }.accessibilityLabel(owner.t("展开或收起","Expand or collapse")) }
                Button { model.dismissPanel() } label:{ Image(systemName:"xmark") }.keyboardShortcut(.cancelAction).accessibilityLabel(owner.t("关闭","Close"))
            }.buttonStyle(.plain)
            if !compact { TextField(owner.t("搜索全部功能卡片","Search all cards"),text:$model.query).textFieldStyle(.roundedBorder) }
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:compact ? 3 : owner.config.scenes[owner.activeScene]?.columns ?? 3),spacing:6) {
                    ForEach(filtered) { item in
                        VStack(alignment:.leading,spacing:2) {
                        Button { owner.execute(item.id) } label:{
                            VStack(alignment:.leading,spacing:3) {
                                HStack {
                                    if ["musicInfo","play"].contains(item.action),let cover=model.cover {
                                        Image(nsImage:cover).resizable().scaledToFill().frame(width:24,height:24).clipShape(RoundedRectangle(cornerRadius:4))
                                    } else { Image(systemName:item.icon) }
                                    Spacer(); Text(item.key).font(.caption2).lineLimit(1) }
                                Text(item.name).font(.system(size:12,weight:.semibold)).lineLimit(2)
                                if !item.state.isEmpty { Text(item.state).font(.caption2).lineLimit(1) }
                            }.padding(7).frame(maxWidth:.infinity,minHeight:compact ? 42 : CGFloat(48*item.size),alignment:.leading)
                             .background(RoundedRectangle(cornerRadius:8).fill(Color.primary.opacity(0.09)))
                             .overlay(alignment:.leading) { if let c=DeckSurface.color(item.color) { Capsule().fill(c).frame(width:3).padding(.vertical,8) } }
                        }.buttonStyle(.plain).disabled(!item.issue.isEmpty).help(item.issue.isEmpty ? item.name:item.issue)
                        if !compact,["volumeUp","volumeDown"].contains(item.action),let percent=Double(item.state.replacingOccurrences(of:"%",with:"")) {
                            Slider(value:Binding(get:{percent/100},set:{ value in
                                do {try DeckAudio.setOutputVolume(value);model.update()} catch {owner.notify(owner.message(error),failed:true)}
                            }),in:0...1).accessibilityLabel(owner.t("设置输出音量","Set output volume"))
                        }
                        }
                         .overlay(RoundedRectangle(cornerRadius:8).stroke(model.selection==item.id ? Color.accentColor:.clear,lineWidth:2).allowsHitTesting(false))
                         .contextMenu { Button(owner.t("编辑绑定","Edit binding")) { model.hide();owner.navigate("control-deck-card-"+item.id) } }
                         .accessibilityLabel([item.name,item.state,item.key].filter{!$0.isEmpty}.joined(separator:" · "))
                         .onDrag { drag=item.id; return NSItemProvider(object:item.id as NSString) }
                         .onDrop(of:[UTType.plainText],isTargeted:nil) { _ in guard let id=drag else { return false }; drag=nil; model.reorder(id,before:item.id); return true }
                    }
                }
                if filtered.isEmpty { Text(owner.t("这里还没有卡片","No cards here yet")).foregroundColor(.secondary).font(.callout) }
            }
            if !compact && !model.modelNotice.isEmpty { Text(model.modelNotice).font(.caption).lineLimit(2) }
            if owner.runTask != nil { Button(owner.t("停止后续步骤","Stop remaining steps")) { owner.cancelRun(); model.update() } }
        }.padding(model.notch ? 12:14)
         .background(model.notch ? Color.black:Color(nsColor:.windowBackgroundColor))
         .clipShape(SelectionNotchBody(camera:model.notch && model.camera))
         .preferredColorScheme(model.notch ? .dark:nil)
    }
    static func color(_ hex:String)->Color? {
        guard hex.count==7,let rgb=Int(hex.dropFirst(),radix:16) else { return nil }
        return Color(red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255)
    }
}
