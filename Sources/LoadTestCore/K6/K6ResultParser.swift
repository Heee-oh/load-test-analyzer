import Foundation

public struct K6ResultParser: Sendable {
    public init() {}

    public func parse(
        timeseriesURL: URL,
        targetRPS: Int,
        loadStartedAt: Date,
        durationSeconds: Double,
        exitCode: Int32 = 0
    ) throws -> K6StepSummary {
        var requestTimestamps: [Date] = []
        var durations: [(Date, Double)] = []
        var failures: [(Date, Double)] = []
        var vus: [(Date, Double)] = []
        var dropped: [(Date, Double)] = []

        try forEachLine(at: timeseriesURL) { line in
            guard let data = line.data(using: .utf8),
                  let event = try? JSONDecoder().decode(K6Event.self, from: data),
                  event.type == "Point",
                  let point = event.data,
                  let value = point.value,
                  let timestampText = point.time,
                  let timestamp = Self.parseDate(timestampText),
                  isLoadPoint(point) else { return }

            switch event.metric {
            case "http_reqs":
                let count = max(1, Int(value.rounded()))
                requestTimestamps.append(contentsOf: repeatElement(timestamp, count: count))
            case "http_req_duration":
                durations.append((timestamp, value))
            case "http_req_failed":
                failures.append((timestamp, value))
            case "vus":
                vus.append((timestamp, value))
            case "dropped_iterations":
                dropped.append((timestamp, value))
            default:
                break
            }
        }

        let effectiveLoadStart = [
            vus.filter { $0.1 > 0 }.map(\.0).min(),
            requestTimestamps.min(),
            durations.map(\.0).min()
        ].compactMap { $0 }.min() ?? loadStartedAt
        let loadEnd = effectiveLoadStart.addingTimeInterval(durationSeconds)
        let isInLoadWindow: (Date) -> Bool = { timestamp in
            timestamp >= effectiveLoadStart && timestamp < loadEnd
        }
        requestTimestamps = requestTimestamps.filter(isInLoadWindow)
        durations = durations.filter { isInLoadWindow($0.0) }
        failures = failures.filter { isInLoadWindow($0.0) }
        vus = vus.filter { isInLoadWindow($0.0) }
        dropped = dropped.filter { isInLoadWindow($0.0) }

        let timeSeries = buildTimeSeries(
            requestTimestamps: requestTimestamps,
            durations: durations,
            vus: vus,
            loadStartedAt: effectiveLoadStart,
            durationSeconds: durationSeconds
        )
        let durationValues = durations.map(\.1).sorted()
        let activeVUs = vus.map(\.1).max()
        let actualRPS = durationSeconds > 0 ? Double(requestTimestamps.count) / durationSeconds : nil
        let errorRate = failures.isEmpty
            ? nil
            : failures.map(\.1).reduce(0, +) / Double(failures.count) * 100

        return K6StepSummary(
            targetRPS: targetRPS,
            actualRPS: actualRPS,
            p50Milliseconds: percentile(0.50, sortedValues: durationValues),
            p95Milliseconds: percentile(0.95, sortedValues: durationValues),
            p99Milliseconds: percentile(0.99, sortedValues: durationValues),
            errorRatePercent: errorRate,
            activeVUsMaximum: activeVUs,
            droppedIterations: dropped.map(\.1).reduce(0, +),
            durationSeconds: durationSeconds,
            timeSeries: timeSeries,
            exitCode: exitCode
        )
    }

    private func buildTimeSeries(
        requestTimestamps: [Date],
        durations: [(Date, Double)],
        vus: [(Date, Double)],
        loadStartedAt: Date,
        durationSeconds: Double
    ) -> [K6TimeSeriesPoint] {
        let binCount = max(1, Int(ceil(durationSeconds)))
        var requestsByBin = Array(repeating: 0, count: binCount)
        var durationsByBin = Array(repeating: [Double](), count: binCount)
        var vusByBin = Array(repeating: [Double](), count: binCount)

        for timestamp in requestTimestamps {
            if let bin = binIndex(timestamp, start: loadStartedAt, count: binCount) {
                requestsByBin[bin] += 1
            }
        }
        for (timestamp, value) in durations {
            if let bin = binIndex(timestamp, start: loadStartedAt, count: binCount) {
                durationsByBin[bin].append(value)
            }
        }
        for (timestamp, value) in vus {
            if let bin = binIndex(timestamp, start: loadStartedAt, count: binCount) {
                vusByBin[bin].append(value)
            }
        }

        return (0..<binCount).map { index in
            let values = durationsByBin[index].sorted()
            let binDuration = min(1, max(0, durationSeconds - Double(index)))
            return K6TimeSeriesPoint(
                timestamp: loadStartedAt.addingTimeInterval(Double(index)),
                elapsedSeconds: Double(index),
                actualRPS: binDuration > 0 ? Double(requestsByBin[index]) / binDuration : nil,
                p95Milliseconds: percentile(0.95, sortedValues: values),
                p99Milliseconds: percentile(0.99, sortedValues: values),
                activeVUs: vusByBin[index].max()
            )
        }
    }

    private func binIndex(_ timestamp: Date, start: Date, count: Int) -> Int? {
        let elapsed = timestamp.timeIntervalSince(start)
        guard elapsed >= 0 else { return nil }
        let index = Int(elapsed.rounded(.down))
        return index < count ? index : nil
    }

    private func percentile(_ quantile: Double, sortedValues: [Double]) -> Double? {
        guard !sortedValues.isEmpty else { return nil }
        if sortedValues.count == 1 { return sortedValues[0] }
        let position = quantile * Double(sortedValues.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        if lower == upper { return sortedValues[lower] }
        return sortedValues[lower] + (sortedValues[upper] - sortedValues[lower]) * (position - Double(lower))
    }

    private func isLoadPoint(_ point: K6Point) -> Bool {
        guard let group = point.tags?["group"] else { return true }
        return !group.hasPrefix("::setup") && !group.hasPrefix("::teardown")
    }

    private func forEachLine(at url: URL, process: (String) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var buffer = Data()
        while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[..<newline]
                if let text = String(data: line, encoding: .utf8) { process(text) }
                buffer.removeSubrange(...newline)
            }
        }
        if !buffer.isEmpty, let text = String(data: buffer, encoding: .utf8) { process(text) }
    }

    private static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

private struct K6Event: Decodable {
    let type: String
    let metric: String
    let data: K6Point?
}

private struct K6Point: Decodable {
    let time: String?
    let value: Double?
    let tags: [String: String]?
}
