import AppKit
import ApplicationServices
import QuartzCore

// No screenshots, other app titles or user-window actions. Only our three test bundles are allowed.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args=Array(CommandLine.arguments.dropFirst())
let mode=args.first ?? "replay", scenario=args.dropFirst().first ?? "center"
let physical=mode=="full" || mode=="real" || mode=="native"
let full=mode=="full" || mode=="native"
let mainDelegate:AppDelegate? = full ? MainActor.assumeIsolated {AppDelegate()} : nil
if let mainDelegate {
    // Volatile per-process options: keep this user's installation, preferences and other windows untouched.
    var opts=UserDefaults.standard.volatileDomain(forName:UserDefaults.argumentDomain)
    opts["keepWindowsClearOfDock"]=false;opts["hidePermissionsAssistant"]=true;opts["includePrimaryScreen"]=false
    UserDefaults.standard.setVolatileDomain(opts,forName:UserDefaults.argumentDomain)
    app.delegate=mainDelegate
}
app.finishLaunching()
let count=Int(args.dropFirst(2).first ?? "1") ?? 1
let screenIndex=Int(args.dropFirst(3).first ?? "0") ?? -1
var restoreIfOwned:(()->Void)?
func block(_ why:String) -> Never { restoreIfOwned?(); fputs("BLOCKED "+why+"\n",stderr);exit(2) }
guard physical || mode=="replay", (1...20).contains(count), NSScreen.screens.indices.contains(screenIndex),
      AXIsProcessTrusted() else {block("arguments / screen / existing AX access")}
