/// The 5n + 1 map with division by 3 restricted to odd multiples of 3.
enum Kakutani {
    // Smaller blocks keep progress and interruption checks frequent even
    // though the 3n + 1 jump tables cannot be used for this map.
    static let blockBits = 16

    static func step<T: FixedWidthInteger & UnsignedInteger>(_ n: T) throws(Collatz.Problem) -> T {
        guard n > 0 else { throw .invalidRange }
        if n & 1 == 0 { return n >> 1 }
        if n % 3 == 0 { return n / 3 }
        guard n <= (T.max - 1) / 5 else { throw .overflow }
        return 5 * n + 1
    }

    // Sequence mode stops at 1. The range search stops on the first descent.
    // Brent's cycle detection keeps one previous value, with no path cache.
    private static func walk<T: FixedWidthInteger & UnsignedInteger>(
        from start: T, below threshold: T, stepLimit: Int, visit: ((T) -> Void)? = nil
    ) throws(Collatz.Problem) -> Int {
        guard start > 0 else { throw .invalidRange }
        var n = start
        var anchor = n
        var nextAnchor = 1
        var steps = 0
        visit?(n)
        while n >= threshold {
            guard steps < stepLimit else { throw .stepLimit }
            n = try step(n)
            steps += 1
            visit?(n)
            if n == anchor { throw .cycle }
            if steps == nextAnchor {
                anchor = n
                nextAnchor = 2 * nextAnchor + 1
            }
        }
        return steps
    }

    static func trace(_ start: UInt128, stepLimit: Int = Collatz.maxSteps,
                      visit: ((UInt128) -> Void)? = nil) throws(Collatz.Problem) -> Int {
        try walk(from: start, below: 2, stepLimit: stepLimit, visit: visit)
    }

    private static func descent<T: FixedWidthInteger & UnsignedInteger>(
        _ start: T, stepLimit: Int
    ) -> Collatz.Problem? {
        do {
            _ = try walk(from: start, below: start, stepLimit: stepLimit)
            return nil
        } catch {
            if error == .overflow && T.bitWidth < UInt128.bitWidth {
                return descent(UInt128(start), stepLimit: stepLimit)
            }
            return error
        }
    }

    static func checkBlock(_ index: UInt128, from lower: UInt128, through limit: UInt128,
                           stepLimit: Int) -> Collatz.Verification? {
        let base = index << blockBits
        let first = max(lower, base)
        let last = min(limit, base | ((1 << blockBits) - 1))
        if last <= UInt64.max {
            return checkRange(from: UInt64(first), through: UInt64(last), stepLimit: stepLimit)
        }
        return checkRange(from: first, through: last, stepLimit: stepLimit)
    }

    private static func checkRange<T: FixedWidthInteger & UnsignedInteger>(
        from lower: T, through upper: T, stepLimit: Int
    ) -> Collatz.Verification? {
        // Evens and multiples of 3 drop immediately. For n = 6k + 1 > 1,
        // 5n + 1 is divisible by 6. After all halvings and one division
        // by 3 the value is at most (5n + 1)/6 < n. Only 6k + 5 remains.
        let offset = 5 - lower % 6
        guard offset <= upper - lower else { return nil }
        var n = lower + offset
        while true {
            // For n = 3 mod 8, three halvings give (5n + 1)/8 < n.
            if n & 7 != 3, let problem = descent(n, stepLimit: stepLimit) {
                return Collatz.Verification(checked: UInt128(n) - 1, problem: problem)
            }
            guard upper - n >= 6 else { return nil }
            n += 6
        }
    }
}
