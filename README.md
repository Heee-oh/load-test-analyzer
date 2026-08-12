# Load Test Analyzer

Load Test Analyzer is a native macOS app that runs k6 load tests and collects Spring Boot Actuator metrics on the same local timeline. It turns k6 and JVM/server measurements into charts, comparison tables, Markdown, HTML, CSV, and JSON reports without requiring a Prometheus server, Grafana, or an external AI API.

The current user interface is available in Korean.

## Features

- Runs user-selected k6 JavaScript with configurable RPS steps
- Scrapes `/actuator/prometheus` directly during baseline, load, and cooldown phases
- Parses Prometheus text exposition, including labels, histograms, counters, `NaN`, and infinities
- Aligns k6 and Spring measurements using local wall-clock and monotonic time
- Aggregates CPU, heap, GC, JVM threads, Tomcat, HikariCP, and HTTP server metrics
- Discovers available metrics, Hikari pools, and HTTP URI labels at runtime
- Generates stable Swift Charts and HTML charts without hiding original units
- Applies deterministic, rule-based bottleneck analysis without claiming causation
- Masks secret HTTP headers and excludes them from logs and reports
- Stores and manages prior load-test runs from the app

## Requirements

- macOS 14 or later
- Swift 6 or later through Xcode or Command Line Tools
- [k6](https://grafana.com/docs/k6/latest/set-up/install-k6/)
- A k6 script that reads the `RATE` and `DURATION` environment variables
- Optional: a Spring Boot application exposing Prometheus metrics

Verify the local tools:

```bash
swift --version
k6 version
```

## Run from source

```bash
swift test
swift run LoadTestAnalyzer
```

Copy and edit `Examples/k6/basic.js`, then select it in the New Test screen. Set its safe default `baseUrl` and `targetPath` for the service you are authorized to test. The app supplies `RATE` and `DURATION` for every step.

## Build the macOS app

Create an ad-hoc signed local application bundle:

```bash
./Scripts/build-app.sh
open dist/LoadTestAnalyzer.app
```

Create a DMG and SHA-256 checksum:

```bash
./Scripts/build-dmg.sh
```

The scripts build for the current Mac architecture. Public distribution requires your own Apple Developer ID signature, hardened runtime configuration, and notarization.

## Spring Boot setup

Use dependency versions managed by Spring Boot:

```groovy
dependencies {
    implementation 'org.springframework.boot:spring-boot-starter-actuator'
    runtimeOnly 'io.micrometer:micrometer-registry-prometheus'
}
```

Keep Actuator closed in the production-default profile. Enable only the required endpoints in a dedicated load-test profile, for example `application-loadtest.yml`:

```yaml
server:
  tomcat:
    mbeanregistry:
      enabled: true

management:
  server:
    address: ${MANAGEMENT_SERVER_ADDRESS:127.0.0.1}
    port: ${MANAGEMENT_SERVER_PORT:9292}
  endpoints:
    web:
      exposure:
        include: health,prometheus
  metrics:
    tags:
      application: ${spring.application.name}
    distribution:
      percentiles-histogram:
        http.server.requests: true
```

Run the backend with the profile enabled and verify the endpoint:

```bash
java -jar app.jar --spring.profiles.active=loadtest
curl --fail http://127.0.0.1:9292/actuator/prometheus
```

In Load Test Analyzer, enable Spring Metrics and use:

```text
http://127.0.0.1:9292/actuator/prometheus
```

The app discovers actual metric names and labels from the first scrape. Missing metrics remain unavailable instead of being replaced with zero.

## Remote environments

Do not expose a management port to the public internet. Prefer an SSH tunnel, a private network, or a firewall rule restricted to the load generator.

Example SSH tunnel:

```bash
ssh -N \
  -L 19292:127.0.0.1:9292 \
  -i /path/to/key.pem \
  user@BACKEND_HOST
```

Then configure the app endpoint as `http://127.0.0.1:19292/actuator/prometheus`.

## Reports

Each run can produce:

- Per-step k6 summaries and time series
- Normalized Spring metric samples and scrape errors
- Cross-step comparison CSV and JSON
- Spring comparison JSON
- HTML and Markdown reports
- PNG capacity and time-series charts

Reports intentionally distinguish unavailable data from numeric zero. Counter resets and scrape failures are retained as warnings.

## Security and responsible use

- Run load tests only against systems you own or are explicitly authorized to test.
- Keep management endpoints private and expose only `health` and `prometheus` when possible.
- Mark sensitive custom header values as secret. The app masks them in the UI and removes them from persisted outputs.
- Treat every selected k6 script as executable code and review it before running. The runner inherits only a small safe environment allowlist plus values explicitly supplied through the core API.
- k6 `stdout.log` and `stderr.log` are stored verbatim. Do not print credentials or sensitive response bodies, and inspect logs before sharing a result folder.
- Review generated reports before sharing them; metrics and application paths can still reveal operational details.
- Raw Prometheus scrape persistence is optional and disabled by default.

## Limitations

Spring Boot metrics describe the JVM, application server, HTTP requests, and connection pools. They do not directly reveal database CPU, disk I/O, lock waits, individual SQL execution time, host swap, or network-device bottlenecks.

Analysis messages describe correlated signals and possible bottlenecks. They are not proof of root cause.

## Project structure

```text
Sources/LoadTestAnalyzer  SwiftUI application
Sources/LoadTestCore      Parser, collector, runner, aggregation, analysis, reporting
Tests                     Unit tests and Prometheus fixtures
Examples/k6               Example k6 scripts
Scripts                   Local app and DMG build scripts
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

Security issues should follow [SECURITY.md](SECURITY.md).

## License

This project is available under the [MIT License](LICENSE).

External tools and platform APIs remain under their respective terms. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
