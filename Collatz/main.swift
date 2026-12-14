import Dispatch
import Foundation
import Synchronization

let help = """
Usage: Collatz [--kakutani | --collatz] [last]
       Collatz [--kakutani | --collatz] --from first [last]
       Collatz [--kakutani | --collatz] --sequence N

Kakutani is the default. Halve even n, divide odd multiples of 3 by 3,
and use 5n + 1 for other odd n. Use --collatz for the classic 3n + 1 rule.
Each rule has its own saved search.
Start at \(SearchCheckpoint.firstStart) or resume after the last saved integer.
The optional inclusive upper bound defaults to UInt128.max.
Use --from for an independent range that leaves the saved search unchanged.
Press Control-C to stop.
"""

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func scientific(_ value: UInt128) -> String {
    String(format: "%.3e", Double(value))
}

func verify(_ rule: Collatz.Rule, from first: UInt128, through last: UInt128, checkpoint: SearchCheckpoint?) {
    let stop = Atomic<Bool>(false)
    let signals = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { stop.store(true, ordering: .relaxed) }
        source.activate()
        return source
    }
    defer { for source in signals { source.cancel() } }

    func save(_ checked: UInt128) {
        do {
            try checkpoint?.save(through: checked)
        } catch {
            fail("Could not save through \(checked) at \(SearchCheckpoint.fileURL(for: rule).path). \(error.localizedDescription)", code: 1)
        }
    }

    print("\(rule.rawValue) checking from \(first) on \(Collatz.coreCount) CPU cores. Press Control-C to stop.")
    if first > 1 && checkpoint == nil {
        print("Assuming every positive integer below \(first) reaches 1.")
    }
    fflush(stdout)
    var nextReport = ContinuousClock.now + .seconds(1)
    let result = Collatz.verify(from: first, through: last, rule: rule) { checked in
        let now = ContinuousClock.now
        guard now >= nextReport else { return }
        save(checked)
        let count = checked - first + 1
        print("Checked through \(scientific(checked))    This run \(scientific(count))")
        fflush(stdout)
        nextReport += .seconds(1)
        if nextReport <= now { nextReport = now + .seconds(1) }
    } shouldStop: {
        stop.load(ordering: .relaxed)
    }
    // Includes the last partial second and excludes any unresolved start.
    save(result.checked)
    if result.problem == .interrupted {
        print("Stopped after \(result.checked).")
    } else if let problem = result.problem {
        fail("Stopped at \(result.checked + 1). \(problem.rawValue)", code: 1)
    } else if first == 1 || checkpoint != nil {
        print("Every starting value from 1 through \(last) reaches 1.")
    } else {
        print("Checked \(first) through \(last). All reach 1 under the stated assumption.")
    }
}

func showSequence(_ rule: Collatz.Rule, _ n: UInt128) {
    if rule == .kakutani {
        var first = true
        do {
            let steps = try Kakutani.trace(n) { value in
                print(first ? "\(value)" : " → \(value)", terminator: "")
                first = false
            }
            print("\nReached 1 after \(steps) steps.")
        } catch {
            fail("\nStopped. \(error.rawValue)", code: 1)
        }
        return
    }
    guard let n = UInt64(exactly: n) else {
        fail("The classic CR3 trace requires a 64-bit starting value.")
    }
    var turns = 0
    do {
        let end = try Collatz.classify(n) { value in
            print(turns == 0 ? "\(value)" : " → \(value)", terminator: "")
            turns += 1
        }
        print("\nCR3 fixed point \(end.rawValue) after \(turns - 1) turns.")
    } catch {
        fail("\nStopped. \(error.rawValue)", code: 1)
    }
}

var args = CommandLine.arguments.dropFirst()
let rule: Collatz.Rule = args.first == "--collatz" ? .collatz : .kakutani
if args.first == "--collatz" || args.first == "--kakutani" {
    args = args.dropFirst()
}
if args.elementsEqual(["--help"]) || args.elementsEqual(["-h"]) {
    print(help)
    exit(0)
}
if args.count == 2, args.first == "--sequence", let text = args.last, let n = UInt128(text), n > 0 {
    showSequence(rule, n)
    exit(0)
}
var explicitStart: UInt128?
if args.first == "--from" {
    args = args.dropFirst()
    guard let text = args.popFirst(), let n = UInt128(text), n > 0 else {
        fail("Expected a positive starting value.\n" + help)
    }
    explicitStart = n
}
let last: UInt128
if args.isEmpty {
    last = .max
} else if args.count == 1, let text = args.first, let n = UInt128(text), n >= (explicitStart ?? 1) {
    last = n
} else {
    fail("Expected an upper bound at least as large as the first value.\n" + help)
}

if let explicitStart {
    verify(rule, from: explicitStart, through: last, checkpoint: nil)
} else {
    let url = SearchCheckpoint.fileURL(for: rule)
    do {
        let checkpoint = try SearchCheckpoint(url: url)
        if let first = checkpoint.nextStart, first <= last {
            verify(rule, from: first, through: last, checkpoint: checkpoint)
        } else {
            print("\(rule.rawValue) already checked through \(last).")
        }
    } catch let error as POSIXError where error.code == .EAGAIN {
        fail("Another search is using \(url.path).", code: 1)
    } catch {
        fail("Could not open checkpoint at \(url.path). \(error.localizedDescription)", code: 1)
    }
}
