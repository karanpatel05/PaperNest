# Tape for studying

Owner, 2026-11-24, choosing between tape and a measure tool: **"Tape for studying"**.

## What the person does

Choose the highlighter's **Tape** style and drag across what is to be remembered: a straight, opaque, striped strip lies over it. While reading, a tap on a strip shows what is under it and outlines the strip; another tap covers it again. A document always opens with its tape down.

## Design

- **Model.** Ink: `InkStroke.isTape`, optional, so every other stroke encodes as before and an older build draws tape as an ordinary highlight. Tape is highlighter ink, so the eraser, the lasso, copy and paste, undo and sync treat it like any highlight.
- **Drawing.** The highlighter's sixth style, beside standard, flat, underline, marker and straight: always straight, square-ended, fully opaque. The iPad canvas previews and shows it as opaque ink, and keeps the flag on pieces left by the eraser. The renderer draws an opaque band with faint diagonal stripes (`PageRenderer.drawTape`).
- **Revealing.** `TapeRevealOverlay`, while reading: a tap target shaped exactly to each strip (`Tape.outlines`). Which strips are showing is the window's state (`DocumentView.revealedTape`), never saved; a shown strip is left out of the page's picture.
- **Leaving the app.** Exports and printing leave tape out (`layers(includingTape: false)`), so notes print and share whole. A page whose only mark is tape goes out as the file it came in as. My call: tape is a study aid on the screen.

## Not done

Strips are revealed one at a time; there is no Show All. Tape is shown down, not revealable, while marking up.
