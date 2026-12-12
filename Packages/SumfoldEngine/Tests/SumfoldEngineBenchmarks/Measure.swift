/// `runs` 次调用 `body` 的墙钟时间中位数。取中位数，机器繁忙时偶尔一次慢的运行不会让预算失败。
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
