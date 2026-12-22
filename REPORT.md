# DocuAI — Report

# v1.0.18

PDF -> Word uses a free AI layout model **inside the app** (no server, no
API key, works offline). Nothing else changed and no feature was removed.

## On-device layout model
- **PP-DocLayout-S** (PaddleOCR, Apache-2.0, 4.7 MB, 23 classes:
  doc/paragraph titles, text, tables, images, charts, headers, footers,
  formulas...) in `assets/models/pp_doclayout_s.onnx`, run with ONNX
  Runtime (`flutter_onnxruntime`, MIT). About 45 ms a page on a laptop
  CPU; loads once, lazily. If it can't load, the converter works as in
  v1.0.17.
- `convert/layout_model.dart`: input tensor (480x480, area-averaged
  resize, ImageNet mean/std; matches the reference preprocessing, same
  detections), decoding to boxes in PDF points.

## What the model fixes in PDF -> Word (`PdfLayout.layoutPage`)
- **Reading order / columns:** words are grouped by the model's zones and
  read zone by zone (`zonedRows`, `readingOrder`): wide zones split the
  page into bands, side-by-side zones are read column by column. Two-column
  pages no longer mix lines from both columns.
- **Tables:** rows in a model `table` zone become a Word table (a one-cell
  header row is placed by position). Outside table zones the old rule
  needs 3+ columns and 3+ rows, so aligned two-column text / label-value
  lines are no longer turned into fake tables.
- **Headings:** `doc_title` / `paragraph_title` zones are always their own
  paragraph and a Word heading, even in the body size.
- **Pictures:** model image/chart/seal boxes replace the pixel guesses
  (table borders and underlines still come from the pixel rules).
- **Scanned pages:** read with on-device ML Kit OCR (`convert/ocr_words.dart`)
  and rebuilt as editable text with the same zones, instead of a picture.
  The result note says how many pages were OCR'd.

## Tests
- New `test/v1018_layout_model_test.dart` (9 tests); full unit suite (all but journeys_test) passes: 250 tests: model file
  size/sha256, input tensor, decoding real model rows, reading order,
  two-column page, table zone, no fake table, model pictures.
- Dart preprocessing checked against ONNX Runtime (Python) on
  `styled.pdf`: same zones found (titles, text, image, table 0.78).
- `flutter analyze`: no errors or warnings (Flutter 3.50.4).
- The v1.0.18 converter-server attempt was removed: everything runs on the
  phone.

# v1.0.17

One fix: headings converted to Word keep their original look and are real
Word headings. Nothing else changed and no feature was removed.

## Converting to Word: headings lost their font style
**Cause.**
- *PDF -> Word (layout path).* Heading paragraphs were tagged
  `Heading1..6`, but `styles.xml` defined those styles with no look at all
  (outline level only), and levels came from fixed size ratios (a document
  whose biggest heading was 1.3x the body got only Heading 2/3; bold
  body-size headings became Heading 4). Viewers that restyle headings
  from the style (and Word itself when "Heading 1" is re-applied) showed
  plain text. Font names also lost weight/width families
  ("Calibri-Light" -> "Calibri", "Arial-Black" -> "Arial").
- *Word / ODT / RTF / HTML / Markdown / EPUB -> Word (RichDocxWriter).*
  Heading styles were fixed stock looks (blue Calibri Light, Heading 3
  bold, Heading 4 italic). Heading runs only wrote properties that were
  "on", so a heading run that was not bold / italic / coloured inherited
  bold, italic and blue from the stock style. RTF headings (`\s1` heading
  styles, `\outlinelevel`) were not read at all.

**Fix.**
- New `office/word_heading_styles.dart`: builds `Heading N` styles
  (`basedOn Normal`, `next Normal`, `qFormat`, `keepNext`, `keepLines`,
  `outlineLvl N-1`, spacing before/after, line pitch, `rFonts`
  ascii/hAnsi/cs/eastAsia, `sz/szCs`, `b`, `i`, `color`) from a look, plus
  a `fontTable.xml` that marks each font serif / sans / mono so a missing
  font is substituted by the same kind.
- `DocxLayoutWriter` (PDF -> Word): document-wide heading levels
  (`headingLevels`): distinct heading sizes, largest first -> Heading 1,
  2, 3 (sizes within 0.75pt are one level, smaller ones stay Heading 3);
  bold body-size headings one level below (max 3). Heading 1-3 styles
  take the dominant font/size/bold/italic/colour, spacing-before and line
  pitch of that level's headings (`stylesFor`). Heading runs also carry
  explicit `b`/`i` off and `color auto`, on top of the existing direct
  font/size/colour, so the original look wins in every viewer. Positions,
  spacing, tables, lists and pictures are unchanged.
- `PdfLayout.mapFont`: keeps families Word knows as their own
  (Calibri Light, Arial Narrow/Black, Segoe UI Light, Roboto Light/Medium,
  ...); other names map as before. A word whose reported size is far
  below its box (font set at 1pt and scaled) takes the size from the box.
- `RichDocxWriter`: Heading 1-6 styles are built from the document's own
  headings (stock looks only for levels it has none of); heading runs
  write explicit `b`/`i` off and `color auto`; `fontTable.xml` added.
- `RtfRich`: `\sN` paragraph styles named "heading N" and
  `\outlinelevelN` give heading paragraphs (keep with next).

## Tests
- New `test/v1017_word_headings_test.dart` (11 tests): a PDF with H1 24pt
  Helvetica-Bold red, H2 18pt Helvetica-Bold, H3 14pt Times-BoldItalic,
  body 11pt Times, through the real PDF -> Word path (`PdfLayout.extract`
  -> `bodySizeOf` -> `buildPage` with a rendered page -> 
  `DocxLayoutWriter.build`): pStyle Heading1/2/3, body Normal, runs keep
  Arial / Times New Roman, 48/36/28 half-points, bold, italic, red;
  styles.xml Heading1-3 with outline levels and the same look; spacing
  before and line pitch within tolerance; level clustering; font-name
  mapping; Word heading style round trip (Cambria 16pt C00000); a
  plain heading not turned bold/blue; RTF and HTML headings.
- `test/v1013_test.dart`: `mapFont('Calibri-Light')` now expects
  "Calibri Light" (the requested family mapping).
- Run locally with Flutter 3.50.1 (linux-arm64): the new file + v1013,
  v1014, v1015, v1016 (ppt + ads), converters, formats and every other
  unit test file except `journeys_test.dart`: all passed (11 + 80 + 150).
  `flutter analyze`: no new issues (65 infos, same as v1.0.16).
- CI: blocked by GitHub billing (jobs not started).

## Not covered
- Legacy binary `.doc` -> Word still goes through plain text (no styles in
  the reader), so its headings are not detected.
