import AppKit

/// Holds a scroll-routing decision for a whole trackpad gesture.
///
/// A trackpad scroll arrives as `mayBegin`/`began` → `changed`… → `ended`, then momentum
/// `began` → `changed`… → `ended`. The target is decided once, when the fingers land, and kept
/// for the rest of the gesture and its momentum, so a pan that slides another card under the
/// pointer cannot take over the gesture half-way. A wheel mouse sends no phases: every event
/// decides for itself.
public struct WheelGestureLatch<Target> {
    private var latched: Target?
    private var previousPhase: NSEvent.Phase = []

    public init() {}

    /// The decision the current gesture is holding, if any.
    public var held: Target? { latched }

    public mutating func target(phase: NSEvent.Phase, momentumPhase: NSEvent.Phase,
                                decide: () -> Target) -> Target {
        if phase.isEmpty && momentumPhase.isEmpty { return decide() }
        // `began` right after `mayBegin` is the same touch, already decided.
        let starts = phase.contains(.mayBegin) || (phase.contains(.began) && !previousPhase.contains(.mayBegin))
        if !phase.isEmpty { previousPhase = phase }
        if !starts, let latched { return latched }
        let target = decide()
        latched = target
        return target
    }

    /// Drops the held decision (e.g. its card was closed).
    public mutating func reset() {
        latched = nil
        previousPhase = []
    }
}
