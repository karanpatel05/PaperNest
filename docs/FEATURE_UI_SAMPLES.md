# PaperTack Feature UI Samples

These are implementation-oriented UI samples for the feature roadmap. They are wireframes, not final artwork. Preserve PaperTack’s real logo, native SF typography, semantic lavender surfaces, existing navigation, localization, accessibility, and platform-specific presentation.

Global rules:

- iPhone uses native sheets and compact navigation.
- iPad and Mac use the existing trailing inspector where appropriate.
- Every action must be real; do not show unfinished features as disabled tiles.
- Every feature needs loading, empty, error, cancel, and success states where applicable.
- Originals remain unchanged unless the user explicitly creates a reversible edit.

## 1. OCR workflow completion

```text
┌──────────────────────────────────┐
│ OCR                         Done │
├──────────────────────────────────┤
│ Pages: 12     Language: English ▾│
│ [All pages] [Current] [Range]     │
│                                  │
│ Page 3   Recognized              │
│ Page 4   Processing…             │
│ Page 5   Needs review            │
│                                  │
│ [Recognize text] [Correct text]  │
├──────────────────────────────────┤
│ Cancel                 Apply      │
└──────────────────────────────────┘
```

States: Not recognized, Processing, Recognized, Corrected, Failed. The correction screen shows page preview, editable recognized lines, unsure markers, Save, Discard, and Undo.

## 2. PDF forms

```text
┌────────────────────────────────────┐
│ Form fields                   Done │
├────────────────────────────────────┤
│ [PDF page preview]                 │
│                                    │
│ Name        [__________________]   │
│ Date        [__________________]   │
│ Type        [Choose             ▾] │
│ ☑ I agree                           │
│                                    │
│ 3 fields complete · 1 remaining    │
├────────────────────────────────────┤
│ Save filled copy        Export     │
└────────────────────────────────────┘
```

Show unsupported fields honestly. Preserve fillability on untouched pages; warn before flattening edited pages.

## 3. Signatures and initials

```text
┌──────────────────────────────────┐
│ Signature                    Done │
├──────────────────────────────────┤
│ Saved signatures                  │
│ [Signature 1] [+ Add signature]   │
│                                  │
│ Draw signature                    │
│ ┌──────────────────────────────┐ │
│ │                              │ │
│ └──────────────────────────────┘ │
│ [Clear]                          │
│                                  │
│ Position: Bottom right ▾         │
│ Size:     ━━━━━●━━━━             │
├──────────────────────────────────┤
│ Cancel              Place on page│
└──────────────────────────────────┘
```

The page preview must show the signature before placement. Save reusable signatures only after explicit confirmation.

## 4. Password protection and redaction

```text
┌──────────────────────────────────┐
│ Protect PDF                  Done│
├──────────────────────────────────┤
│ Password                         │
│ [••••••••••••]                   │
│ Confirm  [••••••••••••]          │
│                                  │
│ [ ] Restrict copying             │
│ [ ] Restrict printing            │
│                                  │
│ Redact sensitive information     │
│ [Review redactions]              │
├──────────────────────────────────┤
│ Cancel          Export protected│
└──────────────────────────────────┘
```

Redaction uses a review screen: detected/selected regions are colored, the user confirms, then the export is flattened. Never call a visual watermark encryption.

## 5. PDF comparison

```text
┌─────────────────────────────────────────┐
│ Compare PDFs                         Done│
├─────────────────────────────────────────┤
│ Original: [Choose document          ▾]   │
│ New:      [Choose document          ▾]   │
│                                         │
│ [Side by side] [Overlay] [Text changes]  │
│                                         │
│  Page 2 / 8       3 changes              │
│ ┌──────────────┐  ┌──────────────┐       │
│ │ old page     │  │ new page     │       │
│ │ removed text │  │ added text   │       │
│ └──────────────┘  └──────────────┘       │
│                                         │
│ [Previous]                         [Next]│
└─────────────────────────────────────────┘
```

Use green for additions, red for removals, and amber for uncertain image-level differences. State whether the comparison is text-aware or image-only.

## 6. Scan-quality feedback and book mode

```text
┌──────────────────────────────────┐
│ Scan                         ⋯   │
│                                  │
│        [camera preview]          │
│                                  │
│             Ready                │
│      Document detected           │
│                                  │
│  [Book] [Document] [ID] [Photo]  │
│                                  │
│      ◉ Capture                   │
└──────────────────────────────────┘
```

Feedback states: Move closer, Hold steady, Improve lighting, Avoid glare, Page edge missing, Ready. Book mode shows left/right page curvature guides and a two-page result preview.

## 7. Templates and stationery

```text
┌──────────────────────────────────┐
│ New page                     Done │
├──────────────────────────────────┤
│ Recommended                      │
│ [Blank] [Lined] [Grid]           │
│                                  │
│ Planning                         │
│ [Cornell] [Weekly planner]       │
│ [Meeting notes] [Checklist]      │
│                                  │
│ My templates                 [+] │
│ [Project brief] [Invoice form]   │
└──────────────────────────────────┘
```

Each template tile has a small paper preview, title, page size, and an accessible description. Creating a template opens the existing editable page flow.

## 8. Review links and comments

```text
┌──────────────────────────────────┐
│ Share for review             Done│
├──────────────────────────────────┤
│ Access                           │
│ (•) Anyone with link can comment │
│ ( ) View only                    │
│                                  │
│ [Copy link]                      │
│                                  │
│ Comments                         │
│ 4 open · 2 resolved              │
│ [Open comments]                  │
│                                  │
│ Link expires       Never ▾       │
└──────────────────────────────────┘
```

