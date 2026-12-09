import AppKit
import QuartzCore
// Controller-only reproduction: old card and new label are read in the same main-thread turn.
// The A/B/Z applications are real local synthetic windows. Do not touch the physical pointer.
let app=NSApplication.shared
app.setActivationPolicy(.accessory);app.finishLaunching()
let args=Array(CommandLine.arguments.dropFirst())
let mode=args.first ?? "clean", n=Int(args.dropFirst().first ?? "3") ?? 3
guard let s=NSScreen.screens.last, (1...15).contains(n) else{exit(2)}
let tags=["AmberProbe","CobaltProbe","EmptyProbe"], letters=["A","B","Z"]
let root=URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
func short(_ t:String?)->String {
 guard let t else{return "-"}; return zip(tags,letters).first(where:{t.hasPrefix($0.0)})?.1 ?? "?"
}
let apps=tags.compactMap{NSRunningApplication.runningApplications(withBundleIdentifier:"org.local.dockecho.installed-check."+$0).first}
guard apps.count==3, apps.allSatisfy({$0.bundleURL?.deletingLastPathComponent().standardizedFileURL==root}),
      apps.map({WindowList.windows(of:$0).count})==[2,1,0] else {print("NOT_SCORED fixtures");exit(2)}
let cfg=DockSettings.load(), items=apps.map {a in DockItem(id:a.bundleIdentifier!,url:a.bundleURL!,name:FileManager.default.displayName(atPath:a.bundleURL!.path),isRunning:true,kind:.app)}
let copy=DockWindow();copy.update(items:items,settings:cfg,on:s,centerTiles:true)
if !mode.contains("layout") {copy.setFrameOrigin(CGPoint(x:s.frame.minX+4,y:copy.frame.minY))}
copy.ignoresMouseEvents=true;copy.alphaValue=0 // Preserve real window/layout; do not overlay the user's desktop.
copy.orderFrontRegardless()
guard let v=(copy.contentView as? DockRootView)?.icons else{exit(2)}
copy.contentView?.layoutSubtreeIfNeeded()
var latest=[String:HoverTarget]()
var point=CGPoint.zero, evs=[String](), t0=ProcessInfo.processInfo.systemUptime
let pc=PreviewController(mouseLocation:{point})
guard let panel=app.windows.compactMap({$0 as? PreviewPanel}).first else{exit(2)}
panel.ignoresMouseEvents=true;panel.alphaValue=0 // Scope is the controller + backing views, not installed pixels.
func elapsed()->Int {Int((ProcessInfo.processInfo.systemUptime-t0)*1000)}
func record(_ source:String,_ h:DockHover){
 let e:String;switch h {case .away:e="away";case .other:e="other";case .app(let t):if let i=apps.firstIndex(where:{$0.bundleIdentifier==t.bundleID}) {e=letters[i];latest[e]=t} else {e="?"}}
 evs.append("\(elapsed())/\(source):"+e);pc.hover(h)
}
copy.onHover = {record("copy",$0)}
let native=RealDockWatcher()
native.onHover={record("native-callback",$0)}
let m=DockMetrics(settings:cfg), layout=m.baseLayout(items)
func place(_ i:Int,_ strip:Bool)->CGPoint {
 let y = strip ? m.shelfThickness-4 : m.iconEdge+m.base/2
 return CGPoint(x:copy.frame.midX+layout.centers[i]-layout.total/2,y:copy.frame.minY+y)
}
func move(_ q:CGPoint) {
 point=q
 let e=NSEvent.mouseEvent(with:.mouseMoved,location:copy.convertPoint(fromScreen:q),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:copy.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0)!
 v.mouseMoved(with:e)
}
func pump(_ sec:Double){let end=Date(timeIntervalSinceNow:sec);repeat{RunLoop.main.run(until:Date(timeIntervalSinceNow:0.0015))}while Date()<end}
func tip(_ layer:CALayer?)->String {
 guard let l=layer,l.opacity>0.01 else{return "-"}
 if let t=l as? CATextLayer {return short(t.string as? String)}
 for sub in l.sublayers ?? [] {let s=tip(sub);if s != "-" {return s}}
 return "-"
}
struct Snap {var label:String,header:String,tiles:String,owner:String
 var desc:String{"\(label)/\(header)/\(tiles)/\(owner)"} }
