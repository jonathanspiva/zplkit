# Changelog

All notable changes to ZPLKit will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.2.2] - 2026-12-03

**Template substitution fix.** Values passed to
`render(substituting:prettyPrint:)` are now encoded the same way as values
passed to an element's initializer. No API changes. Output changes only where a
value needs escaping or lands in a field that handles it specially.

### Fixed

- A substituted value containing `_`, `^`, `~`, a control character or any
  non-ASCII text printed as literal escape codes (`AB_12` came out as
  `AB_5F12`, `Jürgen` as `J_C3_BCrgen`), in text and inside barcodes alike,
  because the field never switched into `^FH` hex mode. The affected field now
  does, and the label selects `^CI28` when a value is non-ASCII.
- A newline substituted into a `TextBlock` is now a line break, and a backslash
  prints as a backslash.
- A comma substituted into a `SerialNumber` is stripped, as the initializer
  already did, so it can no longer shift the `^SN` parameters.
- A literal `{{` earlier in a label no longer stops a later placeholder from
  being substituted, and `{{{name}}}` now substitutes inside the outer braces.

## [1.2.1] - 2026-11-20

**Maintenance release: no API or behavior changes.** Checked against the
current toolchain (Xcode 27.2 / Swift 6.4.2): zero warnings under
`-warnings-as-errors`. `ZPLPrinterBrowser`'s thread safety is now
compiler-checked, and CI is off the deprecated Node.js 20 actions and two
intermittent failures.

### Changed

- `ZPLPrinterBrowser` is now checked `Sendable` instead of
  `@unchecked Sendable`. Its state moved from an `NSLock` to a
  `Synchronization.Mutex`, so the compiler verifies the locking. Behavior is
  unchanged; an unused stored `Thread` reference was removed. A new test
  drives `start()`, `stop()`, `printers` and `discoveredPrinters` from 64
  concurrent tasks.

### CI and tests

- `actions/checkout` and `actions/upload-artifact` moved from v4 to v7
  (SHA-pinned). The v4 actions target Node.js 20, which GitHub deprecated and
  was forcing onto Node.js 24 with a warning on every job.
- The WebAssembly job moved to the `swift:6.4.2` container and the 6.4.2 Wasm
  Swift SDK. The SDK is now downloaded with `curl`, checksum-verified (the
  value swift.org publishes), and installed from the local file:
  `swift sdk install <url>` on 6.4.2 intermittently aborted after a complete
  download (a URLSession teardown bug on Linux).
- The `send()` fan-out test no longer races. It now fills every slot before
  queueing the extra sends, and cancels the queued ones first; before,
  cancelling an in-flight send could hand its slot to a queued send that had
  not been cancelled yet, which then legitimately connected.
- Dependabot now opens a monthly grouped PR for GitHub Actions updates.

## [1.2.0] - 2026-10-21

**Printer reliability and preview accuracy.** `calibrate()` no longer
mis-registers labels when the printer is busy, `send()` can be cancelled and no
longer exhausts the thread pool under a large fan-out, and the renderer now
previews `^SN` serial numbers and scopes fonts per field the way a printer does.
Every renderer rule was checked against Labelary, and the printer behavior was
measured on a GX420t (see HARDWARE-VALIDATION.md).

**One source-breaking addition:** `PrinterError` gains a `printerBusy` case. A
`switch` over `PrinterError` with no `default` needs a new arm. Everything else
is additive.

### Added

- `ZPLPrinter.maxConcurrentSends` (8): at most this many `send()` calls run
  at once per process. Further sends wait for a free slot, without holding a
  thread, before connecting. Each in-flight send blocks a GCD thread for its
  connect and write, so a large fan-out to unreachable printers could
  previously exhaust the thread pool and stall every other send and unrelated
  global-queue work.
- `ZPLPrinter.waitUntilIdle(timeout:)`: polls `~HS` until no formats are
  queued, no partial format is in progress, and no batch is printing (two
  consecutive idle readings). Throws the new `PrinterError.printerBusy` if the
  printer is still busy at the timeout.

### Fixed

- **`calibrate()` (and so `setup()`) could stall queued labels and print them
  out of register.** Tilde commands run the moment they arrive, ahead of queued
  formats. Measured on a GX420t (V56.17.17Z): with two labels queued, `~JC`
  calibrated first and the two labels did not print at all until the next job
  arrived minutes later, and then printed out of register (`~HS` reported no
  formats queued while they were stuck). This matches the
  misaligned labels previously seen after `setup()`. `calibrate()` and
  `calibrateFull()` now wait for the printer to go idle first (`idleTimeout`,
  default 60s). With the fix, `calibrate()` held the `~JC` for 2.7s and the
  calibration ran only after every queued label had printed.
- **`send()` now observes task cancellation once it has started.** Previously
  it checked cancellation only before dispatching, so a cancelled send to an
  unreachable or stalled printer still blocked for the full timeout (10s by
  default). Now a queued send never connects, a pending connect is abandoned
  within about 50 ms, and a blocked write is cut off by shutting down the
  socket; all three throw `CancellationError`. A send whose bytes were all
  written before the cancel still reports success.
- **`^SN` serial numbers now appear in previews.** The parser had no `^SN`
  case, so a `SerialNumber` element (or any `^SN` field, including a serialized
  barcode) silently vanished from the rendered image. A preview now shows the
  start value, which is what the first printed label carries.
- **A field's `^A` font no longer leaks into later fields.** `^A` applies to
  one field only; a field without its own `^A` uses the `^CF` default, or Font
  A at 9x5 dots when there is no `^CF` (verified against Labelary). The renderer
  carried the last `^A` font, size and rotation into every following field, so
  a field that relied on the default rendered in the previous field's font. The
  `^FW` default rotation still applies.
- **Font A rendered at about half its width.** Its width was scaled by
  `width / height` like the scalable Font 0, but `^AAN,9,5` is Font A's native
  9x5 cell, not a squeeze. Each character now advances `6 * width / 5` dots,
  matching Labelary.
