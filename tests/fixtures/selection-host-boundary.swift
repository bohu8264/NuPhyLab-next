// Keyboard/updater unit harness: selection is a separate boundary under test.
// A no-op factory prevents test AppDelegate instances loading real user preferences,
// Keychain state, screen capture or global input monitors. Product integration is
// separately compiled/checked using the production SelectionFeatureFactory.
import AppKit
import WebKit

// The host lifecycle harness has neither speech permissions nor an API account.
// Real command capture and model dispatch are exercised by VoiceControlChecks.
struct AIConfiguration {}
enum LabKeychain {
 static func has(_ account:String)->Bool { false }
 static func read(_ account:String)throws->String { "" }
}
struct VoiceShortcutValue:Equatable {var keyCode:UInt32=49;var modifiers:UInt64=0;var mouseButton:UInt32?}
enum VoiceL10n {static func text(_ value:String)->String{value}}
@MainActor final class LabColorPicker {
 var english=false, busy=false
 var reservedShortcut:VoiceShortcutValue?
 var canStart:()->Bool={false}, canRecord:()->Bool={false}
 var conflict:(VoiceShortcutValue)->String?={_ in nil}
 var activityChanged:()->Void={}, stateChanged:()->Void={}, hideNotice:()->Void={}
 var showNotice:(NSColor,String)->Void={_,_ in}
 init(directory:URL){}
 func setAdded(_ value:Bool){}; func refresh(){}; func interrupt(){}; func cancelRecording(){}; func shutdown(){}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Color Picker boundary fixture")}
}
struct AIRequestPrompt {}
// Host-only tests exercise unrelated lifecycle behavior without opening a camera.
@MainActor final class AirPaintController {
    var emit: (([String: Any]) -> Void)?
    var foreground: () -> Bool = { false }
    var requestingPermission = false
    func start(_ id:String) -> Bool { false }
    func finish(_ id: String) {}
    func stop(_ reason: String? = nil) {}
}

