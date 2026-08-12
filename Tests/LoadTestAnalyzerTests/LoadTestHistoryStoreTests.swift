import Foundation
import XCTest
@testable import LoadTestAnalyzer
@testable import LoadTestCore

final class LoadTestHistoryStoreTests: XCTestCase {
    func testScanLoadsRunRecordAndRunResultAndSortsNewestFirst() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let older = makeResult(
            runID: "run-old",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let newer = makeResult(
            runID: "run-new",
            startedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        try writeRunRecord(older, in: root)
        try writeRunResult(newer, in: root)

        let scan = try LoadTestHistoryStore().scan(rootURL: root)

        XCTAssertEqual(scan.items.map(\.id), ["run-new", "run-old"])
        XCTAssertTrue(scan.warnings.isEmpty)
        XCTAssertEqual(scan.items[0].record, LoadTestRunRecord(result: newer))
        XCTAssertEqual(scan.items[1].record, LoadTestRunRecord(result: older))
    }

    func testMetadataIsPersistedAndFoundAgainOnRescan() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let result = makeResult(
            runID: "run-metadata",
            startedAt: Date(timeIntervalSince1970: 1_700_000_200)
        )
        try writeRunResult(result, in: root)
        let store = LoadTestHistoryStore()
        let item = try XCTUnwrap(try store.scan(rootURL: root).items.first)

        let updated = try store.updateMetadata(
            for: item,
            rootURL: root,
            title: "  경매 API\n릴리즈 검증  ",
            notes: "\n  단계별 메모  \n"
        )

        XCTAssertEqual(updated.title, "경매 API 릴리즈 검증")
        XCTAssertEqual(updated.notes, "단계별 메모")

        let rescanned = try store.scan(rootURL: root)
        XCTAssertEqual(rescanned.items.first?.title, "경매 API 릴리즈 검증")
        XCTAssertEqual(rescanned.items.first?.notes, "단계별 메모")
        XCTAssertTrue(rescanned.warnings.isEmpty)
    }

    func testLegacyComparisonRecordCanBeScannedAndLoaded() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let runID = "20260812T010000Z-legacy"
        let result = makeResult(
            runID: runID,
            startedAt: Date(timeIntervalSince1970: 1_700_000_300)
        )
        let directory = try makeRunDirectory(runID, in: root)
        try writeJSON(result.steps, to: directory.appendingPathComponent("comparison.json"))

        let store = LoadTestHistoryStore()
        let scan = try store.scan(rootURL: root)
        let item = try XCTUnwrap(scan.items.first)
        let loaded = try store.loadResult(for: item, rootURL: root)