- **Two data commands in one field produced two elements.** A second `^FD` or
  `^SN` before `^FS` now replaces the first, at the field's latest `^FO`, as on
  Labelary. This was visible once `^SN` rendered: a `^FX` comment mentioning
  `^SN` drew its own text at the top of the `serial_number` fixture.
- `calibrateFull()` was documented as a more thorough calibration. `~JG` is
  Zebra's graphing calibration: the same measurement as `~JC` plus a printed
  graph of the media sensor profile, so it is a diagnostic that costs extra
  labels.
- Tests: the loopback `FakePrinter` could close the same descriptor twice
  (once in `shutdown()`, again when its connection handler finished), which
  could close a socket belonging to another test running in parallel.
- Tests: refreshed 36 visual-test reference images that had drifted from
  current Labelary output. None of the drift was a renderer regression: ZPLKit
  agrees better with the fresh references in 27 of the 36. Ten `graphic_*_fill`
  references predated the switch from SF Symbols to FontAwesome icons, and
  seven fetched in 2026-07 were rendered from a percent-encoded request body,
  so every space in their label text came out as a literal `+`. The rest are
  small Labelary-side changes (a different QR matrix for the same data, and
  shape-edge rasterization). The four `^FR` references, which are ZPLKit
  renders on purpose, were left alone. Visual accuracy rises from 90.9% to
  91.1%.
- Visual suite: `features_textblock` rises from 88.6% to 90.7% (the font
  leak). `serial_number` and `retail_label` change because they now draw
  their serial fields; nothing else moves by more than 0.1 point.

### Changed

- `PrinterError` has a new case, `printerBusy(host:port:)`. Exhaustive
  `switch` statements over `PrinterError` without a `default` need a new arm.
- CI: the WebAssembly job moved to the `swift:6.4.1` container and the 6.4.1
  Wasm SDK. The Linux job already follows the floating `swift:6.4` tag.

## [1.1.0] - 2026-09-29

**Raises the platform floor to 27 and Swift 6.4.** No API changes. If you are
still on OS 26 or Swift 6.3, stay on 1.0.x: SwiftPM does not consider
platforms when resolving versions, so a package whose deployment target is 26
and that depends on `from: "1.0.0"` will resolve to 1.1.0 and then fail to
build. Pin with `.upToNextMinor(from: "1.0.6")`.

Also fixes three CI gates that could not fail on what they were added to catch
(see *Fixed*), and cleans up dead code, tools, and docs.

### Changed

- **The platform floor is now macOS / iOS / tvOS / watchOS 27 and Swift 6.4**
  (`swift-tools-version: 6.4`), following macOS 27 and Swift 6.4 going GA on
  2026-09-15.
