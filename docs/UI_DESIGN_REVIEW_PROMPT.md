# Claude Code UI Design Review Prompt

Copy this prompt into Claude Code to verify that the implemented PaperNest UI matches the approved design direction.

```text
Perform a UI design-implementation review for PaperNest.

Design references:

- docs/design/mockups/papernest-feature-atlas.png
- docs/FEATURE_UI_SAMPLES.md
- docs/CLAUDE_CODE_STATUS.md
- docs/CLEAN_NATIVE_DESIGN.md
- docs/WATERMARK_DESIGN_CLAUDE.md

Project instructions:

- Read AGENTS.md first.
- Read docs/SESSION_HANDOFF.md, especially Current claims and Who is editing what.
- Read docs/IMPLEMENTATION_PLAN.md and CLAUDE_CODE_PROMPT.md.
- Do not modify another agent’s claimed files.
- Do not implement new features during this review unless explicitly requested.

Review the currently implemented UI on the supported surfaces:

1. iPhone compact width
2. iPad regular width
3. Mac window
4. English, French, and Spanish
5. Light and dark appearance
6. Default and accessibility Dynamic Type sizes

For each implemented feature, verify:

- The layout hierarchy matches the design sample.
- The correct PaperNest lavender, navy, white, and semantic status colors are used.
- SF/native typography, spacing, corner radii, borders, and control sizes are consistent.
- The UI uses the correct platform presentation: sheet, inspector, navigation screen, or full-screen view.
- All controls fit without clipping, overlap, truncation, or inaccessible off-screen content.
- Long French and Spanish strings wrap or scroll correctly.
- VoiceOver labels, values, traits, focus order, and accessibility identifiers are present.
- Loading, empty, error, cancel, success, and save-failure states are usable.
- Buttons perform real actions and are not decorative placeholders.
- The editable original remains unchanged when the design calls for a derived export.
- The PaperNest watermark uses the real existing PaperNest brand asset, not a generated substitute.

Run real interactions, not only static screenshots. At minimum verify:

- Open each implemented feature from its real entry point.
- Change the primary option.
- Change at least one secondary control.
- Cancel and confirm that no unwanted state was saved.
- Save/export/share where supported.
- Reopen the document and verify persistence or intentional draft dismissal.
- Exercise one error or unavailable-state path.

For every mismatch, record:

- Feature and screen
- Platform, device/simulator, language, appearance, and Dynamic Type size
- Expected behavior from the design reference
- Actual behavior
- Severity: Critical, Major, Minor, or Polish
- Screenshot or test evidence path
- Recommended fix

Do not call a feature verified if it was only inspected in source code. Do not claim device, Mac, iCloud, signing, subscription, or external-editor verification unless it was actually run.

Use the repository’s commands where applicable:

- ./scripts/test.sh
- ./scripts/build-mac-app.sh
- ./scripts/ui-test-ios.sh
- xcodebuild -scheme PaperNestUI -destination 'generic/platform=iOS Simulator' build

Record actual command results in docs/TEST_MATRIX.md. Preserve existing uncommitted work and never use `git add -A`.

Final report format:

## UI review result

- Overall result: Pass, Pass with issues, or Blocked
- Features reviewed:
- Platforms reviewed:
- Locales reviewed:
- Accessibility sizes reviewed:

## Mismatches

| Severity | Feature/screen | Platform/state | Expected | Actual | Evidence | Fix |
|---|---|---|---|---|---|---|

## Verified interactions

- List each flow and its actual result.

## Unverified coverage

- List every platform, locale, state, or interaction that was not run.

## Recommended next fixes

Order fixes by severity and identify the smallest next implementation slice.
```

