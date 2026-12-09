import AppKit
import ApplicationServices

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args = Array(CommandLine.arguments.dropFirst())
let mode = args.first ?? ""
func die(_ message:String) -> Never {fputs(message+"\n",stderr);exit(2)}
func loop(_ seconds:Double) { let until=Date(timeIntervalSinceNow:seconds); while Date()<until {RunLoop.current.run(until:min(until,Date(timeIntervalSinceNow:0.01))) } }
func alias(_ id:String) -> String { ["A","B"].first { id == "org.local.dockecho.diagnostic."+$0 } ?? "other" }
func roundTrip(_ r:CGRect,_ other:CGRect)->Bool { abs(r.minX-other.minX)<0.1 && abs(r.minY-other.minY)<0.1 && abs(r.width-other.width)<0.1 && abs(r.height-other.height)<0.1 }
if mode=="layout" {
    let cfg=DockSettings.load()
    let items=DockModel.items(settings:cfg)
    for (i,s) in NSScreen.screens.enumerated(){
        let m=DockMetrics(settings:DockMetrics.fitted(cfg,items:items,available:s.frame.width))
        let cells=m.baseLayout(items)
        for (j,it) in items.enumerated() where ["A","B"].contains(alias(it.id)) {
            let anchor=NSRect(x:s.frame.midX-cells.total/2+cells.centers[j]-m.base/2,y:s.frame.minY+4+m.iconEdge,width:m.base,height:m.base)
            let q=ScreenGeometry.quartz(fromCocoa:anchor)
            print("screen=\(i) app=\(alias(it.id)) center=\(q.midX),\(q.midY) rect=\(q) roundTrip=\(roundTrip(anchor,ScreenGeometry.cocoa(fromQuartz:q)))")
        }
    };exit(0)
}
if mode=="capture" {
    let watcher=RealDockWatcher()
    watcher.onHover={ hover in
        let t=ProcessInfo.processInfo.systemUptime
        let p=CGEvent(source:nil)?.location ?? .zero
        switch hover {
        case .app(let h):
            let name=alias(h.bundleID)
            if name=="other"{print("\(t) other");break}
            let q=ScreenGeometry.quartz(fromCocoa:h.anchor)
            let idx=NSScreen.screens.firstIndex(of:h.screen) ?? -1
            let sameScreen=ScreenGeometry.screen(for:ScreenGeometry.cocoa(fromQuartz:q)) == h.screen
            print("\(t) \(name) \(idx) \(q.minX) \(q.minY) \(q.width) \(q.height) \(p.x) \(p.y) \(q.contains(p)) \(sameScreen)")
        case .away: print("\(t) away")
        case .other: print("\(t) other")
        }
        fflush(stdout)
    }
    watcher.start(trackingBounds: false); print("ready");fflush(stdout);loop(Double(args.dropFirst().first ?? "5") ?? 5);exit(0)
}
func owner(of panel: PreviewPanel) -> String {
    guard panel.isVisible else { return "-" }
    let header = panel.content.subviews.compactMap { $0 as? NSTextField }.first?.stringValue
    return ["A","B"].first { header == "DEProbe" + $0 } ?? "?"
}

