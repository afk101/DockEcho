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
    watcher.start(); print("ready");fflush(stdout);loop(Double(args.dropFirst().first ?? "5") ?? 5);exit(0)
}
if mode=="replay",args.count>=2 {
    let data=try String(contentsOfFile:args[1],encoding:.utf8)
    var recorded=[(String,HoverTarget)]()
    for ln in data.components(separatedBy:.newlines) {
        let c=ln.split(separator:" ").map(String.init)
        if c.count>=10,["A","B"].contains(c[1]),let i=Int(c[2]),NSScreen.screens.indices.contains(i),let x=Double(c[3]),let y=Double(c[4]),let w=Double(c[5]),let h=Double(c[6]) {
            recorded.append((c[1],HoverTarget(bundleID:"org.local.dockecho.diagnostic."+c[1],anchor:ScreenGeometry.cocoa(fromQuartz:CGRect(x:x,y:y,width:w,height:h)),screen:NSScreen.screens[i],orientation:.bottom)))
        }
    }
    guard let ia=recorded.firstIndex(where:{$0.0=="A"}),let ib=recorded[ia...].firstIndex(where:{$0.0=="B"}) else {die("trace has no A→B")}
    let c=PreviewController()
    c.hover(.app(recorded[ia].1)); loop(0.34)
    guard let panel=app.windows.compactMap({$0 as? PreviewPanel}).first else {die("no worktree panel")}
    func read()->String {guard panel.isVisible else {return "-"}; guard let h=panel.content.subviews.compactMap({$0 as? NSTextField}).first else {return "?"};return ["A","B"].first {h.stringValue=="DEProbe"+$0} ?? "?"}
    guard read()=="A" else {die("no initial A panel: "+read())}
    let at=ProcessInfo.processInfo.systemUptime
    if args.count>=3,args[2]=="dropB" { c.hover(.away) } else {c.hover(.app(recorded[ib].1))}
    let ms=(ProcessInfo.processInfo.systemUptime-at)*1000,owner=read()
    print(String(format:"worktree before=A after=%@ synchronous=%.2fms width=%.0f",owner,ms,panel.frame.width))
    c.hideNow()
    if args.count>=3,args[2]=="dropB" {exit(owner=="A" ? 0 : 2)}
    exit(owner=="B" ? 1 : 2)
}
// Replays only the copy Dock's real AppKit view and event path. This never claims a physical second display.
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
    var transitions=[String](); let zero=ProcessInfo.processInfo.systemUptime
    window.onHover={h in
        let value:String
        switch h {case .app(let t):value=alias(t.bundleID);case .away:value="away";case .other:value="other"}
        if transitions.last != value {transitions.append(value); print(String(format:"t=%.1f input=%@",(ProcessInfo.processInfo.systemUptime-zero)*1000,value))}
    }
    window.update(items:items,settings:cfg,on:screen)
    guard let root=window.contentView as? DockRootView else {die("no copy view")}
    root.layoutSubtreeIfNeeded()
    let p=CGPoint(x:screen.frame.midX-cells.total/2+cells.centers[0], y:screen.frame.minY+4+m.iconEdge+m.base/2)
    let dx:Double=goal=="B" ? Double(cells.centers[1]-cells.centers[0]) : 344
    let dy:Double=goal=="B" ? 0 : 136
    func feed(_ loc:CGPoint) {
        let at=window.convertPoint(fromScreen:loc)
        guard let e=NSEvent.mouseEvent(with:.mouseMoved,location:at,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0) else {die("no event")}
        root.icons.mouseMoved(with:e)
    }
    feed(p);loop(0.11)
    for k in 0...55 {
        let f=Double(k)/55
        if goal=="elbow" {
            let distance=(dx+dy)*f;feed(CGPoint(x:p.x+max(distance-dy,0),y:p.y+min(distance,dy)))
        } else {feed(CGPoint(x:p.x+dx*f,y:p.y+dy*f))}
        loop(0.008)
    }
    print("copy-view-input-only screenIndex=\(si) goal=\(goal) transitions=\(transitions.joined(separator:">"))")
    guard transitions.first=="A" else {die("copy did not start at A")}
    if goal=="B" {exit(transitions.last=="B" ? 0 : 2)}
    exit(transitions.contains("B") ? 1 : 0)
}
die("unknown mode")
