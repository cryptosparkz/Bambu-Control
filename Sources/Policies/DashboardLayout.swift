import Foundation

enum DashboardLayout {
    static let width: CGFloat = 410

    /// Measure once before showing the popover. Leave space for the arrow and window margins.
    static func openingSize(contentHeight: CGFloat, visibleHeight: CGFloat) -> CGSize {
        let available = visibleHeight.isFinite && visibleHeight > 0 ? visibleHeight : 780
        let limit = min(780, max(1, (available - 54).rounded(.down)))
        let natural = contentHeight.isFinite && contentHeight > 0 ? contentHeight.rounded(.up) : 420
        return CGSize(width: width, height: min(limit, max(320, natural)))
    }

    /// Screen coordinates may be negative or start above the primary display.
    static func settingsOrigin(size: CGSize, in screen: CGRect) -> CGPoint {
        CGPoint(x: max(screen.minX, (screen.midX - size.width / 2).rounded()),
                y: min(screen.maxY - size.height, (screen.midY - size.height / 2).rounded()))
    }
}
