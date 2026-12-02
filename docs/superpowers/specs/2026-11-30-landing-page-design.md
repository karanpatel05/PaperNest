# PaperTack landing page: design

Status: approved by the owner, 2026-11-30 ("Yes, build it"). Built the same day as a live web page,
`website/index.html`, published as a private Artifact (https://claude.ai/artifact/KypdLAhW3mQEVky5vCMqn8).

**Change of medium (owner, 2026-11-30: "Live web page").** The plan was a Figma design, but the owner's Figma
account (Starter plan, View seat) had already used its 20 MCP calls for the month, and `use_figma` counts toward
them. The empty file "PaperTack — Landing page" (key `OLfcNyo0mu6RArz8zDLVL8`) is in the owner's drafts. Once the
limit resets, the page can be rebuilt there in about 6–8 calls with the live page as the reference.

## Intent

A launch landing page whose one job is to get visitors to **Download on the App Store**. Visitors are people in the
US and Canada who handle paper (students, freelancers, small-office workers) and use an iPhone, and often an iPad or
a Mac. In under a minute the page should tell them three things: PaperTack turns paper into tidy, searchable
documents; it moves with them from iPhone to iPad to Mac; and it's free to start.

## Choices made with the owner

- **CTA:** Download on the App Store (a launch page, not a waitlist). Owner, 2026-11-30.
- **Direction:** "A. Paper desk" (light, papery, in the app's own style) with **bento-grid features**. Owner, 2026-11-30.
- **Template source:** Aceternity UI (ui.aceternity.com). Owner, 2026-11-30. The design borrows its page structure
  and components (listed below) so a developer can build it from those parts later.

## Approaches considered

| | Approach | Trade-off | Outcome |
|---|---|---|---|
| A | Paper desk: light page, one document moving across the three devices | Matches the app; calmer than a dark page | **Picked**, with B's grid for features |
| B | Bento showcase: features as a grid of mixed-size tiles | Current and scannable; harder to keep tidy | Used for the features section only |
| C | Graphite stage: dark hero, lit devices, violet glow | Most striking; contradicts the app's calm look and the no-glow rule | Dropped |

## Goals

- The App Store button is on screen at every scroll depth: nav, hero, pricing and closing section.
- Explain the iPhone → iPad → Mac flow at a glance.
- Show the breadth of tools without a wall of text (bento grid).
- Show Free vs Pro honestly.
- Desktop (1440 wide) first. A phone (390 wide) version follows once the desktop one is approved.

## Non-goals

- Building the site in code (a later step; Aceternity components make it straightforward).
- Blog, accounts, sign-in, newsletter or waitlist.
- French and Spanish versions of the page (the language section says the app speaks all three).

## Anti-goals (failure even if it looks good)

- Star ratings, download counts, testimonials, press or "trusted by" logos. None exist yet.
- Fake crossed-out prices or invented discounts.
- Claims the app doesn't make: searchable handwriting, "unlimited cloud storage", end-to-end encryption.
- The generic AI-startup look: purple gradients, glows, aurora, beams, sparkles, meteors.

## Constraints

- **Look:** the app's 2026-11-22 direction ("calm, papery, exact", `docs/CLEAN_NATIVE_DESIGN.md`).
  - Plus Jakarta Sans. Headings semibold (600); the display headline may go to 700 at large size.
  - Paper white `#F7F7F5` page, white `#FFFFFF` cards with hairline `#E6E6E3` borders, raised `#F0F0ED` wells.
  - Text graphite `#17172B`, secondary `#62636E`.
  - Violet `#7545F8` only for the primary button, links, the selected state and the logo; lavender `#F2EDFF`
    for soft tints.
  - Corners 10 (controls), 14 (cards), 18 (panels); spacing on a 4-point grid.
  - Signature: stacked sheet edges behind multi-page documents.
- **Logo:** the real brand mark (`Sources/PaperTackUI/Resources/Brand.xcassets/BrandMarkLarge.imageset`).
- **Working name:** "PaperTack" isn't a cleared trademark, so all text stays editable in Figma.
- **Prices** (owner, 2026-12-02, replacing the brief's $3.99/$24.99 proposals): US $0.99 a month, $7.99 a year. The page shows "About 67¢ a month, billed yearly" and labels prices as US dollars.
- **App Store badge:** a placeholder drawn in Figma. Apple's official badge artwork must replace it before
  publishing.
- **iCloud sync** isn't verified yet (M2 gate not met, no real container). The page shows it because the launch
  needs it; it must ship before this page does.
- **Ads:** the free tier will show ads (owner, 2026-11-13). The pricing section says Pro removes them; it doesn't hide
  that.
- **Figma budget:** Starter plan, View seat: 20 read calls a month. Build with write calls; use at most about 5
  screenshots.

## The page, top to bottom

| # | Section | Aceternity part | Content |
|---|---|---|---|
| 1 | Nav | Resizable Navbar (full bar that shrinks to a floating pill on scroll) | Logo + PaperTack · Features · How it works · Pricing · FAQ · App Store button |
| 2 | Hero | Hero section + Grid and Dot Background (faint dot grid, like dotted notebook paper) + Container Scroll Animation for the device frame | Eyebrow pill "For iPhone, iPad and Mac". Centered headline, one accent word in serif italic (e.g. "Paper in. *Notes* out."). One-line subhead. App Store button + "Free to start · English, Français, Español". Below: the Mac in the middle, iPad and iPhone overlapping it, showing one document |
| 3 | How it works | Feature section, 3 columns (Sticky Scroll Reveal in code) | 1 Scan on iPhone · 2 Write on iPad · 3 Export from Mac, each with a small app screen |
| 4 | Features | Bento Grid | Mixed-size tiles: Scan with edge detection (large), Before/after cleanup (Compare slider), Apple Pencil ink, Text recognition and search (Pro mark), PDF tools (merge, split, sign, fill forms), Export formats (PDF, JPEG, PNG, TXT, Word), Wi-Fi transfer by QR code |
| 5 | Private by design | Simple feature band | Text recognition runs on the device · No account needed to scan · Originals are never changed · Everything exports, always |
| 6 | Every screen | Devices row (as on Aceternity's notes page) | iPhone, iPad, Mac cards with one line each; iCloud sync line |
| 7 | Pricing | Pricing section | Free card and Pro card (violet edge), monthly/yearly switch, real feature lists from `ProFeature.swift` |
| 8 | FAQ | FAQ block | 5–6 questions: which devices, is it free, does it need an account, where documents live, languages, cancelling |
| 9 | Closing CTA | CTA section on the dot grid | Big line + App Store button, paper-stack illustration |
| 10 | Footer | Footer with large faded wordmark | Logo, links (Privacy, Terms, Support as labels only, no fake URLs), a static "English · Français · Español" line (a switch that switches nothing would contradict the non-goal), © 2026, Apple trademark line |

## As built (2026-11-30)

- One self-contained file, vanilla CSS and JS; Aceternity's patterns are recreated, not copied (its components are React + Motion and some blocks are paid).
- Light and dark themes from the app's own `Theme.swift` values; document paper stays white in both.
- Hero headline: "Scan it. Write on it. *Keep it.*" (Plus Jakarta Sans 700 with Instrument Serif italic). Handwriting in the mocks uses Caveat.
- The before/after tile shows the scanner's real filters (original vs black and white), not the concept board's "remove shadows".
- iCloud sync appears only as one line in the devices section and in two FAQ answers, never in a pricing column.
- The Free column lists the PaperTack mark on exports and ads on iPhone and iPad. Pro lists only `ProFeature` items plus "no ads".
- App Store buttons are plain text linking to the page's own download section until the real listing URL exists.
- Below 720px the hero drops the Mac and shows the iPad and iPhone larger.

## Left to the builder (my calls)

- **App screens** are redrawn in Figma as clean vector UI in the app's current style, with sample content
  (e.g. "Biology Notes", a receipt). The existing screenshots in `docs/screenshots` predate the font change. Real App
  Store screenshots can replace them later.
- **Serif accent word:** Instrument Serif italic (Google Fonts) for one word in the headline only, Aceternity's
  signature move. Drop it if it feels off-brand.
- **Copy** is drafted by me in plain, honest language; the owner edits it in Figma.
- **Motion** is noted on the frames (navbar shrink, device tilt, bento hover, compare slider) for whoever codes it;
  Figma shows the resting state.
