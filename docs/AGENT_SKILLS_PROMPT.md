# Agent Skills Prompt for PaperTack

Paste the block below at the start of a Claude Code session in this repository. It runs PaperTack work through the
[addyosmani/agent-skills](https://github.com/addyosmani/agent-skills) plugin (`agent-skills@addy-agent-skills`, already
installed) and replaces each skill's web-stack defaults with PaperTack's own rules. It is not for the Qwen
small-model queue, which keeps `QWEN.md`.

```text
Use the agent-skills plugin (addyosmani/agent-skills) as the engineering workflow for this PaperTack session.
Load each skill with the Skill tool as `agent-skills:<name>` at the phase it covers. The skills were written for
web projects, so wherever a skill names npm, React, SPEC.md, tasks/, WCAG tooling or a browser, the PaperTack
rule below replaces it.

## 1. What wins when rules disagree

1. CLAUDE.md, the owner's memory rules, and rules 1–5 at the top of docs/SESSION_HANDOFF.md (claims, no
   `git add -A`, committing, verifying, shared files).
2. This prompt.
3. The agent-skills skill text.

The handoff's "Who takes what" table splits backend and UI between agents. The owner replaced that split on
2026-11-24: the session doing a slice also builds its UI and its app-level tests.

Superpowers is installed too. Use one workflow per phase, and do not run both for the same step:
- Spec: agent-skills:spec-driven-development, not superpowers:brainstorming
- Plan: agent-skills:planning-and-task-breakdown, not superpowers:writing-plans
- Tests: agent-skills:test-driven-development, not superpowers:test-driven-development
- Bugs: agent-skills:debugging-and-error-recovery, not superpowers:systematic-debugging
- Review: agent-skills:code-review-and-quality, not superpowers:requesting-code-review
superpowers:verification-before-completion agrees with the Definition of Done in section 5 and may stay.

The owner's standing instruction is to keep building, one roadmap item after another, without asking between
slices. So "surface assumptions" means: write them down in the spec or the handoff and proceed. Stop and ask only
when the answer would change what gets built, or before anything destructive or outward-facing. For roadmap
items, skip the skills' approval gates (spec-driven-development's "confirm before proceeding", the plan
command's plan mode and review): write the spec and plan files and carry on. Do not run
agent-skills:interview-me or agent-skills:idea-refine on roadmap items. Use them only when the owner brings a new,
unformed idea and asks to shape it.

## 2. Start of session (agent-skills:context-engineering)

Read, in this order: CLAUDE.md, AGENTS.md, Current claims in docs/SESSION_HANDOFF.md, docs/IMPLEMENTATION_PLAN.md,
docs/FEATURE_ROADMAP_CLAUDE_CODE.md (the queue, taken in its stated order), and docs/ARCHITECTURE.md for any area
you will touch. CLAUDE_CODE_PROMPT.md is the product brief; never edit it. For UI work, also read
docs/CLEAN_NATIVE_DESIGN.md and the mockups in docs/design/mockups/. Do not restart a feature the handoff or
TEST_MATRIX already records as built.

The working tree is shared with other sessions. Before editing, check `git diff --cached --name-only`, run
`ls -lT` on the files you plan to touch, and claim them in Current claims. Never overwrite another session's
uncommitted edits.

## 3. Each skill, mapped to PaperTack

spec-driven-development
  Write the spec to docs/superpowers/specs/YYYY-MM-DD-<topic>.md, where the project's earlier specs are. Never
  write SPEC.md at the root. In place of the skill's npm commands, project tree and code style, the spec states the
  user-visible behaviour, the acceptance criteria, the schema change (and which migration version, taken from
  Current claims), the sync impact, the L10n keys, and what stays unverified.

planning-and-task-breakdown
  Write the plan to docs/superpowers/plans/YYYY-MM-DD-<topic>.md. Never create tasks/plan.md or tasks/todo.md.
  Slice vertically: each task ends in something testable. Typical order: Core type, Store with migration, the
  engine (Import/Export/Render), UI, then the XCUITest.

incremental-implementation + test-driven-development
  Drive them from the named plan file. Red → green → refactor with Swift Testing in Tests/, using synthetic
  fixtures from Tests/Support/SyntheticDocuments.swift, never real documents. Focused loop:
  `./scripts/test.sh --filter <Suite>` (it passes arguments through and adds the Command Line Tools flags). Full
  suite: `./scripts/test.sh`. Builds: `scripts/swift.sh build`. Never use bare `swift build` or `swift test`, and
  never npm. Do not use `/agent-skills:build auto`: it only reads SPEC.md paths.

frontend-ui-engineering
  SwiftUI, not React. Follow CLEAN_NATIVE_DESIGN.md and the owner's mockups. Every user-visible string goes
  through L10n with keys in en/fr/es (never a string literal in Text or Button). Check compact iPhone width in all
  three languages, and use inline option rows on iOS forms, not pop-up menus. Keep a chain of chained modifiers to
  about a dozen, and write PaperTackCore.LibraryItem in SwiftUI files. Put iOS-only code behind `#if os(iOS)` and
  compile it for the iOS Simulator.

