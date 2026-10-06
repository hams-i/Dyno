import CoreGraphics

struct DockWindowGeometry {
    var layer: Int
    var bounds: CGRect
}

enum MissionControlGeometry {
    /// Dock's animated desktop layer was measured on this Mac. Horizontal Space slides
    /// keep desktop scale at 1 and do not create Mission Control's display overlays.
    static func progress(windows: [DockWindowGeometry], displays: [CGRect], homeDisplay: CGRect) -> CGFloat {
        let hasOverlay = windows.contains { window in
            (16...25).contains(window.layer)
                && window.bounds.intersection(homeDisplay).width >= homeDisplay.width * 0.9
                && window.bounds.intersection(homeDisplay).height >= homeDisplay.height * 0.9
        }
        guard hasOverlay else { return 0 }
        var desktopScales: [CGFloat] = []
        for window in windows where window.layer == -2_147_483_622 {
            guard let display = displays.first(where: { $0.contains(CGPoint(x: window.bounds.midX, y: window.bounds.midY)) }) else { continue }
            let sx = window.bounds.width / display.width
            let sy = window.bounds.height / display.height
            guard sx > 0.02, sx <= 1.01, abs(sx - sy) < 0.03 else { continue }
            desktopScales.append(min(1, sx))
        }
        if let scale = desktopScales.min() { return max(0, min(1, 1 - scale)) }
        // At the resting overview, Dock removes its animated desktop windows.
        return 1
    }

    static func frame(rest: CGRect, progress: CGFloat) -> CGRect {
        var frame = rest
        frame.origin.y += (rest.height + 8) * max(0, min(1, progress))
        return frame
    }
}