- Excel / PowerPoint / images -> Word are not conversion targets in the
  app; unchanged.
- PDF headings are told by size and boldness; a heading set in the body
  size and weight cannot be told from body text.

# v1.0.16

Two fixes; nothing else changed and no feature was removed.

## 1. Convert to PowerPoint: black slides with black text
**Cause.** Every route to a .pptx (PDF -> PowerPoint, and Word / Excel
documents that reach PowerPoint through their PDF) renders each page with
`Printing.raster`. On Android that bitmap is **transparent** wherever the
page has no fill of its own (PDFs made from Word or Excel, many exports).
`PdfToPptx.buildSlide` then:
- encoded the page picture (and the "text taken out" picture) as **JPEG**,
  which has no alpha: transparent pixels became **black**;
- read the page colour from the raster: transparent = (0,0,0) = **black**,
  so editable-only slides got an explicit black background and the ink
  detection could not tell the (black) text from it, leaving black text.

The writer also relied on a theme reference for the background
(`bgRef idx=1001` -> `bg1` -> `sysClr window`), which some viewers resolve
to a dark system colour.

**Fix.**
- `PdfToPptx.onWhite` flattens the rendered page onto opaque white before
  anything else (pictures, page colour, ink colours, crops are all
  opaque RGB now). Pages with a real colour keep it.
- `PptxWriter`: explicit white solid background on the slide master, the
  layout **and every slide** (or the page's own colour); theme `dk1`/`lt1`
  as plain `srgbClr` 000000 / FFFFFF; master `clrMap bg1=lt1 tx1=dk1`;
  master text styles default to `tx1`. Text runs already carried an
  explicit colour (original colour, else black) - unchanged.
- In-app slide viewer already paints white when a slide has no background;
  writer output now reads back as white explicitly.
- Fonts, sizes, positions, tables, pictures and the three modes (page
  picture + editable text, editable only, picture only) are unchanged.

## 2. Ads on the first launch
**Cause.** App-open ads were gated on `introDone` (onboarding finished),
so the splash never showed one on the first launch, and onboarding had no
interstitial placement at all.

**Fix** (`first_open_ads.dart`, `ads_service.dart`, splash, onboarding).
- SDK + consent: unchanged (SDK after the first frame; the splash waits
  for consent up to 4 s); the app-open and interstitial ads start loading
  as soon as consent allows.
- Splash, first launch: `FirstOpenAdFlow.splash` -> `coldStart(firstOpen:
  true)` waits **at most 4.5 s** for the app-open ad, shows it, then opens
  onboarding. Failure / no fill / timeout -> onboarding straight away.
- Onboarding: the interstitial is preloaded on page 1; the first **Next**
  after it has loaded shows it, then the page turns (Next never waits for
  an ad). If it has not shown by **Skip / Get started**, it is shown then
  (waits up to 3 s to load), then Home. Shown once per first launch.
- New placement `interstitial_onboarding` (Ads settings switch, remote
  config key, sample `config/ads_config.json`). All switches, consent,
  cooldowns and every-N rules still apply; later launches behave exactly as
  before (cold-start app-open after the splash, resume ads, cooldowns).
- Every ad step is capped (90 s safety cap) and wrapped so an ad error can
  never block or crash navigation. Test ad IDs unchanged.

## Emulator smoke script
The first launch now really shows full-screen ads, so
`.github/scripts/emulator_smoke.sh` closes any ad before each onboarding
tap (`ob_tap`) and logs how many were closed (`ads:first-launch`, INFO).
Without it the v1.0.16 smoke run stopped on onboarding page 2 behind the
new interstitial ("screen:home FAIL", "screen:dark-home FAIL").

## Tests
- `test/v1016_ppt_test.dart`: Word (styled.docx -> PDF), PDF (styled.pdf)
  and Excel (styled.xlsx -> PDF) -> PPTX in all three modes with a
  **transparent** page raster (as Android gives): master / layout / every
  slide have a white solid background, theme lt1 white / dk1 black,
  clrMap bg1=lt1 tx1=dk1, every text run has a dark explicit colour, all
  media opaque and light, slide reader reads white; `onWhite` unit test;
  a coloured page keeps its colour.
- `test/v1016_ads_test.dart`: fake ad service - splash first open calls
  `coldStart(firstOpen: true)` and shows the app-open ad, then navigates;
  failure / hang / no service still navigate; onboarding page change shows
  the interstitial once when loaded, never waits when it is not; finish
  shows it then goes Home, and goes Home on failure / timeout; widget test:
  Next shows the interstitial and then turns the page.

# v1.0.15

Publish-ready build: notes that stay, conversions that keep more of the
original look (and a few that used to come out as plain text), the real
DocuAI launcher icon, and a signed App Bundle for Google Play. Every new
path falls back to the v1.0.14 behaviour if it fails; no feature was
removed.

## 1. Conversions: gaps found and fixed
Audit of every route in `converter_service.dart` (what `targetsFor`
offers -> which reader/writer runs -> what the fallback is):

| Route | v1.0.14 | v1.0.15 |
|---|---|---|
| PDF -> Excel | columns, merged headers, number formats, fonts, bold / italic, widths; **no colours, fills, borders or pictures** | the pages are rendered (110 dpi) and each cell also gets its **text colour, underline / strikethrough, background fill and table borders** (horizontal rules above / below a row); **pictures and charts are cropped from the page and placed on the sheet** (`XlsxWriter` now writes drawings). `PdfToXlsx.buildStyled`; rendering or build failure -> the v1.0.14 workbook -> plain rows |
| ODS -> PDF | **plain text** (text extractor -> text layout) | `OdsReader` (cells as shown, merged cells, column widths, row heights, bold cells, repeated rows/columns) -> the styled sheet PDF engine; failure -> old text layout |
| ODP -> PDF | **plain text** | `OdpReader` (slide size, page / master background, text frames with font, size, bold / italic / underline / strike, colour, alignment, bullets, filled / outlined shapes and ellipses, pictures, tables) -> the slide PDF engine; failure -> old text layout |
| ODT / RTF / DOC -> Word | not offered | **new target**: the rich ODT / RTF readers -> `RichDocxWriter` (fonts, sizes, bold / italic / underline, colours, headings, lists, tables, pictures); legacy .doc (no formatting in our reader) and any failure -> plain paragraphs |
| HTML / EPUB / JSON / XML -> Word | not offered | **new target**: `MarkupRich` -> `RichDocxWriter` (headings as Word Heading styles, lists, tables, colours, pictures); failure -> plain paragraphs |
| Word / Excel / PowerPoint / images / text -> PDF, PDF -> Word / PowerPoint | rich paths of v1.0.14 | unchanged (re-tested) |

Targets that existed before are all still offered (tested).

## 2. Notes in documents
Root cause of "notes disappear": a note existed **only** as a sticky-note
annotation written into the PDF by the viewer (`pdf.saveDocument()` ->
overwrite the library copy, 300 ms after adding). Nothing else stored it,
and nothing showed it except the small sticky icon at the page's top-left
corner. When that save did not happen or did not stick (viewer not ready,
password / repaired / in-memory copy, app closed in between, raster view)
the note was simply gone, and there was no list of notes to find it again.
A `saveDocument()` that returns an empty result would even have been
written over the PDF.

Now (`data/repositories/notes_repository.dart`, `data/models/doc_note.dart`,
`widgets/notes_sheet.dart`):
- Every note is saved first in **`DocuAI/notes.json`** (next to the library
  index, app documents folder): atomic write (temp file + rename), writes
  serialised, plus a `.bak` copy read if the main file is damaged. Loading
  never blocks start-up.
- Notes are keyed by the document's **library id** (stable across renames
  and moves) and carry a **content fingerprint** (size + SHA-1 of the first
  and last 64 KB) and the file name. When a document comes back under a new
  id (library index rebuilt, re-registered file) its notes follow it by
  fingerprint; notes of a document no longer in the library are re-linked
  by file name. The fingerprint is refreshed whenever the document is
  opened or saved.
