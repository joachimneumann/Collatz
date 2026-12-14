# Kakutani and Collatz

This macOS command-line tool searches for a positive integer that never reaches 1. It uses all available CPU cores. By default it applies the Kakutani variant in this order.

1. Halve an even number.
2. Divide an odd multiple of 3 by 3.
3. For every other odd number, compute 5n + 1.

For example, 7 → 36 → 18 → 9 → 3 → 1. Evenness takes priority at both 36 and 18. Reaching 1 counts as success. Further steps would follow 1 → 6 → 3 → 1.

Use `--collatz` as the first argument for the classic 3n + 1 search. Use `--kakutani` to select the default explicitly.

## Run

Open `Collatz.xcodeproj`, select **Collatz** and **My Mac**, then press **⌘R**. Run uses the optimized Release configuration. Press **⌘.** to stop or **⌘U** to run the Debug tests. Requires macOS 15 or later and Xcode 16 or later.

Leave Xcode's **Run → Arguments** empty for Kakutani. Each rule starts at 1 on its first run and continues up to `UInt128.max`. Later runs resume at the next integer after the last value saved for that rule.

The console prints the highest consecutive start checked and the count checked since launch every second. Both use scientific notation with three decimal places. After a restart, the first value includes earlier runs and the second counts only the current run.

```text
Checked through 1.800e+11    This run 9.000e+10
```

## Checkpoints

Xcode and Terminal share the following files under `~/Library/Application Support/Collatz/`. An environment variable can override the path for each rule. Keep the two files separate because a proof of convergence for one rule says nothing about the other.

| Rule | Checkpoint file | Optional path override |
| --- | --- | --- |
| Kakutani | `kakutani-last-checked-from-1.txt` | `KAKUTANI_CHECKPOINT` |
| Classic Collatz | `last-checked-from-1.txt` | `COLLATZ_CHECKPOINT` |

The app saves the exact decimal integer atomically every second and at completion, including a graceful stop with Control-C or SIGTERM. A forced stop can repeat work since the last save. An unresolved start is retried on the next launch. Only one process can update a checkpoint at a time. A corrupt checkpoint stops the launch.

## Terminal

Build the optimized executable from the repository root.

```sh
xcodebuild -project Collatz.xcodeproj -scheme Collatz -configuration Release -derivedDataPath build build
build/Build/Products/Release/Collatz
```

An optional inclusive upper bound limits the saved search. An explicit `--from N` runs an independent check, assuming every smaller positive integer reaches 1 under the selected rule. Use `--sequence N` to see each Kakutani step up to the first 1. The classic diagnostic still groups ordinary steps in threes. Independent checks and sequence traces leave the checkpoints unchanged.

```sh
build/Build/Products/Release/Collatz --sequence 7
build/Build/Products/Release/Collatz --from 1 1000000
build/Build/Products/Release/Collatz --collatz
```

## Why the first drop suffices

Start with 1. Once all smaller positive integers are known to reach 1, any path from n that reaches a smaller value must also reach 1. For example, the Kakutani search can stop checking 7 when it reaches 3. Under either rule, paths that meet share all subsequent steps.

Workers handle blocks of 2^16 starts for Kakutani or 2^20 for classic Collatz. Progress advances only after all workers in a batch finish. If several workers report problems, the earliest unresolved start wins.

## Kakutani shortcuts

Even starts and odd multiples of 3 descend immediately. For n = 6k + 1 with n > 1, the value 5n + 1 is divisible by 6. Halving until the result is odd preserves the factor of 3. The next division by 3 gives a value at most (5n + 1)/6, which is below n.

That leaves n = 6k + 5. Whenever n is also 3 modulo 8, the value 5n + 1 is divisible by 8 and three halvings take it below n. Only the residues 5, 17 and 23 modulo 24 require explicit iteration.

The search retries a 64-bit overflow from the original start with 128-bit arithmetic. A cycle excluding 1 is a counterexample. Exceeding `UInt128` or the 3,000,000-step limit is **inconclusive**.

## Classic Collatz shortcuts

Let H halve even n and take odd n to (3n + 1)/2. The first k parity decisions depend only on the low k bits. For n = 2^k q + r with 0 ≤ r < 2^k and o odd decisions, the resulting jump is

    H^k(n) = 3^o q + H^k(r).

This follows by tracking the difference between the paths from n and r. Each step divides the difference by two, and an odd step also multiplies it by three. See [Bařina, equation 6](https://link.springer.com/article/10.1007/s11227-025-07337-0) and [Angeltveit, sections 1–2](https://arxiv.org/pdf/2602.10466).

- Build the table one low bit at a time. Discard a residue when the multiplier is at most 2^k and the offset is smaller than r. That guarantees descent for every q. When two residues have identical multipliers and offsets, keep the smaller one.
- After 20 bits, 27,328 residues remain. A start of the form 3j + 2 already occurs on the path from 2j + 1. A start of the form 9j + 4 occurs three H steps after 8j + 3. Both predecessors are smaller.
- These tests leave 136,640 starts per 9 × 2^20 consecutive integers, about 1.45%. For those, apply the 20-step jump and then 12-step jumps until a value is below the start.

All tables are fixed in size. The range search uses checked 64-bit or 128-bit arithmetic. If a jump overflows or exhausts the budget, the program retries that start one H step at a time with 128-bit arithmetic and constant-memory cycle detection. Overflow during replay or failure to descend in 3,000,000 H steps is **inconclusive**. A repeated value before descent establishes a cycle excluding 1. A successful run covers only the specified finite interval.
