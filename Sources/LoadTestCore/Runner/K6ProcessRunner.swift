import Foundation

public struct K6ProcessResult: Sendable {
    public let startedAt: Date
    public let finishedAt: Date
    public let terminationStatus: Int32

    public init(startedAt: Date, finishedAt: Date, terminationStatus: Int32) {
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.terminationStatus = terminationStatus
    }
}

public struct K6ProcessRunner: Sendable {
    private static let inheritedEnvironmentKeys: Set<String> = [
        "HOME",
        "LANG",
        "LC_ALL",
        "LC_CTYPE",
        "PATH",
        "TMPDIR"
    ]

    public init() {}

    public func run(
        configuration: LoadTestConfiguration,
        targetRPS: Int,
        stepDirectory: URL
    ) async throws -> K6ProcessResult {
        let fileManager = FileManager.default
        guard fileManager.isExecutableFile(atPath: configuration.k6ExecutableURL.path) else {
            throw LoadTestCoreError.invalidConfiguration(
                "k6 실행 파일을 찾을 수 없습니다: \(configuration.k6ExecutableURL.path)"
            )
        }
        guard fileManager.fileExists(atPath: configuration.scriptURL.path) else {
            throw LoadTestCoreError.invalidConfiguration(
                "k6 JavaScript를 찾을 수 없습니다: \(configuration.scriptURL.path)"
            )
        }

        let summaryURL = stepDirectory.appendingPathComponent("summary.json")
        let timeseriesURL = stepDirectory.appendingPathComponent("timeseries.json")
        let stdoutURL = stepDirectory.appendingPathComponent("stdout.log")
        let stderrURL = stepDirectory.appendingPathComponent("stderr.log")
        fileManager.createFile(atPath: stdoutURL.path, contents: nil)
        fileManager.createFile(atPath: stderrURL.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        defer {
            try? stdout.close()
            try? stderr.close()
        }

        let process = Process()
        process.executableURL = configuration.k6ExecutableURL
        process.arguments = [
            "run",
            "--summary-export", summaryURL.path,
            "--out", "json=\(timeseriesURL.path)",
            configuration.scriptURL.path
        ]
        var environment = ProcessInfo.processInfo.environment.filter {
            Self.inheritedEnvironmentKeys.contains($0.key)
        }
        environment.merge(configuration.additionalEnvironment) { _, new in new }
        environment["RATE"] = String(targetRPS)
        environment["DURATION"] = "\(configuration.loadDurationSeconds)s"
        process.environment = environment
        process.standardOutput = stdout
        process.standardError = stderr

        let startedAt = Date()
        let status: Int32 = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { terminated in
                    continuation.resume(returning: terminated.terminationStatus)
                }
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        let result = K6ProcessResult(startedAt: startedAt, finishedAt: Date(), terminationStatus: status)
        return result
    }
}