@MainActor final class LightingDesigner {
    func cancel() {}
    func handle(_ body:[String:Any],english:Bool,configuration:@escaping ()->AIConfiguration?,
                request:@escaping (AIConfiguration,AIRequestPrompt,[AIImageAttachment]) async throws -> String,
                reply:@escaping (Any?,String?)->Void) {reply(nil,nil)}
}
struct AIImageAttachment {}
struct ClipContent {}
struct ShelfFailure: Error {
 var issue: Error { NSError(domain:"DesktopShelfFixture",code:1) }
}
@MainActor final class DesktopTools {
    var english=false,interactive=false,shelfEnabled=false
    let reservedValues:[VoiceShortcutValue]=[]
    var settingsChanged: () -> Void = {}
    var allowed:()->Bool={false},peerBusy:()->Bool={false},allowsDrop:()->Bool={false},activityChanged:()->Void={}
    var conflict:(VoiceShortcutValue)->String?={_ in nil},configuration:()->AIConfiguration?={nil}
    var modelRequest:((AIConfiguration,AIRequestPrompt,[AIImageAttachment]) async throws -> String)?
    init(directory:URL){}
    func addClip(_ clip:ClipContent)throws{}
    func addCaptured(_ data:Data)throws{}
    func reserved(_ value:VoiceShortcutValue)->String?{nil}
    func setAdded(_ ids:Set<String>){}
    func setSessionAvailable(_ yes:Bool){}
    func shutdown(){}
    func refresh(){}
    func cancelRecording(){}
    func handle(_ body:[String:Any],reply:@escaping (Any?,String?)->Void){reply(nil,"Desktop tools boundary fixture")}
}
enum AssistFeature: String { case screen = "screen-awareness", history = "smart-clipboard" }
@MainActor final class AssistTools {
 var request:(AIConfiguration,AIRequestPrompt,[AIImageAttachment]) async throws -> String={_,_,_ in ""}
 var shelfAvailable:()->Bool={false}
 var addShelfClip:((ClipContent)throws->Void)?, addShelfCapture:((Data)throws->Void)?
 var english=false, busy=false
 var configuration: () -> AIConfiguration? = { nil }
 var translationLanguage: () -> String = { "English" }
 var allowed = { true }
 var conflict: (VoiceShortcutValue) -> String? = { _ in nil }
 var activityChanged = {}
 var reservedValues: [VoiceShortcutValue] { [] }
 func reserved(_ value: VoiceShortcutValue) -> String? { nil }
 init(directory: URL) {}
 func setSessionAvailable(_ value: Bool) {}
 func setAdded(_ added: Set<AssistFeature>) {}
 func refresh() {}
 func shutdown() {}
 func cancelRecording() {}
 func handle(_ body: [String:Any], reply: @escaping (Any?,String?) -> Void) { reply(nil,"Assist boundary fixture") }
}
enum SelectionCommandError: Error {
 case unavailable
 func message(_ english:Bool) -> String { "Command boundary fixture" }
}
@MainActor final class MySelectionCommands {
 let shortcut = FixtureCommandShortcut()
 var enabled = false, english = false, busy = false
 var session: NSObject? { nil }
 var reservedShortcut: VoiceShortcutValue? { nil }
 var reservedMessage: String { "My Commands" }
 var configuration: () -> AIConfiguration? = { nil }
 var canRecord: () -> Bool = { false }
 var changed: () -> Void = {}
 init(directory: URL) {}
 static func dragKey(_ value: VoiceShortcutValue) -> String? { nil }
 static func usesPasteShortcut(_ value: VoiceShortcutValue) -> Bool { false }
 func setAdded(_ added: Bool) {}
 func interrupt() {}
 func receiveServiceSelection(_ board: NSPasteboard) throws { throw SelectionCommandError.unavailable }
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void) { reply(nil,"Command boundary fixture") }
}
@MainActor final class ScreenReplay {
 let shortcut=FixtureCommandShortcut()
 var english=false,enabled=false,canSave=false,exporting=false
 var reservedShortcut:VoiceShortcutValue?
 var canRecordShortcut:()->Bool={false},stateChanged:()->Void={}
 var notify:(String)->Void={_ in}
 func setAdded(_ value:Bool){};func refresh(){};func interrupt(){};func save(){};func displaysChanged(){}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Replay boundary fixture")}
}
@MainActor final class ColorPickerNotice {func show(color:NSColor,hex:String,english:Bool){};func hide(){}}
final class VoiceHotkey {}
typealias LabCommandShortcut = FixtureCommandShortcut
@MainActor final class FixtureCommandShortcut {
 init(){}
 init(defaults:UserDefaults,monitor:VoiceHotkey,preference:String,defaultValue:VoiceShortcutValue?){}
 var pressed:()->Void={}
 func record(enabled:Bool,english:Bool,reply:@escaping(Any?,String?)->Void){reply(nil,nil)}
 func status(english:Bool)->[String:Any]{[:]}
 func clear(){}
 var isRecording=false;var value:VoiceShortcutValue?=VoiceShortcutValue()
 var conflict:(VoiceShortcutValue)->String?={_ in nil}
 var canTrigger:()->Bool={false};var recordingChanged:(Bool)->Void={_ in}
 func refresh(enabled:Bool){};func shutdown(){};func cancelRecording(){}
}
@MainActor final class LabVoiceControl {
 let shortcut=FixtureCommandShortcut();var enabled=false
 var reservedShortcut:VoiceShortcutValue? {enabled ? shortcut.value : nil}
 var presentShortcut:(String)->Void={_ in}
 var setInputShortcut:((VoiceShortcutValue)throws->String)?

 var configuration:()->AIConfiguration? = {nil}
 var mayStart:()->Bool = {false}
 var hasForegroundWindow:()->Bool = {false}
 var activityChanged:(Bool)->Void = {_ in}
 var english=false
 var capturing=false
 var authorizing=false
 init(hasKey:@escaping (String)->Bool,readKey:@escaping (String)throws->String) {}
 func cancel() {}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void) {reply(nil,"Command boundary fixture")}
}

// Host-only tests must never import the user's Dock or register system hotkeys.
@MainActor final class DockScenesFeature {
 var shortcutSaveIssue: (UInt32, NSEvent.ModifierFlags) -> String? = { _, _ in nil }
 weak var window: NSWindow?
 weak var web: WKWebView?
 var english = false
 var allowSwitch: () -> Bool = { false }
 func usesShortcut(keyCode:UInt32,flags:UInt64)->Bool{false}
 let isApplying = false
 let isRecording = false

 init(directory: URL, legacy: URL) {}
 func setAdded(_ added: Bool) {}
 func refreshIfOpen() {}
 func handle(_ body: [String: Any], reply: (Any?, String?) -> Void) {
  reply(nil, "Dock boundary fixture")
 }
}

