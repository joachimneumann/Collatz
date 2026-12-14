import XCTest

final class CollatzTests: XCTestCase {
    // Independent reference using ordinary steps until the next division by 2.
    private func advance<T: FixedWidthInteger>(_ value: T) -> T {
        var n = value
        if !n.isMultiple(of: 2) { n = 3 * n + 1 }
        return n / 2
    }

    func testEveryLowBitResidueHasAJustification() {
        // For a complete period, each omitted start must descend or share
        // its endpoint with an earlier start. Check this without the sieve.
        let period = Collatz.period
        let rows = Collatz.candidates
        var earlier = Set<UInt64>()
        var index = 0
        for residue in 0..<period {
            let start = period + residue
            let kept = index < rows.count && rows[index].residue == residue
            var n = start
            for _ in 0..<Collatz.sieveBits {
                n = advance(n)
                if !kept && n < start { break }
            }
            if kept {
                XCTAssertEqual(rows[index].jump.apply(to: UInt64(1)), n)
                earlier.insert(n)
                index += 1
            } else if n >= start && !earlier.contains(n) {
                return XCTFail("Missing descent or earlier path for \(start)")
            }
        }
        XCTAssertEqual(index, rows.count)
        XCTAssertEqual(index, 27_328)
    }

    func testEveryModNineExclusionHasASmallerPredecessor() {
        var kept = 0
        for (high, rows) in Collatz.sieve.enumerated() {
            let base = UInt64(high) * Collatz.period
            var index = 0
            for row in Collatz.candidates {
                let n = base + UInt64(row.residue)
                if n % 3 == 2 {
                    let predecessor = 2 * (n / 3) + 1
                    XCTAssertLessThan(predecessor, n)
                    XCTAssertEqual(advance(predecessor), n)
                } else if n % 9 == 4 {
                    let predecessor = 8 * (n / 9) + 3
                    XCTAssertLessThan(predecessor, n)
                    XCTAssertEqual(advance(advance(advance(predecessor))), n)
                } else {
                    guard index < rows.count, rows[index] == row else {
                        return XCTFail("Missing candidate \(n)")
                    }
                    index += 1
                }
            }
            XCTAssertEqual(rows.count, index)
            kept += index
        }
        XCTAssertEqual(kept, 136_640)
    }

    func testWideFirstJumpsAgainstOrdinarySteps() {
        let high: UInt128 = (1 << 51) + 137
        for row in Collatz.candidates {
            var n = (high << Collatz.sieveBits) + UInt128(row.residue)
            for _ in 0..<Collatz.sieveBits { n = advance(n) }
            XCTAssertEqual(row.jump.apply(to: high), n)
        }
    }

    func testAllSubsequentJumpsAgainstOrdinarySteps() {
        for (residue, jump) in Collatz.jumps.enumerated() {
            var small = (UInt64(237) << Collatz.jumpBits) + UInt64(residue)
            let high: UInt128 = (1 << 66) + 7
            var large = (high << Collatz.jumpBits) + UInt128(residue)
            for _ in 0..<Collatz.jumpBits {
                small = advance(small)
                large = advance(large)
            }
            XCTAssertEqual(jump.apply(to: UInt64(237)), small)
            XCTAssertEqual(jump.apply(to: high), large)
        }
    }

    func testRangeBoundaries() {
        let width = UInt128(Collatz.period)
        for limit: UInt128 in [1, 2, 3, 4, 26, 27, 28, width - 1, width, width + 1, 9 * width] {
            let result = Collatz.verify(through: limit)
            XCTAssertNil(result.problem)
            XCTAssertEqual(result.checked, limit)
        }
        XCTAssertEqual(Collatz.verify(through: 0).problem, .invalidRange)
        XCTAssertEqual(Collatz.verify(from: 0, through: 1).problem, .invalidRange)
        XCTAssertEqual(Collatz.verify(from: 2, through: 1).problem, .invalidRange)
    }