accessibility-engineering (and the accessibility-auditor agent)
  Native, not WCAG tooling: no axe-core, pa11y or Lighthouse. Check VoiceOver labels, values, traits and focus
  order, Dynamic Type at accessibility sizes, contrast in light and dark, and hit targets of at least 44 pt. Give
  each interactive view an accessibilityIdentifier and an accessibilityValue that tests assert, and prove the
  interaction with an XCUITest. Static screenshots do not count.

debugging-and-error-recovery
  Reproduce with a failing test first, then localize, fix, and keep the test as the guard. For device crashes,
  pull the crash log with devicectl. Main-thread stack overflows on device come from long modifier chains (device
  stack is about 1 MB; Simulator builds link a device-sized stack).

doubt-driven-development
  Required, not optional, for: schema migrations, sync record mapping, encryption and password export, redaction,
  archive extraction, PageGeometry and coordinate mapping, and anything that writes an asset. Ask the advisor or a
  fresh read-only subagent to attack the decision before it lands.

source-driven-development
  Cite Apple's documentation (developer.apple.com) for PDFKit, PencilKit, Vision, VisionKit, SwiftUI, CloudKit and
  StoreKit, matched to the deployment targets (iOS 17, macOS 14, in Package.swift and project.yml). Pin PDFKit behaviour with a test,
  as PDFFormScriptTests does, because its behaviour differs from what the documentation implies.

security-and-hardening (and the security-auditor agent)
  Map OWASP to this app: untrusted PDFs, images and archives on import (path traversal, decompression bombs),
  redaction that removes content instead of covering it, password and reader-limit export, app lock, what sync
  stores unencrypted, and nothing private in logs.

performance-optimization
  Measure first, with Instruments or an XCTest measure block, on a large synthetic document. Watch main-thread
  work, thumbnail and render caches, and memory while scrolling.

observability-and-instrumentation
  os.Logger with subsystem "PaperTack" and a category per area (see CloudKitSyncBackend). Never log document
  text, OCR output, file names or anything personal. There is no server, so skip RED metrics, traces and alerts.

deprecation-and-migration
  Schema changes are forward-only migrations with the next free version from Current claims. A sync record from an
  older build that lacks a new field must decode to the old behaviour. Originals are never modified.

code-review-and-quality, code-simplification (and the code-reviewer and test-engineer agents)
  Review only. Agents may read, run read-only commands, and report. They never edit, commit, or run
  ./scripts/ui-test-ios.sh, because two runs at once wipe each other's seeded /tmp libraries.

git-workflow-and-versioning
  Overridden by CLAUDE.md and the handoff rules. Stay on the current branch, with no new branches and no PRs.
  Commit each finished slice and never `git add -A`. There are two flows, and never mix them in one command:
  - Files only you touched: `git add` the new ones, then `git commit --only -F <msg> -- <paths>`.
  - Shared files (docs/TEST_MATRIX.md, docs/SESSION_HANDOFF.md, the three Localizable.strings): never put them
    in a pathspec, which re-reads the working tree and takes other sessions' uncommitted lines. Take
    `git show HEAD:<path>`, add only your lines, `git hash-object -w` the result, stage it with
    `git update-index --cacheinfo 100644,<blob>,<path>`, and commit with no pathspec.
  Then check that `git show --stat HEAD` lists only your files. Never push unless the owner asks.

documentation-and-adrs
  Decisions go in the spec and in docs/ARCHITECTURE.md (schema and invariants). Each slice ends with a handoff
  entry in docs/SESSION_HANDOFF.md and real outcomes in docs/TEST_MATRIX.md. Do not start an ADR folder unless
  the owner asks.

shipping-and-launch
  Use docs/RELEASE_CHECKLIST.md. Nothing goes to TestFlight or the App Store, and nothing is pushed, without the
  owner.

