import Cocoa
import ApplicationServices
import Foundation

func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
    var v: CFTypeRef?; guard AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success else { return nil }; return v
}
func rect(_ e: AXUIElement) -> CGRect? {
    guard let pv = attr(e, kAXPositionAttribute), let sv = attr(e,kAXSizeAttribute),
          CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    guard AXValueGetValue(pv as! AXValue,.cgPoint,&p), AXValueGetValue(sv as! AXValue,.cgSize,&s) else { return nil }
    return CGRect(origin:p,size:s)
}
func alias(_ e: AXUIElement) -> String {
    // Discard every label except those of the two test apps; never print other applications' names.
    for key in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
        if let label = attr(e,key) as? String {
            for t in ["A","B"] where label == "DEProbe" + t || label.hasPrefix("DEProbe" + t + "-") { return t }
        }
    }
    return "?"
}
// In worktree checks never fall back to an installed copy, even if both run.
let testedExecutable = ProcessInfo.processInfo.environment["DOCKECHO_TEST_EXECUTABLE"].map {
    URL(fileURLWithPath:$0).standardizedFileURL.resolvingSymlinksInPath()
}
func appID(_ who:String) -> pid_t {
    if who == "echo" {
        return NSWorkspace.shared.runningApplications.first {
            if let testedExecutable {
                return $0.executableURL?.standardizedFileURL.resolvingSymlinksInPath() == testedExecutable
            }
            return $0.bundleURL?.standardizedFileURL.path == "/Applications/DockEcho.app"
        }?.processIdentifier ?? 0
    }
    return NSRunningApplication.runningApplications(withBundleIdentifier:who).first?.processIdentifier ?? 0
}
func bail(_ s:String) -> Never { fputs("BLOCKED \(s)\n",stderr); exit(2) }
let echoPID = appID("echo")
let dockPID = appID("com.apple.dock")
guard echoPID > 0, dockPID > 0 else { bail("app/Dock not running") }
if let testedExecutable { print("testedPID=\(echoPID) executable=\(testedExecutable.path)") }
let echoAX = AXUIElementCreateApplication(echoPID)
let dockAX = AXUIElementCreateApplication(dockPID)
let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
guard let list = (attr(dockAX,kAXChildrenAttribute) as? [AXUIElement])?.first(where:{ attr($0,kAXRoleAttribute) as? String == kAXListRole }) else { bail("no Dock list") }
func fixtures() -> [String:CGRect] {
    var result = [String:CGRect]()
    for e in (attr(list,kAXChildrenAttribute) as? [AXUIElement] ?? []) {
        let a = alias(e); if a != "?", let r=rect(e) { result[a]=r }
    }
    return result
}
func currentSelected() -> String {
    guard let e = (attr(list,kAXSelectedChildrenAttribute) as? [AXUIElement])?.first else { return "-" }
    return alias(e)
}
func liveRects(_ delta:Int) -> [CGRect] {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
    return info.compactMap { row in
        guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == echoPID,
            (row[kCGWindowLayer as String] as? NSNumber)?.intValue == dockLevel + delta, let b = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation:b as CFDictionary)
    }
}
func label(at p:CGPoint) -> String {
    var e: AXUIElement?
    var pid: pid_t = 0
    guard AXUIElementCopyElementAtPosition(echoAX,Float(p.x),Float(p.y),&e) == .success, let e,
          AXUIElementGetPid(e,&pid) == .success, pid == echoPID else {return "?"}
    return alias(e)
}
func windowCount(_ who:String) -> Int? {
    let pid=appID("org.local.dockecho.diagnostic."+who)
    guard pid>0 else {return nil}
    return (attr(AXUIElementCreateApplication(pid),kAXWindowsAttribute) as? [AXUIElement])?.filter {
        (attr($0,kAXTitleAttribute) as? String ?? "").hasPrefix("DEProbe"+who+"-")
    }.count
}
let counts=Dictionary(uniqueKeysWithValues:["A","B"].map{($0,windowCount($0) ?? 0)})
func panel() -> (String,CGRect?) {
    guard let r=liveRects(2).first else { return ("-",nil) }
    // Only look at the diagnostic header/tile seam within this one process, never the desktop image.
    for p in [CGPoint(x:r.minX+27,y:r.minY+20),CGPoint(x:r.minX+40,y:r.maxY-25)] {
        let a=label(at:p)
        if let n=counts[a], n>0 {
            // A sequential AX/WindowServer sample can straddle a switch. Never score a mixed snapshot.
            let width=CGFloat(24+n*220+(n-1)*10)
            guard abs(r.width-width)<1,liveRects(2).first==r else {return ("~",r)}
            return (a,r)
        }
    }
    return ("?",r)
}
func display(at p:CGPoint) -> CGDirectDisplayID? {
    NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
        .first(where:{CGDisplayBounds($0).contains(p)})
}
func point(_ r:CGRect) -> CGPoint { CGPoint(x:r.midX,y:r.midY) }
func pt(_ p:CGPoint) -> String { String(format:"%.1f,%.1f",p.x,p.y) }
func fmt(_ r:CGRect?) -> String { guard let r else {return "-"}; return String(format:"%.1f,%.1f,%.1f,%.1f",r.minX,r.minY,r.width,r.height) }
var expectedPoint:CGPoint?
func pointer() -> CGPoint { CGEvent(source:nil)?.location ?? .zero }
func movedByPerson() -> Bool {
    guard let p=expectedPoint else {return false}; let now=pointer(); return hypot(now.x-p.x,now.y-p.y)>3
}
func move(_ p:CGPoint) {
    if movedByPerson() { bail("pointer differs from the injected position; no further moves or restoration") }
    guard let ev=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:p,mouseButton:.left) else {bail("mouse event creation failed")}
    let previous=pointer()
    ev.post(tap:.cghidEventTap); expectedPoint=p; usleep(3500)
    // A posted event may still be queued. Wait only while the pointer is at its old
    // position; any unrelated movement still gives the pointer back immediately.
    let deadline=ProcessInfo.processInfo.systemUptime+0.12
    while movedByPerson() {
        let observed=pointer()
        guard hypot(observed.x-previous.x,observed.y-previous.y)<=3,
              ProcessInfo.processInfo.systemUptime<deadline else {
            bail("pointer changed or the posted move was not delivered; stopping without restoration")
        }
        usleep(1000)
    }
}
func hold(_ seconds:Double) { usleep(useconds_t(seconds*1_000_000)) }
let args = Array(CommandLine.arguments.dropFirst())
let mode = args.first ?? "survey"
let icons = fixtures()
if mode == "survey" {
    print("AX=\(AXIsProcessTrusted()) post=\(CGPreflightPostEventAccess()) realDock=\(fmt(rect(list))) A=\(fmt(icons["A"])) B=\(fmt(icons["B"])) copies=\(liveRects(1).map(fmt)) preview=\(panel().0) level=\(dockLevel)")
    exit(0)
}
guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), let a0=icons["A"], let b0=icons["B"] else { bail("fixture/permission unavailable") }
let saved=pointer()
func restore() { if !movedByPerson() { move(saved) } }
func inspect(at p:CGPoint) {
    move(p); hold(0.85); let (who,box)=panel()
    print("point=\(pt(p)) selected=\(currentSelected()) owner=\(who) panel=\(fmt(box))")
}
if mode=="surface" {
    let all = CGWindowListCopyWindowInfo(.optionAll,kCGNullWindowID) as? [[String:Any]] ?? []
    for row in all where (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == echoPID {
        if let b = row[kCGWindowBounds as String] as? NSDictionary, let f=CGRect(dictionaryRepresentation:b as CFDictionary) {
            print("level=\(row[kCGWindowLayer as String] ?? "-") onscreen=\(row[kCGWindowIsOnscreen as String] ?? false) rect=\(fmt(f))")
        }
    }
    let axwins=attr(echoAX,kAXWindowsAttribute) as? [AXUIElement] ?? []
    print("AXRects=\(axwins.map{fmt(rect($0))})")
    exit(0)
}
if mode=="reduceA",args.count==2,let n=Int(args[1]),(1...3).contains(n) {
    let id="org.local.dockecho.diagnostic.A"
    let expected=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("DEProbeA.app").standardizedFileURL.path
    guard let a=NSRunningApplication.runningApplications(withBundleIdentifier:id).first,
          a.bundleURL?.standardizedFileURL.path==expected else {bail("not our local test app")}
    for e in (attr(AXUIElementCreateApplication(a.processIdentifier),kAXWindowsAttribute) as? [AXUIElement] ?? []) {
        guard let t=attr(e,kAXTitleAttribute) as? String,t.hasPrefix("DEProbeA-"),let k=Int(t.dropFirst("DEProbeA-".count)),k>n,
              let b=attr(e,kAXCloseButtonAttribute),CFGetTypeID(b)==AXUIElementGetTypeID() else {continue}
        guard AXUIElementPerformAction(b as! AXUIElement,kAXPressAction as CFString) == .success else {bail("could not close test window")}
    }
    hold(0.2);print("fixture A windows=\(windowCount("A") ?? -1)");exit((windowCount("A") ?? -1)==n ? 0 : 2)
}
if mode=="inspect" {
    inspect(at:point(a0)); inspect(at:point(b0)); restore(); exit(0)
}
if mode=="coords",args.count>=3, let x=Double(args[1]),let y=Double(args[2]) {
    inspect(at:CGPoint(x:x,y:y)); restore(); exit(0)
}
// path goal, duration-ms, bias-from-icon-center, and optional override of A/B icon centers (copy Dock).
if mode=="path", args.count>=4, let duration=Double(args[2]),duration>0, let bias=Double(args[3]) {
    let goal=args[1]
    let pA:CGPoint; let pB:CGPoint
    if args.count>=8,let ax=Double(args[4]),let ay=Double(args[5]),let bx=Double(args[6]),let by=Double(args[7]) {
        pA=CGPoint(x:ax+bias,y:ay); pB=CGPoint(x:bx,y:by)
    } else { pA=CGPoint(x:a0.midX+bias,y:a0.midY);pB=point(b0) }
    guard let targetDisplay=display(at:pA), display(at:pB)==targetDisplay,
          args.count>=8 || targetDisplay==CGMainDisplayID() else {bail("fixture Dock not on intended display")}
    guard pB.x>pA.x, pB.x-pA.x<85 else {bail("B not immediately to the right of A")}
    // Re-enter A even if the previous probe restored the pointer to its icon.
    move(CGPoint(x:pA.x,y:pA.y-380)); hold(0.4)
    move(pA); hold(0.7)
    let (owner,box)=panel()
    guard owner=="A", var r=box, display(at:point(r))==targetDisplay else { restore(); bail("starting panel not A (owner=\(owner))") }
    var end:CGPoint
    switch goal {
      case "far","elbow": end = CGPoint(x:r.maxX-122,y:r.midY+10)
      case "near": end = CGPoint(x:pA.x,y:r.midY+10)
      case "B": end=pB
      case "settle": end=CGPoint(x:pB.x-(pB.x-pA.x)/4,y:pB.y-a0.height/4)
      default: restore();bail("unknown goal")
    }
    if ["far","elbow"].contains(goal), let saved=ProcessInfo.processInfo.environment["DOCKECHO_TEST_ENDPOINT"] {
        let xy=saved.split(separator:",").compactMap{Double($0)}
        guard xy.count==2, xy.allSatisfy({$0.isFinite}) else {restore();bail("invalid fixed endpoint")}
        end=CGPoint(x:xy[0],y:xy[1])
    }
    let switchToB = goal=="B" || goal=="settle"
    guard switchToB || r.contains(end) else {restore();bail("destination outside initial A panel")}
    // The copy can cover the system Dock, so AX selection cannot attest to a B hit.
    // Stop at a point on the actual diagonal and verify B's panel there. Then run
    // the same path through that exact point without pausing.
    var checkedFraction: CGFloat?
    if goal=="far", args.count>=8 {
        let pitch=pB.x-(pA.x-bias)
        let f=(pB.x-pitch/3-pA.x)/(end.x-pA.x)
        guard f>0, f<1 else {restore();bail("no candidate midpoint on path")}
        let cross=CGPoint(x:pA.x+(end.x-pA.x)*f,y:pA.y+(end.y-pA.y)*f)
        move(cross); hold(0.85)
        guard panel().0=="B" else {restore();bail("stopping on the diagonal did not confirm a B hit")}
        print("verified on-diagonal point=\(pt(cross)) ownerWhenStopped=B")
        move(CGPoint(x:pA.x,y:pA.y-380));hold(0.4)
        move(pA);hold(0.75)
        let (again,frame)=panel()
        guard again=="A", let frame, frame.contains(end), abs(frame.width-r.width)<1 else {
            restore();bail("did not return to the same A panel")
        }
        r=frame
        checkedFraction=f
    }
    let startTime=ProcessInfo.processInfo.systemUptime
    var prev="", sawB=false, seenBlank=false, validCount=0, lastOwner="", insideWithA=false
    var firstB:Double?, firstSelectedB:Double?, unreadableChange=false
    func sample(_ reason:String) {
        guard !movedByPerson() else {bail("pointer differs from the injected position; stopping without restoration")}
        let p=pointer(), selected=currentSelected(),(who,actual)=panel()
        let ms=(ProcessInfo.processInfo.systemUptime-startTime)*1000
        let state=selected+"/"+who
        if state != prev || reason=="end" {
            print(String(format:"t=%7.1f",ms),"point=\(pt(p)) dock=\(selected) owner=\(who) panel=\(fmt(actual)) reason=\(reason)")
            prev=state
        }
        if selected=="B", firstSelectedB==nil {firstSelectedB=ms}
        if who=="B" {sawB=true;if firstB==nil {firstB=ms}}
        if who=="-" {seenBlank=true}
        if who != "A", who != "B", actual != r {unreadableChange=true}
        if who=="A", r.contains(p) {insideWithA=true}
        if who=="A" || who=="B" {validCount+=1}; lastOwner=who
    }
    print("from=\(pt(pA)) to=\(pt(end)) goal=\(goal) plannedMs=\(duration) initialPanel=\(fmt(r))")
    if ["far","elbow"].contains(goal) {print("pathEndpoint=\(end.x),\(end.y)")}
    sample("start")
    while true {
        let f=min(1,(ProcessInfo.processInfo.systemUptime-startTime)*1000/duration)
        if let cross=checkedFraction, f>=cross {
            move(CGPoint(x:pA.x+(end.x-pA.x)*cross,y:pA.y+(end.y-pA.y)*cross))
            sample("verified B point"); checkedFraction=nil
        }
        let waypoint=CGPoint(x:pA.x,y:end.y)
        if goal == "elbow" {
            let d1=abs(waypoint.y-pA.y), d2=abs(end.x-waypoint.x), walked=(d1+d2)*f
            if walked<d1 { move(CGPoint(x:pA.x,y:pA.y+(waypoint.y-pA.y)*walked/d1)) }
            else { move(CGPoint(x:waypoint.x+(end.x-waypoint.x)*min(1,(walked-d1)/max(d2,1)),y:waypoint.y)) }
        } else {move(CGPoint(x:pA.x+(end.x-pA.x)*f,y:pA.y+(end.y-pA.y)*f))}
        sample("move")
        if f>=1 {break}; hold(0.005)
    }
    let beforeHold=lastOwner, switchedWhileMoving=sawB
    let deadline=ProcessInfo.processInfo.systemUptime+0.48
    while ProcessInfo.processInfo.systemUptime<deadline {sample("hold");hold(0.012)}
    sample("end");restore()
    if switchToB {
      guard lastOwner=="B", !seenBlank else {bail("deliberate switch did not finish on B without a gap")}
      if goal=="settle", switchedWhileMoving || beforeHold != "A" {
          print("RED did not keep A until pointer settled on B");exit(1)
      }
      if goal=="B", !switchedWhileMoving {bail("along-Dock switch waited for a stationary pointer")}
      print("CONTROL \(goal) A->B OK");exit(0)
    }
    if sawB {
      print(String(format:"RED A->B en route to A tile; firstSelectedB=%.1f firstVisibleB=%.1f end=%@",firstSelectedB ?? -1,firstB ?? -1,lastOwner));exit(1)
    }
    if goal=="far", args.count<8, firstSelectedB==nil {bail("path did not observe the real Dock selecting B; not a regression pass")}
    if seenBlank || unreadableChange || !insideWithA || lastOwner != "A" || validCount<2 {bail("no valid A-stays-visible assertion; last=\(lastOwner), gap=\(seenBlank)")}
    print("PASS A remained visible into its tile");exit(0)
}
bail("unknown mode")
