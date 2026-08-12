import Foundation

/// A deterministic axis domain and tick set for the report and Swift Charts.
///
/// The scale deliberately uses finite input values only and rounds the domain
/// to a small set of human-friendly 1/2/5 steps. This keeps charts comparable
/// when a new sample changes the observed minimum or maximum slightly.
public struct StableChartScale: Equatable, Sendable {
    public let domain: ClosedRange<Double>
    public let ticks: [Double]
    public let step: Double

    public static let percent = fixed(domain: 0...100, intervalCount: 5)

    private init(domain: ClosedRange<Double>, step: Double, ticks: [Double]) {
        self.domain = domain
        self.step = step
        self.ticks = ticks
    }

    /// Builds a scale from observed values. Non-negative metrics include zero
    /// as the lower bound by default so capacity charts do not float above it.
    public static func make(
        values: [Double],
        nonNegative: Bool = true,
        targetIntervals: Int = 5,
        paddingRatio: Double = 0.12
    ) -> StableChartScale {
        let finite = values.filter(\.isFinite)
        guard let minimum = finite.min(), let maximum = finite.max() else {
            return fallback(nonNegative: nonNegative)
        }
        return make(
            minimum: minimum,
            maximum: maximum,
            nonNegative: nonNegative,
            targetIntervals: targetIntervals,
            paddingRatio: paddingRatio
        )
    }

    /// Builds a scale from explicit bounds. Bounds are treated as observed
    /// limits and receive the same padding/nice-rounding as value-based axes.
    public static func make(
        bounds: ClosedRange<Double>,
        nonNegative: Bool = true,
        targetIntervals: Int = 5,
        paddingRatio: Double = 0.12
    ) -> StableChartScale {
        let minimum = min(bounds.lowerBound, bounds.upperBound)
        let maximum = max(bounds.lowerBound, bounds.upperBound)
        guard minimum.isFinite, maximum.isFinite else {
            return fallback(nonNegative: nonNegative)
        }
        return make(
            minimum: minimum,
            maximum: maximum,
            nonNegative: nonNegative,
            targetIntervals: targetIntervals,
            paddingRatio: paddingRatio
        )
    }

    /// Builds an intentionally fixed scale, used for percentage metrics.
    public static func fixed(
        domain: ClosedRange<Double>,
        intervalCount: Int = 5
    ) -> StableChartScale {
        let lower = domain.lowerBound
        let upper = domain.upperBound
        guard lower.isFinite, upper.isFinite, upper > lower else {
            return StableChartScale(domain: 0...1, step: 0.2, ticks: [0, 0.2, 0.4, 0.6, 0.8, 1])
        }

        let count = max(1, min(intervalCount, 20))
        let step = (upper - lower) / Double(count)
        guard step.isFinite, step > 0 else {
            return StableChartScale(domain: 0...1, step: 0.2, ticks: [0, 0.2, 0.4, 0.6, 0.8, 1])
        }
        let ticks = (0...count).map { index in
            lower + (upper - lower) * Double(index) / Double(count)
        }
        return StableChartScale(domain: domain, step: step, ticks: ticks)
    }

    public static func formatTick(_ value: Double, step: Double) -> String {
        guard value.isFinite else { return "N/A" }
        let magnitude = abs(value)
        if magnitude >= 1_000_000 || (magnitude > 0 && magnitude < 0.001) {
            return String(format: "%.2e", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        let safeStep = step.isFinite && step > 0 ? step : 1
        let decimalPlaces = max(0, min(6, Int(ceil(-log10(safeStep)))))
        return String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), decimalPlaces, value)
    }

