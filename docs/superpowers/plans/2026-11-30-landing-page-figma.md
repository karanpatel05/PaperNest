# PaperTack landing page (Figma) Implementation Plan

> **Superseded 2026-11-30.** Task 1 stopped at its first `use_figma` call: the owner's Figma Starter plan had no MCP calls left this month. The owner chose "Live web page" instead; it is `website/index.html`, published at https://claude.ai/artifact/KypdLAhW3mQEVky5vCMqn8. Tasks 2–5 below still describe the Figma rebuild for when the limit resets.

> **For agentic workers:** executed natively in the session that wrote it (owner: "Yes, build it"). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A desktop (1440 wide) landing page for PaperTack in a new Figma design file, built from the approved spec.

**Architecture:** One Figma file, "PaperTack — Landing page". Page "Landing" holds one top-level frame "Desktop 1440" in vertical auto layout; each section is a child frame named after the spec's section table. Colours and type are local variables and text styles so the owner can retheme in one place.

**Tech Stack:** Figma via the official Figma MCP server (`use_figma` Plugin API scripts), Plus Jakarta Sans and Instrument Serif (Google Fonts, available in Figma), the brand mark PNG uploaded with `upload_assets`.

**Spec:** `docs/superpowers/specs/2026-11-30-landing-page-design.md`

## Global Constraints

- Colours: page `#F7F7F5`, card `#FFFFFF`, border `#E6E6E3`, raised `#F0F0ED`, text `#17172B`, secondary `#62636E`, violet `#7545F8`, lavender `#F2EDFF`.
- Corners 10 / 14 / 18; spacing on a 4-point grid; content width 1200 inside 1440.
- Plus Jakarta Sans everywhere; one serif italic accent word (Instrument Serif) in the hero headline only.
- Violet only on the primary button, links, selected states and the logo. No gradients, glows or coloured shadows.
- No ratings, user counts, testimonials, press logos, crossed-out prices or invented discounts.
- Prices: $3.99 / month, $24.99 / year, labelled "USD; prices may vary by region".
- App Store badge is a labelled placeholder.
- Figma reads (screenshots) ≤ 5 for the whole build.

## Review Focus

- French and Spanish copy runs about 20–30% longer: buttons and bento titles use auto layout with hug/fill, never fixed-width text that would clip.
- The 390-wide phone version comes next: sections are auto-layout stacks so they can reflow, not absolutely placed groups.
- Text on lavender and violet keeps at least 4.5:1 contrast (white on `#7545F8` passes; secondary grey on lavender must be checked).
- Every claim on the page matches what the app does today or at launch (sync flagged in the spec).
- The App Store button is visible in nav, hero, pricing and closing CTA.

---

### Task 1: File, tokens and logo

- [ ] Create the design file in the owner's drafts (`create_new_file`), then `create_session`.
- [ ] Create a variable collection "PaperTack" with the colours above and text styles: Display 72/76 Bold, H2 44/52 SemiBold, H3 22/28 SemiBold, Body L 18/28 Regular, Body 16/24 Regular, Small 14/20 Medium, Eyebrow 13/16 SemiBold.
- [ ] Upload `Sources/PaperTackUI/Resources/Brand.xcassets/BrandMarkLarge.imageset/brand-mark-large.png` as the logo.
- [ ] Check: the variables and styles are listed by a `use_figma` read-back script (no screenshot spent).

### Task 2: Nav and hero

- [ ] "Desktop 1440" frame on the dot-grid background; nav bar as a floating pill (logo, links, App Store button).
- [ ] Hero: eyebrow pill, headline "Paper in. *Notes* out.", subhead, App Store badge + "Free to start · English, Français, Español".
- [ ] Device composition: Mac (library), iPad (page with Pencil ink), iPhone (scan review) with vector app UI.
- [ ] Check: screenshot 1 of the hero.

### Task 3: How it works, bento features, privacy, devices

- [ ] Three step cards: Scan on iPhone, Write on iPad, Export from Mac.
- [ ] Bento grid (3 columns, mixed spans): Scan with edge detection, Before/after cleanup, Apple Pencil ink, Text recognition (Pro), PDF tools, Export formats, Wi-Fi transfer by QR.
- [ ] Privacy band (4 points) and the every-screen devices row with the iCloud line.
- [ ] Check: screenshot 2 of the middle of the page.

### Task 4: Pricing, FAQ, closing CTA, footer

- [ ] Pricing: monthly/yearly switch, Free and Pro cards with the lists from `ProFeature.swift` and the ads/watermark lines.
- [ ] FAQ: six questions with the first one open.
- [ ] Closing CTA on the dot grid with a paper-stack illustration; footer with the faded wordmark.
- [ ] Check: screenshot 3 of the lower page.

### Task 5: Review and polish

- [ ] Screenshot 4 of the whole page; fix spacing, alignment and contrast issues found.
- [ ] Commit the plan and spec updates; give the owner the Figma link.