- `ZPLKitVerifier` is still unavailable on watchOS. The earlier stated reason
  (Vision's Swift API needs watchOS 27) was incomplete: watchOS 27 has
  `DetectBarcodesRequest` but its SDK has no `RecognizeTextRequest` at all.
- CI: the floor, cross-platform, and docs jobs moved from the hosted
  `macos-26` / Xcode 26.6 image to the hosted `xcode-27` image, pinned to
  Xcode 27.0. visionOS joined the cross-platform build matrix. The Linux and
  WebAssembly jobs moved to the `swift:6.4` containers and the 6.4.0 Wasm SDK
  (both still run 184 tests). The test-output check that was copied into
  three jobs now lives in `Scripts/check-test-output.sh`.
- CI: the per-module coverage gate moved from the hosted floor job to the
  self-hosted `build-and-test` job. GitHub's hosted macOS 27 VM cannot run
  Vision text recognition (`e5rt_e5_compiler_compile call failed` on every
  `RecognizeTextRequest`), so the hosted job sets `ZPLKIT_SKIP_VISION_OCR=1`
  to skip the two suites that need OCR. Every other environment, including a
  plain local `swift test`, runs them.

### Removed

- Dead conditional-compilation branches in Apple-only targets: the
  non-`Compression` fallback in the `^GF` parser and a `Glibc` import in
  `ZPLKitPrinter`, neither of which could ever compile.

### Fixed

- `RenderFixtures` exits non-zero when any fixture fails to render.
- `DitherTestPrint` defaulted both printers to the same host, which also
  skipped the pause between the two jobs.
- Docs: the `PrinterCommand` example called an API that does not exist; `~JA`
  is now consistently described as cancelling all jobs; `IntelligentMail` is
  listed under 1D barcodes in the DocC topics; CONTRIBUTING no longer describes
  Xcode 27 beta bugs or a macOS test-count floor that no longer exist.

- **The coverage gate could not fail on a module that vanished from the
  report.** `Scripts/coverage.sh` looped over the modules llvm-cov *reported*,
  never over its own floor list, and 1.0.6 justified the gate on the premise
  that a dropped test target takes its module's coverage toward zero. That
  premise is wrong: `ZPLKitPrinter` is linked only by `ZPLKitPrinterTests`, so
  when that bundle stops running the module does not sink, it leaves the report
  altogether. The script then printed "All modules at or above their coverage
  floors" and exited 0. Since the test-count assertion had been relaxed to
  "greater than zero" in the same release, a silently dropped
  `ZPLKitPrinterTests` passed every job. The gate now iterates the floor list,
  and a module named there and missing from the report is a hard failure.
  Verified by removing the built `ZPLKitPrinterTests` bundle: previously green,
  now fails.

- **Module names no longer depend on llvm-cov's path shortening.** The script
  read the module from the first path component of the text report's filename
  column, but `llvm-cov report` strips the longest common path prefix. Over the
  whole suite the rows read `ZPLKit/Elements/Aztec.swift`; over a single target
  they read `Aztec.swift`, every module became unrecognised, and the run passed
  with nothing enforced. It now reads `llvm-cov export -summary-only`, whose
  JSON carries absolute paths. Reported numbers are unchanged (86.77% line,
  80.25% region).

- **A failing test under WebAssembly now fails CI.** The Wasm job treated any
  non-zero `swift test` exit as "this toolchain cannot host tests yet",
  printed a notice and passed, including for a genuine test failure or a
  runtime trap, which is the class of regression the step exists to catch. It
  now degrades to a notice only when the test runner produced no output at all
  (an SDK or link failure, which never reaches the runner) and fails the job
  when tests ran and failed.

- **A test-count step that found no count now says so.** Under `pipefail`, a
  no-match `grep` in the counting pipeline aborted the step before its own
  error message could print, so "nothing ran" failed the job with no
  diagnostic.

## [1.0.6] - 2026-09-16

> **Erratum.** Under *Changed* below, the coverage floors are described as
> catching a dropped test target because "a target that stops running takes its
> module's coverage toward zero". **That is wrong for a module linked only by
> its own test target**, such as `ZPLKitPrinter`: the module disappears from the
> coverage report rather than sinking, and the gate as shipped iterated the
> report, so it passed. *Added* below also describes WebAssembly as tested on
> every push; a Wasm test **failure** degraded to a notice and did not fail the
> job. Both are fixed under [Unreleased]. The original text is left unedited.


**Fixes a real bug for anyone using ZPLKit off Apple platforms**, and adds
WebAssembly to the tested platforms.

### Fixed

- **`ZPLKit` could not be linked by a consumer on any non-Darwin platform.**
  `Double.rounded()` in `Types/DPI.swift` lowers to C math intrinsics
  (`round`, `rint`, `trunc`, `ceil`, `floor`). On Darwin those resolve
  implicitly; elsewhere the module must declare a dependency on the platform C
  library or the linker never pulls in libm. A downstream package that did not
  itself import Foundation failed with `undefined reference to 'round'`. This
  affected every release to date.

  `DPI.swift` now imports the platform C library
  (`Darwin`/`Glibc`/`Musl`/`WASILibc`/`Bionic`).

  **ZPLKit's own test suite could not have caught this.** It is a *link* error
  that only manifests for a consumer, and the test target imports Foundation, so
  the test binary linked libm and all 184 Linux tests passed over a library no
  downstream package could link against. The only check that caught it is the
  Linux job's "build a real consumer package and run it" step — which had been
  discarding the compiler's stderr, so its first failure reported nothing at
  all. That step now surfaces the error.

### Added

- **WebAssembly is a supported, tested platform.** `ZPLKit` cross-compiles to
  `wasm32-unknown-wasip1`, and the full 184-test core suite runs under the
  WasmKit runtime bundled with the toolchain — the same count Linux reports.
  CI builds and tests it on every push, so Wasm now has the same standing as
  Linux rather than being inferred from the package graph.

  This is what the Foundation removal below was for. The SPI platforms badge has
  always listed Wasm; until now that followed from the reduced package graph and
  was never a test result. Android still is not tested, and the README says so.

- **Per-module code-coverage floors**, enforced in CI by `Scripts/coverage.sh`,
  which you can also run locally:

  | module | floor | measured |
  |---|---|---|
  | `ZPLKit` | 88.0% | 89.40% |
  | `ZPLKitRenderer` | 87.0% | 88.22% |
  | `ZPLKitPrinter` | 79.0% | 80.90% |
  | `ZPLKitVerifier` | 95.0% | 96.81% |

  Overall 86.77% line coverage. The floors are a ratchet: coverage may rise
  freely, a drop fails the build.

### Changed

- **The core no longer imports Foundation.** `Sources/ZPLKit` is the portable
  target, and Foundation in the WebAssembly Swift SDK need not match the host
  compiler, so the import made the core uncompilable for Wasm.

  A single `import Foundation` in `ZPLLabel.swift` had been doing three jobs
  invisibly: supplying `replacingOccurrences` to three files that never imported
  Foundation (Swift leaks module-level imports across files within a module),
  supplying `range(of:)` for template substitution, and linking libm off Darwin.
  The first two are now an internal `replacingAll(_:with:)` and the stdlib's
  `firstRange(of:)`; the third is the `DPI.swift` fix above.

  Generated ZPL is unchanged. 10 of the 41 tests added in this release assert
  the new helper matches Foundation's `replacingOccurrences` exactly, so the
  hardware-verified escaping behaviour is demonstrated unchanged rather than
  assumed.

- **The fixed test-count assertion is replaced by the coverage floors.** A count
  says tests *executed*, not that they exercise anything. Worse, the bound
  shipped in 1.0.5 was justified as never needing adjustment as the suite grows,
  and **that reasoning was wrong in the unsafe direction**: the check only fires
  while `total - dropped_target` stays below it, and that value *rises* with the
  suite. At 712 tests it was two tests away from silently failing to notice a
  dropped 114-test target. Coverage catches the same failure harder, since a
  target that stops running takes its module's coverage toward zero.

- **41 new tests** (683 → 712, 76 → 83 suites) covering the portable core: the
  GTIN check-digit algorithm against published real-world barcodes, non-ASCII
  digit rejection across every numeric element, `Rotation` and `ZPLFont` raw
  values as wire format, UPC-E's leading-digit hazard, and the new string
  helper. One pins that the `isASCIIDigit` guard, not the checksum, is what
  keeps non-ASCII digits out of `^FD` — `hasValidGTINCheckDigit` uses
  `wholeNumberValue` and so accepts fullwidth digits on its own.

## [1.0.5] - 2026-09-15

> **Erratum.** Under *Changed* below, the test-count gate is described as
> catching a dropped test target and as not needing adjustment as the suite
> grows. **The second half of that is wrong, in the unsafe direction.** The
> check only fires while `total - dropped_target` stays below the bound, and
> that value *rises* as the suite grows; at 712 tests it was two tests from
> failing to catch a dropped 114-test target. Replaced by per-module coverage
> floors in [1.0.6]. The original text is left unedited.

No library code changed in this release. It moves the project onto the Xcode 27
GA toolchain, **retracts a bug that never existed**, and adds test coverage for
the portable core.

### Corrected

- **The "unstable subset of the test targets" described in 1.0.4 was a counting
  bug, not a toolchain bug. No tests were ever being skipped.** From Swift 6.4,
  SwiftPM defaults to `--build-system swiftbuild`, which prints one
  `Test run with N tests` summary line **per test target**, where the older
  (now deprecated) `native` build system printed a single merged line. CI read
  the count with `... | tail -1` and therefore saw only the *last* target. The
  figures quoted in 1.0.4 fall straight out of that: "244 of 683" is the final
  summary line alone, and "408 of 683" is exactly `163 + 245`, the last two.
  Re-measured on Xcode 27.0 GA (27A266a / swiftlang-6.4.0.34.1, macOS 27.0
  26A428): both build systems run the identical suite, `swiftbuild` across four
  summary lines and `native` in one, and both reconcile exactly to the package
  totals. The per-target filter loop that this phantom justified has been
  removed.

  The *other* failure mode described in 1.0.4 is real and unchanged:
  `swift test` still exits 0 when no test bundle loads at all. The
  `Some test targets reported failures` assertion that catches it stays.

### Fixed

- **Test counts are summed rather than read from the last line**, in all three
  jobs that count them. This was not merely cosmetic: against real GA output
  the old parser reads **245** and fails the `>= 600` gate. It passed only
  because the hosted floor runner is still on Swift 6.3 and its native build
  system emits one merged line. The Linux job carried the same latent break,
  which would have fired the moment its `swift:6.3` container was bumped.
- `CONTRIBUTING.md` no longer tells contributors that the beta drops test
  targets, nor hands them a per-target loop to work around it.

### Added

- **25 tests in 6 suites covering the portable core** (`Tests/ZPLKitTests/CoreAlgorithmTests.swift`),
  deliberately free of CoreGraphics so they run on Linux as well as Apple
  platforms. `ZPLKitTests` goes 161 to 186; the macOS suite goes 683 to **708
  tests in 82 suites**, and the Linux run goes 155 to **180**.
  - The GTIN check-digit algorithm, against six published real-world barcodes,
    plus the direction of its weighting (a leading zero must not change the
    result; appending one must).
  - `isASCIIDigit` rejecting fullwidth, Arabic-Indic, Devanagari, sub- and
    superscript and double-struck digits, and all six numeric barcode elements
    rejecting the same.
  - That the `isASCIIDigit` guard, not the checksum, is what keeps non-ASCII
    digits out of `^FD`. `hasValidGTINCheckDigit` uses `wholeNumberValue` and
    so returns `true` for a fullwidth `1234567890128`; only the guard running
    *before* it in each initializer rejects the input. Nothing previously
    pinned that ordering, and reversing it would have sent raw multibyte UTF-8
    to the printer.
  - `Rotation` and `ZPLFont` raw values, which are the literal ZPL orientation
    and font characters and therefore wire format, plus their emission through
    `^A0N` / `^BCR` / `^BEI`.
  - UPC-E field data, including the documented hazard that a seventh digit is a
    *leading* number system digit rather than a trailing check digit.

### Changed

- **The self-hosted runner moved from Xcode 27 beta to Xcode 27.0 GA**
  (27A266a), following macOS 27 and Swift 6.4 going GA. Stable Xcode 26.x
  remains unusable on macOS 27, so the Swift 6.3 floor check still lives on a
  GitHub-hosted runner.
- **The floor job pins its toolchain by path** (`/Applications/Xcode_26.6.app`)
  instead of inheriting the runner image default, and asserts the runner's
  Swift version against `Package.swift`. Inheriting meant the job would keep
  passing while silently testing a *newer* toolchain than the package
  advertises, the moment GitHub bumped the image.
- The macOS test-count gate is documented as catching a **dropped target**
  rather than tracking the exact total: the largest remainder after losing any
  one target is `708 - 114 = 594`, so the bound needs no adjustment as the
  suite grows.
- The DocC "unhandled file" warning is gone on the GA toolchain; a clean
  `swift build -Xswiftc -warnings-as-errors` emits zero warnings. The 1.0.4
  note about it no longer applies.

## [1.0.4] - 2026-09-05

> **Erratum.** The "unstable subset of the test targets" described under
> *Changed* below was never real. It was a test-counting bug in CI, not a
> toolchain bug; see the *Corrected* section of [1.0.5] for the measurement.
> The original text is left unedited. The second failure mode in that same
> entry, `swift test` exiting 0 when no bundle loads, is real and still stands.

No library code changed in this release. It corrects documentation that had
drifted from the code and closes the CI gaps that let that drift, and two build
breaks before it, go unnoticed.

### Fixed

- **`^SN` is documented as unrendered.** `ZPLKitRenderer` has no `^SN` case, so
  a `SerialNumber` element contributes *nothing* to a rendered preview: the
  field silently disappears. It appeared in neither the renderer's "Supported"
  nor its "Not implemented" list, so nothing warned you. Printed labels are
  unaffected, since the printer performs the substitution. `^FX` and `^PR` are
  also unhandled, correctly so, and are now listed too.
- **`^GFB` is not unimplemented.** It sat in the "Not implemented" table, but
  `GraphicParser` does decode binary `^GF`. The row described a real
  limitation (payload bytes equal to `^` or `~` truncate the command), so it is
  now a caveat rather than a missing feature.
- **Font `A` does not fall back to Font 0.** It maps to its own slot, which
  defaults to the system face Menlo. Only `B`-`Z` fall back to Font 0.
- `^XA` and `^XZ` were listed as supported commands. They have no parser case
  either; they are label delimiters with nothing to draw.
- The README's printer-discovery example broke out of `for await` without
  calling `stop()`, the pattern `ZPLPrinterBrowser`'s own documentation warns
  against.
- Three 1.0.0 changelog entries described API that never shipped:
  `printNetworkConfigLabel()`, an "idle timeout for automatic connection
  cleanup", and the pre-rename `Barcode`/`Text` expectation types. (The same
  release notes removing the idle-timeout claim from the README; it survived
  here.)
