# Measure tool

Owner, 2026-11-24: **"Yes, measure tool"** (Acrobat's Measure: distances and areas on drawings).

## What the person does

Document Tools → **Measure** turns on measuring for the page being read. A bar offers **Distance**, **Perimeter** and **Area**, the scale, **Finish** and **Done**.

- **Distance:** tap two points. A line with end ticks and its length ("12.5 ft") is placed.
- **Perimeter:** tap points along a path, then Finish. **Area:** tap the corners, then tap the first corner again or Finish. Each is outlined, with its total length or its area ("37.5 ft²") at its middle.
- **Scale:** "on paper = in reality", for example 1 in = 10 ft. It starts at actual size, in inches or centimetres by region.

## Design

- **Core** (`Measure`): length, perimeter and area (shoelace) in source points; `MeasureScale` turns points into real units (points → paper unit → ratio). Labels come from `MeasurementFormatter`, so units and decimals follow the reader's language ("12,5 pi" in French).
- **Saved as marks.** A measurement is ordinary ink (the line or outline, and the ticks) and a text box (its label), placed in one write through the guarded `applyInkChanges` and undone in one step. It moves, exports and prints like any markup. A label is the value when measured: it does not change if the marks are moved, or if the scale changes later (as in Acrobat).
- **The scale** is a tool setting kept on the device, not document data: no schema change.
- **Pro**, under markup, like Shapes.

## Not done

Labels do not update when a measurement is moved. There is no per-page scale stored in the document, and no snapping to the PDF's own lines.
