# PaperTack: project instructions

For the owner-assigned **Qwen small-model queue**, start with `QWEN.md` → `docs/QWEN_HANDOFF.md` → `docs/qwen/PROGRESS.md` and the current task card. Read only Current claims from `docs/SESSION_HANDOFF.md` for coordination; the compact handoff replaces the full-history read for this queue. Other sessions start by reading `docs/SESSION_HANDOFF.md` and `docs/IMPLEMENTATION_PLAN.md`. The product brief is `CLAUDE_CODE_PROMPT.md`. Leave it unchanged.

Design work: follow `docs/CLEAN_NATIVE_DESIGN.md` and the owner's mockups in `docs/design/mockups/`. Claude and Codex share this working tree; check "Who is editing what" at the top of `docs/SESSION_HANDOFF.md` before editing UI files.

## Verify

```bash
./scripts/test.sh                 # all tests (Swift Testing)
./scripts/build-mac-app.sh        # dev PaperTack.app; prints its path (under ~/Library/Caches/PaperTack)
./scripts/run-mac-app.sh /tmp/pn-dev   # build + open with a seeded throwaway library; never test against a real library
./scripts/prune-caches.sh         # list build caches whose checkout is gone; --delete removes them
./scripts/sim-try.sh --open "<item>"     # iOS: build the app, launch it onto that item in a free Simulator, screenshot
./scripts/ui-test-one.sh <Class[/test]>  # iOS: run only these UI tests, on one free Simulator
```

- Build output and built `.app` bundles live in `~/Library/Caches/PaperTack/build-<hash>` (`scripts/env.sh`), because the checkout is on an iCloud-synced Desktop. iCloud re-tags bundles after signing, which breaks `codesign --verify`. Use `scripts/swift.sh <cmd>` instead of bare `swift build`/`swift run`, and never commit or sync `.build`.
- iOS: `xcodebuild -scheme PaperTackUI -destination 'generic/platform=iOS Simulator' build`, and `scripts/build-ios-sim-app.sh` for a Simulator app. `scripts/swift.sh run papertack-seed <lib> <files…>` seeds a library. Debug launch args: `-PaperTackDebugOpenItem <name>`, `-PaperTackDebugShowExport YES`, `-PaperTackDebugShowCrop YES`.
- Sanitizers: `./scripts/test.sh --sanitize=thread` (Xcode only).
- iOS UI tests: `./scripts/ui-test-ios.sh` (XCUITest, headless). Use it to verify interactions; static screenshots don't count as interaction tests. Give interactive views an `accessibilityIdentifier` and an `accessibilityValue` that tests can assert.
- Iterate cheaply, prove once. An XCUITest run spends about 30 s installing and starting its runner before the first test, then launches the app again for each test, so don't use it just to look at a change. Go in this order:
  1. Logic: `./scripts/test.sh --filter <Suite>` on the Mac.
  2. A screen while you build it: `scripts/sim-try.sh` (`--lang fr`, `--no-build` to relaunch, `-- <debug launch args>`), then tap with the Simulator tool. Shared UI also shows in `./scripts/run-mac-app.sh`.
  3. Proof: run the slice's own tests once with `scripts/ui-test-one.sh` (`--seed` if they read `ui-test-ios.sh`'s `/tmp` libraries). Use the whole suite (`./scripts/ui-test-ios.sh`) when a change reaches many screens. Don't rerun passing tests for a clean final pass.
  - To run or test, build for a named simulator. `generic/platform=iOS Simulator` is fine for a compile check, but it builds both arm64 and x86_64.
  - Without `--device`, both scripts pick an iPhone nobody else is using and claim it for 30 minutes (`~/Library/Caches/PaperTack/sim-claims`). They refuse a simulator that another `xcodebuild test` is using or another session has claimed. They can't see a session that drives a simulator with plain `simctl`.
- If Xcode is installed but its license isn't accepted, prefix the commands with `DEVELOPER_DIR=/Library/Developer/CommandLineTools`.
- Under Command Line Tools only, `scripts/test.sh` adds `-F`/rpath flags and `-disable-cross-import-overlays`. Without them Swift Testing fails to import.
- Record real command outcomes in `docs/TEST_MATRIX.md`. Never mark unrun checks as passed.

## Conventions

- Swift 6 language mode with strict concurrency. Keep builds warning-free.
- `LibraryStore` (SQLite) is the only authority for metadata. Assets are immutable and content-addressed (SHA-256). Write the file durably *before* any row references it. Don't add a second store or cache that acts as truth.
- A mutating store call commits before it returns. UI state changes only after the commit, so an edit never appears saved before it's durable.
- Page coordinates: `PageGeometry` is the only mapping. Ink, text and OCR live in upright, uncropped source space with a top-left origin. Never write ad-hoc flips or rotations in drawing code.
- Originals are never modified. Edits are `PageTransform`s with history.
- All user-visible strings go through `L10n` (`Sources/PaperTackUI/Localization.swift`) with keys in en/fr/es `.lproj`. `LocalizationTests` fails on missing or unused keys and on mismatched format arguments.
- In SwiftUI, never pass a string literal to `Text`/`Button`, since literals are looked up in the main bundle. Pass `L10n` strings, or use `Text(verbatim:)` for non-language text.
- In views that import SwiftUI (and in tests that import PDFKit), write `PaperTackCore.LibraryItem`, because SwiftUI also declares a `LibraryItem` type.
- Keep a run of chained modifiers to about a dozen. A debug build keeps every link of a chain on the stack until the function returns, and a device's main thread has 1 MB where the Mac has 8: as one chain `DocumentView.body` needed 885 KB and crashed a real iPad on opening a document. Split a long chain into functions that each take the view so far and add a run of modifiers, as `DocumentView.body` does. That changes nothing but the stack; moving a run into a `ViewModifier` or a `View` of its own saves more, but it then re-evaluates on its own, so check what relied on the whole body refreshing. Simulator builds link with a device-sized stack (`project.yml`), so a UI test that opens the screen fails the way a device would.
- Tests use synthetic fixtures (`Tests/Support/SyntheticDocuments.swift`), never real documents.
- Mocks belong only in tests and previews. No fake sync indicators, simulated purchases or fabricated OCR.
- iOS-only code goes behind `#if os(iOS)`. Compile it for the iOS Simulator before calling it done.
- Check layouts on iPhone width (compact) in en/fr/es. Pop-up option menus truncate French and Spanish values, so iOS forms use inline option rows.
- Keyboard shortcuts must not clash with system ones (⌘E is "Use Selection for Find"). UIKit logs clashes at launch under `UIKit:MenuBuilder`.
- The Xcode project is generated from `project.yml`. Edit that file, never the generated project.