- `Fixtures.md` had the fixture metadata shape wrong three ways, and
  contradicted itself on two of them: keys carry no `.zpl` extension, the DPI
  field is `dpi` rather than `dpiValue`, and `features` holds ZPL command
  tokens (`"^BC"`) rather than prose names. Its `Fixture` struct also omitted
  `expectedBarcodes`, which a later snippet in the same article used.
- `GettingStarted.md` omitted the public `DPI.dpi200` case and `^CI`, which
  `ZPLLabel.render()` always emits.
- `BarcodeSymbology`'s documentation attributed macOS 26 to the Vision API. The
  Swift-native Vision API shipped in iOS 18 / macOS 15; 26 is ZPLKit's own
  platform floor.
- Linux is now offered in the bug-report template, and the pull-request
  template no longer points at a `[Unreleased]` changelog section that does not
  exist.

### Changed

- **CI no longer trusts `swift test`'s exit code.** It exits 0 in two
  situations where nothing meaningful ran: when it executes an unstable subset
  of the test targets (244 of 683 on one Xcode 27 beta, 408 of 683 on a later
  one, with a different subset dropped each time), and when *no* test bundle
  loads at all (with only the Command Line Tools selected, every bundle fails
  to load Testing.framework, every target reports failure, and the exit code is
  still 0). Every test step now fails on `Some test targets reported failures`
  alongside the existing count assertion.
  *(The first of those two situations was retracted in 1.0.5 - see the erratum
  above. The second is real and still stands.)*