if mode=="replay", args.count>=2 {
    // Keep the recorded anchor AND pointer. A late B notification outside the icon
    // is not equivalent to a pointer that has actually stopped on B.
    let data = try String(contentsOfFile:args[1],encoding:.utf8)
    var recorded = [(name: String, target: HoverTarget, point: NSPoint)]()
    for row in data.components(separatedBy:.newlines) {
        let c = row.split(separator:" ").map(String.init)
        guard c.count>=10, ["A","B"].contains(c[1]), let i=Int(c[2]), NSScreen.screens.indices.contains(i),
              let x=Double(c[3]), let y=Double(c[4]), let w=Double(c[5]), let h=Double(c[6]),
              let px=Double(c[7]), let py=Double(c[8]) else {continue}
        let rect = ScreenGeometry.cocoa(fromQuartz:CGRect(x:x,y:y,width:w,height:h))
        let point = ScreenGeometry.cocoa(fromQuartz:CGRect(x:px,y:py,width:0,height:0)).origin
        recorded.append((c[1], HoverTarget(bundleID:"org.local.dockecho.diagnostic."+c[1],
                                            anchor:rect,screen:NSScreen.screens[i],orientation:.bottom),point))
    }
    guard let a=recorded.first, a.name=="A", recorded.dropFirst().contains(where:{$0.name=="B"}) else {die("trace has no A→B")}
    var point=a.point
    let controller=PreviewController(mouseLocation:{point})
    controller.hover(.app(a.target)); loop(0.42)
    guard let panel=app.windows.compactMap({$0 as? PreviewPanel}).first, owner(of:panel)=="A" else {die("no initial A panel")}
    let original=panel.frame, drop=args.dropFirst(2).first=="dropB"
    var owners=[owner(of:panel)]
    for (i,sample) in recorded.dropFirst().enumerated() {
        point=sample.point
        controller.hover(drop ? .away : .app(sample.target))
        owners.append(owner(of:panel)); loop(0.04); owners.append(owner(of:panel))
        if i==0, args.dropFirst(2).first=="creep" {
            for _ in 0..<8 {
                point.y += 0.125
                loop(0.04); owners.append(owner(of:panel))
            }
        }
    }
    point=CGPoint(x:original.maxX-122,y:original.midY-10)
    controller.hover(.away); loop(0.4); owners.append(owner(of:panel))
    print("worktree recorded hover samples=\(owners.joined(separator:">")) finalWidth=\(panel.frame.width) dropB=\(drop)")
    controller.hideNow(); exit(owners.allSatisfy{$0=="A"} ? 0 : 1)
}
// Replays the copy Dock's real AppKit view into the production controller. This
// does not move the system pointer and never claims a physical second display.
if mode=="copy", args.count>=3, let si=Int(args[1]), NSScreen.screens.indices.contains(si) {
    let screen=NSScreen.screens[si],goal=args[2]
    let cfg=DockSettings.load();guard cfg.orientation == .bottom else {die("expected bottom Dock")}
    let items = ["A","B"].compactMap { tag -> DockItem? in
        let id="org.local.dockecho.diagnostic."+tag
        guard let a=NSRunningApplication.runningApplications(withBundleIdentifier:id).first, let url=a.bundleURL else {return nil}
        return DockItem(id:id,url:url,name:"DEProbe"+tag,isRunning:true,kind:.app)
    }
    guard items.count==2 else {die("no fixture")}
    let m=DockMetrics(settings:DockMetrics.fitted(cfg,items:items,available:screen.frame.width))
    let cells=m.baseLayout(items), window=DockWindow()
    var pointer = NSPoint.zero
    let controller=PreviewController(mouseLocation:{pointer})
    var transitions=[String](); let zero=ProcessInfo.processInfo.systemUptime
    window.onHover={h in
        let value:String
        switch h {case .app(let t):value=alias(t.bundleID);case .away:value="away";case .other:value="other"}
        controller.hover(h)
        if transitions.last != value {transitions.append(value); print(String(format:"t=%.1f input=%@",(ProcessInfo.processInfo.systemUptime-zero)*1000,value))}
    }
    window.update(items:items,settings:cfg,on:screen)
    guard let root=window.contentView as? DockRootView else {die("no copy view")}
    root.layoutSubtreeIfNeeded()
    let base=CGPoint(x:screen.frame.midX-cells.total/2+cells.centers[0], y:screen.frame.minY+4+m.iconEdge+m.base/2)
    let p=CGPoint(x:base.x+m.base/4,y:base.y)
    let b=CGPoint(x:base.x+cells.centers[1]-cells.centers[0],y:base.y)
    func feed(_ loc:CGPoint) {
        pointer=loc
        let at=window.convertPoint(fromScreen:loc)
        guard let e=NSEvent.mouseEvent(with:.mouseMoved,location:at,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0) else {die("no event")}
        root.icons.mouseMoved(with:e)
    }
    feed(p);loop(0.10)
    guard let panel=app.windows.compactMap({$0 as? PreviewPanel}).first, !panel.isVisible else {die("first hover opened too early")}
    loop(0.32)
    guard owner(of:panel)=="A" else {die("copy did not open A")}
    let tile=CGPoint(x:panel.frame.maxX-122,y:panel.frame.midY-10)
    var end=tile
    if goal=="B" {end=b}
    if goal=="settle" {end=CGPoint(x:b.x-(b.x-p.x)/4,y:b.y+m.base/4)}
    guard ["far","elbow","B","settle","select"].contains(goal), let ms=Double(args.dropFirst(3).first ?? "440"), ms>0 else {die("invalid goal or duration")}
    var owners=[String]()
    func sample() {
        let value=owner(of:panel)
        if owners.last != value { owners.append(value) }
    }
    let dx=end.x-p.x, dy=end.y-p.y
    for k in 0...64 {
        let f=Double(k)/64
        if goal=="elbow" {
            let distance=(dx+dy)*f; feed(CGPoint(x:p.x+max(distance-dy,0),y:p.y+min(distance,dy)))
        } else {feed(CGPoint(x:p.x+dx*f,y:p.y+dy*f))}
        sample(); loop(ms/64000); sample()
    }
    let beforeHold=owners
    for _ in 0..<24 {loop(0.012);sample()}
    print("copy-view + controller screenIndex=\(si) goal=\(goal) ms=\(ms) inputs=\(transitions.joined(separator:">")) owners=\(owners.joined(separator:">")) beforeHold=\(beforeHold)")
    if goal != "elbow", !transitions.contains("B") {die("copy did not exercise B")}
    let wantB = goal=="B" || goal=="settle"
    let rightOwners = owners == (wantB ? ["A","B"] : ["A"])
    let rightTiming = goal=="B" ? beforeHold.contains("B") : goal != "settle" || beforeHold==["A"]
    let inTile = wantB || panel.frame.contains(end)
    if goal=="select", rightOwners && inTile {
        // Deliver the click to this test tile, not to whatever might cover it on the user's desktop.
        let location=panel.convertPoint(fromScreen:end)
        let ownA=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("DEProbeA.app")
        guard let target=panel.content.subviews.compactMap({$0 as? PreviewTileView}).first(where:{
            $0.bounds.contains($0.convert(location,from:nil))
        }), let fixture=NSRunningApplication(processIdentifier:target.info.pid),
              fixture.bundleURL?.standardizedFileURL.path==ownA.standardizedFileURL.path,
              let click=NSEvent.mouseEvent(with:.leftMouseUp,location:location,modifierFlags:[],
                  timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,
                  context:nil,eventNumber:0,clickCount:1,pressure:0) else {die("not a test tile")}
        let previous=NSWorkspace.shared.frontmostApplication
        target.mouseUp(with:click);loop(0.3)
        let focused=AX.element(AXUIElementCreateApplication(target.info.pid),kAXFocusedWindowAttribute)
        let selected=focused.map{CFEqual($0,target.info.element)} ?? false
        if NSWorkspace.shared.frontmostApplication?.processIdentifier==fixture.processIdentifier {
            previous?.activate(options:[])
        }
        guard selected, !panel.isVisible else {die("tile did not dismiss preview and focus its fixture window")}
        print("fixture tile selected; exact AX window focused, panel hidden")
    }
    pointer=CGPoint(x:p.x,y:screen.frame.midY); controller.hover(.away);loop(0.42)
    guard !panel.isVisible else {die("leaving did not dismiss panel")}
    exit(rightOwners && rightTiming && inTile ? 0 : 1)
}
die("unknown mode")