Do not expose this UI until real sync/sharing and identity behavior exist. Include author, timestamp, reply, resolve, and conflict-copy states.

## 9. Structured capture

```text
┌──────────────────────────────────┐
│ Review extracted details     Done│
├──────────────────────────────────┤
│ Receipt preview                  │
│                                  │
│ Merchant    [Acme Market      ]  │
│ Date        [Nov 16, 2026     ]  │
│ Total       [$42.18            ]  │
│ Tax         [$3.18             ]  │
│                                  │
│ Low confidence: Total            │
│ [Keep values]        [Rescan]    │
└──────────────────────────────────┘
```

Use the same pattern for business cards and invoices. Every extracted value is editable before saving.

## 10. Reusable stamps and watermark presets

```text
┌──────────────────────────────────┐
│ Export                       Done │
├──────────────────────────────────┤
│ Watermark                        │
│ [None] [PaperTack] [Draft]       │
│ [Confidential] [Approved] [Custom]│
│                                  │
│ ┌──────────────────────────────┐ │
│ │          PaperTack            │ │
│ │       page preview            │ │
│ └──────────────────────────────┘ │
│ Placement  Center            ›   │
│ Opacity    ━━━━━●━━━━           │
│ Rotation   ━━━●━━━━━━           │
│                                  │
│ [ ] Include date                 │
├──────────────────────────────────┤
│ Cancel              Save / Share│
└──────────────────────────────────┘
```

The `PaperTack` preset uses the real project brand asset and remains optional. The original editable document is never modified.

## 11. Duplicate and cleanup assistant

```text
┌──────────────────────────────────┐
│ Clean up document            Done│
├──────────────────────────────────┤
│ Suggestions                      │
│                                  │
│ ☑ Blank page 4                   │
│ ☑ Duplicate of page 7            │
│ ☐ Similar to page 9 (review)     │
│                                  │
│ 2 selected · 3 pages affected    │
├──────────────────────────────────┤
│ Cancel                  Review   │
└──────────────────────────────────┘
```

The Review step shows before/after thumbnails and requires confirmation. Deletion must be undoable.

## 12. Handwriting-to-text and handwriting search

```text
┌──────────────────────────────────┐
│ Convert handwriting           Done│
├──────────────────────────────────┤
│ [selected ink preview]           │
│                                  │
│ Recognized text                  │
│ [Team meeting at 10:00         ] │
│                                  │
│ [Keep original ink]              │
│ [Replace selection]              │
├──────────────────────────────────┤
│ Cancel                 Insert text│
└──────────────────────────────────┘
```

Search results should show a handwritten-page badge, confidence, and a page preview. Do not expose handwriting search until recognition is real and tested.

## 13. Presentation mode

```text
┌──────────────────────────────────┐
│                       Exit  ⋯    │
│                                  │
│                                  │
│            page content          │
│                                  │
│                                  │
│  ‹                         ›     │
│       ○ ○ ● ○ ○                  │
└──────────────────────────────────┘
```

Tap to reveal controls. Support page navigation, laser pointer, pen pointer, and speaker notes on iPad/Mac. iPhone remains a viewer rather than a full presenter.

## 14. Audio-linked notes

```text
┌──────────────────────────────────┐
│ Meeting notes                Done │
├──────────────────────────────────┤
│ [page preview]                   │
│                                  │
│ 00:42  ● Recording               │
│ [Pause] [Stop]                   │
│                                  │
│ Timeline                         │
│ ───────●──────────────           │
│        handwritten note marker   │
│                                  │
│ [Play] [Delete recording]        │
└──────────────────────────────────┘
```

This requires explicit microphone permission, recording status, interruption handling, storage behavior, sync policy, and export rules before shipping.

## 15. Local document assistant

```text
┌──────────────────────────────────┐
│ Ask about this document      Done│
├──────────────────────────────────┤
│ Suggested                         │
│ [Summarize] [Find action items]  │
│ [Extract dates]                   │
│                                  │
│ Ask a question                   │
│ [______________________________] │
│                                  │
│ Answer                           │
│ The renewal date is…             │
│ Sources: pages 2, 5              │
└──────────────────────────────────┘
```

Show citations/page links for every answer. Clearly label on-device versus cloud processing and request consent before document transmission.

## Claude Code design-to-implementation prompt

```text
Read docs/FEATURE_UI_SAMPLES.md and implement only the next unblocked UI slice from the current roadmap.

Before editing, read AGENTS.md, docs/SESSION_HANDOFF.md, docs/IMPLEMENTATION_PLAN.md, CLAUDE_CODE_PROMPT.md, docs/ARCHITECTURE.md, and docs/CLEAN_NATIVE_DESIGN.md. Check Current claims and do not edit another agent’s active files.

Use the relevant wireframe in docs/FEATURE_UI_SAMPLES.md as the UI contract. Reuse existing PaperTack components, export sheets, trailing inspectors, scanner chrome, localization, and accessibility patterns. Do not create placeholder buttons, fake states, fake sync, fake OCR, or screens for backend capabilities that do not exist.

For the chosen slice:

- Inspect the current implementation and identify the smallest real user flow.
- Write failing tests before production code.
- Implement the UI only where the underlying behavior is real.
- Use LibraryStore and existing models as authorities.
- Preserve originals and use PageGeometry for page coordinates.
- Localize all user-visible strings in en/fr/es.
- Add accessibility identifiers and values.
- Verify iPhone, iPad, Mac where applicable, Dynamic Type, dark mode, French, and Spanish.
- Run relevant unit/UI tests and builds.
- Record actual outcomes in docs/TEST_MATRIX.md.

Report the selected slice, changed files, tests/builds run, limitations, and next UI slice.
```