- **The examples typecheck moved to the hosted runner.** It ran only in the
  fork-gated self-hosted job, so a fork PR that broke a documented example got
  a green CI. Moving it surfaced that the step had been broken all along: it
  hardcoded the Swift 6.4 module location, while Swift 6.3 writes
  `.swiftmodule` files to `<bin-path>/Modules`. It now probes both.
- **The Linux job builds with `-Xswiftc -warnings-as-errors`**, matching the
  macOS jobs. A Linux-only warning previously could not fail CI.
- **New `docs-build` job.** `.spi.yml` declares four `documentation_targets`
  that nothing ever built, so a DocC break would have surfaced only as missing
  documentation on Swift Package Index, after a release. The job runs
  `xcodebuild docbuild` and asserts all four archives are produced, without
  taking on the swift-docc-plugin dependency.

## [1.0.3] - 2026-08-18

### Added

- **Linux support for `ZPLKit`.** ZPL generation already worked on Linux (the
  only platform dependency, the CoreGraphics-backed `Graphic` element, was
  already behind `#if canImport`), but nothing tested or documented it, so it
  worked by accident and could have regressed silently.

  `Package.swift` now declares only `ZPLKit` and its tests when the host is not
  Darwin, so `swift build` and `swift test` both work on Linux instead of
  failing on the first Apple-only import. This runs the 155-test core suite
  there; previously no test could run on Linux at all. The Apple package graph
  is byte-identical to before. `ZPLKitRenderer` (CoreGraphics),
  `ZPLKitVerifier` (Vision), and `ZPLKitPrinter` (Network) remain Apple-only.

  CI builds and tests on `swift:6.3` and asserts that a consumer package
  renders a label byte-identically to macOS.

## [1.0.1] - 2026-08-17

### Fixed

- **watchOS builds.** `ZPLKitVerifier` used Vision unconditionally, so the
  package failed to compile for watchOS despite declaring `.watchOS(.v26)`. The
  Vision module is absent on watchOS under Xcode 26, and under Xcode 27 it
  imports but its Swift API (`DetectBarcodesRequest`, `RecognizeTextRequest`) is
  watchOS 27+. Its sources are now behind
  `#if canImport(Vision) && !os(watchOS)`; the module is empty on watchOS and
  `ZPLKit`, `ZPLKitRenderer`, and `ZPLKitPrinter` build normally.
- **`xcodebuild` builds of the package.** `Tools/RenderFixtures` and
  `Tools/VisualTests` used `@main` inside a file named `main.swift`. That
  filename is compiled in top-level-code mode, where `@main` is an error, so
  `xcodebuild -scheme ZPLKit-Package` failed at the Swift 6.3 floor even for
  macOS. SwiftPM tolerated it, which is why `swift build` never caught it. Both
  files are renamed after their target, so they compile as parse-as-library.
  This affects anyone building ZPLKit through Xcode rather than SwiftPM.
- `Tools/VisualTests` is now `#if os(macOS)`, since it depends on
  `ZPLKitVerifier` and so could not compile for watchOS.

### Changed

- CI now builds for iOS, tvOS, and watchOS via `xcodebuild -scheme
  ZPLKit-Package`, matching what Swift Package Index does. Previously only macOS
  was ever compiled, which is why the watchOS break shipped in 1.0.0. The
  whole-package scheme matters: the per-product `ZPLKit` scheme builds green on
  watchOS even when `ZPLKitVerifier` does not compile.

## [1.0.0] - 2026-08-14

> **Erratum.** The *Internal* entry below claiming CI "ran only a third of the
> test suite", because a bare `swift test` "executes only the first test target
> and exits 0 (244 of 670 tests)", was never real. It was a test-counting bug
> in CI, not a toolchain bug; see the *Corrected* section of [1.0.5]. The
> original text is left unedited.

First public release.

### Breaking changes

These affect anyone who built against pre-release code:

- The `ZPLVerifier` module (product) was renamed to `ZPLKitVerifier`. Update imports to `import ZPLKitVerifier`. The entry type is still named `ZPLVerifier`.
- `ZPLVerifier.analyze(_:)` and the `verify(...)` overloads are now `async throws` (migrated to the Swift-native Vision API).
- `ZPLKitVerifier`'s expectation types were renamed `Text` → `TextExpectation` and
  `Barcode` → `BarcodeExpectation`, so `Text` no longer collides with `ZPLKit.Text`
  when both modules are imported for the build → render → verify workflow.
- Minimum platforms are iOS 26 / macOS 26 / tvOS 26 / watchOS 26, and Swift 6.3
  is required (`swift-tools-version: 6.3`). An earlier pre-release targeted 27 /
  Swift 6.4; the floor was lowered so the package installs on a shipping
  toolchain rather than a beta OS. Nothing in the library needed the higher
  floor: the Swift-native Vision API shipped in iOS 18 / macOS 15, and
  `NetworkConnection` is macOS 26.
- Removed the inert `dpi:` parameter from `ZPLRenderer.render(_:)` and
  `renderToPNG(_:)`. Output dimensions are derived from the label's `^PW`/`^LL`
  dot values, so the parameter never had any effect.
