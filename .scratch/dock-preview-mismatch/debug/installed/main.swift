import AppKit
import CoreImage
import ScreenCaptureKit
import Vision

// Reads only the installed app's selected shelf and preview, or the native Dock's fixture selection.
// No window capture is saved. All non-fixture text is discarded.
let args=Array(CommandLine.arguments.dropFirst())
let which=Int(args.first ?? "-1") ?? -1
let scenario=args.dropFirst().first ?? "inspect"
let tags=["AmberProbe","CobaltProbe","EmptyProbe"]
let counts=[2,1,0]
let fixtureDir=URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
let app=NSApplication.shared
app.setActivationPolicy(.prohibited)
var owned:CGPoint?
let saved=CGEvent(source:nil)?.location ?? .zero
let monitored:[CGEventType]=[.leftMouseDown,.otherMouseDown,.rightMouseDown,.keyDown,.scrollWheel]
func counters()->[UInt32] {monitored.map{CGEventSource.counterForEventType(.combinedSessionState,eventType:$0)}}
let initial=counters()
func untouched()->Bool {
 guard let owned else {return counters()==initial}
 let now=CGEvent(source:nil)?.location ?? .zero
 return counters()==initial && hypot(now.x-owned.x,now.y-owned.y)<2
}
func restore(){guard owned != nil, untouched() else{return}
 CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:saved,mouseButton:.left)?.post(tap:.cghidEventTap)
 owned=nil
}
func stop(_ why:String)->Never {restore();print("NOT_SCORED "+why);exit(2)}
func post(_ p:CGPoint) {
 guard untouched() else {owned=nil; stop("physical input; stop without restoring")}
 let prior=CGEvent(source:nil)?.location ?? .zero
 guard let ev=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:p,mouseButton:.left) else {stop("cannot create pointer event")}
 ev.post(tap:.cghidEventTap);owned=p
 let end=ProcessInfo.processInfo.systemUptime+0.10
 while !untouched(){
  let now=CGEvent(source:nil)?.location ?? .zero
  if counters() != initial || hypot(prior.x-now.x,prior.y-now.y)>2 || ProcessInfo.processInfo.systemUptime>end {owned=nil;stop("external input or undelivered event; no restoration")}
  usleep(400)
 }
}
func norm(_ t:String) -> String { t.lowercased().filter{$0.isLetter || $0.isNumber} }
func alias(_ text:String?)->String {
 guard let text else{return "-"};let v=norm(text)
 for (i,t) in tags.enumerated() where v.contains(norm(t)) {return ["A","B","Z"][i]}
 return "?"
}
func known(_ p:pid_t)->String {
 for (i,t) in tags.enumerated() where NSRunningApplication.runningApplications(withBundleIdentifier:"org.local.dockecho.installed-check."+t).first?.processIdentifier==p {return ["A","B","Z"][i]};return "?"
}
let echoApp=NSRunningApplication.runningApplications(withBundleIdentifier:"com.glazou.DockEcho").filter{$0.bundleURL?.standardizedFileURL.path=="/Applications/DockEcho.app"}
guard echoApp.count==1, let dock=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first,
      NSScreen.screens.indices.contains(which) else {stop("no unique installed app, Dock, or display")}
