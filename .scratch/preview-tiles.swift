import AppKit

// Probes inspect the real AppKit document; a tile may be scrolled out of view.
extension PreviewPanel {
    var diagnosticTiles: [PreviewTileView] {
        let scroll = content.subviews.compactMap { $0 as? NSScrollView }.first
        return scroll?.documentView?.subviews.compactMap { $0 as? PreviewTileView } ?? []
    }
}