- `ZPLRenderer.renderToPNG(_:)` returns a `PNGRenderResult` struct instead of a
  `(data:metrics:)` tuple. A tuple return type can never gain a member, so it
  would have been frozen at 1.0.
- Removed five public error cases that nothing ever threw:
  `PrinterError.printerNotFound` / `.receiveFailed`, `VerifierError.unexpected`,
  and `ZPLRendererError.parseError` / `.unsupportedCommand`. They documented
  conditions that could not occur, and deleting them after 1.0 would be a break.
  `ZPLParser.parse` keeps `throws` for future use.
- `CGImage.pngData()` and `CoreGraphicsRenderer` are now internal. The former is
  a retroactive extension on a system type, which collides with the same
  extension anywhere else in a consumer's dependency graph; the latter is
  unreachable in practice (`ParsedLabel` has no public initializer) and kept the
  internal parse-to-draw pipeline frozen. Use `ZPLRenderer.render(_:)`.
- `ZPLTemplate.render(with:)` is now `render(substituting:)`, matching
  `ZPLLabel`; `DataMatrix.size(_:)` is now `moduleSize(_:)`, matching
  `moduleWidth(_:)` / `magnification(_:)` on its siblings.
- `PrinterConfiguration.fieldRotation` is a typed `FieldRotation` enum instead of
  a `String`, and its cases spell the same as `ZPLKit.Rotation`
  (`.normal` / `.rotated90` / `.inverted` / `.rotated270`).
- `VerifierError.visionError` was removed (no consumers).

### Added

#### ZPLKit (Label Generation)
- Declarative Swift API using result builders for building ZPL labels
- **Text elements**: `Text`, `TextBlock` with fonts, rotation, reverse print, baseline positioning
- **1D Barcodes**: `Barcode128`, `Code39`, `EAN13`, `EAN8`, `UPCA`, `UPCE`, `Interleaved2of5`
- **2D Barcodes**: `QRCode`, `DataMatrix`, `PDF417`, `Aztec`, `IntelligentMail`
- **Shapes**: `Box`, `Circle`, `Ellipse`, `HorizontalLine`, `VerticalLine`, `DiagonalLine`
- **Graphics**: `Graphic` element for embedding CGImage content, with dithering (Floyd-Steinberg, Atkinson) and aspect-fill cropping
- **Utilities**: `Comment`, `SerialNumber` for label metadata and sequential numbering
- **Label configuration**: print quantity, print speed, darkness, reverse print, label home
- **Template substitution**: `{{variable}}` syntax for dynamic label content
- **Printer commands**: `PrinterCommand` enum for `~WL`, `~JC`, `~JR`, `~JA`
- **Type system**: `DPI`, `Dimension`, `Position`, `Rotation`, `ZPLFont` types
- Full Swift 6 concurrency support with `Sendable` conformance on all types
- Protocol conformances: `Codable`, `Equatable`, `Hashable`, `CustomStringConvertible`

#### ZPLKitRenderer (Parsing & Rendering)
- Native Swift ZPL parser supporting all major commands
- CoreGraphics-based rendering engine for PNG output
- Bundled Roboto Condensed Bold font for accurate Font 0 rendering
- Barcode rendering: Code128, Code39, EAN-13/8, UPC-A/E, Interleaved 2 of 5, QR, Aztec, PDF417
- Parser sub-modules: `BarcodeParser`, `ShapeParser`, `TextParser`, `GraphicParser`
- `^GF` graphic decoding: binary (`^GFB`), ASCII run-length compression in `^GFA` (repeat-count letters, `,`/`!` row fills, `:` row repeat), and `^GFC` `:B64:`/`:Z64:` (zlib) formats
- Hex character decoding (`^FH` with `_XX` sequences)
- Render metrics: parse time, render time, image dimensions

#### ZPLKitPrinter (Network Printing)
- `ZPLPrinter`: Send ZPL to printers via TCP (port 9100)
- `ZPLPrinterBrowser`: LAN discovery via Zebra's UDP broadcast protocol (port 4201)
- `DiscoveredPrinter`: Printer metadata from network discovery
- **Two-way communication**: `query()` method for bidirectional printer queries
- **Status queries**: `queryStatus()` for `~HS` (Host Status) response parsing
- **Printer info**: `queryInfo()` for `~HI` (Host Identification) response parsing
- **Memory status**: `queryMemory()` for `~HM` (Host Memory) response parsing
- **Configuration**: `PrinterConfiguration` with type-safe enums, presets, and `apply`/`setup` methods
- **Diagnostics**: combined status, info, memory, and settings in one call
- **Test pages**: `printConfigurationLabel()`
- Structured response types: `PrinterStatus`, `PrinterInfo`, `MemoryStatus`
- Async/await API with a configurable connection timeout and a per-call response timeout

#### ZPLKitVerifier (Label Verification)
- Barcode detection via Vision framework (Code128, QR, Code39, EAN-13, Aztec, PDF417, etc.), covering all 24 Vision symbologies
- Text OCR via the Swift-native `RecognizeTextRequest`
- **Discovery mode**: `analyze()` to discover all barcodes and text in an image
- **Assertion mode**: `verify()` with a declarative expectations DSL
- Expectation types: `BarcodeExpectation(symbology)` / `(symbology, containing:)` / `(symbology, exactly:)`, and `TextExpectation(substring)` / `(exactly:)`
- Vision hints optimization for faster detection
- Bounds/clipping detection for edge content
- Result types: `AnalysisResult`, `VerificationResult`, `DetectedBarcode`, `DetectedText`

#### Test Fixtures
- 125 ZPL fixture files covering text, barcodes, shapes, and graphics
- `fixtures.json` metadata with descriptions, categories, features, expected barcodes
- Reference images from Labelary for comparison
- Visual test harness with HTML comparison output
- Renderer accuracy scoring (90.5% baseline vs Labelary)

#### Documentation
- DocC documentation for all public types
- Getting Started guide with full API reference
- Test Fixtures guide for parser/renderer validation
- README with quick start examples

