import Cocoa
import ApplicationServices
func attr(_ e:AXUIElement,_ key:String) -> CFTypeRef? { var value:CFTypeRef?; return AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success ? value : nil }
let procs = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock")
let apps = NSWorkspace.shared.runningApplications
let px = CGEvent(source:nil)?.location ?? .zero
print("AX=\(AXIsProcessTrusted()) readPointer=\(CGPreflightListenEventAccess()) postPointer=\(CGPreflightPostEventAccess()) capture=\(CGPreflightScreenCaptureAccess()) point=\(px)")
for (i,s) in NSScreen.screens.enumerated() {
 let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
 print("display[\(i)] main=\(id==CGMainDisplayID()) scale=\(s.backingScaleFactor) appkit=\(s.frame) visible=\(s.visibleFrame) quartz=\(CGDisplayBounds(id))")
}
for a in apps where a.executableURL?.lastPathComponent == "DockEcho" {
 let inf = a.bundleURL.flatMap(Bundle.init(url:)); print("DockEcho version=\(inf?.object(forInfoDictionaryKey:"CFBundleShortVersionString") ?? "?") build=\(inf?.object(forInfoDictionaryKey:"CFBundleVersion") ?? "?") pid=\(a.processIdentifier)")
 let ax = AXUIElementCreateApplication(a.processIdentifier)
 print("previewAppAXWindowCount=\((attr(ax,kAXWindowsAttribute) as? [AXUIElement])?.count.description ?? "unknown")")
}
if let p=procs.first {
 let app=AXUIElementCreateApplication(p.processIdentifier)
 var value:CFTypeRef?
 let e=AXUIElementCopyAttributeValue(app,kAXChildrenAttribute as CFString,&value)
 print("DockAXChildren=\(e.rawValue) count=\((value as? [AXUIElement])?.count ?? -1)")
 for el in (value as? [AXUIElement] ?? []) { print("dockListRole=\(attr(el,kAXRoleAttribute) as? String ?? "?") children=\((attr(el,kAXChildrenAttribute) as? [AXUIElement])?.count ?? -1)") }
}
