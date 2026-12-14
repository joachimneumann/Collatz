import Foundation
import Dispatch
import Synchronization

enum Collatz {
    enum Rule: String, Sendable {
        case kakutani = "Kakutani (5n + 1)"
        case collatz = "Collatz (3n + 1)"
    }

    enum Problem: String, Error, Sendable {
        case interrupted = "Search interrupted."
        case invalidRange = "Expected positive starting values in increasing order."
        case overflow = "Inconclusive. A value exceeds UInt128."
        case cycle = "A cycle excluding 1 was detected."
        case stepLimit = "Inconclusive. The step limit was reached."
    }

    struct Verification: Equatable, Sendable {
        let checked: UInt128
        let problem: Problem?
    }

    static let coreCount = ProcessInfo.processInfo.activeProcessorCount
    static let sieveBits = 20
    static let period: UInt64 = 1 << sieveBits
    static let jumpBits = 12
    static let maxSteps = 3_000_000

    // H halves an even n and maps an odd n to (3n + 1)/2.
    // H^k(2^k * q + r) = multiplier * q + offset for a fixed residue r.
    // Both coefficients fit in UInt32 through k = 20 since 3^20 < 2^32.
    struct Jump: Hashable, Sendable {
        let multiplier: UInt32
        let offset: UInt32

        // Replace q by 2*q + bit and apply one more H step.
        func extending(with bit: UInt64) -> Jump {
            var a = UInt64(multiplier)
            var b = UInt64(offset) + bit * a
            if b & 1 != 0 {
                a *= 3
                b = 3 * b + 1
            }
            return Jump(multiplier: UInt32(a), offset: UInt32(b >> 1))
        }

        func apply<T: FixedWidthInteger & UnsignedInteger>(to high: T) -> T? {
            let (product, overflow) = high.multipliedReportingOverflow(by: T(multiplier))
            let (value, carry) = product.addingReportingOverflow(T(offset))
            return overflow || carry ? nil : value
        }
    }

    static let jumps: [Jump] = (0..<(1 << jumpBits)).map { residue in
        var jump = Jump(multiplier: 1, offset: 0)
        for i in 0..<jumpBits {
            jump = jump.extending(with: UInt64((residue >> i) & 1))
        }
        return jump
    }

    struct Candidate: Equatable, Sendable {
        let residue: UInt32
        let jump: Jump
    }

    static let candidates: [Candidate] = {
        // Evens drop immediately. H^2(4q+1) = 3q+1, with 1 the base case.
        // Only 4q+3 remains, and H^2(4q+3) = 9q+8.
        var rows = [Candidate(residue: 3, jump: Jump(multiplier: 9, offset: 8))]
        for k in 3...sieveBits {
            var seen = Set<Jump>()
            var next = [Candidate]()
            // Ascending residues keep the smallest start for each endpoint.
            for bit: UInt64 in 0...1 {
                for row in rows {
                    let r = row.residue + (UInt32(bit) << (k - 1))
                    let jump = row.jump.extending(with: bit)
                    // Both inequalities together imply a drop for every q >= 0.
                    if jump.multiplier <= (1 << k) && jump.offset < r { continue }
                    if seen.insert(jump).inserted {
                        next.append(Candidate(residue: r, jump: jump))
                    }
                }
            }
            rows = next
        }
        return rows
    }()

    // H(2j+1) = 3j+2 and H^3(8j+3) = 9j+4. Both predecessors are smaller.
    // The high part modulo 9 selects one of nine reusable lists.
    static let sieve: [[Candidate]] = (0..<9).map { high in
        let base = UInt64(high) * period
        return candidates.filter { row in
            let mod = (base + UInt64(row.residue)) % 9
            return mod != 4 && mod % 3 != 2
        }
    }

    // Replay from the start if a jump overflows or misses an earlier descent.
    // Brent's cycle check uses a single checkpoint and no history of the path.
    static func replay(_ start: UInt128, stepLimit: Int) -> Problem? {
        precondition(start > 1)
        var n = start
        var checkpoint = n
        var interval = 1
        var remaining = interval
        for _ in 0..<stepLimit {
            if n & 1 == 0 {
                n >>= 1
            } else {
                // (3n + 1)/2 = 3 * floor(n/2) + 2 for odd n.
                let half = n >> 1
                guard half <= (UInt128.max - 2) / 3 else { return .overflow }
                n = 3 * half + 2
            }
            if n < start { return nil }
            if n == checkpoint { return .cycle }
            remaining -= 1
            if remaining == 0 {
                checkpoint = n
                interval *= 2
                remaining = interval
            }
        }
        return .stepLimit
    }

