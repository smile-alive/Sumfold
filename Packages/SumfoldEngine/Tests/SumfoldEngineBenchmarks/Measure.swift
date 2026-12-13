/// 取中位数，减少偶发的系统负载对测试的影响。
func medianDuration<Result>(runs: Int, _ body: () -> Result) -> Duration {
    let clock = ContinuousClock()
    var samples: [Duration] = []
    samples.reserveCapacity(runs)
    for _ in 0..<runs {
        var result: Result?
        samples.append(clock.measure { result = body() })
        withExtendedLifetime(result) {}
    }
    samples.sort()
    return samples[runs / 2]
}
