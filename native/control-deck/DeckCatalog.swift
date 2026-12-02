import AppKit
import Carbon

struct DeckAction: Codable {
    let id: String, zh: String, en: String, category: String, icon: String
    init(_ id:String, _ zh:String, _ en:String, _ category:String, _ icon:String) {
        self.id=id; self.zh=zh; self.en=en; self.category=category; self.icon=icon
    }
    func title(_ english:Bool) -> String { english ? en : zh }
}
enum DeckCatalog {
    static let actions = [
        DeckAction("panel","打开控制面板","Toggle control panel","deck","square.grid.2x2"),
        DeckAction("notch","打开顶部控制台","Toggle notch controls","deck","menubar.rectangle"),
        DeckAction("aiConfig","AI 智能配置","Configure with AI","deck","sparkles"),
        DeckAction("scene","切换控制场景","Switch scene","deck","rectangle.3.group"),
        DeckAction("group","功能分组","Action group","deck","folder"),
        DeckAction("sequence","组合操作","Multi-step action","deck","list.number"),
        DeckAction("volumeUp","提高系统音量","Volume up","system","speaker.wave.3"),
        DeckAction("volumeDown","降低系统音量","Volume down","system","speaker.wave.1"),
        DeckAction("outputMute","系统扬声器静音","Toggle speaker mute","system","speaker.slash"),
        DeckAction("mic","系统麦克风静音","Toggle system microphone mute","system","mic.slash"),
        DeckAction("inputDevice","切换音频输入","Select audio input","system","mic"),
        DeckAction("outputDevice","切换音频输出","Select audio output","system","hifispeaker"),
        DeckAction("brightnessUp","提高屏幕亮度","Display brightness up","system","sun.max"),
        DeckAction("brightnessDown","降低屏幕亮度","Display brightness down","system","sun.min"),
        DeckAction("focus","专注模式快捷指令","Focus mode shortcut","system","moon"),
        DeckAction("settings","打开系统设置","Open System Settings","system","gearshape"),
        DeckAction("screenshot","截图与录屏工具","Screenshot and recording toolbar","system","camera.viewfinder"),
        DeckAction("desktop","显示桌面","Show desktop","system","macwindow"),
        DeckAction("lock","锁定 Mac","Lock Mac","system","lock"),
        DeckAction("dark","切换深浅外观","Switch light / dark appearance","system","circle.lefthalf.filled"),
        DeckAction("inputSource","切换输入法","Next input source","system","character"),
        DeckAction("shortcut","运行快捷指令","Run a macOS Shortcut","app","command"),
        DeckAction("app","打开或切换应用","Open or switch app","app","app"),
        DeckAction("web","打开网页","Open website","app","globe"),
        DeckAction("file","打开文件或文件夹","Open file or folder","app","folder"),
        DeckAction("appKey","应用内快捷键","App-specific keystroke","app","keyboard"),
        DeckAction("play","播放或暂停","Play or pause","media","playpause"),
        DeckAction("next","下一首","Next track","media","forward.end"),
        DeckAction("previous","上一首","Previous track","media","backward.end"),
        DeckAction("musicInfo","音乐播放信息","Music playback info","media","music.note"),
        DeckAction("fastForward","快进 10 秒","Seek forward 10 seconds","media","goforward.10"),
        DeckAction("rewind","快退 10 秒","Seek back 10 seconds","media","gobackward.10"),
        DeckAction("maximize","最大化窗口","Maximize window","window","arrow.up.left.and.arrow.down.right"),
        DeckAction("minimize","最小化窗口","Minimize window","window","minus.square"),
        DeckAction("center","窗口居中","Center window","window","rectangle.center.inset.filled"),
        DeckAction("left","左半屏","Left half","window","rectangle.lefthalf.inset.filled"),
        DeckAction("right","右半屏","Right half","window","rectangle.righthalf.inset.filled"),
        DeckAction("top","上半屏","Top half","window","rectangle.tophalf.inset.filled"),
        DeckAction("bottom","下半屏","Bottom half","window","rectangle.bottomhalf.inset.filled"),
        DeckAction("nextDisplay","移到下一显示器","Move to next display","window","display.2"),
        DeckAction("nextWindow","下一个窗口","Next window","window","macwindow.on.rectangle"),
        DeckAction("nextSpace","下一个桌面","Next Space","window","arrow.right.square"),
        DeckAction("previousSpace","上一个桌面","Previous Space","window","arrow.left.square"),
        DeckAction("saveWindow","记住窗口位置","Remember window layout","window","square.and.arrow.down"),
        DeckAction("restoreWindow","还原窗口位置","Restore window layout","window","arrow.counterclockwise"),
        DeckAction("codex","打开 Codex","Open Codex","app","terminal"),
        DeckAction("assistant","AI 助手与任务状态","AI Assistant and task status","lab","terminal"),
        DeckAction("voice","语音输入","Voice Input","lab","waveform"),
        DeckAction("screen","AI 屏幕感知","Screen Awareness","lab","viewfinder"),
        DeckAction("clipboard","智能剪贴板","Smart Clipboard","lab","list.clipboard"),
        DeckAction("shelf","桌面临时暂存台","Desktop Shelf","lab","square.stack"),
        DeckAction("pick","屏幕取色","Color Picker","lab","eyedropper"),
        DeckAction("translate","翻译选中文字","Translate selection","lab","character.bubble"),
        DeckAction("summarize","总结选中文字","Summarize selection","lab","text.alignleft"),
        DeckAction("polish","润色选中文字","Polish selection","lab","pencil"),
        DeckAction("customCommand","运行自定义 AI 指令","Run a saved AI command","lab","text.badge.star"),
        DeckAction("selectRegion","智能框选（Chord）","Smart Selection (Chord)","lab","viewfinder"),
        DeckAction("commands","对选中文字运行我的指令","My Commands for selected text","lab","text.badge.star"),
        DeckAction("replay","保存最近的屏幕回放","Save recent screen replay","lab","clock.arrow.circlepath"),
        DeckAction("labPage","打开 Lab 功能","Open Lab feature","lab","square.grid.3x3"),
        DeckAction("keyboard","键盘连接状态","Keyboard connection","device","keyboard"),
        DeckAction("keyboardUp","提高键盘亮度","Keyboard brightness up","device","light.max"),
        DeckAction("keyboardDown","降低键盘亮度","Keyboard brightness down","device","light.min"),
        DeckAction("lighting","播放灯光作品","Play lighting work","device","lightbulb")
    ]
    static let byID = Dictionary(uniqueKeysWithValues: actions.map { ($0.id, $0) })
    static let argumentActions: Set<String> = ["app","web","file","appKey","shortcut","focus","customCommand","inputDevice","outputDevice","scene","labPage","lighting"]
    static let safeDocumentTypes: Set<String> = ["txt","md","rtf","pdf","png","jpg","jpeg","gif","webp","heic","tiff","svg","mov","mp4","m4v","mp3","wav","aiff","m4a","csv","doc","docx","odt","xls","xlsx","numbers","pages","key","ppt","pptx","fig","sketch","psd","ai","json"]
    static func identifier(_ id:String) -> Bool {
        id.range(of:"^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$", options:.regularExpression) != nil
    }
    static func clean(_ s:String, limit:Int = 128) -> Bool {
        s.utf8.count <= limit && s.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
    static func validFile(_ path:String) -> Bool {
        guard path.hasPrefix("/"), clean(path,limit:2048) else { return false }
        let url=URL(fileURLWithPath:path).resolvingSymlinksInPath().standardizedFileURL
        guard let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey,.isRegularFileKey]),
              values.isPackage != true else { return false }
        return values.isDirectory == true || (values.isRegularFile == true && safeDocumentTypes.contains(url.pathExtension.lowercased()))
    }
    static func validWeb(_ s:String) -> Bool {
        guard let url=URLComponents(string:s), ["https","http"].contains(url.scheme?.lowercased() ?? ""),
              let host=url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return clean(s,limit:2048)
    }
}

