/// 每行开头的 UTF-16 偏移。两端编辑器都用它把文本位置换算成行号，与计算结果的行一一对应。
public struct LineStarts: Equatable, Sendable {
    public private(set) var offsets = [0]

    public init(_ text: String) {
        for (offset, unit) in text.utf16.enumerated() where unit == 0x0A {
            offsets.append(offset + 1)
        }
    }

    public var count: Int { offsets.count }

    public subscript(line: Int) -> Int { offsets[line] }

    /// 换行符本身属于它前面那一行。
    public func line(at offset: Int) -> Int {
        var low = 0
        var high = offsets.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if offsets[middle] <= offset { low = middle } else { high = middle }
        }
        return low
    }
}
