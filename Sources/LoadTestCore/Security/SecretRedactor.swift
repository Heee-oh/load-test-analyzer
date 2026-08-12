import Foundation

public struct SecretRedactor: Sendable {
    private let secrets: [String]

    public init(headers: [HTTPHeader]) {
        secrets = Array(Set(headers.filter(\.isSecret).map(\.value).filter { !$0.isEmpty }))
            .sorted {
                if $0.count == $1.count { return $0 < $1 }
                return $0.count > $1.count
            }
    }

    public func redact(_ text: String) -> String {
        secrets.reduce(text) { partial, secret in
            partial.replacingOccurrences(of: secret, with: "<redacted>")
        }
    }

    public func sanitizedHeaders(_ headers: [HTTPHeader]) -> [String: String] {
        headers.reduce(into: [String: String]()) { result, header in
            let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            result[name] = header.reportValue
        }
    }
}
