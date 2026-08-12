import Foundation

public enum PrometheusMetricType: String, Sendable {
    case counter
    case gauge
    case histogram
    case summary
    case untyped
    case unknown
}

public struct PrometheusMetadata: Sendable, Equatable {
    public var help: String?
    public var type: PrometheusMetricType

    public init(help: String? = nil, type: PrometheusMetricType = .unknown) {
        self.help = help
        self.type = type
    }
}

public struct PrometheusSample: Sendable, Equatable {
    public let name: String
    public let labels: [String: String]
    public let value: Double
    public let timestamp: Double?

    public init(name: String, labels: [String: String], value: Double, timestamp: Double?) {
        self.name = name
        self.labels = labels
        self.value = value
        self.timestamp = timestamp
    }
}

public struct PrometheusParseWarning: Sendable, Equatable {
    public let line: Int
    public let message: String

    public init(line: Int, message: String) {
        self.line = line
        self.message = message
    }
}

public struct PrometheusDocument: Sendable {
    public let metadata: [String: PrometheusMetadata]
    public let samples: [PrometheusSample]
    public let warnings: [PrometheusParseWarning]

    public init(
        metadata: [String: PrometheusMetadata],
        samples: [PrometheusSample],
        warnings: [PrometheusParseWarning]
    ) {
        self.metadata = metadata
        self.samples = samples
        self.warnings = warnings
    }

    public var metricNames: [String] {
        Array(Set(samples.map(\.name))).sorted()
    }

    public func samples(named name: String) -> [PrometheusSample] {
        samples.filter { $0.name == name }
    }
}