#### Quality
- Unit and integration tests across all modules
- GitHub Actions CI with visual comparison artifacts
- MIT license

### Changed
- `ParsedLabel` / `ParsedElement` and the other `Parsed*` types are documented as
  part of the public, semver-stable API, with doc comments on every property.
  `ParsedElement` may still gain cases in minor releases, so switch over it with
  a `default`.
- `BarcodeSymbology` is not `@frozen`, so future Vision symbologies can be added
  without a source break (switch over it with a `default` case).
- `Expectation` provides a default `visionHints`, so future protocol
  requirements will not break external conformers.
- `PrinterConfiguration.networkConfig(...)` / `dhcp()` (the `^NS` path) are
  documented as **experimental / not hardware-verified**: a static-IP change via
  `^NSP` + `~JR` was observed not to take effect on a GX420t (V56), so the
  emitted command shape and reset sequence are still unconfirmed. Use with
  caution and a recoverable printer.
- Adopted Swift 6.2's "approachable concurrency" upcoming-feature flags via a shared `swiftSettings` block applied to every first-party target: `NonisolatedNonsendingByDefault` and `InferIsolatedConformances`. (`InferSendableFromCaptures` is already enabled by default in Swift 6 language mode, so it is intentionally not enabled explicitly.) Default isolation remains `nonisolated`; the package is a library and does not force callers onto the main actor.
- `ZPLVerifier.analyze`/`verify` timing now uses `ContinuousClock`; the reported `*TimeSeconds` fields are documented as wall-clock (including time suspended at `await`).
- Set `swiftLanguageModes: [.v6]` explicitly in the manifest.
- Migrated `ZPLVerifier` to the Swift-native Vision API (`DetectBarcodesRequest`, `RecognizeTextRequest`, `ImageRequestHandler`), replacing the legacy `VN`-prefixed completion-handler API.
- `ZPLVerifier` now runs barcode and text recognition concurrently (`async let`), roughly halving analysis latency.
- **Removed the `Awesome` dependency** (and the `GraphicsTest` dev tool that used it); the library now has zero external dependencies.
- The README documents which ZPL commands the preview renderer implements, and
  what the four unimplemented ones (`^LR`, `^CI`, `^CC`/`^CT`, raw-binary
  `^GFB`) do on a printer versus in the preview.
- CI builds the package at its advertised floor on a GitHub-hosted `macos-26`
  runner (Xcode 26.6 / Swift 6.3) with `-warnings-as-errors`, which also gives
  fork PRs a CI signal. The self-hosted runner additionally covers the visual
  comparison and the opt-in live-printer job, gated behind a minimum accuracy
  score and per-job timeouts.

### Fixed

#### Label generation
- `^BY` module width is now emitted by every 1-D barcode (`Code39`, `EAN13`,
  `EAN8`, `UPCA`, `UPCE`, joining `Barcode128`/`Interleaved2of5`), and all expose
  a `moduleWidth(_:)` modifier. Previously a preceding barcode's module width
  could leak in via `^BY` stickiness.
- `EAN13`/`EAN8`/`UPCA` now reject a fully-specified value whose trailing check
  digit doesn't match the computed one, instead of letting the printer silently
  re-derive a different digit.
- Template substitution corrupted Code 128 payloads. Inside a `^BC` field a
  literal `>` is an invocation code, so `Barcode128`'s constructor rewrites it to
  `>0` before hex-escaping; substitution applied only the hex escaping, so
  `Barcode128("{{sku}}")` substituted with `PRICE>5` printed a symbol that
  scanned as `PRICE`. Substitution now tracks whether a placeholder sits inside a
  `^BC` field and applies the same escape order there, and only there.
- `HorizontalLine`/`VerticalLine` clamp resolved length/thickness to ≥ 1 dot,
  matching `Box`/`Circle`/`Ellipse` (a `^GB0` dimension is out-of-range on real
  firmware).
- `IntelligentMail` rejects a data string whose Barcode Identifier is invalid
  (the 2nd digit must be 0-4 per USPS-B-3200); previously it would emit an
  out-of-spec symbol.
- **Fixed ZPL corruption/injection**: free-form barcode payloads (`Barcode128`, `QRCode`, `PDF417`, `DataMatrix`, `Aztec`) and `render(substituting:)` values are now escaped (`^FH`), so `^`/`~`/`_` in data no longer breaks or injects into the command stream.
- Corrected `UPCE`'s documentation, which described a 7th digit as an explicit
  check digit. It is a *leading number system* digit, so following the old docs
  shifted every digit and encoded a different product. Verified against
  Labelary: `^FD0123456` renders pixel-identical to `^FD123456`.
- Corrected `Interleaved2of5` documentation, which claimed data "must be even"
  while the initializer accepts odd-length input (the printer prepends a 0).

#### Rendering and parsing
- 2-D barcodes rendered **mirrored**. `drawBarcodeImage` drew into the y-flipped
  ZPL context without un-flipping, so a QR's finder patterns landed at
  TL/BL/BR instead of TL/TR/BL. Affected QR, Aztec and PDF417. The verifier did
  not catch it because Vision decodes mirrored symbols happily.
- Rotated fields were placed on the wrong side of their `^FO` origin. Printers
  anchor the rotated bounding box's top-left *at* the origin; the renderer
  rotated *about* it, so `I` and `B` fields drew up and to the left (often
  clipped off the label) and `R` sat one glyph-height too far left.
- `^LH` (label home) was ignored, so every field of a label that sets a home
  offset rendered in the wrong place.
- `^PO` was ignored; `^POI` now renders the label rotated 180 degrees.
- `^FW` was not implemented, and a `^A` font rotation leaked into any barcode
  that omitted its orientation slot, so `^A0R` followed by `^BC,...` rendered
  the barcode rotated. Barcodes now take their default orientation from `^FW`;
  text still follows `^A`.
- `^FO`/`^FT` with a single coordinate were dropped entirely, so the field kept
  the previous field's position and drew on top of it. An omitted y defaults
  to 0.
- `^FB` survived `^FS`: a block whose field closed without `^FD` leaked its
  width and alignment onto the next field.