func read()->Snap {
 let label=tip(v.layer);guard panel.isVisible else{return Snap(label:label,header:"-",tiles:"-",owner:"-")}
 let header=short(panel.content.subviews.compactMap{$0 as? NSTextField}.first?.stringValue)
 let tiles=panel.content.subviews.compactMap{$0 as? PreviewTileView}
 var win=Set<String>(),own=Set<String>()
 for tile in tiles {
  win.insert(short(tile.subviews.compactMap{$0 as? NSTextField}.first?.stringValue))
  let info=tile.info;var axpid:pid_t=0
  let row=(CGWindowListCopyWindowInfo(.optionIncludingWindow,info.windowID) as? [[String:Any]])?.first
  if AXUIElementGetPid(info.element,&axpid) == .success, axpid==info.pid,let i=apps.firstIndex(where:{$0.processIdentifier==axpid}),
     (row?[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==axpid {own.insert(letters[i])} else {own.insert("?")}
 }
 return Snap(label:label,header:header,tiles:win.sorted().joined(),owner:own.sorted().joined())
}
if mode=="model" {
 let cfg=DockSettings.load(), before=DockModel.items(settings:cfg)
 guard let zURL=apps[2].bundleURL, zURL.deletingLastPathComponent().standardizedFileURL==root,
       apps[2].terminate() else {print("NOT_SCORED only our Z may exit");exit(2)}
 let deadline=Date(timeIntervalSinceNow:4)
 while !apps[2].isTerminated && Date()<deadline {pump(0.025)}
 guard apps[2].isTerminated else {print("NOT_SCORED Z did not exit");exit(2)}
 pump(0.60);let after=DockModel.items(settings:cfg)
 func index(_ a:[DockItem],_ i:Int)->Int?{a.firstIndex(where:{$0.id==apps[i].bundleIdentifier})}
 func pos(_ a:[DockItem],_ i:Int)->CGFloat? {guard let k=index(a,i) else{return nil};let m=DockMetrics(settings:DockMetrics.fitted(cfg,items:a,available:s.frame.width));let l=m.baseLayout(a);return s.frame.midX+l.centers[k]-l.total/2}
 print("screen scale=\(s.backingScaleFactor) bounds=\(s.frame.size)");print("real-workspace Z quit; model counts \(before.count)->\(after.count), A/B/Z indices \(letters.indices.map{index(before,$0) ?? -1})->\(letters.indices.map{index(after,$0) ?? -1})")
 guard let ax=pos(before,0) else{exit(2)}
 func setup(_ a:[DockItem]){copy.update(items:a,settings:cfg,on:s,centerTiles:true);copy.contentView?.layoutSubtreeIfNeeded()}
 let tick=Timer(timeInterval:0.05,repeats:true){_ in copy.pointerTick(mouse:point)}
 RunLoop.main.add(tick,forMode:.common)
 var bad=0,verified=0,un=0,forcedGood=0
 for bias in [-19.0,-16.0,-8.0,0,8,16,19] {
  pc.hideNow();v.endHover();setup(before)
  let p=CGPoint(x:ax+bias,y:copy.frame.minY+m.iconEdge+m.base/2)
  move(p);pump(0.50)
  guard read().desc=="A/A/A/A" else{un+=1;continue}
  let oldLocal=copy.convertPoint(fromScreen:p),oldFrame=copy.frame
  t0=ProcessInfo.processInfo.systemUptime;evs.removeAll();latest.removeAll();setup(after)
  let observed0=read();pump(0.28);let obs280=read();pump(0.88);let obs1160=read()
  let log=evs.joined(separator:">"),newLocal=copy.convertPoint(fromScreen:p)
  let reported=latest[obs1160.label].flatMap{$0.hitArea}
  let nextContains=reported.map{$0.contains(p) ? "yes":"no"} ?? "-"
  let mm=DockMetrics(settings:DockMetrics.fitted(cfg,items:after,available:s.frame.width))
  let scored=letters.indices.compactMap{i->String? in
   guard let x=pos(after,i),abs(p.x-x)<(mm.base+mm.spacing)/2-2 else{return nil};return letters[i]}
  // Diagnostic intervention only: discard the old local hit and re-hit the existing global point at the final frame.
  v.endHover();move(p);pump(0.40);let control=read()
  let visibleMismatch=["A","B","Z"].contains(obs1160.label) && ["A","B"].contains(obs1160.header) && obs1160.header != obs1160.label && obs1160.header==obs1160.tiles && obs1160.header==obs1160.owner
  let expected=scored.count==1 ? scored[0] : "edge"
  let consistent=expected=="Z" ? control.desc=="Z/-/-/-" : control.desc==[expected,expected,expected,expected].joined(separator:"/")
  if expected != "edge"{verified+=1;if consistent{forcedGood+=1}}else{un+=1}
  if visibleMismatch{bad+=1}
  print("fixedXY bias=\(bias) actualFinalSlot=\(expected) frameWidth=\(Int(oldFrame.width))->\(Int(copy.frame.width)) old/newLocalX=\(Int(oldLocal.x))/\(Int(newLocal.x)) early=\(observed0.desc) 280ms=\(obs280.desc) 1160ms=\(obs1160.desc) labelReportedAreaHasGlobalPoint=\(nextContains) invalidate+sameXY=\(control.desc) events=\(log)")
 }
 tick.invalidate();pc.hideNow();copy.orderOut(nil)
 print("actual-model red=\(bad) physical-slot-scorable=\(verified) boundary/unscorable=\(un) correct-after-forced-rehit=\(forcedGood)");exit(bad>0 ? 1 : un>0 ? 2 : 0)
}

if mode.hasPrefix("resize") {
 let configurations:[([Int],[Int])] = [([0,1,2],[0,1]),([0,1,2],[0,2]),([2,0,1],[0,1]),([1,0,2],[0,2]),([0,1],[2,0,1]),([0,1],[0,2,1]),([0,1],[0,1,2]),([1,0],[1,0,2]),([1,0],[2,1,0])]
 func layout(_ a:[Int]) {copy.update(items:a.map{items[$0]},settings:cfg,on:s,centerTiles:true);copy.contentView?.layoutSubtreeIfNeeded()}
 func p(_ a:[Int],_ x:Double)->CGPoint {let l=m.baseLayout(a.map{items[$0]});return CGPoint(x:copy.frame.midX+l.centers[a.firstIndex(of:0)!]-l.total/2+x,y:copy.frame.minY+m.iconEdge+m.base/2)}
 let tick=Timer(timeInterval:0.05,repeats:true){_ in copy.pointerTick(mouse:point)}
 RunLoop.main.add(tick,forMode:.common)
 var mismatch=0,unscored=0,scored=0
 for (before,after) in configurations {
  for bias in [-16.0,0,16]{
   pc.hideNow();v.endHover();layout(before);move(p(before,bias));pump(0.47)
   guard read().desc=="A/A/A/A" else{unscored+=1;continue}
   t0=ProcessInfo.processInfo.systemUptime;evs.removeAll();let old=point;layout(after)
   let early=read();pump(0.25);let mid=read();pump(0.43);let end=read();let originalEvents=evs.joined(separator:">")
   let pre=copy.convertPoint(fromScreen:old)
   move(old);let refreshed=read();pump(0.35);let restored=read()
   let bad=end.header != "-" && end.header != "?" && end.label != end.header && end.label != "-" && end.label != "?"
   if bad{mismatch+=1};scored+=1
   print("resize=\(before)->\(after) bias=\(bias) early=\(early.desc) 250=\(mid.desc) 680=\(end.desc) warmAtSameXY=\(refreshed.desc)->\(restored.desc) physicalNowLocal=\(Int(pre.x)) nativeEvents=0 inputs=\(originalEvents) repeated=\(evs.joined(separator:">"))")
  }
 }
 tick.invalidate();pc.hideNow();copy.orderOut(nil);print("resize n=\(scored) persistent-label/whole-card mismatch=\(mismatch) unscorable=\(unscored)");exit(mismatch>0 ? 1 : unscored>0 ? 2 : 0)
}

var early=0,late=0,good=0,uns=0
for k in 1...n {
 pc.hideNow();v.endHover()
 if mode.contains("layout"){copy.update(items:items,settings:cfg,on:s,centerTiles:true);copy.contentView?.layoutSubtreeIfNeeded()}
 move(place(0,false));pump(0.62)
 let start=read()
 guard start.desc=="A/A/A/A" else{print("NOT_SCORED initial \(start.desc)");uns+=1;continue}
 t0=ProcessInfo.processInfo.systemUptime;evs.removeAll()
 let z=mode.contains("zero"); let b=z ? 2:1, expected=letters[b],dest=place(b,mode.contains("diagonal"))
 if mode.contains("layout") {
  // A model refresh, not a physical pointer movement. Same item count => unchanged outer frame.
  var refresh=items;refresh.swapAt(0,b)
  copy.update(items:refresh,settings:cfg,on:s,centerTiles:true);copy.contentView?.layoutSubtreeIfNeeded()
 } else {move(dest)}
 func centerOffset()->String {
  guard panel.isVisible, let box=v.layer?.sublayers?.first(where:{$0.sublayers?.contains(where:{$0 is CATextLayer})==true}),box.opacity>0.01 else{return "-"}
  let q=copy.convertPoint(toScreen:v.convert(CGPoint(x:box.frame.midX,y:box.frame.midY),to:nil))
  return String(format:"%.1f",q.x-panel.frame.midX)
 }
 let dx=centerOffset(),immediate=read()
 if immediate.desc==expected+"/A/A/A" {early+=1}
 // This input is deliberately injected, not represented as an observed native event.
 if mode.contains("lateAway") {native.onHover?(.away)}
 var seq=["\(elapsed())=\(immediate.desc)"]
 for ms in [20,65,120,220,650,1100] {
  let d=Double(ms)/1000-(ProcessInfo.processInfo.systemUptime-t0);if d>0{pump(d)}
  let x=read();seq.append("\(elapsed())=\(x.desc)")
 }
 let last=read(), expectedFinal=z ? "Z/-/-/-" : "B/B/B/B"
 if last.desc==expected+"/A/A/A" {late+=1} else if last.desc==expectedFinal {good+=1} else {uns+=1}
 print("trial=\(k) initialTipMinusCardCenterX=\(dx) \(seq.joined(separator:" ")) events=\(evs.joined(separator:">"))")
}
print("controller=\(mode) real=window-list/label/card/AX+CG-owner trace=ms:label/header/tile/owner earlyMismatch=\(early) persistentMismatch=\(late) settledCorrect=\(good) unscorable=\(uns)")
pc.hideNow();copy.orderOut(nil)
exit(late>0 || (mode.contains("assertFrames") && early>0) ? 1 : uns>0 ? 2 : 0)
