import Foundation

public struct BottleneckAnalyzer: Sendable {
    public init() {}

    public func analyze(
        _ steps: [CombinedStepResult],
        thresholds: AnalysisThresholds
    ) -> [CombinedStepResult] {
        steps.enumerated().map { index, step in
            let previous = index > 0 ? steps[index - 1] : nil
            var updated = step
            updated.findings = findings(for: step, previous: previous, thresholds: thresholds)
            return updated
        }
    }

    private func findings(
        for step: CombinedStepResult,
        previous: CombinedStepResult?,
        thresholds: AnalysisThresholds
    ) -> [AnalysisFinding] {
        let spring = step.spring
        var result: [AnalysisFinding] = []
        let scrapeReliabilityDegraded = spring.scrapeCount > 0
            && spring.scrapeFailureRatePercent >= thresholds.scrapeFailureRatePercent
        if scrapeReliabilityDegraded {
            result.append(.init(
                id: "\(step.stepID)-scrape-failures",
                rule: "SCRAPE_FAILURE_RATE",
                severity: .warning,
                evidence: [
                    "scrape_count=\(spring.scrapeCount)",
                    "scrape_failure_count=\(spring.scrapeFailureCount)",
                    "scrape_failure_rate=\(format(spring.scrapeFailureRatePercent))%"
                ],
                message: "Spring Metrics scrape가 전체 \(spring.scrapeCount)회 중 \(spring.scrapeFailureCount)회 실패했습니다. 해당 Step의 서버 내부 메트릭 분석은 불완전할 수 있으며, 수집된 지표만으로 병목 신호가 없다고 판단하지 않습니다."
            ))
        }
        guard spring.springMetricsAvailable else {
            result.append(AnalysisFinding(
                id: "\(step.stepID)-metrics-unavailable",
                rule: "METRICS_UNAVAILABLE",
                severity: .warning,
                evidence: ["spring_metrics_available=false"],
                message: "Spring Boot 메트릭을 수집하지 못했습니다. k6 결과 보고서는 정상 생성되지만 서버 내부 병목 분석은 제한됩니다."
            ))
            return result
        }

        let p95Increase = percentageIncrease(from: previous?.k6.p95Milliseconds, to: step.k6.p95Milliseconds)
        let latencyIncreased = (p95Increase ?? 0) >= thresholds.latencyIncreasePercent

        let cpuEvidence: (label: String, value: Double, key: String)?
        if let maximum = spring.processCPUMaximumPercent,
           maximum >= thresholds.processCPUMaxPercent {
            cpuEvidence = ("최대", maximum, "process_cpu_max")
        } else if let average = spring.processCPUAveragePercent,
                  average >= thresholds.processCPUAveragePercent {
            cpuEvidence = ("평균", average, "process_cpu_avg")
        } else {
            cpuEvidence = nil
        }
        let cpuSaturated = cpuEvidence != nil
        if let cpuEvidence, latencyIncreased, let p95Increase {
            result.append(.init(
                id: "\(step.stepID)-cpu",
                rule: "APPLICATION_CPU_SATURATION_CANDIDATE",
                severity: .critical,
                evidence: ["\(cpuEvidence.key)=\(format(cpuEvidence.value))%", "p95_increase=\(format(p95Increase))%"],
                message: "Application Process CPU 사용률이 \(cpuEvidence.label) \(format(cpuEvidence.value))%에 도달했고, 같은 단계에서 p95가 이전 단계보다 \(format(p95Increase))% 증가했습니다. 애플리케이션 CPU 포화와 관련된 병목 가능성이 있습니다."
            ))
        }

        if let hikari = spring.hikari {
            let saturated = (hikari.utilizationMaximumPercent ?? 0) >= thresholds.hikariUtilizationPercent
                && hikari.pendingConsecutiveSamples >= thresholds.hikariPendingConsecutiveSamples
                && latencyIncreased
            if saturated {
                result.append(.init(
                    id: "\(step.stepID)-hikari-saturation",
                    rule: "HIKARI_SATURATION_CANDIDATE",
                    severity: .critical,
                    evidence: [
                        "hikari_utilization_max=\(format(hikari.utilizationMaximumPercent))%",
                        "hikari_pending_max=\(format(hikari.pendingMaximum))",
                        "pending_consecutive_samples=\(hikari.pendingConsecutiveSamples)"
                    ],
                    message: "Hikari Active Connection이 최대값의 \(format(hikari.utilizationMaximumPercent))%에 도달했고, Pending Thread가 최대 \(format(hikari.pendingMaximum))개 발생했습니다. 요청이 DB Connection 획득을 기다린 구간이 존재합니다. Pool 크기 부족, Connection 장기 점유, 느린 쿼리 또는 DB 처리 지연을 구분하는 추가 확인이 필요합니다."
                ))
            }

            let previousAcquire = previous?.spring.hikari?.acquireAverageMilliseconds
            let acquireMultiplier = multiplier(from: previousAcquire, to: hikari.acquireAverageMilliseconds)
            let acquireSlow = (hikari.acquireAverageMilliseconds ?? 0) >= thresholds.acquireAverageMilliseconds
                || (acquireMultiplier ?? 0) >= thresholds.acquireIncreaseMultiplier
            if acquireSlow, latencyIncreased, let current = hikari.acquireAverageMilliseconds {
                let comparison = previousAcquire.map { "\(format($0))ms에서 \(format(current))ms로" }
                    ?? "\(format(current))ms까지"
                result.append(.init(
                    id: "\(step.stepID)-hikari-acquire",
                    rule: "CONNECTION_ACQUIRE_DELAY_CANDIDATE",
                    severity: .warning,
                    evidence: ["hikari_acquire_avg=\(format(current))ms", "p95_increase=\(format(p95Increase))%"],
                    message: "Connection 평균 획득 시간이 \(comparison) 증가했습니다. HTTP latency 증가와 같은 시점에 DB Connection 획득 지연이 관찰됐습니다."
                ))
            }

            if hikari.pendingMaximum == 0,
               let previousUsage = previous?.spring.hikari?.usageAverageMilliseconds,
               let usage = hikari.usageAverageMilliseconds,
               usage >= previousUsage * 1.5 {
                result.append(.init(
                    id: "\(step.stepID)-hikari-usage",
                    rule: "CONNECTION_USAGE_INCREASE",
                    severity: .info,
                    evidence: ["hikari_usage_previous=\(format(previousUsage))ms", "hikari_usage_current=\(format(usage))ms"],
                    message: "Hikari Pending은 발생하지 않았지만 Connection Usage Time이 이전 단계보다 증가했습니다. DB 작업 또는 Connection을 사용하는 애플리케이션 구간이 길어진 것으로 볼 수 있으나, 기본 Spring 메트릭만으로 SQL 원인을 확정할 수 없습니다."
                ))
            }
        }

        let gcIncreased = (spring.gcPauseTotalMilliseconds ?? 0) > (previous?.spring.gcPauseTotalMilliseconds ?? .infinity)
        let gcPressure = gcIncreased
            && ((spring.gcOverheadPercent ?? 0) >= thresholds.gcOverheadPercent
                || (spring.heapUsageMaximumPercent ?? 0) >= thresholds.heapUsagePercent)
            && tailLatencyExpanded(step: step, previous: previous)
        if gcPressure {
            result.append(.init(
                id: "\(step.stepID)-gc",
                rule: "GC_PRESSURE_CANDIDATE",
                severity: .warning,
                evidence: [
                    "heap_usage_max=\(format(spring.heapUsageMaximumPercent))%",
                    "gc_pause_total=\(format(spring.gcPauseTotalMilliseconds))ms",
                    "gc_overhead=\(format(spring.gcOverheadPercent))%"
                ],
                message: "Heap 사용률과 GC Pause가 증가한 구간에서 p99 Tail Latency도 함께 증가했습니다. GC가 Tail Latency에 영향을 주었을 가능성이 있습니다."
            ))
        }

        let tomcatSaturated = (spring.tomcatThreadUtilizationMaximumPercent ?? 0) >= thresholds.tomcatUtilizationPercent
        if tomcatSaturated, latencyIncreased, let utilization = spring.tomcatThreadUtilizationMaximumPercent {
            result.append(.init(
                id: "\(step.stepID)-tomcat",
                rule: "TOMCAT_THREAD_SATURATION_CANDIDATE",
                severity: .critical,
                evidence: ["tomcat_utilization_max=\(format(utilization))%", "p95_increase=\(format(p95Increase))%"],
                message: "Tomcat Busy Thread가 설정 최대값의 \(format(utilization))%에 도달했습니다. 요청 처리 Thread 포화 가능성이 있습니다."
            ))
        }

        let knownSaturation = cpuSaturated
            || (spring.hikari?.pendingMaximum ?? 0) > 0
            || (spring.gcOverheadPercent ?? 0) >= thresholds.gcOverheadPercent
            || tomcatSaturated
        let hasHeadroomEvidence = spring.processCPUAveragePercent != nil
            && spring.hikari?.pendingMaximum != nil
            && spring.gcOverheadPercent != nil
            && spring.tomcatThreadUtilizationMaximumPercent != nil
        if latencyIncreased, !knownSaturation, hasHeadroomEvidence, !scrapeReliabilityDegraded {
            result.append(.init(
                id: "\(step.stepID)-no-spring-saturation",
                rule: "NO_VISIBLE_SPRING_SATURATION",
                severity: .info,
                evidence: ["p95_increase=\(format(p95Increase))%"],
                message: "수집된 Spring 메트릭에서는 명확한 포화 신호가 관찰되지 않았습니다. 네트워크, DB 서버, 디스크 I/O, 외부 의존성 또는 현재 수집하지 않는 자원의 영향을 추가로 확인해야 합니다."
            ))
        }
        return result
    }

    private func percentageIncrease(from previous: Double?, to current: Double?) -> Double? {
        guard let previous, let current, previous > 0 else { return nil }
        return (current - previous) / previous * 100
    }

    private func multiplier(from previous: Double?, to current: Double?) -> Double? {
        guard let previous, let current, previous > 0 else { return nil }
        return current / previous
    }

    private func tailLatencyExpanded(step: CombinedStepResult, previous: CombinedStepResult?) -> Bool {
        guard let p95 = step.k6.p95Milliseconds, let p99 = step.k6.p99Milliseconds, p95 > 0 else { return false }
        let currentRatio = p99 / p95
        guard let previousP95 = previous?.k6.p95Milliseconds,
              let previousP99 = previous?.k6.p99Milliseconds,
              previousP95 > 0 else { return currentRatio >= 1.5 }
        return currentRatio > previousP99 / previousP95
    }

    private func format(_ value: Double?) -> String {
        guard let value else { return "N/A" }
        return String(format: "%.1f", value)
    }
}
