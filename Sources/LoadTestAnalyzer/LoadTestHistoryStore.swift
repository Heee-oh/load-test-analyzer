import Foundation
import LoadTestCore

struct LoadTestHistoryItem: Identifiable, Equatable, Sendable {
    let record: LoadTestRunRecord
    let directoryURL: URL
    let title: String
    let notes: String

    var id: String { record.runID }

    var displayTitle: String {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? record.runID : value
    }
}

struct LoadTestHistoryScan: Sendable {
    let items: [LoadTestHistoryItem]
    let warnings: [String]
}

struct LoadTestHistoryStore: Sendable {
    private let metadataFileName = "history-metadata.json"

    func scan(rootURL: URL) throws -> LoadTestHistoryScan {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) else {
            return LoadTestHistoryScan(items: [], warnings: [])
        }
        guard isDirectory.boolValue else {
            throw HistoryError.invalidRoot
        }

        let children = try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        var items: [LoadTestHistoryItem] = []
        var warnings: [String] = []
        for directory in children {
            do {
                let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true, hasResultMarker(in: directory) else {
                    continue
                }
                let validatedDirectory = try validatedRunDirectory(
                    directory,
                    rootURL: rootURL,
                    expectedRunID: directory.lastPathComponent
                )
                let record = try loadRecord(from: validatedDirectory)
                guard record.runID == validatedDirectory.lastPathComponent else {
                    throw HistoryError.invalidRecord("폴더명과 Run ID가 일치하지 않습니다.")
                }
                let metadata: HistoryMetadata?
                do {
                    metadata = try loadMetadata(from: validatedDirectory, expectedRunID: record.runID)
                } catch {
                    metadata = nil
                    warnings.append("\(directory.lastPathComponent): metadata를 읽지 못해 기본 제목을 사용합니다.")
                }
                items.append(LoadTestHistoryItem(
                    record: record,
                    directoryURL: validatedDirectory,
                    title: metadata?.title ?? "",
                    notes: metadata?.notes ?? ""
                ))
            } catch {
                warnings.append("\(directory.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return LoadTestHistoryScan(
            items: items.sorted { $0.record.startedAt > $1.record.startedAt },
            warnings: warnings
        )
    }

    func loadResult(for item: LoadTestHistoryItem, rootURL: URL) throws -> LoadTestRunResult {
        let directory = try validatedRunDirectory(
            item.directoryURL,
            rootURL: rootURL,
            expectedRunID: item.record.runID
        )
        if let fullResultURL = regularFileURL(named: "run-result.json", in: directory) {
            let result = try decoder().decode(LoadTestRunResult.self, from: Data(contentsOf: fullResultURL))
            guard result.runID == item.record.runID else {
                throw HistoryError.invalidRecord("저장된 결과의 Run ID가 일치하지 않습니다.")
            }
            return result
        }

        let steps = try loadSteps(from: directory)
        var integrated: [String: [IntegratedTimeSeriesPoint]] = [:]
        let stepsDirectory = regularDirectoryURL(named: "steps", in: directory)
        for step in steps {
            guard isSinglePathComponent(step.stepID) else {
                throw HistoryError.invalidRecord("Step ID에 허용되지 않는 경로 문자가 있습니다.")
            }
            if let stepsDirectory,
               let stepDirectory = regularDirectoryURL(named: step.stepID, in: stepsDirectory),
               let url = regularFileURL(named: "integrated-timeseries.json", in: stepDirectory) {
                integrated[step.stepID] = try decoder().decode(
                    [IntegratedTimeSeriesPoint].self,
                    from: Data(contentsOf: url)
                )
            }
        }
        let metricsWereEnabled = loadManifest(from: directory)?.metricsEnabled ?? steps.contains {
            $0.spring.springMetricsAvailable
                || $0.spring.scrapeCount > 0
                || !$0.spring.warnings.isEmpty
        }
        let metricsNotice = metricsWereEnabled && steps.allSatisfy { !$0.spring.springMetricsAvailable }
            ? "Spring Boot 메트릭을 수집하지 못했습니다. k6 결과 보고서는 정상 생성되지만 서버 내부 병목 분석은 제한됩니다."
            : nil
        return LoadTestRunResult(
            runID: item.record.runID,
            startedAt: item.record.startedAt,
            finishedAt: item.record.finishedAt,
            steps: steps,
            integratedTimeSeriesByStep: integrated,
            metricsNotice: metricsNotice
        )
    }

    func validatedRunDirectoryURL(for item: LoadTestHistoryItem, rootURL: URL) throws -> URL {
        try validatedRunDirectory(
            item.directoryURL,
            rootURL: rootURL,
            expectedRunID: item.record.runID
        )
    }

    func validatedArtifactURL(
        named fileName: String,
        for item: LoadTestHistoryItem,
        rootURL: URL
    ) throws -> URL {
        let directory = try validatedRunDirectoryURL(for: item, rootURL: rootURL)
        guard let url = regularFileURL(named: fileName, in: directory) else {
            throw HistoryError.artifactUnavailable(fileName)
        }
        return url
    }

    func updateMetadata(
        for item: LoadTestHistoryItem,
        rootURL: URL,
        title: String,
        notes: String
    ) throws -> LoadTestHistoryItem {
        let directory = try validatedRunDirectory(
            item.directoryURL,
            rootURL: rootURL,
            expectedRunID: item.record.runID
        )
        let normalizedTitle = title
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedTitle.count <= 120 else { throw HistoryError.titleTooLong }
        guard normalizedNotes.count <= 4_000 else { throw HistoryError.notesTooLong }

        let metadata = HistoryMetadata(
            schemaVersion: 1,
            runID: item.record.runID,
            title: normalizedTitle,
            notes: normalizedNotes,
            updatedAt: Date()
        )
        let metadataURL = directory.appendingPathComponent(metadataFileName)
        if FileManager.default.fileExists(atPath: metadataURL.path),
           regularFileURL(named: metadataFileName, in: directory) == nil {
            throw HistoryError.unsafeTarget
        }
        try encoder().encode(metadata).write(to: metadataURL, options: .atomic)
        return LoadTestHistoryItem(
            record: item.record,
            directoryURL: directory,
            title: normalizedTitle,
            notes: normalizedNotes
        )
    }

    func moveToTrash(_ item: LoadTestHistoryItem, rootURL: URL) throws {
        let directory = try validatedRunDirectory(
            item.directoryURL,
            rootURL: rootURL,
            expectedRunID: item.record.runID
        )
        try FileManager.default.trashItem(at: directory, resultingItemURL: nil)
    }

    private func loadRecord(from directory: URL) throws -> LoadTestRunRecord {
        if let recordURL = regularFileURL(named: "run-record.json", in: directory) {
            return try decoder().decode(LoadTestRunRecord.self, from: Data(contentsOf: recordURL))
        }
        if let resultURL = regularFileURL(named: "run-result.json", in: directory) {
            let result = try decoder().decode(LoadTestRunResult.self, from: Data(contentsOf: resultURL))
            return LoadTestRunRecord(result: result)
        }

        let steps = try loadSteps(from: directory)
        let startedAt = runDate(from: directory.lastPathComponent)
            ?? resourceDate(for: directory, key: .creationDateKey)
            ?? Date.distantPast
        let finishedAt = resourceDate(for: directory, key: .contentModificationDateKey)
            ?? startedAt.addingTimeInterval(steps.map(\.k6.durationSeconds).reduce(0, +))
        return LoadTestRunRecord(result: LoadTestRunResult(
            runID: directory.lastPathComponent,
            startedAt: startedAt,
            finishedAt: max(startedAt, finishedAt),
            steps: steps,
            metricsNotice: nil
        ))
    }

    private func loadSteps(from directory: URL) throws -> [CombinedStepResult] {
        guard let url = regularFileURL(named: "comparison.json", in: directory) else {
            throw HistoryError.invalidRecord("comparison.json을 찾을 수 없습니다.")
        }
        return try decoder().decode([CombinedStepResult].self, from: Data(contentsOf: url))
    }

    private func loadMetadata(from directory: URL, expectedRunID: String) throws -> HistoryMetadata? {
        let url = directory.appendingPathComponent(metadataFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let validatedURL = regularFileURL(named: metadataFileName, in: directory) else {
            throw HistoryError.unsafeTarget
        }
        let metadata = try decoder().decode(HistoryMetadata.self, from: Data(contentsOf: validatedURL))
        guard metadata.runID == expectedRunID else {
            throw HistoryError.invalidRecord("기록 metadata의 Run ID가 일치하지 않습니다.")
        }
        return metadata
    }

    private func loadManifest(from directory: URL) -> HistoryManifest? {
        guard let url = regularFileURL(named: "manifest.json", in: directory),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder().decode(HistoryManifest.self, from: data)
    }

    private func validatedRunDirectory(
        _ directory: URL,
        rootURL: URL,
        expectedRunID: String
    ) throws -> URL {
        let fileManager = FileManager.default
        let root = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let standardizedDirectory = directory.standardizedFileURL
        let values = try standardizedDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw HistoryError.unsafeTarget
        }
        let resolvedDirectory = standardizedDirectory.resolvingSymlinksInPath()
        guard resolvedDirectory != root,
              resolvedDirectory.deletingLastPathComponent() == root,
              resolvedDirectory.lastPathComponent == expectedRunID,
              hasResultMarker(in: resolvedDirectory),
              hasCompletedReport(in: resolvedDirectory),
              fileManager.fileExists(atPath: root.path) else {
            throw HistoryError.unsafeTarget
        }
        return resolvedDirectory
    }

    private func hasResultMarker(in directory: URL) -> Bool {
        return ["run-record.json", "run-result.json", "comparison.json"].contains {
            regularFileURL(named: $0, in: directory) != nil
        }
    }

    private func hasCompletedReport(in directory: URL) -> Bool {
        let manifestPath = directory.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestPath.path) else { return true }
        guard let manifestURL = regularFileURL(named: "manifest.json", in: directory),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? decoder().decode(HistoryManifest.self, from: data) else { return false }
        guard (manifest.schemaVersion ?? 1) >= 2 else { return true }
        return regularFileURL(named: ".load-test-report-complete", in: directory) != nil
    }

