import AppKit
import ApplicationServices
let app=NSApplication.shared
let apps=NSWorkspace.shared.runningApplications
let echo=apps.filter{$0.bundleIdentifier=="com.glazou.DockEcho"}
let dock=apps.filter{$0.bundleIdentifier=="com.apple.dock"}
let allowed=echo+dock
print("AX",AXIsProcessTrusted(),"read-screen",CGPreflightScreenCaptureAccess(),"post",CGPreflightPostEventAccess())
for (index,s) in NSScreen.screens.enumerated(){
 let id=(s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
 print("screen",index,"id",id,CGDisplayIsBuiltin(id) != 0 ? "builtin":"external","scale",s.backingScaleFactor,"quartz",CGDisplayBounds(id))
}
for a in apps where a.bundleURL?.lastPathComponent.lowercased().hasPrefix("cc switch")==true || a.bundleIdentifier?.lowercased().contains("screensharing")==true {
 guard let path=a.bundleURL, let b=a.bundleIdentifier else{continue}
 var w:CFTypeRef?;let ax=AXUIElementCreateApplication(a.processIdentifier)
 let res=AXUIElementCopyAttributeValue(ax,kAXWindowsAttribute as CFString,&w)
 var n=0
 for win in w as? [AXUIElement] ?? [] {
  var sub:CFTypeRef?, size:CFTypeRef?; var dimensions=CGSize.zero
  if AXUIElementCopyAttributeValue(win,kAXSubroleAttribute as CFString,&sub) == .success,
     [kAXStandardWindowSubrole,kAXDialogSubrole].contains(sub as? String ?? ""),
     AXUIElementCopyAttributeValue(win,kAXSizeAttribute as CFString,&size) == .success,
     let v=size, CFGetTypeID(v)==AXValueGetTypeID(), AXValueGetValue(v as! AXValue,.cgSize,&dimensions), dimensions.width>=60,dimensions.height>=40 {n+=1}
 }
 print("case-app",b,"copy-label",FileManager.default.displayName(atPath:path.path),"count",n,"axOK",res == .success)
}
guard let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {exit(2)}
for row in rows {
 guard let pid=row[kCGWindowOwnerPID as String] as? Int32,let a=allowed.first(where:{$0.processIdentifier==pid}),
 let l=row[kCGWindowLayer as String] as? Int, l>=Int(CGWindowLevelForKey(.dockWindow)),
 let d=row[kCGWindowBounds as String] as? NSDictionary,let b=CGRect(dictionaryRepresentation:d) else{continue}
 print(a.bundleIdentifier!,pid,"level",l,"id",row[kCGWindowNumber as String] ?? "-","frame",b)
}
if let d=dock.first {
 let ax=AXUIElementCreateApplication(d.processIdentifier)
 func get(_ e:AXUIElement,_ k:String)->CFTypeRef?{var v:CFTypeRef?;return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil}
 for list in get(ax,kAXChildrenAttribute) as? [AXUIElement] ?? [] where get(list,kAXRoleAttribute) as? String == kAXListRole {
  for tile in get(list,kAXChildrenAttribute) as? [AXUIElement] ?? [] {
   guard let url=get(tile,kAXURLAttribute) as? URL else{continue}
   let n=url.lastPathComponent.lowercased()
   if n.hasPrefix("cc switch") || n.contains("screen sharing") || n.contains("screensharing") {print("native AX tile",url.lastPathComponent,"label",get(tile,kAXTitleAttribute) as? String ?? "-")}
  }
 }
}
