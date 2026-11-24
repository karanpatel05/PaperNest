# Edit a PDF's own text: cover and retype

Owner, 2026-11-24, choosing between cover-and-retype, a licensed PDF engine, and editing content streams: **"Cover and retype"**.

## Intent

Acrobat users fix a typo or change a figure in a PDF in place. PaperNest could mark up a PDF but not change its words. This adds that without an engine licence, keeping originals unmodified.

## What the person does

Select words on a PDF page (or a scan with recognised text). **Edit Text** in the selection bar opens the words in the inline editor, at their own place, size and nearest style. Typing replaces them; the old words are hidden under a patch of the page's own background colour. Undo takes the edit back. Moving or deleting the edited text uses the lasso, like any text box: the patch stays over the old words when the text moves, and deleting the text brings the old words back.

## Design

- **Model.** `TextBox.covers: [TextCover]?` — rectangles in source space, each with an opaque colour. Optional, so every stored text box encodes exactly as before, and an older build shows the text without the patches.
- **Proposal.** `PageRenderer.textEditProposal` reads the selected lines' font from the PDF (size, serif/sans/mono, bold, italic, colour), falls back to the line height, and samples each patch's colour from a ring of the rendered page around the line.
- **Store.** `LibraryStore.placeTextEdit` writes the box with its patches in one guarded write; undo goes through the editor's ink history.
- **Drawing.** Patches are drawn before the text. While the box is hidden for editing or dragging, its patches still draw, so the old words never show through.
- **Words.** A word mostly under a patch leaves the page's text layout: Find, selection, read aloud, search and text exports stop seeing it, and see the new words (typed text) instead.
- **Export.** A PDF page with patches is written as a picture of the page at the export's resolution with the patches painted in, then the text boxes as real text, then an invisible layer of the page's remaining own words, so the old words are gone from the file while search and copy still work. Image exports are pictures already.
- **Copies.** Copying or duplicating an edited box copies the words only, never the patches: a patch belongs to the page it hides.
- **Gate.** Pro, under the same feature as highlighting text (`.markup`). My call: the owner's Free/Pro list does not name it.

## Not done

The PDF's own font is not used: the nearest of the three families is. Pictures inside a PDF are not editable.

## Pictures (owner, 2026-11-24: "Yes, pictures next")

Press on a picture in a PDF page and the selection bar offers **Edit Picture** and **Remove Picture**.

- **Finding pictures.** `PDFPictureFinder` scans the page's content stream (`CGPDFScanner`) for image XObjects, following `q`/`Q`/`cm` and up to four levels of form XObjects, and reports where each is drawn, in source space. Pictures smaller than 12 points on a side are left out, and so is a picture covering most of the page: that is a scan, and the page itself.
- **Edit Picture** writes two objects in one write: a patch over the picture's place (a text box with no words and one patch, `TextBox.covers`) and, above it, a placed image of the picture lifted from the page at up to 300 dpi. The placed image is selected at once, so it can be dragged and resized; deleting it leaves the patch, so the picture is gone from that spot, as deleting a picture is in Acrobat. One undo takes both away.
- **Remove Picture** writes the patch alone.
- Deleting a patch with the lasso brings the page's own picture back.
- Export needs nothing new: a page with patches is already flattened.