    func testPartialPeriodsAtWideBoundaries() {
        let switchPoint = (UInt128(UInt32.max) + 1) << Collatz.sieveBits
        for center: UInt128 in [switchPoint, 1 << 64, 1 << 71, 2_175_982_616 << 40] {
            let upper = center + 200_000
            let result = Collatz.verify(from: center - 500_000, through: upper)
            XCTAssertNil(result.problem)
            XCTAssertEqual(result.checked, upper)
        }
    }

    func testCheckedArithmeticAndReplay() {
        let jump = Collatz.Jump(multiplier: 3, offset: 2)
        XCTAssertNil(jump.apply(to: UInt64.max))
        XCTAssertNil(jump.apply(to: UInt64.max / 3))
        XCTAssertNil(jump.apply(to: UInt128.max / 3))
        XCTAssertNil(Collatz.replay(UInt128(UInt64.max), stepLimit: 10_000))
        XCTAssertEqual(Collatz.replay(27, stepLimit: 1), .stepLimit)
        XCTAssertNil(Collatz.replay(27, stepLimit: 100))
        let result = Collatz.verify(from: .max, through: .max)
        XCTAssertEqual(result.problem, .overflow)
        XCTAssertEqual(result.checked, UInt128.max - 1)
        XCTAssertNil(Collatz.verify(from: .max - 1, through: .max - 1).problem)
    }

    func testFirstUnresolvedStartWinsAcrossWorkers() {
        // Force failures in many periods. No later success may cover a gap.
        var reports = [UInt128]()
        let result = Collatz.verify(through: 100_000_000, stepLimit: 1) { reports.append($0) }
        XCTAssertTrue(reports.isEmpty)
        XCTAssertEqual(result.checked, 26)
        XCTAssertEqual(result.problem, .stepLimit)
        XCTAssertNil(Collatz.verify(through: 26, stepLimit: 1).problem)
        XCTAssertNil(Collatz.verify(from: 28, through: 62, stepLimit: 1).problem)
        XCTAssertEqual(Collatz.verify(from: 28, through: 63, stepLimit: 1).checked, 62)
    }

    func testJumpBudgetReplaysThroughTheFirstDrop() {
        // Stopping at a jump boundary can miss a drop between jumps.
        var n: UInt128 = 27
        var steps = 0
        while n >= 27 {
            n = advance(n)
            steps += 1
        }
        XCTAssertEqual(Collatz.verify(through: 27, stepLimit: steps - 1).problem, .stepLimit)
        XCTAssertNil(Collatz.verify(through: 27, stepLimit: steps).problem)
    }

    func testWideRangeStopsAtItsFirstUnresolvedStart() {
        let first: UInt128 = 2_175_982_616 << 40
        let high = first >> Collatz.sieveBits
        let row = Collatz.sieve[Int(high % 9)][0]
        let expected = first + UInt128(row.residue)
        let result = Collatz.verify(from: first, through: first + 20_000_000, stepLimit: 1)
        XCTAssertEqual(result.checked + 1, expected)
        XCTAssertEqual(result.problem, .stepLimit)
    }

    func testProgressIsConsecutive() {
        let batch = UInt128(Collatz.coreCount * 8) * UInt128(Collatz.period)
        let limit = batch + 37
        var reports = [UInt128]()
        let result = Collatz.verify(through: limit) { reports.append($0) }
        XCTAssertNil(result.problem)
        XCTAssertEqual(reports, [batch - 1, limit])
    }

    func testCR3MatchesThreeSteps() throws {
        for n in 1...10_000 {
            let x = UInt128(n)
            let expected = try Collatz.step(Collatz.step(Collatz.step(x)))
            XCTAssertEqual(try Collatz.cr3(x), expected)
        }
    }

    func testFixedPoints() throws {
        for fixed in Collatz.FixedPoint.allCases {
            let n = UInt128(fixed.rawValue)
            XCTAssertEqual(try Collatz.cr3(n), n)
            XCTAssertEqual(try Collatz.classify(UInt64(n)), fixed)
        }
    }

    func testSequences() throws {
        var terms = [UInt128]()
        let end = try Collatz.classify(7) { terms.append($0) }
        XCTAssertEqual(terms, [7, 34, 26, 20, 16, 2])
        XCTAssertEqual(end, .two)
        XCTAssertEqual(try Collatz.classify(27), .one)
        XCTAssertEqual(try Collatz.classify(UInt64.max), .four)
    }
}