        XCTAssertEqual(item.record.runID, runID)
        XCTAssertEqual(loaded.runID, runID)
        XCTAssertEqual(loaded.steps, result.steps)
        XCTAssertTrue(loaded.integratedTimeSeriesByStep.isEmpty)
        XCTAssertNil(loaded.metricsNotice)
    }

    func testUpdateRejectsNestedAndExternalTargets() throws {
        let root = try makeTemporaryRoot()
        let externalRoot = try makeTemporaryRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalRoot)
        }

        let result = makeResult(
            runID: "run-safe-boundary",
            startedAt: Date(timeIntervalSince1970: 1_700_000_400)
        )
        let store = LoadTestHistoryStore()
        try writeRunResult(result, in: root)
        let validItem = try XCTUnwrap(try store.scan(rootURL: root).items.first)

        let nestedParent = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedParent, withIntermediateDirectories: true)
        let nestedDirectory = try makeRunDirectory(validItem.record.runID, in: nestedParent)
        try writeJSON(
            LoadTestRunRecord(result: result),
            to: nestedDirectory.appendingPathComponent("run-record.json")
        )
        let nestedItem = LoadTestHistoryItem(
            record: validItem.record,
            directoryURL: nestedDirectory,
            title: "",
            notes: ""
        )

        XCTAssertThrowsError(
            try store.updateMetadata(
                for: nestedItem,
                rootURL: root,
                title: "차단되어야 함",
                notes: ""
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: nestedDirectory.appendingPathComponent("history-metadata.json").path
            )
        )

        let externalDirectory = try makeRunDirectory(validItem.record.runID, in: externalRoot)
        try writeJSON(
            LoadTestRunRecord(result: result),
            to: externalDirectory.appendingPathComponent("run-record.json")
        )
        let externalItem = LoadTestHistoryItem(
            record: validItem.record,
            directoryURL: externalDirectory,
            title: "",
            notes: ""
        )

        XCTAssertThrowsError(
            try store.updateMetadata(
                for: externalItem,
                rootURL: root,
                title: "외부 대상",
                notes: ""
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: externalDirectory.appendingPathComponent("history-metadata.json").path
            )
        )
    }

    func testUpdateRejectsSymlinkTarget() throws {
        let root = try makeTemporaryRoot()
        let externalRoot = try makeTemporaryRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalRoot)
        }

        let result = makeResult(
            runID: "run-symlink",
            startedAt: Date(timeIntervalSince1970: 1_700_000_500)
        )
        let externalDirectory = try makeRunDirectory(result.runID, in: externalRoot)
        try writeJSON(
            LoadTestRunRecord(result: result),
            to: externalDirectory.appendingPathComponent("run-record.json")
        )

        let symlink = root.appendingPathComponent(result.runID, isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: externalDirectory)
        let item = LoadTestHistoryItem(
            record: LoadTestRunRecord(result: result),
            directoryURL: symlink,
            title: "",
            notes: ""
        )

        XCTAssertThrowsError(
            try LoadTestHistoryStore().updateMetadata(
                for: item,
                rootURL: root,
                title: "심볼릭 링크 대상",
                notes: ""
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: externalDirectory.appendingPathComponent("history-metadata.json").path
            )
        )
    }

    func testCorruptMetadataDoesNotHideValidRecord() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let result = makeResult(
            runID: "run-corrupt-metadata",
            startedAt: Date(timeIntervalSince1970: 1_700_000_600)
        )
        let directory = try makeRunDirectory(result.runID, in: root)
        try writeJSON(
            LoadTestRunRecord(result: result),
            to: directory.appendingPathComponent("run-record.json")
        )
        try Data("{ invalid metadata".utf8)
            .write(to: directory.appendingPathComponent("history-metadata.json"))

        let scan = try LoadTestHistoryStore().scan(rootURL: root)

        XCTAssertEqual(scan.items.count, 1)
        XCTAssertEqual(scan.items[0].record.runID, result.runID)
        XCTAssertEqual(scan.items[0].title, "")
        XCTAssertEqual(scan.items[0].notes, "")
        XCTAssertTrue(scan.warnings.contains { $0.contains(result.runID) && $0.contains("metadata") })
    }

    func testScanIgnoresSymlinkedResultMarker() throws {
        let root = try makeTemporaryRoot()
        let externalRoot = try makeTemporaryRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalRoot)
        }

        let result = makeResult(
            runID: "run-symlink-marker",
            startedAt: Date(timeIntervalSince1970: 1_700_000_700)
        )
        let directory = try makeRunDirectory(result.runID, in: root)
        let externalRecord = externalRoot.appendingPathComponent("run-record.json")
        try writeJSON(LoadTestRunRecord(result: result), to: externalRecord)
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("run-record.json"),
            withDestinationURL: externalRecord
        )

        let scan = try LoadTestHistoryStore().scan(rootURL: root)

        XCTAssertTrue(scan.items.isEmpty)
    }

    func testValidatedArtifactRejectsSymlink() throws {
        let root = try makeTemporaryRoot()
        let externalRoot = try makeTemporaryRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalRoot)
        }

        let result = makeResult(
            runID: "run-symlink-report",
            startedAt: Date(timeIntervalSince1970: 1_700_000_800)
        )
        try writeRunResult(result, in: root)
        let item = try XCTUnwrap(try LoadTestHistoryStore().scan(rootURL: root).items.first)
        let externalReport = externalRoot.appendingPathComponent("report.md")
        try Data("external".utf8).write(to: externalReport)
        try FileManager.default.createSymbolicLink(
            at: item.directoryURL.appendingPathComponent("report.md"),
            withDestinationURL: externalReport
        )

        XCTAssertThrowsError(
            try LoadTestHistoryStore().validatedArtifactURL(
                named: "report.md",
                for: item,
                rootURL: root
            )
        )
    }

    func testLegacyLoadRejectsPathTraversalStepID() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let runID = "20260812T020000Z-traversal"
        let result = makeResult(
            runID: runID,
            startedAt: Date(timeIntervalSince1970: 1_700_000_900)
        )
        let unsafeStep = CombinedStepResult(
            stepIndex: 1,
            stepID: "../outside",
            k6: result.steps[0].k6,
            spring: result.steps[0].spring
        )
        let directory = try makeRunDirectory(runID, in: root)
        try writeJSON([unsafeStep], to: directory.appendingPathComponent("comparison.json"))
        let store = LoadTestHistoryStore()
        let item = try XCTUnwrap(try store.scan(rootURL: root).items.first)

        XCTAssertThrowsError(try store.loadResult(for: item, rootURL: root))
    }

    func testScanExcludesIncompleteCurrentSchemaReport() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let result = makeResult(
            runID: "run-incomplete",
            startedAt: Date(timeIntervalSince1970: 1_700_001_000)
        )
        try writeRunResult(result, in: root)
        let directory = root.appendingPathComponent(result.runID, isDirectory: true)
        try Data(#"{"schemaVersion":2,"metricsEnabled":true}"#.utf8)
            .write(to: directory.appendingPathComponent("manifest.json"))

        let scan = try LoadTestHistoryStore().scan(rootURL: root)

        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertEqual(scan.warnings.count, 1)
    }

    private func makeTemporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("load-test-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeRunDirectory(_ runID: String, in parent: URL) throws -> URL {
        let directory = parent.appendingPathComponent(runID, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func writeRunRecord(_ result: LoadTestRunResult, in root: URL) throws {
        let directory = try makeRunDirectory(result.runID, in: root)
        try writeJSON(
            LoadTestRunRecord(result: result),
            to: directory.appendingPathComponent("run-record.json")
        )
    }

    private func writeRunResult(_ result: LoadTestRunResult, in root: URL) throws {
        let directory = try makeRunDirectory(result.runID, in: root)
        try writeJSON(result, to: directory.appendingPathComponent("run-result.json"))
    }

    private func writeJSON<Value: Encodable>(_ value: Value, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private func makeResult(runID: String, startedAt: Date) -> LoadTestRunResult {
        let k6 = K6StepSummary(
            targetRPS: 100,
            actualRPS: 98,
            p50Milliseconds: 12,
            p95Milliseconds: 24,
            p99Milliseconds: 36,
            errorRatePercent: 0,
            activeVUsMaximum: 4,
            droppedIterations: 0,
            durationSeconds: 1,
            timeSeries: []
        )
        let step = CombinedStepResult(
            stepIndex: 1,
            stepID: "001_100rps",
            k6: k6,
            spring: SpringStepSummary()
        )
        return LoadTestRunResult(
            runID: runID,
            startedAt: startedAt,
            finishedAt: startedAt.addingTimeInterval(1),
            steps: [step],
            metricsNotice: nil
        )
    }
}
