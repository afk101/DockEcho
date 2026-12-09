import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let name=Bundle.main.object(forInfoDictionaryKey:"CFBundleName") as? String ?? ""
let colors=["DMEchoA":NSColor.red, "DMEchoB":NSColor.green, "DMEchoC":NSColor.blue]
guard let c=colors[name], let screen=NSScreen.screens.first else {exit(2)}
let f=screen.visibleFrame
let w=NSWindow(contentRect:NSRect(x:f.midX-110,y:f.midY+60,width:220,height:120),styleMask:[.titled,.closable],backing:.buffered,defer:false)
w.isReleasedWhenClosed=false; w.title=name+"-test"; w.backgroundColor=c; w.orderBack(nil)
app.run()