// Unrelated host tests must not start ambient sensors. Production sampling and
// lifecycle are compiled separately by ambient-lighting-native.test.mjs.
final class AmbientLightMonitor {
 var onSample:(([String:Any])->Void)?
 private(set) var enabled=false
 func sync(enabled:Bool){self.enabled=enabled}
 func stop(){enabled=false}
}
enum AppLanguage {case zh,en}
@MainActor protocol SelectionFeature: AnyObject {
 var showSettings:(()->Void)? {get set}
 var requestRelaunch:(()->Bool)? {get set}
 var recordingChanged:((Bool)->Void)? {get set}
 var voiceActivityChanged:((Bool)->Void)? {get set}
 var fileDragActive:(()->Bool)? {get set}
 var shortcutSaveIssue:((InputBinding)->String?)? {get set}
 var commandModel:AIConfiguration? {get}
 var assistTranslationLanguage:String {get}
 var isBusy:Bool {get}
 var dragReservedTrigger:String? {get}
 var selectionReservedBinding:InputBinding? {get}
 func setFeatureAdded(_ added:Bool)
 func setExternalShortcutRecording(_ active:Bool)
 func updateLanguage(_ language:AppLanguage)
 func updateReservedKeys(_ codes:Set<UInt32>)
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void)
 func consumeLocal(_ event:NSEvent)->Bool
 func cancel()
 func cancelShortcutRecording()
 func refreshAuthorization()
 func shutdown()
}
@MainActor enum SelectionFeatureFactory {
 static func make(directory:URL,featureAdded:Bool=true)->any SelectionFeature {SelectionBoundaryFixture()}
}
@MainActor private final class SelectionBoundaryFixture:SelectionFeature {
 var commandModel:AIConfiguration? {nil}
 var assistTranslationLanguage:String {"English"}
 var dragReservedTrigger:String? {nil}
 var selectionReservedBinding:InputBinding? {nil}
 func setFeatureAdded(_ added:Bool) {}
 func setExternalShortcutRecording(_ active:Bool) {}
 var fileDragActive:(()->Bool)?
 var shortcutSaveIssue:((InputBinding)->String?)?
 var showSettings:(()->Void)?;var requestRelaunch:(()->Bool)?;var recordingChanged:((Bool)->Void)?;var voiceActivityChanged:((Bool)->Void)?;var isBusy=false
 func updateLanguage(_ language:AppLanguage){}
 func updateReservedKeys(_ codes:Set<UInt32>){}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Selection boundary fixture")}
 func consumeLocal(_ event:NSEvent)->Bool{false}
 func cancel(){};func cancelShortcutRecording(){};func refreshAuthorization(){};func shutdown(){}
}

// Typing audio is isolated from F-key/updater unit harnesses.
@MainActor final class TypingSoundController {
 init(directory:URL,featureAdded:Bool=true) {}
 func setFeatureAdded(_ added:Bool) {}
 func setPaused(_ source:String,active:Bool) {}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void) { reply(nil,"Typing boundary fixture") }
 func shutdown() {}
}

enum TypingDictationCompletion {
 static func confirmed(_ result:[String:Any]?) -> Bool { result?["released"] as? Bool == true && ["idle","finishing"].contains(result?["observedState"] as? String ?? "unknown") }
}

// File conversion is isolated from keyboard/updater harnesses. Production
// converters and drop callbacks are tested with generated file fixtures.
final class DragConvertController {
 var commandReservedTriggers:()->[String] = {[]}
 var activeTrigger:String? {nil}
 var selectionReservedTrigger:()->String?={nil}
 var reservedKeyCodes:()->Set<UInt32> = {[]}
 var busy=false; var isFileDragActive=false
 var canPresent:()->Bool = {true};var activityChanged:((Bool)->Void)?
 var suspended=false
 init(directory:URL,featureAdded:Bool=true) {}
 func setFeatureAdded(_ added:Bool) {}
 func updateLanguage(english:Bool) {}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Drag boundary fixture")}
 func suspend(){suspended=true};func resume(){suspended=false};func shutdown(){suspended=true}
}

