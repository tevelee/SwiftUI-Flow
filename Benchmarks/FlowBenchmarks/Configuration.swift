import Benchmark
import Foundation

/// Keep timing separate from the allocation interposer; combined metrics remain available for diagnostics.
func flowBenchmarkConfiguration() -> Benchmark.Configuration {
    let environment = ProcessInfo.processInfo.environment
    let profile = environment["FLOW_BENCHMARK_PROFILE"] ?? "timing"
    guard let url = Bundle.module.url(forResource: "Profiles", withExtension: "json"),
        let data = try? Data(contentsOf: url),
        let profiles = try? JSONDecoder().decode([String: [String]].self, from: data)
    else { preconditionFailure("Cannot read the benchmark profile definitions") }
    guard let compared = profiles[profile] else { preconditionFailure("Unknown FLOW_BENCHMARK_PROFILE: \(profile)") }

    // The harness also records wall time and throughput for ordinary benchmark runs.
    let metrics = BenchmarkMetric.all.filter { $0 == .wallClock || $0 == .throughput || compared.contains($0.description) }
    precondition(Set(compared).isSubset(of: Set(metrics.map(\.description))), "Unknown metric in profile \(profile)")
    let comparison = environment["FLOW_BENCHMARK_COMPARISON"] == "1"
    return .init(
        metrics: metrics,
        warmupIterations: comparison ? 5 : 2,
        scalingFactor: .one,
        maxDuration: .seconds(comparison ? 3 : 1),
        maxIterations: comparison ? 100 : 20
    )
}