    private static func checkPeriod<T: FixedWidthInteger & UnsignedInteger>(
        _ high: T, from lower: T, through limit: T, stepLimit: Int
    ) -> Verification? {
        let base = high << sieveBits
        let table = jumps
        let mask = T(table.count - 1)
        for row in sieve[Int(high % 9)] {
            let start = base + T(row.residue)
            if start < lower { continue }
            if start > limit { break }
            if stepLimit >= sieveBits, var n = row.jump.apply(to: high) {
                var remaining = stepLimit - sieveBits
                while n >= start && remaining >= jumpBits {
                    let jump = table[Int(n & mask)]
                    guard let next = jump.apply(to: n >> jumpBits) else { break }
                    n = next
                    remaining -= jumpBits
                }
                if n < start { continue }
            }
            if let problem = replay(UInt128(start), stepLimit: stepLimit) {
                return Verification(checked: UInt128(start) - 1, problem: problem)
            }
        }
        return nil
    }

    // For lower > 1, the caller supplies the premise that all smaller
    // starts converge. The search itself only checks lower...limit.
    static func verify(from lower: UInt128 = 1, through limit: UInt128,
                       rule: Rule = .collatz, stepLimit: Int = maxSteps,
                       progress: (UInt128) -> Void = { _ in },
                       shouldStop: () -> Bool = { false }) -> Verification {
        guard lower > 0, lower <= limit else {
            return Verification(checked: 0, problem: .invalidRange)
        }
        let blockBits = rule == .kakutani ? Kakutani.blockBits : sieveBits
        let last = limit >> blockBits
        var position = lower >> blockBits
        while position <= last {
            let first = position
            let count = min(UInt128(coreCount * 8), last - first + 1)
            let failure = Mutex<Verification?>(nil)
            DispatchQueue.concurrentPerform(iterations: Int(count)) { i in
                let high = first + UInt128(i)
                let issue: Verification?
                if rule == .kakutani {
                    issue = Kakutani.checkBlock(high, from: lower, through: limit, stepLimit: stepLimit)
                } else if high <= UInt128(UInt32.max) {
                    // The first 3n + 1 jump fits in native arithmetic here.
                    // Subsequent jumps check for overflow and replay if needed.
                    issue = checkPeriod(UInt64(high), from: UInt64(lower),
                                        through: UInt64(clamping: limit), stepLimit: stepLimit)
                } else {
                    issue = checkPeriod(high, from: lower, through: limit, stepLimit: stepLimit)
                }
                if let issue {
                    failure.withLock { earliest in
                        if issue.checked < (earliest?.checked ?? UInt128.max) { earliest = issue }
                    }
                }
            }
            // All earlier starts must be accounted for before publishing progress.
            if let issue = failure.withLock({ $0 }) { return issue }
            position += count
            let checked = position > last ? limit : (position << blockBits) - 1
            progress(checked)
            if checked < limit && shouldStop() {
                return Verification(checked: checked, problem: .interrupted)
            }
        }
        return Verification(checked: limit, problem: nil)
    }
}

// The existing --sequence diagnostic is independent of the range search.
extension Collatz {
    enum FixedPoint: UInt8, CaseIterable, Sendable {
        case one = 1, two = 2, four = 4
    }

    static func step(_ n: UInt128) throws(Problem) -> UInt128 {
        guard n > 0 else { throw .invalidRange }
        if n & 1 == 0 { return n >> 1 }
        guard n <= (UInt128.max - 1) / 3 else { throw .overflow }
        return 3 * n + 1
    }

    // Exactly three ordinary steps. For n = 4q + r, expand the three
    // parity decisions algebraically to avoid large intermediate values.
    static func cr3(_ n: UInt128) throws(Problem) -> UInt128 {
        let q = n >> 2
        switch n & 3 {
        case 0: return try step(q)     // 4q -> 2q -> q -> T(q)
        case 1: return 3 * q + 1       // 4q+1 -> 12q+4 -> 6q+2 -> 3q+1
        case 2: return 3 * q + 2       // 4q+2 -> 2q+1 -> 6q+4 -> 3q+2
        default:                       // 4q+3 -> 12q+10 -> 6q+5 -> 18q+16
            guard q <= (UInt128.max - 16) / 18 else { throw .overflow }
            return 18 * q + 16
        }
    }

    private static let maxTurns = 1_000_000

    // Sequence mode visits every turn, even if a smaller start was verified.
    static func classify(_ start: UInt64, turnLimit: Int = maxTurns,
                         visit: ((UInt128) -> Void)? = nil) throws(Problem) -> FixedPoint {
        guard start > 0 else { throw .invalidRange }
        var n = UInt128(start)
        var turns = 0
        while true {
            visit?(n)
            if n <= 4, let end = FixedPoint(rawValue: UInt8(n)) { return end }
            guard turns < turnLimit else { throw .stepLimit }
            n = try cr3(n)
            turns += 1
            if n == UInt128(start) { throw .cycle }
        }
    }
}
