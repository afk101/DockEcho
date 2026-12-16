import AppKit

/// Only the window that supplied this enlargement. Never substitute a frame match,
/// a cached permission success or a different window of the same installation.
struct PreviewZoomSource {
    let owner: WindowSearchApp
    let target: MoveTarget
    let context: WindowSearchContext
    let sourceDisplay: String

    /// Check the same session around each suspension: before discovery, before
    /// the pixel request (via allowed) and again before replacing the image.
    @MainActor func refreshedImage(while expanded: @escaping () -> Bool,
        capture: @MainActor (MoveTarget, @MainActor () async -> Bool) async -> CGImage?,
        verify: @escaping @MainActor (Self) async -> Bool = { source in
            await Task.detached(priority: .utility) { source.verified() }.value
        }) async -> CGImage? {
        @MainActor func allowed() async -> Bool {
            guard !Task.isCancelled, expanded(), await verify(self) else { return false }
            return !Task.isCancelled && expanded()
        }
        guard await allowed(), let image = await capture(target, allowed), await allowed() else { return nil }
        return image
    }

    /// Called off the pointer path. Reuse the title-free AX frame check and ask
    /// WindowServer about this ID alone, including its current sharing state.
    func verified(access: WindowPinAccess = WindowPinAccess(),
                  number: (AXUIElement) -> CGWindowID = AX.windowID,
                  describe: (CGWindowID) -> [String: Any]? = description) -> Bool {
        guard target.windowID != 0, target.pid == owner.pid, access.current(owner),
              owner.process?.isHidden != true, context.allows(owner),
              let members = access.windows(target.pid), target.isListed(in: members, currentID: number(target.element)),
              let height = context.policy.displays.first?.frame.height,
              let frame = access.frame(target.element, target.pid, height), context.source(at: frame)?.id == sourceDisplay,
              access.minimized(target.element) == false,
              let row = describe(target.windowID), WindowPairAccess.visible(row, for: target) else { return false }
        // A drag can move the window onto a protected display before AX catches up.
        guard let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds),
              context.source(at: ScreenGeometry.cocoa(fromQuartz: rect, primaryHeight: height))?.id == sourceDisplay,
              let sharing = row[kCGWindowSharingState as String] as? UInt32 else { return false }
        return sharing == CGWindowSharingType.readOnly.rawValue || sharing == CGWindowSharingType.readWrite.rawValue
    }

    private static func description(_ id: CGWindowID) -> [String: Any]? {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              rows.count == 1 else { return nil }
        return rows.first
    }
}