    private static func make(
        minimum: Double,
        maximum: Double,
        nonNegative: Bool,
        targetIntervals: Int,
        paddingRatio: Double
    ) -> StableChartScale {
        var lower = min(minimum, maximum)
        var upper = max(minimum, maximum)
        if nonNegative {
            lower = 0
            upper = max(0, upper)
        }

        let intervals = max(2, min(targetIntervals, 10))
        let ratio = paddingRatio.isFinite ? max(0.12, paddingRatio) : 0.12
        let observedSpan = upper - lower

        let paddedLower: Double
        let paddedUpper: Double
        if observedSpan.isFinite, observedSpan > 0 {
            let padding = max(observedSpan * ratio, Double.leastNonzeroMagnitude)
            paddedLower = nonNegative ? 0 : lower - padding
            paddedUpper = upper + padding
        } else {
            // A single value still needs a visible range. Keep very small
            // values small, while giving an all-zero metric a useful domain.
            let magnitude = max(abs(upper), Double.leastNonzeroMagnitude)
            let padding = upper == 0 ? 1 : max(magnitude * ratio, Double.leastNonzeroMagnitude)
            paddedLower = nonNegative ? 0 : lower - padding
            paddedUpper = upper + padding
        }

        guard paddedLower.isFinite, paddedUpper.isFinite, paddedUpper > paddedLower else {
            return fallback(nonNegative: nonNegative)
        }

        var span = paddedUpper - paddedLower
        if !span.isFinite || span <= 0 {
            span = max(abs(paddedLower), abs(paddedUpper))
        }
        guard span.isFinite, span > 0 else {
            return fallback(nonNegative: nonNegative)
        }

        let roughStep = span / Double(intervals)
        let step = niceStep(
            roughStep,
            lower: paddedLower,
            upper: paddedUpper,
            targetIntervals: intervals
        )
        guard step.isFinite, step > 0 else {
            return fallback(nonNegative: nonNegative)
        }

        let roundedLower = roundedBound(
            paddedLower,
            step: step,
            rounding: floor,
            nonNegative: nonNegative
        )
        let roundedUpper = roundedBound(
            paddedUpper,
            step: step,
            rounding: ceil,
            nonNegative: false
        )
        guard roundedLower.isFinite, roundedUpper.isFinite, roundedUpper > roundedLower else {
            return fallback(nonNegative: nonNegative)
        }

        let countValue = (roundedUpper - roundedLower) / step
        guard countValue.isFinite, countValue >= 1, countValue <= 100 else {
            return fallback(nonNegative: nonNegative)
        }
        let count = max(1, Int(countValue.rounded()))
        let ticks = (0...count).compactMap { index -> Double? in
            let value = roundedLower + Double(index) * step
            return value.isFinite ? value : nil
        }
        guard ticks.count == count + 1,
              let first = ticks.first,
              let last = ticks.last,
              last > first else {
            return fallback(nonNegative: nonNegative)
        }

        return StableChartScale(
            domain: first...last,
            step: step,
            ticks: ticks
        )
    }

    private static func fallback(nonNegative: Bool) -> StableChartScale {
        if nonNegative {
            return StableChartScale(domain: 0...1, step: 0.2, ticks: [0, 0.2, 0.4, 0.6, 0.8, 1])
        }
        return StableChartScale(domain: -1...1, step: 0.5, ticks: [-1, -0.5, 0, 0.5, 1])
    }

    private static func niceStep(
        _ roughStep: Double,
        lower: Double,
        upper: Double,
        targetIntervals: Int
    ) -> Double {
        guard roughStep.isFinite, roughStep > 0 else { return .nan }
        let exponent = floor(log10(roughStep))
        guard exponent.isFinite else { return roughStep }

        var best: (step: Double, score: Double, distance: Double)?
        for exponentOffset in -1...1 {
            let candidateExponent = exponent + Double(exponentOffset)
            guard candidateExponent >= -323, candidateExponent <= 308 else { continue }
            let power = pow(10, candidateExponent)
            guard power.isFinite, power > 0 else { continue }

            for multiplier in [1.0, 2.0, 5.0] {
                let candidate = multiplier * power
                guard candidate.isFinite, candidate > 0 else { continue }
                let lowerMultiple = lower / candidate
                let upperMultiple = upper / candidate
                guard lowerMultiple.isFinite, upperMultiple.isFinite else { continue }
                let roundedLower = floor(lowerMultiple) * candidate
                let roundedUpper = ceil(upperMultiple) * candidate
                guard roundedLower.isFinite, roundedUpper.isFinite,
                      roundedUpper > roundedLower else { continue }
                let intervalCount = (roundedUpper - roundedLower) / candidate
                guard intervalCount.isFinite, intervalCount >= 1, intervalCount <= 100 else { continue }
                let score = abs(intervalCount - Double(targetIntervals))
                let distance = abs(log(candidate / roughStep))
                if best == nil || score < best!.score
                    || (score == best!.score && distance < best!.distance) {
                    best = (candidate, score, distance)
                }
            }
        }
        return best?.step ?? roughStep
    }

    private static func roundedBound(
        _ value: Double,
        step: Double,
        rounding: (Double) -> Double,
        nonNegative: Bool
    ) -> Double {
        if nonNegative, value <= 0 { return 0 }
        let quotient = value / step
        guard quotient.isFinite else { return value }
        let rounded = rounding(quotient) * step
        return rounded.isFinite ? rounded : value
    }
}