// Voice and Pocket own separate isolated controller suites. These inert
// boundaries keep host/update tests away from user data and global input.
struct InputBinding {}
struct PocketSettings {}
struct VoiceSettings {}
struct FixtureVoiceStore {var settings=VoiceSettings()}
enum VoiceConflictPolicy {
 static func shortcut(_ settings:VoiceSettings)->VoiceShortcutValue{VoiceShortcutValue()}
 static func issue(_ value:VoiceShortcutValue,selection:InputBinding?,pocket:PocketSettings,reservedKeys:Set<UInt32>)->String?{nil}
 static func overlapsSelection(_ a:InputBinding,_ b:InputBinding)->Bool{false}
 static func binding(_ value:VoiceShortcutValue)->InputBinding{InputBinding()}
 static func issue(_ settings:VoiceSettings,selection:InputBinding?,pocket:PocketSettings,reservedKeys:Set<UInt32>)->String?{nil}
 static func binding(_ settings:VoiceSettings)->InputBinding{InputBinding()}
 static func mouseConflict(_ first:InputBinding,_ second:InputBinding)->Bool{false}
}
enum FixturePocketIssue: Equatable {case selection;func message(english:Bool)->String{"fixture conflict"}}
enum PocketConflictPolicy {static func conflict(settings:PocketSettings,selection:InputBinding?,reservedKeys:Set<UInt32>)->FixturePocketIssue?{nil}}
@MainActor class PocketHostWebView:WKWebView {weak var pocketController:PocketController?}
@MainActor final class PocketController {
 var isBusy=false,isInteracting=false;var settings=PocketSettings()
 var canRecordShortcut:()->Bool={true},canActivate:()->Bool={true},canAcceptDrop:()->Bool={true}
 var recordingChanged:((Bool)->Void)?,activityChanged:((Bool)->Void)?
 var conflictIssue:(PocketSettings)->String?={_ in nil}
 init(directory:URL,featureAdded:Bool=true){}
 func setFeatureAdded(_ added:Bool){};func updateLanguage(english:Bool){}
 func attach(web:WKWebView,window:NSWindow){};func suspend(){};func resume(){};func shutdown(){}
 func refreshAuthorization(){};func cancelShortcutRecording(){};func invalidatePage(){}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Pocket boundary fixture")}
}
@MainActor final class VoiceInputController {
 var phoneUsesAPI = false, phoneActive = false
 func beginPhone(useAPI:Bool,report:@escaping (String)->Void){ report("busy") }
 func finishPhone(pcm:Data){}
 func setCommandShortcut(_ value:VoiceShortcutValue)throws->String{"test"}
 var isBusy=false,busy=false,enabled=false;var store:FixtureVoiceStore?=FixtureVoiceStore()
 var canStart:()->Bool={true},canRecordShortcut:()->Bool={true}
 var operationIssue:()->String?={nil},conflictIssue:(VoiceSettings)->String?={_ in nil}
 var activityChanged:((Bool)->Void)?,recordingChanged:((Bool)->Void)?
 init(directory:URL,migrateFrom:URL?=nil,featureAdded:Bool=true){}
 func setFeatureAdded(_ added:Bool){};func updateLanguage(english:Bool){};func start(web:WKWebView){}
 func suspend(){};func resume(){};func shutdown(){};func cancel(){};func refreshAuthorization(){}
 func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Voice boundary fixture")}
}

struct AIError: Error {}
enum LabText {
    static func modelError(_ error: AIError, language: AppLanguage) -> String { error.localizedDescription }
}
enum SelectionLab {
    static func friendly(_ error: Error, language: AppLanguage) -> String { error.localizedDescription }
}

final class FixtureKeyBuddyGallery {
    var configuration: () -> AIConfiguration? = { nil }
    var request: (AIConfiguration, AIRequestPrompt, [AIImageAttachment]) async throws -> String = { _, _, _ in throw CancellationError() }
    var errorText: (Error, Bool) -> String = { error, _ in error.localizedDescription }
    func cancel(clearPhoto: Bool) {}
}

final class EggOne {
    var avoidFrame: () -> CGRect? = { nil }
    var onChange: (Bool) -> Void = {_ in}
    var canPlay: () -> Bool = { false }
    func setAdded(_ added: Bool) {}
    func setSessionAvailable(_ value: Bool) {}
    func shutdown() {}
    func command(_ body: [String:Any]) -> [String:Any] { [:] }
}

final class FixtureAnya {
    var onChange: (Bool) -> Void = {_ in}
    var occupiedFrame: CGRect? { nil }
}
final class KeyBuddy {
    let anya = FixtureAnya()
    var onChange: (Bool) -> Void = {_ in}
    var visibleFrame: CGRect? { nil }
    let gallery = FixtureKeyBuddyGallery()
    func setAdded(_ added: Bool) {}
    func setSessionAvailable(_ available: Bool) {}
    func shutdown() {}
    func handle(_ data: [String:Any], reply:(Any?,String?)->Void) {reply(nil,nil)}
}