final class SearchCheckpointTests: XCTestCase {
    private func temporaryCheckpoint() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appending(path: "last-checked.txt")
    }

    func testFreshSearchStartsAtOne() throws {
        let url = temporaryCheckpoint()
        do {
            let checkpoint = try SearchCheckpoint(url: url)
            XCTAssertEqual(checkpoint.nextStart, 1)
            try checkpoint.save(through: 1)
        }
        XCTAssertEqual(try SearchCheckpoint(url: url).nextStart, 2)
    }

    func testRestartUsesExactSuccessor() throws {
        let url = temporaryCheckpoint()
        let start: UInt128 = 2392518189229950369792
        do {
            let checkpoint = try SearchCheckpoint(url: url)
            try checkpoint.save(through: start + 7)
            try checkpoint.save(through: start + 8)
            try checkpoint.save(through: start + 3)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "2392518189229950369800\n")
        }
        let reopened = try SearchCheckpoint(url: url)
        XCTAssertEqual(reopened.nextStart, start + 9)
    }

    func testRejectsInvalidCheckpointWithoutOverwritingIt() throws {
        let url = temporaryCheckpoint()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        for invalid in ["", "2.393e+21", "0", "not a number", String(UInt128.max) + "0"] {
            try invalid.write(to: url, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try SearchCheckpoint(url: url)) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
            }
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), invalid)
        }
    }

    func testNoRestartPastMaximum() throws {
        let url = temporaryCheckpoint()
        do {
            let checkpoint = try SearchCheckpoint(url: url)
            try checkpoint.save(through: .max)
        }
        XCTAssertNil(try SearchCheckpoint(url: url).nextStart)
    }

    func testStopUsesCompletedBatch() throws {
        let start = SearchCheckpoint.firstStart
        let result = Collatz.verify(from: start, through: .max, shouldStop: { true })
        let batch = UInt128(Collatz.coreCount * 8) * UInt128(Collatz.period)
        XCTAssertEqual(result.problem, .interrupted)
        XCTAssertEqual(result.checked, batch - 1)
        let checkpoint = try SearchCheckpoint(url: temporaryCheckpoint())
        try checkpoint.save(through: result.checked)
        XCTAssertEqual(checkpoint.nextStart, batch)
    }

    func testResumeRetriesUnresolvedStart() throws {
        let start = SearchCheckpoint.firstStart
        let result = Collatz.verify(from: start, through: start + 1_000_000, stepLimit: 1)
        XCTAssertEqual(result.problem, .stepLimit)
        let checkpoint = try SearchCheckpoint(url: temporaryCheckpoint())
        try checkpoint.save(through: result.checked)
        XCTAssertEqual(checkpoint.nextStart, result.checked + 1)
    }
}

final class KakutaniTests: XCTestCase {
    func testEvenBranchPrecedesDivisionByThree() throws {
        let examples: [(UInt128, UInt128)] = [
            (1, 6), (2, 1), (3, 1), (5, 26), (6, 3), (7, 36),
            (9, 3), (12, 6), (15, 5), (18, 9), (33, 11), (66, 33)
        ]
        for (n, next) in examples {
            XCTAssertEqual(try Kakutani.step(n), next)
        }
        XCTAssertThrowsError(try Kakutani.step(UInt128(0))) { error in
            XCTAssertEqual(error as? Collatz.Problem, .invalidRange)
        }
    }

    func testTraceEndsAtFirstOne() throws {
        var values = [UInt128]()
        let steps = try Kakutani.trace(5) { values.append($0) }
        XCTAssertEqual(values, [5, 26, 13, 66, 33, 11, 56, 28, 14, 7, 36, 18, 9, 3, 1])
        XCTAssertEqual(steps, 14)
        XCTAssertEqual(try Kakutani.trace(1, stepLimit: 0), 0)
        XCTAssertThrowsError(try Kakutani.trace(5, stepLimit: 13)) { error in
            XCTAssertEqual(error as? Collatz.Problem, .stepLimit)
        }
        // Starting at 5, reaching 3 already proves descent after 13 steps.
        XCTAssertNil(Collatz.verify(through: 5, rule: .kakutani, stepLimit: 13).problem)
        XCTAssertEqual(Collatz.verify(through: 5, rule: .kakutani, stepLimit: 12).checked, 4)
    }