extension DeckBinding {
    init(_ value:VoiceShortcutValue) { self.init(code:value.keyCode,mods:value.modifiers,mouse:value.mouseButton) }
    var voice:VoiceShortcutValue { .init(keyCode:code,modifiers:mods,mouseButton:mouse) }
    @MainActor var label:String { VoiceHotkey.label(keyCode:code,modifiers:mods,mouseButton:mouse) }
    var valid:Bool { (mouse == nil || code == 0) && VoiceHotkeyPolicy.valid(keyCode:code,modifiers:mods,mouseButton:mouse) }
    var affectsTyping:Bool {
        mouse == nil && !VoiceHotkeyPolicy.functionCodes.contains(code) && mods & (UInt64(1<<18)|UInt64(1<<19)|UInt64(1<<20)) == 0
    }
    @MainActor static func parse(_ input:String) -> DeckBinding? {
        let normalized=input.trimmingCharacters(in:.whitespacesAndNewlines)
        let raw=normalized.lowercased()
        if let value=VoiceHotkey.namedShortcut(normalized) { return .init(value) }
        let parts=raw.components(separatedBy:"+").map { $0.trimmingCharacters(in:.whitespaces) }
        let tail=parts.last ?? ""
        var flags:UInt64=0
        for component in parts.dropLast() {
            guard let flag=["ctrl":18,"control":18,"option":19,"alt":19,"shift":17,"command":20,"cmd":20][component], flags & (1<<flag) == 0 else { return nil }
            flags |= 1<<flag
        }
        for prefix in ["mouse side button ","mouse side ","side button ","side ","鼠标侧键","mouse"] where tail.hasPrefix(prefix) {
            let digits=String(tail.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces)
            guard let n=UInt32(digits), n<=32, n>0 else { return nil }
            let button = prefix == "mouse" ? n-1 : n+2
            let binding = DeckBinding(code:0,mods:flags,mouse:button)
            return binding.valid ? binding : nil
        }
        return nil
    }
    var systemReserved:Bool {
        if mouse != nil { return false }
        let flags=NSEvent.ModifierFlags(rawValue:UInt(mods))
        let masks:[(NSEvent.ModifierFlags,Int)] = [(.command,cmdKey),(.option,optionKey),(.control,controlKey),(.shift,shiftKey)]
        let carbon=masks.reduce(UInt32(0)) { $0 | (flags.contains($1.0) ? UInt32($1.1) : 0) }
        if (try? DockShortcut(keyCode:code,modifiers:carbon).checkSystemReservation()) == nil { return true }
        if flags == .command && [12,48,49].contains(code) { return true }
        return flags == [.command,.control] && code == 12 || flags == [.command,.option] && code == 53
    }
}