let pid=echoApp[0].processIdentifier
let screen=NSScreen.screens[which], display=ScreenGeometry.displayID(screen), bounds=CGDisplayBounds(display)
let list=AX.children(AXUIElementCreateApplication(dock.processIdentifier)).first{AX.string($0,kAXRoleAttribute)==kAXListRole}
let echoAX=AXUIElementCreateApplication(pid)
func native()->String {
 guard let list, let e=(AX.attribute(list,kAXSelectedChildrenAttribute) as? [AXUIElement])?.first else{return "-"}
 return alias(AX.url(e)?.deletingPathExtension().lastPathComponent)
}
struct W {let id:CGWindowID,f:CGRect,l:Int}
func windows()->[W] {(CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],0) as? [[String:Any]] ?? []).compactMap{
 guard ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==pid,
 let l=$0[kCGWindowLayer as String] as? Int,l==21 || l==22, let b=$0[kCGWindowBounds as String] as? NSDictionary, let f=CGRect(dictionaryRepresentation:b),let id=$0[kCGWindowNumber as String] as? CGWindowID, bounds.contains(CGPoint(x:f.midX,y:f.midY)) else{return nil};return W(id:id,f:f,l:l)
}}
func atAX(_ p:CGPoint)->String {
 var e:AXUIElement?,owner:pid_t=0
 guard AXUIElementCopyElementAtPosition(echoAX,Float(p.x),Float(p.y),&e) == .success,let e, AXUIElementGetPid(e,&owner) == .success,owner==pid else{return "?"}
 for k in [kAXValueAttribute,kAXTitleAttribute,kAXDescriptionAttribute] {let a=alias(AX.string(e,k));if a != "-" && a != "?" {return a}}
 return "?"
}
func panel()->(String,String,W?) {
 guard let w=windows().first(where:{$0.l==22}) else{return ("-","-",nil)}
 let a=atAX(CGPoint(x:w.f.minX+28,y:w.f.minY+20))
 let t=atAX(CGPoint(x:w.f.minX+110,y:w.f.maxY-28))
 let a2=windows().first(where:{$0.l==22})
 guard a2?.f==w.f else{return ("~","~",w)}
 return (a,t,w)
}
let cfg=DockSettings.load(), items=DockModel.items(settings:cfg)
let met=DockMetrics(settings:DockMetrics.fitted(cfg,items:items,available:screen.frame.width))
let layout=met.baseLayout(items)
guard cfg.orientation == .bottom,!cfg.autohide else{stop("expected existing bottom non-autohide mode")}
let centers=tags.map{ tag->CGPoint in
 guard let i=items.firstIndex(where:{$0.id=="org.local.dockecho.installed-check."+tag}) else{stop("fixture not present on copy")}
 return CGPoint(x:bounds.midX+layout.centers[i]-layout.total/2,y:bounds.maxY-4-met.iconEdge-met.base/2)
}
let covers=windows().filter{$0.l==21 && abs($0.f.height-met.thickness)>2}.count
guard let shelf=windows().first(where:{$0.l==21 && abs($0.f.height-met.thickness)<2}) else{stop("installed shelf not found on this display")}
func fixtureState() {
 for (i,t) in tags.enumerated() {
  guard let a=NSRunningApplication.runningApplications(withBundleIdentifier:"org.local.dockecho.installed-check."+t).first,a.bundleURL?.deletingLastPathComponent().standardizedFileURL==fixtureDir else {stop("fixture path not ours")}
  let limit=ProcessInfo.processInfo.systemUptime+5
  var w=WindowList.windows(of:a)
  while counts[i]>0 && w.count != counts[i] && ProcessInfo.processInfo.systemUptime<limit {RunLoop.current.run(until:Date(timeIntervalSinceNow:0.15));w=WindowList.windows(of:a)}
  guard w.count==counts[i],w.allSatisfy({v in
    var p:pid_t=0
    guard AXUIElementGetPid(v.element,&p) == .success,p==a.processIdentifier,known(p)==["A","B","Z"][i],v.windowID != 0,
    let row=(CGWindowListCopyWindowInfo(.optionIncludingWindow,v.windowID) as? [[String:Any]])?.first else{return false}
    return (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==p
  }) else{stop("fixture "+["A","B","Z"][i]+" AX or CG window owner/count not confirmed: "+String(w.count))}
 }
}
let context=CIContext(options:[.cacheIntermediates:false])
func onlyFixtureText(_ image:CGImage)->String {
 let ci=CIImage(cgImage:image).transformed(by:CGAffineTransform(scaleX:2.0,y:2.0))
 guard let cg=context.createCGImage(ci,from:ci.extent) else{return "?"}
 let r=VNRecognizeTextRequest();r.recognitionLevel = .accurate;r.usesLanguageCorrection=false;r.recognitionLanguages=["en-US"];r.customWords=tags+tags.map{$0+".app"};r.minimumTextHeight=0.005
 guard (try? VNImageRequestHandler(cgImage:cg).perform([r])) != nil else{return "?"}
 let found=Set((r.results ?? []).compactMap { o -> String? in for s in o.topCandidates(2) {let v=alias(s.string);if ["A","B","Z"].contains(v) {return v}};return nil})
 return found.count==1 ? found.first! : found.isEmpty ? "-" : "?"
}
@available(macOS 14.0, *)
func label(_ p:CGPoint,_ g:SCShareableContent) async->String {
 guard let shelf=windows().first(where:{$0.l==21 && abs($0.f.height-met.thickness)<2}) else{return "?"}
 let current:SCShareableContent
 if g.windows.contains(where:{$0.windowID==shelf.id}) { current=g }
 else if let fresh=try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true) {current=fresh} else{return "?"}
 guard let window=current.windows.first(where:{$0.windowID==shelf.id && $0.owningApplication?.processID==pid}) else{return "?"}
 let c=SCStreamConfiguration();let f=SCContentFilter(desktopIndependentWindow:window)
 // Label strip only. Crop again after acquisition to avoid unrelated icon names.
 c.width=Int(shelf.f.width*2);c.height=Int(shelf.f.height*2);c.showsCursor=false;c.ignoreShadowsSingleWindow=true;c.ignoreGlobalClipSingleWindow=true
 guard let im=try? await SCScreenshotManager.captureImage(contentFilter:f,configuration:c) else{return "?"}
 let sc=CGFloat(im.width)/shelf.f.width
 let band=CGRect(x:(p.x-shelf.f.minX-116)*sc,y:(bounds.maxY-4-met.iconEdge-met.base-8-33-shelf.f.minY)*sc,width:232*sc,height:40*sc)
 guard let cropped=im.cropping(to:band.integral) else{return "?"}
 return onlyFixtureText(cropped)
}
func pause(_ s:Double) async {try? await Task.sleep(nanoseconds:UInt64(s*1e9));guard untouched() else{owned=nil;stop("physical input; stop without restoring")}}
func tm()->Double {ProcessInfo.processInfo.systemUptime}
@MainActor func mainLoop() async {
 // This diagnostic requires SCScreenshotManager. Never fall back to a wider capture.
 guard #available(macOS 14.0, *) else {stop("installed probe requires macOS 14 or later")}
 guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess() else{stop("preexisting AX/event/capture access missing")}
 fixtureState()
 print("installedPID=\(pid) screen=\(which) scale=\(screen.backingScaleFactor) shelf=\(shelf.id) covers=\(covers) counts=2,1,0")
 print("fixture-centers "+centers.map{String(format:"%.1f,%.1f",$0.x,$0.y)}.joined(separator:"/"))
 if scenario=="survey"{exit(0)}
 let deadline=tm()+22
 while !(monitored+[.mouseMoved]).allSatisfy({ CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:$0)>=8 }) {
  if tm()>=deadline || counters() != initial {stop("no 8 s idle interval; no movement")}
  await pause(0.3)
 }
 let apple=try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
 guard let g=apple else{stop("no capture inventory")}
 let watcher=RealDockWatcher()
 var log=[String](),origin=tm()
 watcher.onHover={ h in
  let v:String
  switch h{case .away:v="away";case .other, .folder:v="other";case .app(let a):v="app:"+((zip(tags,["A","B","Z"]).first(where:{a.bundleID=="org.local.dockecho.installed-check."+$0.0})?.1) ?? "unrelated")}
  log.append("\(Int((tm()-origin)*1000)):"+v)
 }
 watcher.start(trackingBounds:false)
 if scenario=="model" {
  let start=CGPoint(x:centers[0].x-16,y:centers[0].y)
  func sampled(_ mark:String) async -> (String,String,String) {
   let l=await label(start,g), h=panel()
   print("\(mark) copyLabel=\(l) winOwnerPID=\(pid) header/tile=\(h.0)/\(h.1) cardWidth=\(h.2?.f.width ?? 0) nativeAX=\(native())")
   return (l,h.0,h.1)
  }
  post(CGPoint(x:start.x,y:start.y-350));await pause(0.36);post(start);await pause(0.38)
  post(CGPoint(x:start.x-1.25,y:start.y));await pause(0.05);post(start);await pause(0.48)
  let initS=await sampled("pre-Z-exit")
  guard initS.1=="A",initS.2=="A" else{stop("initial installed A panel missing")}
  let liveBefore=DockModel.items(settings:cfg)
  guard let z=NSRunningApplication.runningApplications(withBundleIdentifier:"org.local.dockecho.installed-check.EmptyProbe").first,z.bundleURL?.deletingLastPathComponent().standardizedFileURL==fixtureDir,
        let ai=liveBefore.firstIndex(where:{$0.id.hasSuffix("installed-check.AmberProbe")}),
        let zi=liveBefore.firstIndex(where:{$0.id.hasSuffix("installed-check.EmptyProbe")}),zi<ai else{stop("Z must precede A in this run")}
  origin=tm();log.removeAll();guard z.terminate() else{stop("dedicated Z did not accept termination")}
  await pause(1.16)
  let after=DockModel.items(settings:cfg),mm=DockMetrics(settings:DockMetrics.fitted(cfg,items:after,available:screen.frame.width)), ll=mm.baseLayout(after)
  let centers2=tags.prefix(2).map{tag -> Double? in guard let i=after.firstIndex(where:{$0.id=="org.local.dockecho.installed-check."+tag}) else{return nil};return bounds.midX+ll.centers[i]-ll.total/2}
  guard z.isTerminated,let a=centers2[0],abs(a-start.x)<(mm.base+mm.spacing)/2-2 else{stop("postchange physical slot not unambiguously A")}
  let end=await sampled("stationary 1160ms+")
  await pause(0.42);let extended=await sampled("continued stationary")
  print("fixed global point actualFinalSlot=A deltaToA=\(start.x-a) modelCount=\(liveBefore.count)->\(after.count) nativeNotifications=\(log)")
  post(CGPoint(x:start.x+2.5,y:start.y));await pause(0.45);let afterMove=await sampled("2.5pt move still within A")
  restore()
  let valid=[end,extended].allSatisfy{$0.0=="B" && $0.1=="A" && $0.2=="A"}
  let same=[end,extended].allSatisfy{$0.0=="A" && $0.1=="A" && $0.2=="A"}
  print("installed stable mismatch=\(valid ? 1:0) match=\(same ? 1:0) unscorable=\(valid || same ? 0:1) calibration=\(initS.0) recovered=\(afterMove.0)/\(afterMove.1)/\(afterMove.2)")
  exit(valid ? 1 : same ? 0 : 2)
 }

 var mis=0,missing=0,correct=0,invalid=0,phase=0
 let n=Int(args.dropFirst(2).first ?? "2") ?? 2
 for k in 0..<n {
  origin=tm();log.removeAll()
  let z=scenario=="zero", b=z ? 2 : 1, mark=z ? "Z":"B", start=centers[0]; var dest=centers[b]
  post(CGPoint(x:start.x,y:start.y-350));await pause(0.38);post(start);await pause(0.60)
  var s=panel();var tip=await label(start,g)
  if s.0 != "A" || s.1 != "A" || tip != "A" {
   // Some transparent installed shelves start out click-through until the first 50 ms pointer tick.
   post(CGPoint(x:start.x+1.5,y:start.y));await pause(0.46);s=panel();tip=await label(start,g)
  }
  print("trial=\(k+1) start copyLabel=\(tip) native=\(native()) panelHeader/tile=\(s.0)/\(s.1) width=\(s.2?.f.width ?? 0)")
  guard s.0=="A",s.1=="A",let orig=s.2 else {invalid += 1;continue}
  if scenario=="diag" || scenario=="zero" {dest.y=bounds.maxY-4-met.shelfThickness+4}
  let startTime=tm()
  post(dest)
  var observations=[String](), oldAtStart=false
  for ms in [0,18,55,110,220,400,700] {
   if tm()<startTime+Double(ms)/1000 {await pause(startTime+Double(ms)/1000-tm())}
   let h=panel();let t=Int((tm()-startTime)*1000);let v=native()
   if ms<=18 && h.0=="A" && h.1=="A" {oldAtStart=true}
   observations += ["\(t):\(h.0)/\(h.1):\(v)"]
  }
  let l=await label(dest,g),h=panel()
  guard l==mark else {invalid += 1;print("nativeNotifications=\(log) end input label=\(l) wanted=\(mark) \(observations.joined(separator:","))");continue}
  if oldAtStart {phase += 1}
  let expected=z ? "-" : "B"
  if h.0==expected && h.1==expected {correct += 1}
  else if h.0=="A" && h.1=="A" {mis += 1}
  else if h.0=="-" {missing+=1}
  else {invalid+=1}
  print("nativeNotifications=\(log) end slot=\(mark) copyLabel=\(l) native=\(native()) panel=\(h.0)/\(h.1) width=\(h.2?.f.width ?? 0) fromWidth=\(orig.f.width) [elapsedMs:header/tile:native] \(observations.joined(separator:","))")
 }
 restore();print("settled n=\(n) correct=\(correct) mismatch=\(mis) missing=\(missing) unscorable=\(invalid) oldAtEarlyAX=\(phase) earlyAXNotSimultaneousLabel=true")
 exit(mis>0 || missing>0 ? 1 : invalid>0 ? 2 : 0)
}
Task { @MainActor in await mainLoop() }; RunLoop.main.run()
