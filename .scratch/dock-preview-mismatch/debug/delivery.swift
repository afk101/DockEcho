// Diagnostic-only delivery scheduler. Pixels come from the real baseline capturer.
// Do not build into the product. Refuse non-fixture window IDs.
import AppKit
enum Thumbnailer {
    static func capture(_ ids:[CGWindowID], maxPoints:CGFloat, onImage:@escaping(CGWindowID,CGImage)->Void) {
        let behavior=ProcessInfo.processInfo.environment["DE_TEST_ASYNC"] ?? "lateA"
        if behavior=="none" { return }
        BaselineThumbnailer.capture(ids,maxPoints:maxPoints) { id,image in
            guard let row=(CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]])?.first,
                  let p=(row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let bundle=NSRunningApplication(processIdentifier:p)?.bundleIdentifier,
                  let t=["A","B","C"].first(where:{bundle=="org.local.dockecho.mismatch."+$0}) else {return}
            let delay:Double=(behavior=="late"+t) ? 0.80 : 0.01
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) {
                let visible=NSApp.windows.compactMap{$0 as? PreviewPanel}.first(where:{$0.isVisible})?.content.subviews.compactMap{$0 as? NSTextField}.first?.stringValue
                let shown=["A","B","C"].first(where:{visible=="DMEcho"+$0}) ?? "-"
                onImage(id,image)
                print("capture-delivered testOwner=\(t) visibleHeader=\(shown) delayMs=\(Int(delay*1000))")
            }
        }
    }
}