- Reader: the note shows **at once** as a chip on the page ("1 note on this
  page") and in a **Notes** sheet (Annotate -> Your notes, or ⋯ -> Notes)
  with edit, delete and jump to page. As before, the note is also written
  into the PDF as a sticky note (so it travels with a shared file); edit and
  delete update that sticky note too. Saves now refuse to write anything
  that is not a PDF over the document.
- Viewer (Word, Excel, PowerPoint, text, images): a Notes button with the
  same sheet (document notes).

## 3. Google Play readiness
- **Launcher icon**: the app still shipped Flutter's default icon. Now the
  DocuAI logo: legacy and round icons for every density, an **adaptive
  icon** (foreground glyph in the safe zone, gradient background drawable,
  **monochrome** layer for Android 13 themed icons) and
  `store/play_icon_512.png` for the listing. Generated by
  `tool/make_launcher_icons.py`.
- Splash: Android 12+ system splash (logo on the paper colour) and the
  pre-12 launch theme were already correct; unchanged.
- **Version 1.0.15+16** (pubspec; About screen constant was stale at
  1.0.13). pubspec description no longer mentions Gemini.
- **applicationId `com.docuai.docu_ai`** kept (not an example id; changing
  it would make a different app). Template TODO removed.
- **targetSdk** pinned to `max(flutter default, 36)` (Play requires 35+);
  compileSdk 37, **minSdk 24**.
- **App Bundle**: `android-apk.yml` now also runs `flutter build appbundle
  --release --obfuscate`, checks the .aab is signed (and not with the debug
  key) and uploads **`docuai-aab`** (plus `docuai-aab-debug-symbols` for
  Play's deobfuscation / native symbols). Signed with the existing release
  key (`android/app/docuai-release.p12`), which becomes the Play upload key.
- Permissions: INTERNET and CAMERA only (storage / media permissions that
  plugins merge in are removed); the Ads SDK adds AD_ID and network state.
- R8 / resource shrinking on, existing keep rules (ML Kit, Ads, WorkManager)
  unchanged; release builds pass on CI.
- Privacy policy bundled (Settings -> Privacy Policy); now also mentions
  notes. **A public URL is still needed for the Play Console** (the repo is
  private; `AppConstants.privacyUrl` is empty).
- `flutter analyze`: **0 errors, 0 warnings**. Fixed the XML `namespace`
  deprecations, curly braces, const, imports, doc comment. Left: 64 infos
  "package:flutter/material.dart is deprecated, use material_ui" (Flutter
  3.50's split of Material into a pub package); migrating every import to a
  separately versioned package is a larger, riskier change and is left for a
  dedicated release.

## Tests
- `test/notes_test.dart` (12): restart, edit / delete, rename, new id by
  fingerprint, orphan by name, live documents keep their own notes, damaged
  file -> backup, garbage entries, 25 concurrent writes, fingerprint
  follows content, JSON round trip, never write a non-PDF over a document.
- `test/notes_persistence_test.dart`: the whole app restarted twice (second
  time with the library index lost and the file re-registered under a new
  id); the viewer shows "Notes (2)".
- `test/v1015_conversions_test.dart` (11): PDF -> Excel colour / fill /
  border / picture from a rendered page, unchanged workbook without one,
  XlsxWriter drawings read back; ODS -> PDF (merges, bold, widths, row gaps,
  a million repeated empty rows); ODP -> PDF (size, background, fonts,
  colours, bullets, shapes, picture, table); ODT / RTF / HTML -> Word
  formatting; targets offered; the converter service end to end.
- Emulator smoke: new step 4e adds a note to sample.pdf, checks it shows,
  force-stops the app, reopens the PDF and checks the note is still there.

## Risks (not changed, on purpose)
- The **release keystore and its passwords are committed**
  (`android/app/docuai-release.p12`, `android/app/release-signing.properties`).
  Anyone with repo access can sign an "update". Changing them now would stop
  installed copies from updating. Recommended: enrol in Play App Signing
  (Google keeps the app signing key), then move the upload key to GitHub
  secrets and request an upload-key reset.
- The **Groq API key is committed** in `config/dart_defines.json` and baked
  into the APK/AAB (extractable). Recommended: rotate it and put it behind a
  small proxy, or at least move it to a CI secret.
- **AdMob: every id in `config/dart_defines.json` is still a Google TEST
  id** (`ca-app-pub-3940256099942544...`). A Play release would show test
  ads and earn nothing. Put the real AdMob App ID and ad unit ids there
  before building the release bundle.

## Still not kept
Everything listed under v1.0.14 "Still not kept" still applies. ODS: cell
fills, borders and number formats (only bold, merges, widths). ODP:
gradients, rotation, custom shapes (drawn as rectangles / ellipses), master
page objects other than the background. PDF -> Excel: vertical rules are
not read (borders come from horizontal rules), colours come from the
rendered page.


# v1.0.14

Conversions keep the original look: fonts, sizes, headings, lists, tables,
pictures and page layout, instead of plain text re-flowed into a default
template. Every new path falls back to the v1.0.13 behaviour if it fails, so
no conversion that worked before stops working.

## What each conversion keeps
- **Word (.docx) / ODT / RTF -> PDF** (`office/docx_rich_reader.dart`,
  `office/odt_rtf_rich.dart`, `convert/rich/rich_pdf.dart`): styles with
  `basedOn` inheritance, theme fonts and colours, run formatting (font,
  size, bold, italic, underline, strikethrough, colour, highlight,
  super/subscript, links), paragraph alignment (justified too), indents,
  tab stops, line and paragraph spacing, borders and shading; bullet and
  numbered lists; tables with column widths, merged cells, borders, fills,
  row heights and repeating header rows; inline and floating pictures;
  sections with their paper size, orientation and margins; headers and
  footers with page numbers; page breaks; footnotes (DOCX).
- **Excel / CSV -> PDF** (`office/styled_sheet.dart`,
  `convert/rich/sheet_pdf.dart`): each sheet at its paper size,
  orientation and print scale / fit-to-page; column widths, row heights,
  merged cells, fills, borders, fonts, colours, alignment, wrapping and
  overflow, number formats (currency, %, dates, negatives in red / brackets,
  scientific), pictures, sheet header/footer; light gridlines when a sheet
  has no borders; CSV gets a bold header row; one bookmark per sheet.
- **PowerPoint -> PDF** (`office/pptx_reader.dart`,
  `convert/rich/slide_pdf.dart`): one page per slide at the slide size;
  backgrounds; preset shapes with solid / two-stop gradient fills, outlines
  and rotation; cropped pictures; text boxes with insets, anchoring, theme
  and run fonts, formatting, bullets and numbering; tables with widths,
  heights, fills, borders and merged cells.
- **Markdown / HTML / EPUB / TXT / JSON / XML -> PDF and -> Word**
  (`convert/rich/markup_rich.dart`, `office/rich_docx_writer.dart`):
  headings (real Heading 1-6 styles in Word), bold / italic / strikethrough
  / code / links, nested bullet and numbered lists (real Word lists),
  quotes, rules, tables (with spans, borders and fills from HTML), inline
  HTML colours / sizes / fonts / alignment, pictures; JSON is pretty-printed
  and JSON / XML / code use a monospace font.
- **Pictures -> PDF** (`convert/image_pdf.dart`): full resolution (JPEG /
  PNG embedded unchanged), EXIF rotation applied, nothing cropped, each page
  the shape of its picture (or fitted and centred on a chosen paper size).
- **PDF -> Word** (`convert/pdf_layout.dart`, `office/docx_layout_writer.dart`):
  on top of v1.0.13 now rebuilds **headings** (by size relative to the body
  text, as Word Heading styles), **bullet and numbered lists** (real Word
  lists; bullet glyphs that a PDF stores as DEL / Symbol / Wingdings
  private-use characters are read as "•"), and **underline,
  strikethrough and highlight** read from the rendered page. A line under a
  word only counts as an underline when it ends with the text (an
  underlined phrase may run on under its neighbours); a line that carries on
  under empty space or other cells is a table border and is ignored.
- **PDF -> Excel** (`convert/pdf_to_xlsx.dart`, `office/xlsx_writer.dart`):
  columns found from how words line up (left / right / centred), merged
  header cells, numbers / money / percentages stored as numbers with their
  format, fonts, bold / italic, alignment, column widths and row heights.
- **PDF -> PowerPoint** (`convert/pdf_to_pptx.dart`,
  `office/pptx_writer.dart`): a new **Slides** choice in the converter:
  *Page + editable text* (default: the page as the slide picture with its
  text removed, editable text boxes on top in the same fonts, sizes,
  colours and places), *Editable only* (text boxes plus the page's pictures
  on its background colour) or *Picture only* (as before).

## Fonts
Bundled in `assets/fonts/doc/` (SIL OFL 1.1, subset to Latin / Greek /
Cyrillic / symbols with metrics unchanged): **Carlito** (metric-compatible
with Calibri), **Caladea** (metric-compatible with Cambria) and **Noto Sans
Mono**, regular / bold / italic / bold-italic where available: 1.29 MB of
TTF, **~0.67 MB compressed** in the APK. Arial / Helvetica, Times New Roman
and Courier New are set in the PDF standard fonts (same widths), so lines
break where they did in the original; other scripts fall back to the
already bundled Noto Sans / Noto Naskh Arabic / Noto Sans Devanagari.

## Still not kept
- Fonts other than the above are substituted by the closest class
  (sans / serif / mono / Calibri-like / Cambria-like); line breaks can then
  differ slightly.
- Word: SmartArt and charts (shown as placeholders), WordArt, text effects, equations, comments,
  tracked changes, multi-column section flow (columns are read, text is laid
  out in one column) and fields other than page numbers.
- Excel: charts, conditional formatting, sparklines, data bars, comments.
- PowerPoint: charts, SmartArt, shadows / glow / 3-D effects, custom
  geometry outlines (drawn as rectangles), animations, speaker notes.
- RTF: only simple tables and PNG / JPEG pictures; older binary .doc keeps
  its text but not its formatting, and older .ppt keeps slide text and
  pictures only (the converter says so in both cases).
- PDF -> Word / Excel / PowerPoint: colours and pictures come from the
  rendered page (bitmaps, vector charts become pictures); right-to-left and
  complex scripts may be re-ordered; headers / footers, footnotes and
  hyperlinks are not rebuilt.

## Tests
`test/v1014_test.dart` (25 tests, fixtures in `test/fixtures/v1014/` made by
`tool/make_v1014_fixtures.py`): Word -> PDF page sizes, orientation, page
breaks, fonts (checked against the embedded PDF font names, since text
extraction reports only the family), positions, header/footer page numbers,
pictures; the layout engine (pagination, repeating table headers,
justification); Excel / CSV -> PDF number formats, bold header, gridlines;
PowerPoint -> PDF shapes, theme fonts, formatting, tables, pictures; PDF ->
Word underline / strikethrough / highlight (including a table border that
must not read as an underline, and an underlined phrase that must), headings
and lists; PDF -> Excel / PowerPoint; pictures -> PDF; Markdown / HTML /
EPUB / RTF / ODT / JSON. The emulator smoke test also converts the sample
.xlsx and .pptx to PDF on the device.

## Emulator smoke (API 34) fixes
Run 46149263622 failed two checks; neither was an app bug.
- `convert:pdf-to-pptx FAIL no result`: the conversion had finished (the
  dump after the wait shows step "4 Save or share"), but on the 320x640 AVD
  the result card with "Save to device" sits below the fold and this check,
  unlike the other converter checks, never scrolled. The check now scrolls
  down while waiting, accepts "Save or share" or "Save to device", waits up
  to ~60 s for the page pictures, and reports a missing button / file
  instead of skipping silently.
- `screen:relaunch-home FAIL`: right after the cold relaunch the emulator's
  Play services died (with GPU "Failed to find ColorBuffer" errors) and took
  DocuAI down with it. The script restarted the app, but `wait_home` then
  returned failure without waiting for Home. It now keeps waiting after such
  a restart (a real crash still fails), and if Home is still not seen while
  the app is alive it cold-starts once more. v1.0.14 does not slow launch:
  the new document fonts are loaded only when a conversion runs, nothing new
  runs at startup (logcat: "Displayed MainActivity +981ms").


# v1.0.13

Loading and error states across the app, translation through Google's free
endpoint (Groq kept as automatic fallback), text extraction fixes for every
format, and a PDF -> Word converter that keeps the layout.

## Loading and error handling
- `widgets/feedback.dart`: **ProgressPanel** (determinate when progress is
  known), **LoadingOverlay**, **ErrorPanel** (Retry).
- `Ui.busy` (used by every save / export / share / tool job): optional
  determinate progress + status line and timeout; a failure is logged and
  toasted in plain words with a **Retry** button that runs the job again.
  `Ui.withProgress` gives a determinate dialog to OCR of scanned PDFs
  (reader *Extract text*) and to multi-file imports.
- `main.dart`: the whole start-up runs in `runZonedGuarded` (uncaught async
  errors are logged + shown as a short message, the app keeps running);
  `FlutterError.onError` / `PlatformDispatcher.onError` stay in
  `ErrorReporter`; release builds replace `ErrorWidget.builder` with a calm
  "This part could not be shown" notice instead of a grey box.
- `ErrorReporter.friendly` also explains timeouts and out-of-memory.
- Translate: reading a document, OCR and translating show a ProgressPanel;
  an unreadable document is an error banner whose Retry reads it again.
- Converter: per-page determinate progress, failures stay on screen with
  Retry (plus the toast).
- Network calls: Google Translate has a 25 s timeout per request with 3
  attempts and backoff; Groq already had first-chunk / idle timeouts.
- Heavy work stays off the UI isolate (PDF layout analysis, page building,
  DOCX writing and every parser run in `Isolate.run`).

## Translation
- `services/google_translate.dart`: `translate.googleapis.com/translate_a/
  single?client=gtx&dt=t` via POST form body, text cut into <= 4,500-char
  pieces on blank-line / line / sentence / space boundaries and joined back
  with the original whitespace, nested JSON parsed (segments joined,
  detected language from index 2), 429/5xx/network retried with backoff,
  pieces that are only numbers/punctuation not sent. Codes mapped
  (zh -> zh-CN, zh-TW, he -> iw, fil -> tl, no).
- `TranslationService`: Google first; on any Google failure it asks
  `allowAi` (the existing AI consent, once per screen) and translates with
  Groq; declined -> a clear error with Retry. Cache kept (now stores the
  engine). AI pieces made smaller (2,500 chars) so non-Latin output fits
  the 3,000-token answer.
- Privacy Policy gains a "Translation (Google Translate)" section.

### Why some file types failed to translate (root causes)
1. **Scanned PDFs / image-only pages**: extraction returned no text and the
   Translate screen stopped with "No text found… use Extract text (OCR)
   first" — nothing was translated. Now it runs OCR automatically (with
   consent in AI-OCR mode) and shows per-page progress.
2. **Large documents (multi-sheet XLSX, long PDFs/PPTX/DOCX)**: every 4,000
   chars was a separate Groq request with a 3,000-token answer cap; long
   files hit Groq's free-tier rate limit ("free-tier limit" errors), and
   translations into Urdu/Hindi/Arabic etc. could be cut off at the token
   cap. Google has no key/quota of that kind; the AI fallback now uses
   smaller pieces.
3. **RTF**: `\uN` Unicode escapes were not decoded (Urdu/Arabic/Chinese RTF
   came out as numbers and `?`), and the font-table regex leaked font names
   into the text. Replaced by a small RTF tokenizer.
4. **TXT/MD/JSON/XML/CSV saved as UTF-16** (Windows Notepad "Unicode") or
   ANSI: decoded as UTF-8 into garbage / NULs. Now BOM / UTF-16 / cp1252
   aware.
5. **HTML / EPUB**: only p/li/h*/td elements were read, so text directly
   in `<div>`/`<span>` was lost (some pages came out empty) and nested
   blocks were duplicated. Now every text node is read once in order.
6. **DOCX** written with a namespace prefix other than `w:` read as empty;
   tab-stop definitions were emitted as tabs. Now by local name.
7. Any unexpected exception from an engine is caught and falls back
   instead of failing the whole translation.

## PDF -> Word layout
`convert/pdf_layout.dart` + `office/docx_layout_writer.dart` (pure Dart,
Syncfusion text extraction with word boxes and fonts, page rendering via
`printing`):
- one Word section per PDF page: same page size/orientation, margins from
  the text area, a new page per PDF page;
- per-run font (PDF font names mapped to common Word fonts), size, bold,
  italic, colour (sampled from the rendered page);
- alignment (left / centre / right / justified) and indents from x
  positions, exact line pitch and paragraph spacing from y gaps; original
  line breaks kept so lines wrap where they did;
- aligned text grids -> real Word tables (fixed column widths; borders when
  rules are drawn there); gaps inside a line -> tab stops;
- pictures, charts and drawings found on the rendered page (ink that is not
  text) are cropped and anchored at their positions;
- **Keep exact look** switch: every page as a full-page picture behind the
  page's text in hidden formatting (searchable/copyable with Show hidden
  text). Scanned pages, turned pages, mostly-rotated text or pages that are
  mostly graphics use this automatically in the default mode.

**Limits** (honest): Syncfusion's extractor gives no colour, no image
objects and no vector paths, so colours and pictures come from the rendered
page (pictures are bitmaps at 110 dpi, vector charts become pictures, text
colour is an estimate); fonts not installed on the reader's device are
substituted by Word, which can change line widths; multi-column pages
become tables; right-to-left text and complex scripts may be re-ordered;
headers/footers, footnotes, hyperlinks, form fields, shading behind text,
underline/strikethrough and lists (as Word lists) are not rebuilt; text in
exact-look pages is hidden, not positioned over the picture.

## Tests
`test/v1013_test.dart` (Google parsing/chunking/retries/codes with a mock
HTTP client, extraction of TXT/UTF-16/ANSI, RTF, HTML, CSV, XLSX, XLS,
DOCX, DOC, ODT, PPTX, PPT, EPUB, PDF -> Word page sizes, fonts, centring,
paragraph lines, tables, pictures, colours, exact look) and
`test/v1013_widgets_test.dart` (Google translation without consent, Google
down -> consent -> AI, unreadable document -> Retry, busy Retry, converter
PDF -> Word with Keep exact look).


# v1.0.10

Fixes the v1.0.9 launch crash and redesigns the splash and onboarding.

## Launch crash (v1.0.9 could not open)
Reproduced on a real Android emulator (API 34 and API 30, x86_64, the
v1.0.9 release APK from `apk-builds`): the process died before the first
Flutter frame, on every launch.

```
E AndroidRuntime: java.lang.RuntimeException: Unable to get provider androidx.startup.InitializationProvider: g9: java.lang.RuntimeException: Failed to create an instance of androidx.work.impl.WorkDatabase
E AndroidRuntime:   at android.app.ActivityThread.installProvider(ActivityThread.java:7770)
E AndroidRuntime:   at android.app.ActivityThread.handleBindApplication(ActivityThread.java:6983)
E AndroidRuntime: Caused by: java.lang.RuntimeException: Failed to create an instance of androidx.work.impl.WorkDatabase
E AndroidRuntime:   at uh0.<init>(r8-map-id-…:596)
E AndroidRuntime:   at androidx.work.WorkManagerInitializer.b(r8-map-id-…:25)
E AndroidRuntime:   at androidx.startup.InitializationProvider.onCreate(r8-map-id-…:57)
```

**Cause.** v1.0.9 added `google_mobile_ads`, whose Play Services Ads SDK
brings in WorkManager. WorkManager starts itself from a content provider
(`androidx.startup.InitializationProvider`) before any app code runs, and
opens its Room database by creating the generated `WorkDatabase_Impl`
class by reflection. In the R8-minified release build that class's
constructor was removed, so Room could not instantiate it and the process
died while binding the application — no Dart code, no splash, no error log.
v1.0.8 had no WorkManager, which is why it worked. Debug builds (no R8)
were not affected.

**Fix.** `android/app/proguard-rules.pro` keeps every `RoomDatabase`
subclass's constructor, `androidx.work.impl.**` (incl. `WorkDatabase_Impl`),
workers/input mergers and `androidx.startup` initializers.

**Start-up hardening.** The Mobile Ads SDK no longer starts before
`runApp`: it starts after the first frame (`AdsService.initSdk()` is
idempotent, never throws; an init failure means "no ads", a timeout means
"may still start"). The splash waits for it and for consent at most a few
seconds and always moves on, even if anything in it throws. The banner host
reacts when the SDK becomes ready. `ShellController` no longer writes an
observable during build.

## Splash and onboarding redesign
- **Splash** (`modules/splash/splash_view.dart`): the first frame is the
  native launch screen (144dp logo on `paper`), so there is no flash; then
  a soft indigo/violet/teal glow blooms behind the logo with sparkles
  drifting out, a light sweep crosses the logo, "DocuAI" reveals letter by
  letter ("AI" in the accent), and the tagline rises in. ~2 s, one
  `AnimationController` with staggered intervals + `CustomPainter`; static
  when the system asks for reduced motion. No packages, no network assets.
- **Onboarding** (`modules/onboarding/onboarding_view.dart`,
  `onboarding_art.dart`): three large animated `CustomPainter`
  illustrations (every format: PDF/DOC/XLS/PPT cards; scan + OCR: phone
  viewfinder with a moving scan beam that outlines recognised lines; AI:
  key sentences highlighted and a summary bubble typing in), parallax
  between art and text while swiping, a background gradient that blends
  from page to page, a worm page indicator, Skip top right, a Next pill
  that grows into a full-width "Get started" on the last page (colour
  darkened to keep white text at 4.5:1), haptics (page change, Next, Get
  started), light and dark themes from the design tokens, safe areas and
  scroll fallback for small screens. Still first install only.

## Emulator smoke test
`.github/workflows/emulator-smoke.yml` (+ `.github/scripts/`): builds the
x86_64 release APK with the release flags (or takes the one on
`apk-builds`), installs it on API 34 and API 30 emulators, launches it,
screenshots the splash mid-animation and each onboarding page (light and
dark), taps Next / Next / Get started, checks Home, cold-restarts, imports a
sample PDF, XLSX and PPTX through the system file picker, and fails if the
process dies at any step. Logcat crash lines are printed in the job log;
screenshots are uploaded as `smoke-screenshots-api34` / `-api30`, logs as
`smoke-logs-api*`. Runs on pushes to `fix/**` and by hand.

## Known limitations (v1.0.10)
1. Verified on x86_64 emulators (API 30, 34); not on physical arm64
   hardware here. The crash and the fix are in Java/R8 code that is the same
   for every ABI.
2. Everything listed for v1.0.9 below still applies.

# v1.0.9

Viewer fixes, first-run screens and Google AdMob.

## Changes
| Area | What changed |
|---|---|
| XLSX / XLS / CSV | Real spreadsheet grid (`modules/viewer/sheet_grid.dart`, `two_dimensional_scrollables` TableView): column letters + row numbers frozen, two-axis scrolling, sheet tabs, merged cells, file column widths/row heights, bold, dates, zoom, long-press copies a cell; "Show as text" keeps the searchable text view. Readers in pure Dart (`services/office/spreadsheet_reader.dart`): XLSX via archive+xml (relationships, shared strings, styles), **legacy XLS (BIFF8)** via a new OLE2/CFB reader (`services/office/cfb.dart`), CSV with `,` `;` or tab. |
| PPTX / PPT | Slide viewer (`modules/viewer/slide_deck_view.dart`): swipe/arrows, "Slide n / N", pinch zoom. PPTX (`pptx_reader.dart`): slide size, order, text boxes at their EMU positions (incl. layout/master placeholder inheritance), sizes/bold/italic/colour/bullets/alignment, fills, outlines, ellipses, pictures (PNG/JPEG/GIF), tables, group transforms, backgrounds, master decorations, theme colours. **PPT (`ppt_reader.dart`) is best effort**: text per slide + JPEG/PNG pictures from the file, shown on plain slides with a note and "Open in another app". |
| Compressed PDFs | Cause: Syncfusion's parser rejects PDFs whose cross-reference *stream* offsets / `startxref` don't match the file ("Invalid cross reference table" → "corrupted or not a PDF"), which is common for object-stream PDFs from compressors; it only repairs classic tables. Fix: reader falls back file → memory → **pure-Dart xref rebuild** (`services/pdf_repair.dart`, incremental update saved to the app's copy) → "Simple view" (pages rasterised with `printing`). Text extraction/outline/info also retry with the repaired bytes. Tested on generated object-stream PDFs (pikepdf/qpdf) with a wrong `startxref`, shifted offsets, junk before the header and trailing junk. |
| Splash + onboarding | `/splash` (logo on the paper colour; also the native Android launch screen incl. Android 12+ `windowSplashScreen*`, and the iOS LaunchScreen with a light/dark colour asset) → 3 onboarding screens (Next / Skip / Get started) on first install only (`onboardingDone` in GetStorage; existing users skip). |
| AdMob | `google_mobile_ads` 9.2: one config (`core/config/ads_config.dart`, Google test IDs + `ADMOB_*` dart-define overrides), `services/ads_service.dart` (consent via UMP, rules, banners, interstitial frequency/cooldown/preload, app-open with cooldown, 4 h expiry, lifecycle, suppression around picker/camera/share/print/external apps), one adaptive banner under every screen (`widgets/ad_banner_host.dart`), Settings → Ads settings (master + every placement + frequency + per-action frequency + privacy choices + reset), optional remote JSON (`ADS_CONFIG_URL`, cached, 5 s timeout, sample `config/ads_config.json`). Android App ID via manifest placeholder from dart-defines; iOS `GADApplicationIdentifier` + SKAdNetworkItems. |
| Fix | Reader: Syncfusion reports an empty selection while being disposed; updating the selection then threw "setState() called when widget tree was locked". Now deferred to after the frame. |

## Verification (v1.0.9)
| Step | Result |
|---|---|
| `flutter analyze` (Flutter 3.50.1) | 0 errors, 0 warnings (infos only, as before) |
| `flutter test test/viewers_onboarding_ads_test.dart` | 16 passed: XLSX/XLS/CSV readers, PPTX/PPT readers, PDF repair on 5 fixtures, ad rules JSON, sample config completeness, and an app run (splash → onboarding → grid → XLS → slides → PPT → repaired compressed PDF → Ads settings switches persist → restart skips onboarding) |
| Journeys | see the PR / CI notes |
| CI "Android release APK" | see the PR |
| Real device | not run here (no device). Ads show Google test ads. |

## Known limitations (v1.0.9)
1. Legacy .ppt: text and pictures only (no layout, fonts or picture placement); pictures are listed after the slides. Encrypted .ppt/.xls are refused with "Open in another app".
2. PPTX: no charts, SmartArt, EMF/WMF pictures, gradients (first stop colour only), rotation, text autofit beyond PowerPoint's fontScale, or inherited text colours from master text styles.
3. XLSX/XLS: formulas show their cached values (files saved without them show blank cells); number formats other than dates are shown raw; no cell colours/borders; very large sheets are capped at 20,000 rows × 512 columns (marked).
4. App-open on cold start waits at most 3 s for an ad; if none loaded the app goes on.

# v1.0.4

Code-only repair of the v1.0.3 device reports. **No APK, Gradle build or
emulator run was made for this version** (by request); everything below was
verified with `flutter analyze` and the Flutter test suite on the build
machine.

## Verification (v1.0.4)
| Step | Result |
|---|---|
| `dart format lib test tool` | ✅ clean (0 files changed) |
| `flutter analyze` | ✅ **0 errors, 0 warnings**, 44 infos — all are `deprecated_member_use` for `package:flutter/material.dart` (Flutter 3.47+ suggests `package:material_ui`); the import migration was deliberately not applied |
| `flutter test` (whole suite, one run) | ✅ **29 passed, 0 failed** in one `flutter test` run (≈ 30 min on a 2-core machine) |
| Screenshots | every main screen and sheet, light + dark, 412×915; Home, Documents and all reader sheets also at 360×800 (real Roboto + MaterialIcons fonts) |
| On a real device | ⚠️ not run (no device/emulator; builds were not allowed) |

## Device bugs fixed (root causes)
| Report | Root cause | Fix |
|---|---|---|
| Every bottom sheet transparent (Home ⋯ menu, reader AI / Annotate / View) | `Get.bottomSheet` (get 4.7.2) passes `backgroundColor: Colors.transparent` unless a colour is given, overriding the theme; no call site gave one | All sheets go through `Ui.sheet`: `showModalBottomSheet` on the root navigator with `colorScheme.surface`, drag handle, safe areas, 85 % max height. Pixel test reads the sheet colour. |
| Reader sheets under the reader toolbar; Syncfusion bookmark panel stuck open and inverted in Night mode | Transparent sheets + the built-in bookmark view lives inside the viewer's night/sepia colour filter | Root-navigator sheets cover the toolbar; **Contents** is the app's own sheet (PDF outline parsed in an isolate + your bookmarks); night/sepia tint only the page. |
| Imported files gone after restart | The document index lived only in GetStorage, whose `write` returns before data reaches disk; a quick close lost it | Awaited, serialised, atomic `DocuAI/library.json` index (temp + rename), GetStorage only mirrors it. Start-up migrates old data, re-points moved containers, re-registers orphaned files from the Library folder, flags (never deletes) missing ones. |
| New scans / tool outputs / saved translations not permanent | Written to the system temp folder first | `FileManagerService.addBytes` writes straight into the Library and registers the file; content:// imports stream directly into it. |
| AI slow | Gemini 3 "thinking" on, non-streaming requests, 90 s timeout retried 3× before falling back, summaries part by part | Streaming (`streamGenerateContent?alt=sse`), minimal thinking per model family (auto-retry without it if rejected), 20 s to first chunk then next model, 30 s idle limit, live text in chat/translation, 3 summary parts in parallel, content-hash caches. |

## Features added in v1.0.4
* **Home → Recent activity** from real stored data: documents added/opened, AI chats, translations (newest 5). Tapping reopens the document, the chat, or the saved translation. (`data/models/activity_item.dart`, `ChatRepository.revision`)
* **Crop** in the scan editor for every page, including the camera fallback (no ML Kit scanner) and imported photos: corner handles, drag to move, reset; applied in the processing isolate (`image.copyCrop`) and kept through rotation. (`modules/scanner/crop_view.dart`)
* Translation history (persisted, restore/remove), Simple summary mode, streaming answers (from the earlier v1.0.4 pass).
* The camera-fallback path now logs ML Kit scanner failures to the error log instead of swallowing them.

## Tests (v1.0.4)
| File | Tests | What it checks |
|---|---|---|
| `test/journeys/*_test.dart` | 10 | Full end-to-end journey over every route, sheet and dialog at 360×640, 412×915, 600×1024, 360×640 @1.3× text, 412×915 @1.3× text — each light and dark; includes restart persistence, Home activity → restore translation, scan crop |
| `test/sheets_test.dart` | 2 | Sheets are opaque, on top of the reader toolbar, ≤ 85 % high (pixel reads), light + dark, normal + Night reading theme |
| `test/persistence_test.dart` | 1 | Imports, scans, tool outputs, saved translations survive three restarts (incl. lost GetStorage mirror and lost index) |
| `test/gemini_service_test.dart` | 7 | REST request shape, thought parts skipped + MAX_TOKENS, 429 retry-delay handling, blocked prompt / bad key / non-JSON, thinking config per family, retry without thinking, streamed pieces + slow-model fallback |
| `test/journeys_test.dart` | 1 | Model fallback chain on 503/404 |
| `test/scan_crop_test.dart` | 3 | Crop in rotated image coordinates, crop kept through rotation, crop screen drag + Apply |
| `test/activity_test.dart` | 2 | Activity feed merge/order/dedupe/cap |
| `test/text_chunker_test.dart` | 3 | Chunking with page tags, retrieval |
| **Total** | **29** | **29 passed, 0 failed** |

Test isolation: every `Harness` uses its own temp folder **and its own
GetStorage container** (`InitialBinding.init(storageBox: …)`), resets the
module-level mocks, and `Get.reset()` runs in tear-down — so tests no longer
rely on running in separate processes to stay independent. The whole suite
runs with a plain `flutter test`; the old per-file runner script was removed.

## Verified vs. not verifiable here
* **Verified by tests:** sheet opacity/position (pixels), persistence across three restarts (incl. losing the GetStorage mirror and the index), every route/sheet/dialog in 10 screen configurations (sizes, dark mode, 1.3× text), Gemini streaming/fallback/thinking/429/5xx/garbage handling against a mock server, crop maths and UI, activity feed.
* **Not verifiable without a device:** real Gemini latency, ML Kit scanner/OCR, camera permission dialogs, Syncfusion's native page rendering (mocked in tests), printing, share sheet, storage behaviour of a real Android install/upgrade.

## Known limitations (v1.0.4)
1. Ink / free drawing annotations: Syncfusion viewer 35.2 has no ink mode.
2. App UI language is English only (translation targets include Urdu etc.).
3. ML Kit OCR has no Arabic-script model (Urdu/Arabic/Persian OCR).
4. Camera fallback has manual crop but no perspective correction (the ML Kit scanner on Android has both).
5. Signatures are stamped bottom-right of the page (no drag-to-place).
6. Leaving a summary does not cancel it; it finishes and is cached for next time.
7. Release builds are signed with the debug key until an upload keystore is added.

## Credentials needed
* **Gemini API key** (Google AI Studio), any one of:
  * `config/dart_defines.json` → `flutter run --dart-define-from-file=config/dart_defines.json`
  * `--dart-define=GEMINI_API_KEY=…`
  * in the app: Settings → AI (Google Gemini) → Gemini API key
* **or a proxy:** deploy `backend/worker.js` (Cloudflare Worker, forwards streaming) and build with `--dart-define=GEMINI_PROXY_URL=https://…` (optional `PROXY_APP_TOKEN`).

---

# v1.0.3

_The original v1.0.3 report, kept as it was at release; where v1.0.4 changed something it is marked._

### Verification done
| Step | Result |
|---|---|
| `flutter pub get` (Flutter 3.50.1, Dart 3.14) | ✅ resolves |
| `dart format .` | ✅ applied |
| `flutter analyze` | ✅ **0 errors, 0 warnings** (39 infos: Flutter 3.47+ suggests `material_ui` imports and two deprecated widget params; kept for compatibility with older Flutter versions) |
| Unit logic (chunking, page tagging, retrieval) | ✅ passes when run with `dart` |
| Android/iOS platform folders | ✅ generated and patched (camera, internet, minSdk 24, iOS 15.5) |
| On-device run (camera, OCR, Gemini calls, rendering) | ⚠️ **Not run** — the build machine had no Android/iOS device or emulator. Please run the checklist below. |

### Features implemented
See README §3. Every button is wired to a real implementation; no dummy AI responses.

### Screens (16)
Shell (bottom nav) · Home · Documents · Reading history / Favorites list · PDF Reader (+ thumbnails,
annotate, AI, view, signature sheets) · Document Viewer (other formats) · Scan · Scan Editor ·
Text Result (OCR/extracted text) · Translate · AI Summary · Document Chat · AI Assistant · PDF Tools ·
Settings · Document details sheet.

### Packages
get, get_storage, syncfusion_flutter_pdfviewer, syncfusion_flutter_pdf, printing, file_picker,
path_provider, path, http, google_mlkit_text_recognition, google_mlkit_document_scanner,
image_picker, image, share_plus, permission_handler, open_filex, archive, xml, csv, html,
flutter_markdown_plus, signature, intl, uuid, crypto. Fonts: Noto Sans, Noto Naskh Arabic,
Noto Sans Devanagari (SIL OFL) for exporting non-Latin text to PDF.

### API configuration
* Gemini key from Google AI Studio → `--dart-define=GEMINI_API_KEY=...` (dev), or
* Deploy `backend/worker.js` and use `--dart-define=GEMINI_PROXY_URL=...` (production).
* Default model `gemini-3.8-flash` (Google's current free-tier Flash for new projects, Nov 2026); configurable.

### Backend requirements
None for development. For production: the included Cloudflare Worker (free plan is enough),
or any server that forwards `POST /v1beta/models/{model}:generateContent` with the key added.

### Known limitations (honest list)
1. Office/EPUB/HTML files are shown as extracted text, not with original layout; "Open in app"
   gives the original rendering. Legacy .doc/.xls/.ppt are external-open only.
2. Automatic edge detection/perspective correction is Android-only (ML Kit scanner); iOS uses
   plain camera capture plus the app's filters.
3. ML Kit OCR doesn't support Arabic-script (Urdu, Arabic, Persian) text. Translation *into* Urdu works.
4. OCR and thumbnails aren't available for password-protected PDFs (reading them is).
5. Signatures are placed at the bottom-right of the current page (no drag-to-position yet).
6. Free drawing (ink) annotations aren't included; highlight/underline/strike/squiggly/notes/signature are.
7. "Compress" re-saves with max compression; image-heavy scans may not shrink much (the app tells you).
8. Translated PDFs are new text PDFs; they don't keep the original page layout.
9. Gemini free tier has low rate limits and Google may use free-tier content for training.
10. Syncfusion needs a (free) Community Licence for commercial use.

### Testing checklist to run on a device
- [ ] Import PDF, DOCX, XLSX, PPTX, EPUB, CSV, image → each opens
- [ ] PDF: search, bookmarks, TOC, thumbnails, highlight + save, note, signature, night mode, print, share
- [ ] Password PDF prompts and opens
- [ ] Scan 3 pages → filter/reorder → Save PDF → Extract text
- [ ] Scanned PDF → Extract text runs OCR with progress
- [ ] Translate selection, page, whole doc → save as PDF (try Urdu)
- [ ] Summary Quick/Detailed/Key points on a 100+ page PDF
- [ ] Chat: answers cite pages; ask something not in the doc → "does not contain"
- [ ] Airplane mode: reading, OCR, tools work; AI shows "No internet" with Retry
- [ ] Exhaust free quota → "limit reached" message
- [ ] Deny camera permission → message + Settings shortcut

### Remaining tasks (suggested next steps)
* Drag-to-place signatures and ink drawing.
* Optional on-device translation fallback (ML Kit Translation) for offline use.
* ~~Streaming AI responses~~ — done in v1.0.4.
* Widget/integration tests on a device farm.
