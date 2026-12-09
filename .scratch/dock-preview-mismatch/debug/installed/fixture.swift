import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let tag=Bundle.main.object(forInfoDictionaryKey:"CFBundleName") as? String ?? ""
guard let n=["AmberProbe":2,"CobaltProbe":1,"EmptyProbe":0][tag], let screen=NSScreen.screens.first else { exit(2) }
var held=[NSWindow]()
for i in 0..<n {
 let window=NSWindow(contentRect:NSRect(x:screen.visibleFrame.midX+CGFloat(i)*22,y:screen.visibleFrame.midY+70,width:190,height:110),styleMask:[.titled,.closable],backing:.buffered,defer:false)
 window.isReleasedWhenClosed=false; window.title=tag+"-T"+String(i+1); window.backgroundColor=tag=="AmberProbe" ? .red:.blue; window.orderBack(nil); held.append(window)
}
app.run()
