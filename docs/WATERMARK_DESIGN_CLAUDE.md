# PaperTack Watermark Design

## Intent

Watermarks should make a document's status or ownership obvious without making the page difficult to read. They must be applied as an explicit export/edit action, never silently. The editable PaperTack original remains unchanged; the watermark belongs to a reversible document operation or a derived export.

## Recommended visual styles

### 1. PaperTack — branded watermark

```text
┌──────────────────────────────────────┐
│                                      │
│              PaperTack               │  ← diagonal brand mark
│                                      │     existing PaperTack logo/mark
│             document content         │     plus wordmark
│                                      │
└──────────────────────────────────────┘
```

- Text: `PaperTack`
- Asset: reuse the real PaperTack brand mark/logo from the project; do not generate a substitute logo.
- Color: PaperTack lavender/deep accent, with a quiet neutral fallback for dense pages.
- Opacity: 0.10–0.16 by default.
- Rotation: −32°.
- Position: centered across the page.
- Purpose: optional product attribution for exports, never a forced watermark on ordinary free exports unless product policy explicitly changes.
- The export preview must make it obvious when PaperTack branding is enabled.

### 2. Confidential — security style

```text
┌──────────────────────────────────────┐
│                                      │
│          C O N F I D E N T I A L     │  ← diagonal, 32°
│                                      │     navy/red, 18% opacity
│             document content         │     outline or light fill
│                                      │
└──────────────────────────────────────┘
```

- Text: `CONFIDENTIAL`
- Color: semantic red, not pure saturated red
- Opacity: 0.14–0.20
- Rotation: −32°
- Position: centered across the page
- Blend: normal, with contrast checked against the page

### 3. Draft — light working-copy style

```text
┌──────────────────────────────────────┐
│ DRAFT                                │  ← top-right corner
│                                      │     small capsule
│             document content         │     muted lavender/gray
│                                      │     90% opacity
└──────────────────────────────────────┘
```

- Text: `DRAFT`
- Color: PaperTack lavender accent with a tinted background
- Shape: rounded capsule with 8–10 pt internal padding
- Position: top-right safe area
- Size: 11–13 pt semibold

### 4. Approved / Paid — status stamp style

```text
┌──────────────────────────────────────┐
│                                      │
│             document content         │      ◯ APPROVED
│                                      │        bottom-right
└──────────────────────────────────────┘
```

- Text: `APPROVED`, `PAID`, or a user-created status
- Shape: rounded rectangular stamp or outlined seal
- Color: semantic green/blue depending on status
- Opacity: 0.78–0.90
- Position: bottom-right by default
- Optional date line: locale-aware, below the status

### 5. Custom ownership — user-defined style

```text
┌──────────────────────────────────────┐
│                                      │
│        PaperTack · 2026              │  ← repeated light tile
│             document content         │     or single footer mark
│        Company Name · 2026           │
└──────────────────────────────────────┘
```

- User enters text, optional logo image, color, opacity, scale, rotation, and position. Pre-fill the custom example with `PaperTack` when the branded preset is selected.
- Limit custom text length and image dimensions.
- Offer `Center`, `Top right`, `Bottom right`, and `Tiled` placement.
- Warn that a watermark added to a flattened export cannot be removed from that export.

## Export-sheet design

Watermark belongs in the existing export inspector/sheet, not the main editor toolbar.

```text
┌──────────────────────────────────────┐
│ Export                         Done  │
├──────────────────────────────────────┤
│ Preview                              │
│ ┌──────────────────────────────────┐ │
│ │          CONFIDENTIAL             │ │
│ │       page preview with mark      │ │
│ └──────────────────────────────────┘ │
│                                      │
│ Watermark                            │
│ [ None ] [ PaperTack ] [ Confidential ]│
│ [ Draft ] [ Approved ] [ Custom ]     │
│                                      │
│ Text             CONFIDENTIAL        │
│ Placement        Center          ›   │
│ Opacity          ━━━━━●━━━━          │
│ Rotation         ━━━●━━━━━━          │
│ Include date     [ on/off ]           │
│                                      │
├──────────────────────────────────────┤
│ Cancel              Save / Share     │
└──────────────────────────────────────┘
```

Rules:

