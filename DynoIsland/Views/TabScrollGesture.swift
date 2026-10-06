import AppKit

/// Lock the whole gesture, including momentum, before moving a page.
struct TabScrollGesture {
    enum Result: Equatable {
        case pass, consume, change(CGFloat), end, step(Int)
    }

    private enum Axis { case undecided, horizontal, vertical }
    private var axis: Axis = .undecided
    private var distanceX: CGFloat = 0
    private var distanceY: CGFloat = 0
    private var lastStepTime: TimeInterval = -.infinity

    mutating func handle(dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase,
                         momentum: NSEvent.Phase, time: TimeInterval) -> Result {
        // The finger's ended event precedes momentum; keep its axis until the next gesture.
        if !momentum.isEmpty { return axis == .horizontal ? .consume : .pass }
        if phase.contains(.began) {
            axis = .undecided
            distanceX = 0
            distanceY = 0
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            return axis == .horizontal ? .end : .pass
        }
        if phase.contains(.began) || phase.contains(.changed) {
            switch axis {
            case .vertical: return .pass
            case .horizontal: return .change(dx)
            case .undecided:
                distanceX += abs(dx)
                distanceY += abs(dy)
                // Bias toward vertical; tiny first-event jitter cannot choose horizontal.
                if distanceY >= 2, distanceY >= distanceX * 0.6 {
                    axis = .vertical
                    return .pass
                }
                if distanceX >= 8, distanceX > distanceY * 2.5 {
                    axis = .horizontal
                    return .change(dx)
                }
                return .pass
            }
        }
        // Ordinary wheels do not have phases. Require an unambiguous horizontal event.
        guard abs(dx) >= 2, abs(dx) > abs(dy) * 2.5 else { return .pass }
        guard time - lastStepTime > 0.35 else { return .consume }
        lastStepTime = time
        return .step(dx < 0 ? 1 : -1)
    }
}
