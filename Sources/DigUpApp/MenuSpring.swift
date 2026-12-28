// Adapted from Aeastr/Portal 7.2.0 Experimental/MenuBar/{Motion,Content}.swift.
// Copyright (c) 2025 Aether, MIT. See Resources/Acknowledgements.txt.
import Foundation

struct MenuSpring {
    // Below a tenth of a Retina pixel even on the longest return.
    static let returnTolerance = 0.0002
    var value = 0.0
    var target = 0.0
    var velocity = 0.0
    var settled: Bool { value == target && velocity == 0 }

    mutating func animate(to end: Double) {
        target = end
        // A fast flick landing on a stop should not cross into the next gesture.
        let limit = abs(end - value) * 20
        velocity = max(-limit, min(limit, velocity))
    }

    mutating func tick(_ dt: Double, rate: Double? = nil) {
        guard !settled else { return }
        let rate = rate ?? (target == 0 ? 21.0 : 22.0)
        let distance = value - target
        let slope = velocity + rate * distance
        let decay = exp(-rate * dt)
        value = target + (distance + slope * dt) * decay
        velocity = (velocity - rate * slope * dt) * decay
        if abs(value - target) < (target == 0 ? Self.returnTolerance : 0.001) && abs(velocity) < 0.03 {
            value = target
            velocity = 0
        }
    }

    var progress: Double { min(1, max(0, value)) }
    var scale: Double { 0.06 + 0.94 * progress }
    var opacity: Double { min(1, progress * 1.35) }
}
