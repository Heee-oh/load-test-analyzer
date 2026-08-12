import Foundation

public enum K6ExecutableResolver {
    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL? {
        var candidates: [String] = []

        if let configuredPath = environment["K6_EXECUTABLE"], !configuredPath.isEmpty {
            candidates.append(configuredPath)
        }

        candidates.append(contentsOf: environment["PATH", default: ""]
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("k6").path })
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/k6",
            "/usr/local/bin/k6"
        ])

        var visited = Set<String>()
        return candidates.first { path in
            visited.insert(path).inserted && fileManager.isExecutableFile(atPath: path)
        }.map(URL.init(fileURLWithPath:))
    }
}
