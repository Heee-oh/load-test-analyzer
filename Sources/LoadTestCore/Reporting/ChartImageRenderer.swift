import AppKit
import Foundation

struct ReportChartSeries {
    enum Axis {
        case left
        case right
    }

    let name: String
    let color: NSColor
    let axis: Axis
    let segments: [[(x: Double, y: Double)]]

    var points: [(x: Double, y: Double)] { segments.flatMap { $0 } }

    init(
        name: String,
        color: NSColor,
        axis: Axis,
        points: [(x: Double, y: Double)]
    ) {
        self.name = name
        self.color = color
        self.axis = axis
        segments = points.isEmpty ? [] : [points]
    }

    init(
        name: String,
        color: NSColor,
        axis: Axis,
        segments: [[(x: Double, y: Double)]]
    ) {
        self.name = name
        self.color = color
        self.axis = axis
        self.segments = segments.filter { !$0.isEmpty }
    }
}

struct ChartImageRenderer {
    private let width = 1_200
    private let height = 700

    func render(
        title: String,
        xLabel: String,
        xDomain: ClosedRange<Double>? = nil,
        leftLabel: String,
        rightLabel: String? = nil,
        leftDomain: ClosedRange<Double>? = nil,
        rightDomain: ClosedRange<Double>? = nil,
        series: [ReportChartSeries],
        to url: URL
    ) throws {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw LoadTestCoreError.reportGenerationFailed("PNG bitmap을 만들 수 없습니다.")
        }

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            NSGraphicsContext.restoreGraphicsState()
            throw LoadTestCoreError.reportGenerationFailed("PNG graphics context를 만들 수 없습니다.")
        }
        NSGraphicsContext.current = context
        draw(
            title: title,
            xLabel: xLabel,
            xDomain: xDomain,
            leftLabel: leftLabel,
            rightLabel: rightLabel,
            leftDomain: leftDomain,
            rightDomain: rightDomain,
            series: series
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw LoadTestCoreError.reportGenerationFailed("PNG 인코딩에 실패했습니다.")
        }
        try data.write(to: url, options: .atomic)
    }

    private func draw(
        title: String,
        xLabel: String,
        xDomain: ClosedRange<Double>?,
        leftLabel: String,
        rightLabel: String?,
        leftDomain: ClosedRange<Double>?,
        rightDomain: ClosedRange<Double>?,
        series: [ReportChartSeries]
    ) {
        let canvas = NSRect(x: 0, y: 0, width: width, height: height)
        NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
        canvas.fill()

        let plot = NSRect(x: 112, y: 108, width: rightLabel == nil ? 1_035 : 956, height: 472)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 23, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1)
        ]
        title.draw(at: NSPoint(x: plot.minX, y: 645), withAttributes: titleAttributes)

        let allX = series.flatMap(\.points).map(\.x)
        let leftY = series.filter { $0.axis == .left }.flatMap(\.points).map(\.y)
        let rightY = series.filter { $0.axis == .right }.flatMap(\.points).map(\.y)
        let hasFiniteX = allX.contains(where: \.isFinite)
        let hasFiniteY = (leftY + rightY).contains(where: \.isFinite)
        guard hasFiniteX, hasFiniteY else {
            drawEmptyState(in: plot)
            return
        }
        let xScale = stableScale(values: allX, explicitDomain: xDomain)
            ?? StableChartScale.make(values: [])
        let leftScale = stableScale(values: leftY, explicitDomain: leftDomain)
        let rightScale = stableScale(values: rightY, explicitDomain: rightDomain)
        drawGrid(plot: plot, leftScale: leftScale, rightScale: rightScale)
        drawLabels(
            plot: plot,
            xLabel: xLabel,
            leftLabel: leftLabel,
            rightLabel: rightLabel,
            xScale: xScale,
            leftScale: leftScale,
            rightScale: rightScale
        )

        for item in series where !item.points.isEmpty {
            guard let yScale = item.axis == .left ? leftScale : rightScale else { continue }
            for segment in item.segments {
                let locations = segment
                    .filter { $0.x.isFinite && $0.y.isFinite }
                    .sorted(by: { $0.x < $1.x })
                    .map { point in
                    NSPoint(
                        x: scale(point.x, range: xScale.domain, output: plot.minX...plot.maxX),
                        y: scale(point.y, range: yScale.domain, output: plot.minY...plot.maxY)
                    )
                }
                guard !locations.isEmpty else { continue }
                let path = NSBezierPath()
                path.lineWidth = 2.5
                path.lineJoinStyle = .round
                for (index, location) in locations.enumerated() {
                    index == 0 ? path.move(to: location) : path.line(to: location)
                }
                item.color.setStroke()
                path.stroke()

                if locations.count <= 80 || locations.count == 1 {
                    item.color.setFill()
                    for location in locations {
                        NSBezierPath(ovalIn: NSRect(x: location.x - 3, y: location.y - 3, width: 6, height: 6)).fill()
                    }
                }
            }
        }
        drawLegend(
            series: series.filter { item in
                item.points.contains { $0.x.isFinite && $0.y.isFinite }
            },
            origin: NSPoint(x: plot.minX, y: 620)
        )
    }

    private func drawGrid(
        plot: NSRect,
        leftScale: StableChartScale?,
        rightScale: StableChartScale?
    ) {
        NSColor(calibratedWhite: 0.86, alpha: 1).setStroke()
        guard let axisScale = leftScale ?? rightScale else { return }
        for tick in axisScale.ticks {
            let y = scale(tick, range: axisScale.domain, output: plot.minY...plot.maxY)
            let path = NSBezierPath()
            path.lineWidth = 1
            path.move(to: NSPoint(x: plot.minX, y: y))
            path.line(to: NSPoint(x: plot.maxX, y: y))
            path.stroke()
        }
        NSColor(calibratedWhite: 0.58, alpha: 1).setStroke()
        NSBezierPath(rect: plot).stroke()
    }

    private func drawLabels(
        plot: NSRect,
        xLabel: String,
        leftLabel: String,
        rightLabel: String?,
        xScale: StableChartScale,
        leftScale: StableChartScale?,
        rightScale: StableChartScale?
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.36, alpha: 1)
        ]
        if let leftScale {
            for value in leftScale.ticks {
                let y = scale(value, range: leftScale.domain, output: plot.minY...plot.maxY)
                StableChartScale.formatTick(value, step: leftScale.step).draw(
                    in: NSRect(x: 18, y: y - 8, width: 82, height: 18),
                    withAttributes: attributes
                )
            }
        }
        if let rightScale {
            for value in rightScale.ticks {
                let y = scale(value, range: rightScale.domain, output: plot.minY...plot.maxY)
                StableChartScale.formatTick(value, step: rightScale.step).draw(
                    in: NSRect(x: plot.maxX + 10, y: y - 8, width: 85, height: 18),
                    withAttributes: attributes
                )
            }
        }
        for value in xScale.ticks {
            let x = scale(value, range: xScale.domain, output: plot.minX...plot.maxX)
            StableChartScale.formatTick(value, step: xScale.step).draw(
                in: NSRect(x: x - 30, y: 78, width: 70, height: 18),
                withAttributes: attributes
            )
        }
        let axisAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.2, alpha: 1)
        ]
        xLabel.draw(in: NSRect(x: plot.midX - 100, y: 35, width: 200, height: 22), withAttributes: axisAttributes)
        if leftScale != nil {
            drawVerticalLabel(leftLabel, x: 20, plot: plot, clockwise: true, attributes: axisAttributes)
        }
        if let rightLabel, rightScale != nil {
            drawVerticalLabel(rightLabel, x: 1_180, plot: plot, clockwise: false, attributes: axisAttributes)
        }
    }

    private func drawVerticalLabel(
        _ label: String,
        x: CGFloat,
        plot: NSRect,
        clockwise: Bool,
        attributes: [NSAttributedString.Key: Any]
    ) {
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: x, yBy: plot.midY)
        transform.rotate(byDegrees: clockwise ? 90 : -90)
        transform.concat()
        label.draw(
            in: NSRect(x: -110, y: -10, width: 220, height: 20),
            withAttributes: attributes
        )
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawLegend(series: [ReportChartSeries], origin: NSPoint) {
        var x = origin.x
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor(calibratedWhite: 0.2, alpha: 1)
        ]
        for item in series {
            item.color.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: origin.y, width: 16, height: 5), xRadius: 2, yRadius: 2).fill()
            item.name.draw(at: NSPoint(x: x + 22, y: origin.y - 6), withAttributes: attributes)
            x += CGFloat(max(105, item.name.count * 8 + 40))
        }
    }

    private func drawEmptyState(in plot: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.46, alpha: 1)
        ]
        "N/A — 수집된 metric이 없습니다.".draw(
            at: NSPoint(x: plot.midX - 130, y: plot.midY),
            withAttributes: attributes
        )
    }

    private func stableScale(
        values: [Double],
        explicitDomain: ClosedRange<Double>?
    ) -> StableChartScale? {
        if let explicitDomain {
            if explicitDomain.lowerBound == 0, explicitDomain.upperBound == 100 {
                return .percent
            }
            return StableChartScale.make(
                bounds: explicitDomain,
                nonNegative: explicitDomain.lowerBound >= 0
            )
        }
        guard values.contains(where: \.isFinite) else { return nil }
        return StableChartScale.make(
            values: values,
            nonNegative: values.filter(\.isFinite).allSatisfy { $0 >= 0 }
        )
    }

    private func scale(
        _ value: Double,
        range: ClosedRange<Double>,
        output: ClosedRange<CGFloat>
    ) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard value.isFinite, span.isFinite, span > 0 else {
            return (output.lowerBound + output.upperBound) / 2
        }
        let ratio = (value - range.lowerBound) / span
        guard ratio.isFinite else {
            return (output.lowerBound + output.upperBound) / 2
        }
        let clampedRatio = min(1, max(0, ratio))
        return output.lowerBound + CGFloat(clampedRatio) * (output.upperBound - output.lowerBound)
    }
}
