import Foundation

public final class CASpringAnimation: CABasicAnimation {
    public var mass: CGFloat = 1
    public var stiffness: CGFloat = 100
    public var damping: CGFloat = 10
    public var initialVelocity: CGFloat = 0

    public var settlingDuration: CFTimeInterval {
        guard let response else { return 0 }
        // Use an envelope so a passing zero crossing cannot end a ringing spring.
        var high = 1 / response.frequency
        while high < 60 && response.envelope(high) > 0.00075 { high *= 2 }
        guard response.envelope(high) <= 0.00075 else { return high }
        var low = 0.0
        for _ in 0..<32 {
            let middle = (low + high) / 2
            if response.envelope(middle) > 0.00075 { low = middle }
            else { high = middle }
        }
        return high
    }

    var dynamics: ((Double) -> Double)? {
        response.map { response in { time in 1 - response.error(time) } }
    }

    @_spi(WindowsHosting) public func timingFunction(duration: TimeInterval) -> CAMediaTimingFunction? {
        guard let response else { return nil }
        return CAMediaTimingFunction { fraction in 1 - response.error(fraction * duration) }
    }

    private var response: Response? {
        guard mass > 0, stiffness > 0, damping > 0 else { return nil }
        let frequency = sqrt(stiffness / mass)
        let decay = damping / (2 * mass)
        let velocity = initialVelocity
        guard [frequency, decay, velocity].allSatisfy(\.isFinite), frequency > 0, decay > 0 else { return nil }
        let difference = frequency * frequency - decay * decay
        if abs(difference) <= frequency * frequency * 1e-8 {
            let coefficient = decay - velocity
            return Response(frequency: frequency, error: { t in exp(-decay * t) * (1 + coefficient * t) },
                            envelope: { t in exp(-decay * t) * (1 + abs(coefficient) * t) })
        }
        if difference > 0 {
            let angular = sqrt(difference)
            let coefficient = (decay - velocity) / angular
            return Response(frequency: frequency, error: { t in
                exp(-decay * t) * (cos(angular * t) + coefficient * sin(angular * t))
            }, envelope: { t in hypot(1, coefficient) * exp(-decay * t) })
        }
        let separation = sqrt(-difference)
        let slow = -frequency * frequency / (decay + separation)
        let fast = -decay - separation
        let a = (-velocity - fast) / (slow - fast)
        return Response(frequency: frequency, error: { t in a * exp(slow * t) + (1 - a) * exp(fast * t) },
                        envelope: { t in abs(a) * exp(slow * t) + abs(1 - a) * exp(fast * t) })
    }

    private struct Response: Sendable {
        let frequency: Double
        let error: @Sendable (Double) -> Double
        let envelope: @Sendable (Double) -> Double
    }
}