- `^CF` with an omitted height fell back to a hardcoded 30. The omitted height
  follows the supplied width, so `^CF0,,20` renders at 20.
- `^GFA` run-length runs were clamped to a single row of nibbles. The encoding
  is a flat nibble stream, so runs legitimately cross rows: `^GFA,8,8,1,VF` is
  an 8x8 solid square that decoded to an 8x1 sliver.
- `^GB`'s 5th parameter is a corner-rounding index of 0-8, not a radius in dots;
  it was used directly, so every rounded box came out nearly square.
- The interpretation line under a GTIN symbol showed the raw field data, one
  digit short of the symbol above it. EAN-13, EAN-8 and UPC-A captions now
  include the printer-computed check digit.
- Renderer: cache the bundled `CGFont` and reuse one `CIContext` per render pass; reset all `^FB` text-block state between fields.
- Renderer: single-allocation graphic buffer (removed a redundant copy); forward-compatible font-slot selection with documented Font 0 fallback; human-readable placeholder barcode names.
- **Fixed crashes reachable from public API**: zero-port force-unwrap in `query()`/`send()`, empty-`Data` `send()` trap, integer divide-by-zero on malformed `^GF` (`bytesPerRow == 0`), and a slice-offset bug in the `~HS`/`~HI`/`~HM` response parsers when given a non-zero-`startIndex` `Data`.

#### Printing and discovery
- **Fixed a `query()` hang**: a continuation race in `ZPLPrinter` could drop the result on fast connection failure and hang forever; it now always resumes.
- A cancelled `query()` could return truncated data as a *success*: the idle
  timer swallowed the cancellation and won the race against the receive task, so
  a partial `^HH` parsed into a silently incomplete `PrinterSettings`.
- `ZPLPrinterBrowser` leaked its thread, socket and a broadcast every 3 seconds
  for the life of the process when dropped without `stop()` — including in the
  README's own discovery example — because the discovery thread retained the
  browser, making `deinit` unreachable. The socket is now owned solely by that
  thread, `stop()` no longer closes a descriptor out from under it (which could
  hit an unrelated reused fd), and a stop/start cycle no longer closes the new
  session's socket. A failed socket setup no longer leaves a browser that
  reports itself running.
- POSIX `send()` now loops on partial writes and retries `EINTR`, validates `fcntl`/`getsockopt` results, honors fractional timeouts and task cancellation.
- `PrinterInfo.dpi` now reports 152 (not 150) for 6 dots/mm, matching its own
  docs and `DPI.dpi152`.
- `ZPLPrinter` now formats POSIX errors with the thread-safe `strerror_r` (the shared `strerror` buffer could race across concurrent `send()` calls).
- `ZPLVerifier` now preserves the underlying error, rethrows `CancellationError`, and validates image dimensions.
- Resolved Swift 6 temporary-pointer warning in `CoreGraphicsRenderer` paragraph-style creation; silenced unused-result `fcntl` warnings in `ZPLPrinter`.

#### Documentation
- Corrected the bundled font's license, which one doc comment gave as SIL Open
  Font License 1.1. Roboto Condensed is Apache License 2.0, as `NOTICE`, the
  README and the bundled `Roboto-LICENSE.txt` all correctly state.
- `ZPLParser` no longer claims the `Parsed*` types are internal and unstable,
  which contradicted both the changelog and `ParsedLabel`'s own documentation.
- Fixed a `DiagonalLine` sample that used a `.leftToRight` case that does not
  exist (so the snippet never compiled), a README bullet advertising an "idle
  timeout" feature that was never implemented, and a DocC landing page that
  described three modules and omitted `ZPLKitPrinter`.

### Internal
- Gated flaky live-network printer tests behind an env var so CI is hermetic by default; added hermetic regression tests for the fixes above.
- The test suite uses the Swift Testing framework throughout (no XCTest). Repetitive barcode-validity, clamping, parser-per-command, and verification matrices are parameterized into `@Test(arguments:)` tables. Coverage was preserved per target; the formerly hidden `SKIP`-prefixed Data Matrix test is now a tracked `@Test(.disabled(...))` skip.
- CI ran only a third of the test suite. On the Xcode 27 beta toolchain a bare
  `swift test` executes only the first test target and exits 0 (244 of 670
  tests). CI now runs every test target explicitly and asserts the total count. *(Retracted in 1.0.5 - see the erratum above.)*
- `VisualTests --labelary` fetched nothing: a percent-encoded request body made
  Labelary reject all 124 fixtures with "404 ... ZPL generated no labels". The
  API reads the body verbatim and never form-decodes it, so the ZPL is posted as
  raw bytes.
- `VisualTests` parsed fixture dimensions with a regex that could not match a
  decimal, so `2x0.75` became `2x0` and Labelary rejected the zero-height label
  with HTTP 400. This cost the 13 fixtures with 0.5/0.75-inch heights their
  reference renders. Unparseable filenames now warn instead of silently
  defaulting to 4x6.
- `VisualTests` exits non-zero when more than 10% of Labelary fetches fail, so a
  broken comparison can no longer report a green run.
- Visual reference set completed and corrected. 37 fixtures had no
  reference image at all (every `canonical_*` and `graphic_*` fixture), so the
  accuracy score covered only 70% of the corpus. A further 12 references were
  rendered at 812x1218 (a 4x6 fallback) rather than their true label size, and
  because they were compared against correctly-sized renders they scored *high*
  and inflated the reported accuracy. `--score` now validates every reference
  against the geometry implied by its filename and fails on a mismatch.
- Added a rotation fixture; there was no coverage of field orientation at all,
  which is why the rotated-field anchoring bug went unseen.

[1.2.1]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.2.1
[1.2.0]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.2.0
[1.1.0]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.1.0
[1.0.6]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.6
[1.2.2]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.2.2
[1.2.1]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.2.1
[1.2.0]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.2.0
[1.1.0]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.1.0
[1.0.6]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.6
[1.0.5]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.5
[1.0.4]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.4
[1.0.3]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.3
[1.0.1]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.1
[1.0.0]: https://github.com/jonathanspiva/zplkit/releases/tag/v1.0.0