    private func regularFileURL(named name: String, in directory: URL) -> URL? {
        guard isSinglePathComponent(name) else { return nil }
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = parent.appendingPathComponent(name).standardizedFileURL
        guard candidate.deletingLastPathComponent() == parent,
              let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true else { return nil }
        let resolved = candidate.resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent() == parent else { return nil }
        return resolved
    }

    private func regularDirectoryURL(named name: String, in directory: URL) -> URL? {
        guard isSinglePathComponent(name) else { return nil }
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = parent.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        guard candidate.deletingLastPathComponent() == parent,
              let values = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true,
              values.isSymbolicLink != true else { return nil }
        let resolved = candidate.resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent() == parent else { return nil }
        return resolved
    }

    private func isSinglePathComponent(_ value: String) -> Bool {
        !value.isEmpty
            && value != "."
            && value != ".."
            && !value.contains("/")
            && !value.contains(":")
    }

    private func runDate(from runID: String) -> Date? {
        guard runID.count >= 16 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.date(from: String(runID.prefix(16)))
    }

    private func resourceDate(for url: URL, key: URLResourceKey) -> Date? {
        let values = try? url.resourceValues(forKeys: [key])
        switch key {
        case .creationDateKey: return values?.creationDate
        case .contentModificationDateKey: return values?.contentModificationDate
        default: return nil
        }
    }

    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "+Inf",
            negativeInfinity: "-Inf",
            nan: "NaN"
        )
        return decoder
    }
}

private struct HistoryMetadata: Codable, Sendable {
    let schemaVersion: Int
    let runID: String
    let title: String
    let notes: String
    let updatedAt: Date
}

private struct HistoryManifest: Decodable {
    let schemaVersion: Int?
    let metricsEnabled: Bool
}

private enum HistoryError: LocalizedError {
    case invalidRoot
    case unsafeTarget
    case invalidRecord(String)
    case artifactUnavailable(String)
    case titleTooLong
    case notesTooLong

    var errorDescription: String? {
        switch self {
        case .invalidRoot:
            return "결과 경로가 폴더가 아닙니다."
        case .unsafeTarget:
            return "결과 루트 밖의 기록은 열거나 변경할 수 없습니다."
        case .invalidRecord(let message):
            return message
        case .artifactUnavailable(let name):
            return "안전하게 열 수 있는 \(name) 파일을 찾지 못했습니다."
        case .titleTooLong:
            return "기록 제목은 120자 이하로 입력하세요."
        case .notesTooLong:
            return "기록 메모는 4,000자 이하로 입력하세요."
        }
    }
}