let screen=NSScreen.screens[screenIndex]
let names=["A","B","C"]
func id(_ tag:String)->String { "org.local.dockecho.mismatch."+tag }
func tag(_ bid:String?)->String {names.first {bid==id($0)} ?? "?"}
func alias(_ display:String?)->String {names.first {display=="DMEcho"+$0 || display=="DMEcho"+$0+"-test"} ?? "?"}
let fixtures=names.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier:id($0)).first }
guard fixtures.count==3 else {block("three test apps required")}
let dir=URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
for f in fixtures {
    guard let u=f.bundleURL, u.deletingLastPathComponent().standardizedFileURL==dir else {block("fixture path differs")}
    guard WindowList.windows(of:f).count==1 else {block("fixture window not available")}
}
var fixtureItems=zip(names,fixtures).map { DockItem(id:id($0.0),url:$0.1.bundleURL!,name:"DMEcho"+$0.0,isRunning:true,kind:.app) }
if scenario=="dividers", mode=="replay" {
    let gaps=[("sep", DockItem.Kind.separator),("space", .spacer)].map {
        DockItem(id:id($0.0),url:fixtures[0].bundleURL!,name:"",isRunning:false,kind:$0.1)
    }
    fixtureItems.insert(contentsOf:gaps,at:1)
}
var cfg=DockSettings.load()
guard cfg.orientation == .bottom || mode=="replay" else {block("physical checks require bottom Dock")}
if mode=="replay", let raw=ProcessInfo.processInfo.environment["DE_TEST_ORIENTATION"] {
    guard let setting=DockOrientation(rawValue:raw) else { block("invalid test orientation") }
    cfg.orientation=setting
}
if !full, let size=ProcessInfo.processInfo.environment["DE_TEST_LARGE"].flatMap(Double.init) {cfg.magnification=true;cfg.largeSize=size}
if !full, ProcessInfo.processInfo.environment["DE_TEST_MAG"]=="off" { cfg.magnification=false }
var virtual=NSPoint.zero,expectedPhysical:CGPoint?
let saved=CGEvent(source:nil)?.location ?? .zero
let ctrl: PreviewController
if let d=mainDelegate {
    // Command-line AppKit hosts are not necessarily sent didFinish by finishLaunching().
    // Start the unmodified production delegate once if its controller has not been installed.
    guard let initialized = Mirror(reflecting:d).children.first(where:{$0.label=="commandsStarted"})?.value as? Bool
    else { block("unknown delegate lifecycle") }
    if !initialized { MainActor.assumeIsolated {d.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))} }
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.25))
    // Lazy storage need not be named "previews". Never create a second foreground controller.
    guard let live = Mirror(reflecting:d).children.compactMap({ $0.value as? PreviewController }).first
    else { block("production preview controller unavailable") }
    ctrl = live
} else {
    ctrl = PreviewController(mouseLocation:{ physical ? NSEvent.mouseLocation : virtual })
}
let actualCopy=app.windows.compactMap{$0 as? DockWindow}.first{ $0.displayID==ScreenGeometry.displayID(screen) && $0.isVisible }
if mode=="full", actualCopy==nil { block("no production copy on chosen screen; copyCount="+String(app.windows.filter{$0 is DockWindow}.count)+" panelCount="+String(app.windows.filter{$0 is PreviewPanel}.count)) }
let copy=actualCopy ?? DockWindow()
let originTime=ProcessInfo.processInfo.systemUptime
var tokens=[String](), input="-", anchors=[String:NSRect]()
func event(_ s:String){input=s; tokens.append(s)}
func hook(_ prefix:String,_ original:((DockHover)->Void)?)->(DockHover)->Void { { h in
    switch h {
    case .app(let t): let selected=tag(t.bundleID); if selected != "?" {anchors[selected]=t.anchor};event(prefix+selected);if selected=="?" {original?(.other);return}
    case .away:event(prefix+"away")
    case .other, .folder:event(prefix+"other")
    }
    original?(h)
} }
if full {
    if actualCopy != nil { let old=copy.onHover; copy.onHover=hook("copy:",old) }
    if let d=mainDelegate, let watcher=Mirror(reflecting:d).children.first(where:{$0.label=="realDock"})?.value as? RealDockWatcher {
        let old=watcher.onHover;watcher.onHover=hook("native:",old)
    }
} else {
    copy.onHover=hook(""){ ctrl.hover($0) }
    copy.update(items:fixtureItems,settings:cfg,on:screen)
}
guard let root=copy.contentView as? DockRootView else { block("no copy view") }
let stopEvents:[CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
func activityCounts() -> [UInt32] {
    stopEvents.map { CGEventSource.counterForEventType(.combinedSessionState,eventType:$0) }
}
let initialActivity=activityCounts()
if physical {
    guard CGPreflightPostEventAccess() else {block("no mouse event access")}
    guard (stopEvents + [.mouseMoved]).allSatisfy({
        CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0) >= 8
    }) else {block("desktop recently active; no system pointer movement")}
} else { copy.ignoresMouseEvents=true }
if mode=="real" {
    // Same production view and tracking on a real display. Move only our own test shelf
    // sideways so the user's installed copy does not sit on top of these fixtures.
    copy.setFrameOrigin(NSPoint(x:screen.frame.minX+16,y:copy.frame.minY))
}
if mode != "native" { copy.orderFrontRegardless() }
root.layoutSubtreeIfNeeded()
guard let panel=app.windows.compactMap({$0 as? PreviewPanel}).first else { block("no production panel") }
let items = full ? root.icons.items : fixtureItems
let m=full && mode != "native" ? root.icons.metrics : DockMetrics(settings:cfg)
let cells=m.baseLayout(items)
// Native AX sampling never prints unrelated titles.
func dockAXList()->AXUIElement? {
    guard let d=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else{return nil}
    return AX.children(AXUIElementCreateApplication(d.processIdentifier)).first{AX.string($0,kAXRoleAttribute)==kAXListRole}
}
func itemTag(_ item:AXUIElement)->String {tag(AX.url(item).flatMap{Bundle(url:$0)?.bundleIdentifier})}
func nativeRect(_ t:String)->CGRect? {
    guard let l=dockAXList(),let item=AX.children(l).first(where:{itemTag($0)==t}),let r=AX.frame(item) else{return nil}
    return ScreenGeometry.cocoa(fromQuartz:r)
}
func nativeSelection()->String {
    guard let l=dockAXList(),let list=AX.attribute(l,kAXSelectedChildrenAttribute) as? [AXUIElement],let v=list.first else{return "-"}
    return itemTag(v)
}
var localTypes=[String]()
let monitor=NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.mouseEntered,.mouseExited]) { e in
    let type=e.type == .mouseMoved ? "m":e.type == .mouseEntered ? "in":"out"
    let recipient=e.windowNumber == copy.windowNumber ? "copy":e.windowNumber==panel.windowNumber ? "panel":"else"
    let v=recipient+"."+type;if localTypes.last != v {localTypes.append(v)};return e
}
func targetPoint(_ t:String,_ band:String)->NSPoint {
    if mode=="native" {
        guard let r=nativeRect(t), r.intersects(screen.frame) else { block("real Dock fixture absent on requested screen") }
        return NSPoint(x:r.midX, y: band=="off" ? r.maxY+290 : band=="strip" ? r.maxY-2 : r.midY)
    }
    guard let i=items.firstIndex(where:{$0.id==id(t)}) else {block("fixture not in visible copy")}
    let along=cells.centers[i]-cells.total/2
    let y:CGFloat
    switch band {
    case "strip": y=ProcessInfo.processInfo.environment["DE_TEST_Y"].flatMap(Double.init) ?? (m.iconEdge+m.base*m.maxScale+m.shelfThickness)/2
    case "overhang": y=m.iconEdge+m.base*m.maxScale*0.82
    case "off": y=m.shelfThickness+m.overhang+280
    case "painted": y=m.iconEdge+m.base*0.92
    default: y=m.iconEdge+m.base/2
    }
    let f=copy.frame
    switch m.orientation {
    case .bottom: return NSPoint(x:f.midX+along, y:f.minY+y)
    case .left: return NSPoint(x:f.minX+y, y:f.midY-along)
    case .right: return NSPoint(x:f.maxX-y, y:f.midY-along)
    }
}
func asQuartz(_ p:NSPoint)->CGPoint {
    ScreenGeometry.quartz(fromCocoa:NSRect(origin:p,size:.zero)).origin
}
func held()->Bool {
    guard activityCounts()==initialActivity else {return false}
    guard let p=expectedPhysical else {return true}
    guard let now=CGEvent(source:nil)?.location else {return false}
    return hypot(p.x-now.x,p.y-now.y)<3
}
func stopMovement() -> Never {restoreIfOwned=nil;block("physical pointer displaced; no more commands or restore")}
func pump(_ sec:Double) {
    let end=ProcessInfo.processInfo.systemUptime+sec
    repeat {
        while let e=app.nextEvent(matching:.any,until:.distantPast,inMode:.default,dequeue:true){app.sendEvent(e)}
        app.updateWindows()
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.0015))
    } while ProcessInfo.processInfo.systemUptime < end
    if physical, !held() {stopMovement()}
}
func move(_ p:NSPoint) {
    virtual=p
    if physical {
        guard held() else {stopMovement()}
        let q=asQuartz(p), before=CGEvent(source:nil)?.location ?? .zero
        guard let e=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:q,mouseButton:.left) else {block("mouse event creation")}
        e.post(tap:.cghidEventTap); expectedPhysical=q
        let deadline=ProcessInfo.processInfo.systemUptime+0.10
        while !held() {
            let actual=CGEvent(source:nil)?.location ?? .zero
            if hypot(before.x-actual.x,before.y-actual.y)>3 || ProcessInfo.processInfo.systemUptime>deadline { stopMovement() }
            usleep(500)
        }
    } else {
        let local=copy.convertPoint(fromScreen:p)
        guard let e=NSEvent.mouseEvent(with:.mouseMoved,location:local,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:copy.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0) else {block("view event creation")}
        root.icons.mouseMoved(with:e)
    }
}
restoreIfOwned = {
    guard physical,expectedPhysical != nil,held() else {return}
    CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:saved,mouseButton:.left)?.post(tap:.cghidEventTap)
}
func trace(_ origin:NSPoint,_ dest:NSPoint,_ steps:Int,_ interval:Double) {
    for i in 1...steps {
        let f=Double(i)/Double(steps)
        move(NSPoint(x:origin.x+(dest.x-origin.x)*f,y:origin.y+(dest.y-origin.y)*f));pump(interval)
    }
}
func finishAt(_ dest:NSPoint) {
    // Small horizontal motion within one slot is closer to a physical glide than a single teleport.
    for dx in [-1.5,1.0,-0.5,0] { move(NSPoint(x:dest.x+dx,y:dest.y));pump(0.012) }
}
let tick=Timer(timeInterval:0.05,repeats:true){_ in if mode=="real" {copy.pointerTick(mouse:NSEvent.mouseLocation)}}
if mode=="real"{RunLoop.main.add(tick,forMode:.common)}
func tip(_ layer:CALayer?) -> String {
    guard let l=layer, l.opacity>0.01 else {return "-"}
    if let t=l as? CATextLayer {return alias(t.string as? String)}
    for c in l.sublayers ?? [] {let s=tip(c); if s != "-" {return s}}
    return "-"
}
func owner(_ w:WindowInfo)->String {
    var p:pid_t=0
    let ax=AXUIElementGetPid(w.element,&p)
    guard ax == .success, w.pid==p, w.windowID != 0,
          let d=(CGWindowListCopyWindowInfo(.optionIncludingWindow,w.windowID) as? [[String:Any]])?.first,
          (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==p,
          let f=fixtures.first(where:{$0.processIdentifier==p}) else { return "?" }
    return tag(f.bundleIdentifier)
}
func color(_ tile:PreviewTileView)->String {
    guard let thumb = tile.subviews.compactMap({ $0 as? NSImageView }).first,
          thumb.bounds.height > PreviewPanelConstants.fallbackSide,
          let cg = thumb.image?.cgImage(forProposedRect:nil, context:nil, hints:nil) else {return "-"}
    var bytes=[UInt8](repeating:0,count:4)
    guard let ctx=CGContext(data:&bytes,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
          let crop=cg.cropping(to:CGRect(x:cg.width/2,y:cg.height/2,width:1,height:1)) else {return "?"}
    ctx.draw(crop,in:CGRect(x:0,y:0,width:1,height:1))
    let a=Array(bytes[0..<3]); guard let v=a.max(), let i=a.firstIndex(of:v), v>120, Int(a.sorted()[1])+15 < Int(v) else {return "?"}
    return names[i]
}
struct PanelState {
    let label:String, header:String, title:String, owner:String, image:String
    var desc:String {"tip="+label+" header="+header+" title="+title+" owner="+owner+" image="+image}
}
func readPanel()->PanelState{
    let t=mode=="native" ? nativeSelection() : tip(root.icons.layer)
    guard panel.isVisible else {return PanelState(label:t,header:"-",title:"-",owner:"-",image:"-")}
    let tiles=panel.diagnosticTiles
    guard tiles.count==1 else {block("unexpected count")}
    let header=alias(panel.content.subviews.compactMap{$0 as? NSTextField}.first?.stringValue)
    let title=alias(tiles[0].subviews.compactMap{$0 as? NSTextField}.first?.stringValue)
    return PanelState(label:t,header:header,title:title,owner:owner(tiles[0].info),image:color(tiles[0]))
}
var mismatch=0,missing=0,badInput=0,matched=0,missingImage=0
func check(_ t:String,_ when:String){
    let s=readPanel()
    var result:String
    if s.label != t || (s.header != "-" && [s.header,s.title,s.owner].contains("?")) {result="unscorable";badInput+=1}
    else if s.header=="-" {result="missing";missing+=1}
    else if s.header != t || s.title != t || s.owner != t || (names.contains(s.image) && s.image != t) {result="mismatch";mismatch+=1}
    else {result="match";matched+=1}
    if s.image=="-" || s.image=="?" {missingImage+=1}
    let hit=NSWindow.windowNumber(at:NSEvent.mouseLocation,belowWindowWithWindowNumber:0)
    let livePoint=physical ? NSEvent.mouseLocation:virtual
    let retention=anchors[s.header].map{panel.frame.union($0).insetBy(dx:-6,dy:-6).contains(livePoint) ? "yes":"no"} ?? "-"
    let inside=panel.isVisible && panel.frame.contains(livePoint)
    let sink = hit==copy.windowNumber ? "copy":hit==panel.windowNumber ? "panel":"other"
    print("\(when) retention=\(retention) insidePanel=\(inside) top=\(sink) local=\(localTypes.joined(separator:",")) slot=\(t) \(s.desc) lastHover=\(input) events=\(tokens.joined(separator:">")) result=\(result)")
    tokens.removeAll();localTypes.removeAll()
}
print("mode=\(mode) scenario=\(scenario) N=\(count) screen=\(screenIndex) scale=\(screen.backingScaleFactor) orientation=\(m.orientation) base=\(m.base) maxScale=\(m.maxScale) shelfTop=\(m.shelfThickness) paintedTopMax=\(m.iconEdge+m.base*m.maxScale)")
func finish() -> Never {
    restoreIfOwned?()
    tick.invalidate();ctrl.hideNow();copy.orderOut(nil)
    print("total=\(matched+mismatch+missing+badInput) match=\(matched) mismatch=\(mismatch) missing=\(missing) unscorable=\(badInput) imageNotScored=\(missingImage)")
    if mismatch>0 || missing>0 {exit(1)}
    let strict=ProcessInfo.processInfo.environment["DE_TEST_FULL_PIXELS"]=="1"
    exit(badInput>0 || (strict && missingImage>0) ? 2:0)
}
// Use the same AppKit main loop as the product. Schedule the system-pointer inputs
// between callbacks: never pump events manually or send a mouseMoved to the view.
if mode=="real", scenario=="liveStrip" {
    var steps=[(delay:Double,action:()->Void)]()
    func add(_ delay:Double, _ action:@escaping ()->Void) { steps.append((delay,action)) }
    for k in 1...count {
        let a=names[(k-1)%3], b=names[k%3]
        let start=targetPoint(a,"center"), end=targetPoint(b,"strip")
        add(0) {move(targetPoint(a,"off"))}
        add(0.36) {move(start)}
        add(0.65) {
            let s=readPanel()
            guard s.label==a, s.header==a, s.owner==a else {block("real run-loop initial panel not verified: "+s.desc)}
            tokens.removeAll()
        }
        for i in 1...8 {
            let f=Double(i)/8
            let p=NSPoint(x:start.x+(end.x-start.x)*f,y:start.y+(end.y-start.y)*f)
            add(0.012) {move(p)}
        }
        add(0.65) {check(b,"trial=\(k) NSApp.run sweep8+dwell650")}
    }
    func next(_ i:Int) {
        if i==steps.count {finish()}
        DispatchQueue.main.asyncAfter(deadline:.now()+steps[i].delay) {
            guard held() else {stopMovement()}
            steps[i].action()
            next(i+1)
        }
    }
    next(0);app.run();block("event loop returned before verification")
}
// A real click outside DockEcho intentionally cancels any pending preview. During
// controller replay on a shared desktop, keep those interruptions separate from
// an actual missing preview after an uninterrupted hover. Never move the mouse.
if mode=="replay", scenario=="quietStrip" {
    func clickCounts()->[UInt32] {
        [CGEventType.leftMouseDown, .rightMouseDown].map {
            CGEventSource.counterForEventType(.combinedSessionState,eventType:$0)
        }
    }
    var verified=0, interrupted=0
    for _ in 0..<(count*6) {
        let a=names[verified%3], b=names[(verified+1)%3], before=clickCounts()
        ctrl.hideNow();root.icons.endHover()
        move(targetPoint(a,"center"));pump(0.65)
        let start=readPanel()
        if clickCounts() != before {interrupted+=1;continue}
        guard start.label==a, start.header==a, start.owner==a else {
            block("click-free starting panel not verified: "+start.desc)
        }
        move(targetPoint(b,"strip"));pump(0.65)
        if clickCounts() != before {interrupted+=1;continue}
        check(b,"uninterrupted upper edge")
        if mismatch+missing+badInput+missingImage>0 {break}
        verified+=1
        if verified==count {break}
    }
    print("uninterrupted upper edge completed=\(verified)/\(count) externally interrupted=\(interrupted)")
    if mismatch+missing+badInput+missingImage==0 && verified<count {block("not enough uninterrupted input")}
    finish()
}
// Establish an A panel at the normal center before every test.
for k in 1...count {
    let a=names[(k-1)%3], b=names[k%3], c=names[(k+1)%3]
    if mode=="replay" {ctrl.hideNow(); root.icons.endHover()} else {move(targetPoint(a,"off"));pump(0.36)}
    move(targetPoint(a,"center"));pump(0.65)
    if scenario=="coldstrip" {ctrl.hideNow();move(targetPoint(b,"strip"));pump(0.65);check(b,"trial=\(k) no-prior-panel");continue}
    let start=readPanel()
    guard start.label==a, start.header==a, start.owner==a else {block("starting panel not verified: "+start.desc+" hover="+input+" events="+tokens.joined(separator:">")+" local="+localTypes.joined(separator:","))}
    tokens.removeAll()
    let switchBand=ProcessInfo.processInfo.environment["DE_TEST_BAND"] ?? "center"
    switch scenario {
    case "sweepStrip","sweepCenter":
        let band=scenario=="sweepStrip" ? "strip":"center", entry=targetPoint(a,"center"), bend=targetPoint(a,band), end=targetPoint(b,band)
        if band=="strip" {trace(entry,bend,4,0.009)}
        trace(bend,end,8,0.009);finishAt(end);pump(0.65);check(b,"trial=\(k) sweep8x9+dwell650")
    case "overhang":
        guard m.iconEdge+m.base*m.maxScale*0.82 > m.shelfThickness else {block("needs magnified overhang")}
        move(targetPoint(b,"center"));pump(0.012)
        move(targetPoint(b,"overhang"));pump(0.65);check(b,"trial=\(k) same-slot-outside-shelf")
    case "dividers":
        for gap in ["sep","space"] {
            move(targetPoint(a,"center"));pump(0.65)
            let pt=targetPoint(gap,"strip")
            move(pt);pump(0.40)
            let s=readPanel()
            let e=NSEvent.mouseEvent(with:.rightMouseDown,location:copy.convertPoint(fromScreen:pt),modifierFlags:[],
                                     timestamp:0,windowNumber:copy.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0)!
            let empty=s.label=="-" && input=="away" && root.icons.menu(for:e)==nil && (s.header=="-" || s.header==a)
            print("gap=\(gap) tip=\(s.label) lastHover=\(input) header=\(s.header) noTileOrMenu=\(empty)")
            if empty {matched+=1} else {mismatch+=1}
        }
    case "clickbounds":
        guard mode=="replay", let target=fixtures.first(where:{tag($0.bundleIdentifier)==b}) else {block("test app required")}
        let previous=NSWorkspace.shared.frontmostApplication
        func clickIcon(_ pt:NSPoint) {
            move(pt)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let e=NSEvent.mouseEvent(with:type,location:copy.convertPoint(fromScreen:pt),modifierFlags:[],
                                          timestamp:0,windowNumber:copy.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0)!
                if type == .leftMouseDown {root.icons.mouseDown(with:e)} else {root.icons.mouseUp(with:e)}
            }
        }
        _=target.hide();pump(0.25)
        guard target.isHidden else {block("fixture did not enter the hidden control state")}
        clickIcon(targetPoint(b,"strip"));pump(0.30)
        let stayedHidden=target.isHidden
        clickIcon(targetPoint(b,"center"));pump(0.50)
        let activated = !target.isHidden && NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier
        print("fixture=\(b) stripLeftClickRemainedHidden=\(stayedHidden) centerLeftClickActivated=\(activated)")
        for ok in [stayedHidden,activated] {if ok {matched+=1} else {mismatch+=1}}
        if activated {previous?.activate(options:[])}
    case "strip","center","painted":
        let dwell=ProcessInfo.processInfo.environment["DE_TEST_HOLD"].flatMap(Double.init) ?? 0.65;move(targetPoint(b,scenario));pump(dwell);check(b,"trial=\(k) dwellMs="+String(Int(dwell*1000)))
    case "return":
        move(targetPoint(c,switchBand));pump(0.018);move(targetPoint(a,"off"));pump(0.025);move(targetPoint(b,switchBand));if physical {finishAt(targetPoint(b,switchBand))};pump(0.66);check(b,"trial=\(k) leave25-return")
    case "switch":
        for target in [b,c,a,b] {move(targetPoint(target,switchBand));pump(0.018)}
        if physical {finishAt(targetPoint(b,switchBand))};pump(0.65);check(b,"trial=\(k) rapid18x4")
    case "brief":
        move(targetPoint(b,"center")); pump(0.010);check(b,"trial=\(k) early10");pump(0.65);check(b,"trial=\(k) settled")
    default: block("invalid scenario")
    }
}
finish()