    func testAllSkippedResiduesDescend() {
        // With no step budget only the algebraic shortcuts can succeed.
        for start: UInt128 in 1...240 {
            let result = Collatz.verify(from: start, through: start, rule: .kakutani, stepLimit: 0)
            if [5, 17, 23].contains(Int(start % 24)) {
                XCTAssertEqual(result.problem, .stepLimit)
                XCTAssertEqual(result.checked, start - 1)
                continue
            }
            XCTAssertNil(result.problem)
            guard start > 1 else { continue }
            var n = start
            for _ in 0..<16 {
                if n % 2 == 0 { n /= 2 }
                else if n % 3 == 0 { n /= 3 }
                else { n = 5 * n + 1 }
                if n < start { break }
            }
            XCTAssertLessThan(n, start)
        }
    }

    func testEarliestUnresolvedStartAcrossBlocks() {
        let width = UInt128(1) << Kakutani.blockBits
        var reports = [UInt128]()
        let result = Collatz.verify(through: 20 * width, rule: .kakutani, stepLimit: 1) {
            reports.append($0)
        }
        XCTAssertTrue(reports.isEmpty)
        XCTAssertEqual(result.checked, 4)
        XCTAssertEqual(result.problem, .stepLimit)
        // 65,535 is divisible by 3. The first survivor is 65,537.
        let partial = Collatz.verify(from: width - 1, through: width + 1,
                                     rule: .kakutani, stepLimit: 1)
        XCTAssertEqual(partial.checked, width)
        XCTAssertEqual(partial.problem, .stepLimit)
    }

    func testWideReplayAndNativeWideStarts() {
        let boundary = UInt128(1) << 64
        for n in [boundary - 95, boundary + 1] {
            // Both reach (25n + 7)/32 in seven steps. The first exceeds
            // UInt64 on its first step, forcing a checked UInt128 replay.
            let short = Collatz.verify(from: n, through: n, rule: .kakutani, stepLimit: 6)
            XCTAssertEqual(short.problem, .stepLimit)
            let complete = Collatz.verify(from: n, through: n, rule: .kakutani, stepLimit: 7)
            XCTAssertNil(complete.problem)
            XCTAssertEqual(complete.checked, n)
        }
    }

    func testUInt128BoundaryAndOverflow() throws {
        let top = UInt128.max
        XCTAssertEqual(try Kakutani.step(top), top / 3)
        XCTAssertEqual(try Kakutani.step(top - 1), (top - 1) / 2)
        XCTAssertThrowsError(try Kakutani.step(top - 2)) { error in
            XCTAssertEqual(error as? Collatz.Problem, .overflow)
        }
        let failed = Collatz.verify(from: top - 10, through: top, rule: .kakutani)
        XCTAssertEqual(failed.problem, .overflow)
        XCTAssertEqual(failed.checked, top - 11)
        let last = Collatz.verify(from: top - 9, through: top, rule: .kakutani)
        XCTAssertNil(last.problem)
        XCTAssertEqual(last.checked, top)
    }

    func testCheckpointPathsAreRuleSpecific() {
        let original = SearchCheckpoint.fileURL(for: .collatz, environment: [:])
        let variant = SearchCheckpoint.fileURL(for: .kakutani, environment: [:])
        XCTAssertEqual(original.lastPathComponent, "last-checked-from-1.txt")
        XCTAssertNotEqual(variant, original)
        let environment = ["COLLATZ_CHECKPOINT": "/tmp/classic", "KAKUTANI_CHECKPOINT": "/tmp/variant"]
        XCTAssertEqual(SearchCheckpoint.fileURL(for: .collatz, environment: environment).path, "/tmp/classic")
        XCTAssertEqual(SearchCheckpoint.fileURL(for: .kakutani, environment: environment).path, "/tmp/variant")
    }
}