- `None` is the default.
- The preview updates immediately but does not mutate the original.
- Save, Copy, and Share use the same watermark configuration.
- If the output is a PDF, preserve selectable text where possible and place the watermark as a PDF layer/object. Flatten only when required by the chosen security operation.
- If the output is JPEG/PNG, render the watermark into the derived image.
- If the user cancels or dismisses the sheet, discard the watermark draft.

## Accessibility and localization

- Every preset is a labeled control with an accessibility value such as `Selected` or `Not selected`.
- Sliders expose localized names and percentage values.
- The preview announces the selected preset and placement.
- Do not concatenate translated fragments to form watermark labels.
- Add all strings to `L10n` and en/fr/es localization files.
- Verify long French and Spanish labels at accessibility text sizes.

## Data and safety requirements

- Do not store a watermark as a second metadata authority.
- Store watermark configuration with the export request or as a normal reversible page/document operation, following the existing architecture decision.
- Never overwrite the original asset.
- Require a confirmation step before applying a security watermark or flattening content.
- Do not claim cryptographic protection merely because a watermark is visible.
- Add undo where the watermark is applied to an editable document operation.

## Suggested acceptance tests

1. Export with `None` matches the current output byte/visual behavior where deterministic.
2. PaperTack, Confidential, Draft, Approved, and Custom render in the correct position, opacity, rotation, and color.
3. Canceling the export leaves the original unchanged.
4. Save, Copy, and Share all use the same watermark configuration.
5. Watermarks survive PDF reopen and image export.
6. Searchable PDF text remains selectable and is not visibly duplicated.
7. Long localized labels fit or scroll in en/fr/es.
8. Dynamic Type, VoiceOver, dark mode, iPhone, iPad, and Mac layouts remain usable.
9. A failed export keeps the sheet open and preserves the watermark draft.
10. Tests verify the watermark is not added twice after retrying Share or Save.

## Claude Code prompt

```text
Implement the PaperTack watermark feature described in docs/WATERMARK_DESIGN_CLAUDE.md.

Before editing, read:

- AGENTS.md
- docs/SESSION_HANDOFF.md, including Current claims and Who is editing what
- docs/IMPLEMENTATION_PLAN.md
- CLAUDE_CODE_PROMPT.md
- docs/ARCHITECTURE.md
- docs/CLEAN_NATIVE_DESIGN.md
- docs/WATERMARK_DESIGN_CLAUDE.md

First inspect the existing export inspector/sheet, ExportOptions, PDF/image rendering paths, localization, tests, and current git state. Reuse existing export flows; do not create a second export system or a fake preview.

Implement one coherent slice:

1. Add a real watermark model/configuration with presets: None, PaperTack, Confidential, Draft, Approved, and Custom. The PaperTack preset uses the existing real brand asset/wordmark.
2. Add a localized export UI with a live preview, placement, opacity, rotation, optional date, and Save/Copy/Share integration.
3. Keep the editable PaperTack original unchanged unless the existing architecture explicitly supports a reversible document operation; derived exports must never overwrite originals.
4. Render watermarks correctly in PDF and JPEG/PNG output, preserving searchable/selectable PDF text where supported.
5. Use PaperTack semantic colors, native controls, existing export layouts, and the approved Mac/iPad trailing inspector plus iPhone sheet behavior.
6. Add accessibility identifiers and values for preset selection, preview, placement, opacity, rotation, date toggle, and export actions.
7. Localize all user-visible strings through L10n in English, French, and Spanish. Check long translations and Dynamic Type.
8. Add unit tests for configuration and rendering, plus iOS UI tests for selecting a preset, changing placement/opacity, canceling, saving, and sharing.
9. Run the relevant tests, macOS build, and iOS Simulator build. Record actual outcomes in docs/TEST_MATRIX.md. Do not claim unrun device, signing, iCloud, or external-editor checks.

Do not add password protection, cryptographic encryption, redaction, or signature sending in this slice unless the existing implementation already supports them. Do not add placeholder controls. If the export architecture cannot support a requirement without a design decision, stop at the smallest working slice and report the blocker.

At the end report: changed files, implementation summary, tests/builds actually run, limitations, and the next recommended slice.
```

