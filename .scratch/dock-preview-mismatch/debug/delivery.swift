// Diagnostic-only delivery scheduler. Pixels come from the real baseline capturer.
// Do not build into the product. Refuse non-fixture window IDs.
import AppKit
enum Thumbnailer {
    private static func fixture(_ id: CGWindowID) -> String? {
        guard let row=(CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]])?.first,
              let p=(row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let bundle=NSRunningApplication(processIdentifier:p)?.bundleIdentifier else { return nil }
        return ["A","B","C"].first(where:{bundle=="org.local.dockecho.mismatch."+$0})
    }

    static func capture(_ ids:[CGWindowID], maxPoints:CGFloat,
                        allowed: @escaping (CGWindowID) -> Bool = { _ in true },
                        onImage:@escaping(CGWindowID,CGImage)->Void) -> Task<Void, Never>? {
        let behavior=ProcessInfo.processInfo.environment["DE_TEST_ASYNC"] ?? "lateA"
        if behavior=="none" { return nil }
        let permitted: (CGWindowID) -> Bool = { allowed($0) && fixture($0) != nil }
        return BaselineThumbnailer.capture(ids.filter(permitted), maxPoints:maxPoints, allowed:permitted) { id,image in
            guard let t = fixture(id) else { return }
            let delay:Double=(behavior=="late"+t) ? 0.80 : 0.01
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) {
                guard allowed(id), fixture(id) == t else { return }
                let visible=NSApp.windows.compactMap{$0 as? PreviewPanel}.first(where:{$0.isVisible})?.content.subviews.compactMap{$0 as? NSTextField}.first?.stringValue
                let shown=["A","B","C"].first(where:{visible=="DMEcho"+$0}) ?? "-"
                onImage(id,image)
                print("capture-delivered testOwner=\(t) visibleHeader=\(shown) delayMs=\(Int(delay*1000))")
            }
        }
    }
}
