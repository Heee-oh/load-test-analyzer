import Foundation

public struct PrometheusTextParser: Sendable {
    public init() {}

    public func parse(_ text: String) -> PrometheusDocument {
        var metadata: [String: PrometheusMetadata] = [:]
        var samples: [PrometheusSample] = []
        var warnings: [PrometheusParseWarning] = []

        for (offset, substring) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let lineNumber = offset + 1
            let line = String(substring).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("# HELP ") {
                parseHelp(line, into: &metadata, lineNumber: lineNumber, warnings: &warnings)
            } else if line.hasPrefix("# TYPE ") {
                parseType(line, into: &metadata, lineNumber: lineNumber, warnings: &warnings)
            } else if line.hasPrefix("#") {
                continue
            } else {
                do {
                    samples.append(try parseSample(line))
                } catch {
                    warnings.append(.init(line: lineNumber, message: error.localizedDescription))
                }
            }
        }

        return PrometheusDocument(metadata: metadata, samples: samples, warnings: warnings)
    }

    public func parseLabels(_ text: String) throws -> [String: String] {
        var labels: [String: String] = [:]
        var index = text.startIndex

        func skipWhitespace() {
            while index < text.endIndex, text[index].isWhitespace {
                index = text.index(after: index)
            }
        }

        while index < text.endIndex {
            skipWhitespace()
            guard index < text.endIndex else { break }

            let nameStart = index
            guard isNameStart(text[index]) else {
                throw ParserError("잘못된 label 이름")
            }
            index = text.index(after: index)
            while index < text.endIndex, isNameContinuation(text[index]) {
                index = text.index(after: index)
            }
            let name = String(text[nameStart..<index])

            skipWhitespace()
            guard index < text.endIndex, text[index] == "=" else {
                throw ParserError("label '\(name)'에 '='가 없습니다")
            }
            index = text.index(after: index)
            skipWhitespace()
            guard index < text.endIndex, text[index] == "\"" else {
                throw ParserError("label '\(name)' 값이 따옴표로 감싸지지 않았습니다")
            }
            index = text.index(after: index)

            var value = ""
            var closed = false
            while index < text.endIndex {
                let character = text[index]
                index = text.index(after: index)
                if character == "\"" {
                    closed = true
                    break
                }
                if character == "\\" {
                    guard index < text.endIndex else {
                        throw ParserError("label '\(name)'의 escape가 끝나지 않았습니다")
                    }
                    let escaped = text[index]
                    index = text.index(after: index)
                    switch escaped {
                    case "\\": value.append("\\")
                    case "\"": value.append("\"")
                    case "n": value.append("\n")
                    default:
                        throw ParserError("지원하지 않는 label escape: \\(escaped)")
                    }
                } else {
                    value.append(character)
                }
            }
            guard closed else {
                throw ParserError("label '\(name)'의 따옴표가 닫히지 않았습니다")
            }
            labels[name] = value

            skipWhitespace()
            guard index < text.endIndex else { break }
            guard text[index] == "," else {
                throw ParserError("label 사이에 ','가 없습니다")
            }
            index = text.index(after: index)
        }

        return labels
    }

    private func parseHelp(
        _ line: String,
        into metadata: inout [String: PrometheusMetadata],
        lineNumber: Int,
        warnings: inout [PrometheusParseWarning]
    ) {
        let content = line.dropFirst("# HELP ".count)
        guard let separator = content.firstIndex(where: { $0.isWhitespace }) else {
            warnings.append(.init(line: lineNumber, message: "잘못된 HELP line"))
            return
        }
        let name = String(content[..<separator])
        let helpStart = content.index(after: separator)
        let help = String(content[helpStart...])
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\\\", with: "\\")
        var entry = metadata[name] ?? PrometheusMetadata()
        entry.help = help
        metadata[name] = entry
    }

    private func parseType(
        _ line: String,
        into metadata: inout [String: PrometheusMetadata],
        lineNumber: Int,
        warnings: inout [PrometheusParseWarning]
    ) {
        let components = line.dropFirst("# TYPE ".count).split(whereSeparator: { $0.isWhitespace })
        guard components.count == 2 else {
            warnings.append(.init(line: lineNumber, message: "잘못된 TYPE line"))
            return
        }
        let name = String(components[0])
        var entry = metadata[name] ?? PrometheusMetadata()
        entry.type = PrometheusMetricType(rawValue: String(components[1])) ?? .unknown
        metadata[name] = entry
    }

    private func parseSample(_ line: String) throws -> PrometheusSample {
        var index = line.startIndex
        guard index < line.endIndex, isNameStart(line[index]) else {
            throw ParserError("잘못된 metric 이름")
        }
        index = line.index(after: index)
        while index < line.endIndex, isNameContinuation(line[index]) {
            index = line.index(after: index)
        }
        let name = String(line[..<index])

        var labels: [String: String] = [:]
        if index < line.endIndex, line[index] == "{" {
            let labelStart = line.index(after: index)
            guard let close = closingBrace(in: line, from: labelStart) else {
                throw ParserError("metric label set이 닫히지 않았습니다")
            }
            labels = try parseLabels(String(line[labelStart..<close]))
            index = line.index(after: close)
        }

        let tail = line[index...].split(whereSeparator: { $0.isWhitespace })
        guard tail.count == 1 || tail.count == 2 else {
            throw ParserError("sample에는 value와 선택적 timestamp만 허용됩니다")
        }
        let value = try parseNumber(String(tail[0]))
        let timestamp: Double?
        if tail.count == 2 {
            guard let parsed = Double(tail[1]) else {
                throw ParserError("잘못된 sample timestamp")
            }
            timestamp = parsed
        } else {
            timestamp = nil
        }
        return PrometheusSample(name: name, labels: labels, value: value, timestamp: timestamp)
    }

    private func closingBrace(in line: String, from start: String.Index) -> String.Index? {
        var index = start
        var quoted = false
        var escaped = false
        while index < line.endIndex {
            let character = line[index]
            if escaped {
                escaped = false
            } else if character == "\\", quoted {
                escaped = true
            } else if character == "\"" {
                quoted.toggle()
            } else if character == "}", !quoted {
                return index
            }
            index = line.index(after: index)
        }
        return nil
    }

    private func parseNumber(_ text: String) throws -> Double {
        switch text {
        case "NaN": return .nan
        case "+Inf", "Inf": return .infinity
        case "-Inf": return -.infinity
        default:
            guard let value = Double(text) else {
                throw ParserError("잘못된 numeric sample value")
            }
            return value
        }
    }

    private func isNameStart(_ character: Character) -> Bool {
        character == "_" || character == ":" || character.isLetter
    }

    private func isNameContinuation(_ character: Character) -> Bool {
        isNameStart(character) || character.isNumber
    }
}

private struct ParserError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