// Keep the host-only lifecycle harness away from the user's Control Deck file and global input tap.
// The separate ControlDeckChecks target links the real actions, event tap, storage and model client.
struct DeckBinding { var voice=VoiceShortcutValue() }
struct FixtureDeckCard { var binding:DeckBinding? }
struct FixtureDeckConfig { var cards:[String:FixtureDeckCard]=[:] }
struct DeckFault:Error {static let unavailable=DeckFault("","");init(_ zh:String,_ en:String){}}
@MainActor final class ControlDeck {
    let keyLights=FixtureDeckLights()
    var english=false,added=false,active=false,busyInput=false
    var config=FixtureDeckConfig()
    var configuration:()->AIConfiguration?={nil}
    var request:((AIConfiguration,AIRequestPrompt,[AIImageAttachment]) async throws ->String)?
    var allowed:()->Bool={false},activity:()->Void={}
    var targetAllowed:(String)->Bool={_ in false},externalConflict:(DeckBinding)->String?={_ in nil}
    var commands:()->[[String:String]]={[]},labFeatures:()->[String]={[]},lightingOptions:()->[[String:String]]={[]}
    var navigate:(String)->Void={_ in},labIssue:(String,String)->String?={_,_ in nil},labStatus:()->[String:String]={[:]}
    var labRun:((String,String) async throws->String?)?
    init(directory:URL){}
    func t(_ zh:String,_ en:String)->String {english ? en:zh}
    func setAdded(_ value:Bool){};func setSession(_ value:Bool){};func refreshConflicts(){}
    func cancelInteraction(){};func stop(){};func reserved(_ value:VoiceShortcutValue)->String?{nil}
    func handle(_ body:[String:Any],reply:@escaping(Any?,String?)->Void){reply(nil,"Control Deck boundary fixture")}
}
enum AssistBinding {case screen,history}
extension AssistTools {
    var activeFeature:AssistFeature? {nil}
    func enabled(_ f:AssistFeature)->Bool{false}
    func canTrigger(_ b:AssistBinding)->Bool{false}
    func trigger(_ b:AssistBinding){}
}
struct FixtureShelf {struct Board{let items:[Int]=[]};let active=Board()}
extension DesktopTools {var store:FixtureShelf?{nil};func run(_ name:String){}}
extension LabColorPicker {func pick()->Bool{false}}
extension MySelectionCommands {
    var deckCommandChoices:[[String:String]]{[]}
    func openFromDeck(_ action:String,argument:String,translation:String)throws{throw DeckFault.unavailable}
}
extension VoiceInputController { var phase:String{""};var message:String{""};var availabilityIssue:String?{nil};func toggle(preview:Bool){} }
extension VoiceL10n {static func text(_ s:String,english:Bool)->String{s}}

@MainActor final class FixtureDeckLights {
    var deliver:([String:Any])->Void={_ in}
    func reset(){}
    func sync(deck:ControlDeck,device:[String:Any],mode:String,tasks:[[String:Any]]?){}
}

extension SelectionFeature {
    var deckCaptureIssue:String?{"test fixture"}
    func captureFromDeck()throws{throw DeckFault.unavailable}
}

// Host-only lifecycle checks must not attach to the developer's input devices.
final class LightingFunctionRow {
    static let jisPositions = [Int: String]()
    static let isoPositions = [Int: String]()
    let isoEnabled = false
    static let calculatorPosition = 0x0c0192
    let isRunning = false
    let lastPressUptime: TimeInterval? = nil
    let lastKeyboardAlias: Int? = nil
    let lastPressShared = false
    let lastPressFactorySearch: (command: TimeInterval, space: TimeInterval)? = nil
    let factorySearchEnabled = false
    @discardableResult func start(keyMap: [String: Any]? = nil, factorySearch: Bool = false, pressed: @escaping (Int) -> Void) -> Bool { false }
    func useKeyMap(_ map: [String: Any]?) {}
    func stop() {}
}

// Host lifecycle tests must never expose a listener or move the real cursor.
// qa/trackpad/Receiver.swift exercises the full implementation independently.
final class PadCertificateStore { init(directory:URL) {} }
@MainActor final class PhoneTrackpad {
    var certificates: PadCertificateStore?
    var voiceUsesAPI: () -> Bool = { false }
    var beginVoice: ((Bool, @escaping (String) -> Void) -> Void)?
    var finishVoice: ((Data) -> Void)?
    var cancelVoice: (() -> Void)?
    var sessionAvailable: () -> Bool = {false}
    var changed: (() -> Void)?
    var running = false
    func command(_ body:[String:Any]) -> [String:Any] { ["phase":"off"] }
    func stop(_ reason:String = "") { running=false }
}