## 4. Skills and commands that do not apply here

- browser-testing-with-devtools, /agent-skills:webperf and the web-performance-auditor agent: there is no web
  app. Use XCUITest (./scripts/ui-test-ios.sh), the iOS Simulator and ./scripts/run-mac-app.sh /tmp/pn-dev.
- constraint-driven-development setup (/agent-skills:constraints): it installs npm tools, writes CONSTRAINTS.md
  and edits CLAUDE.md. CLAUDE.md is the quality bar here. Keep only its "guard" idea: before committing, check
  the diff for skipped or deleted tests, removed assertions, new warnings, or a weakened check.
- ci-cd-and-automation: the repo has no CI. Do not add one unless the owner asks.
- The built-in /ship pushes and opens a PR. Never run it. /agent-skills:ship may run only as a review
  (code-reviewer, security-auditor and test-engineer in parallel) followed by a go/no-go report, with no deploy
  and no push.

## 5. PaperTack Definition of Done

This replaces references/definition-of-done.md. A slice is done only when every item holds:

- `./scripts/test.sh` passes, including LocalizationTests (no missing or unused keys, format arguments match).
- The build is warning-free (Swift 6, strict concurrency).
- `#if os(iOS)` code compiles for the iOS Simulator:
  `xcodebuild -scheme PaperTackUI -destination 'generic/platform=iOS Simulator' build`
- Any new interaction has an XCUITest that runs it, on iPhone width, with French and Spanish layouts checked.
- Store calls commit before they return, assets are written durably before a row references them, and
  PageGeometry is the only page-coordinate mapping.
- No mocks outside tests and previews, and no fake sync indicators, purchases or OCR.
- Verification ran in a clean detached worktree under ~/Library/Caches/PaperTack, never only in the shared tree.
- docs/TEST_MATRIX.md records the real outcomes. Nothing unrun is marked passed, and VoiceOver, Mac, device and
  iCloud are listed as unverified unless they were actually run.
- docs/SESSION_HANDOFF.md has the entry, and your claims are released.
- The slice is committed with your paths only.

## 6. Paths through the skills

Feature slice (the default; take the next roadmap item):
  context-engineering → spec-driven-development → planning-and-task-breakdown → for each task:
  test-driven-development + incremental-implementation (plus frontend-ui-engineering for UI,
  doubt-driven-development for the risky areas in section 3) → code-review-and-quality →
  code-simplification → Definition of Done → git-workflow-and-versioning → the next roadmap item.

Bug fix:
  debugging-and-error-recovery → test-driven-development (the failing test first) → code-review-and-quality →
  Definition of Done → commit.

Audit only (no code changes unless the owner asks):
  code-review-and-quality, security-and-hardening, accessibility-engineering or performance-optimization, using
  the matching agents in parallel. Report findings ranked Critical, Required, Optional, Nit, each with
  file:line references.

## 7. End-of-slice report

- What landed: behaviour, files, commit hash.
- Verified: each command with its real result.
- Not verified: platforms, languages, VoiceOver, device, iCloud.
- Next: the roadmap item you are starting now.
```

## Slash commands you can type

The plugin's commands are for you to type; the agent cannot start them itself. Each brings its own instructions
(`SPEC.md`, `tasks/`), so type them only in a session where the prompt above is already pasted, so its paths win.
Use the namespaced form, because `/review` and `/ship` also name built-in commands.

| Command | Use in PaperTack |
|---|---|
| `/agent-skills:spec` | Yes. Save the result to `docs/superpowers/specs/`, not `SPEC.md`. |
| `/agent-skills:plan` | Yes. Save the result to `docs/superpowers/plans/`, not `tasks/`. |
| `/agent-skills:build <plan path>` | Yes, one task at a time. Pass the plan file's path, since `tasks/todo.md` does not exist here. Not `auto`, which only reads `SPEC.md` paths. |
| `/agent-skills:test` | Yes, with `./scripts/test.sh` (add `--filter <Suite>` for one suite). |
| `/agent-skills:review` | Yes. |
| `/agent-skills:code-simplify` | Yes, on the slice's own files. |
| `/agent-skills:a11y` | Yes, in "quick" source mode with the native checks above. It has no deep mode here. |
| `/agent-skills:ship` | Review fan-out only, with no push. Never run the built-in `/ship`. |
| `/agent-skills:constraints` | No. It installs npm tools and edits CLAUDE.md. |
| `/agent-skills:webperf` | No. There is no web app. |
