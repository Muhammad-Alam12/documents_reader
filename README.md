# DocuAI — AI PDF Reader, Scanner & Document Manager (Flutter + GetX + Groq)

A premium all-in-one document app: PDF reader with annotations, multi-format viewer, camera scanner,
OCR, AI translation, summaries and "chat with your document".

> Since v1.0.5 every AI feature runs on **Groq** (OpenAI-compatible chat completions,
> `https://api.groq.com/openai/v1/chat/completions`). Gemini and the old proxy were removed.

---

## 1. Quick start

```bash
# Flutter 3.29+ (verified with Flutter 3.50.1 / Dart 3.14)
flutter pub get
flutter run --dart-define-from-file=config/dart_defines.json
```

`config/dart_defines.json` holds the Groq key (see `config/dart_defines.example.json`).
Get a key at https://console.groq.com/keys. When the build carries a key, Settings hides the
key, model and connection rows.

### Build flags

| Flag | Purpose | Default |
|---|---|---|
| `GROQ_API_KEY` | Groq API key | — |
| `GROQ_MODEL` | Text model | `openai/gpt-oss-120b` |
| `GROQ_VISION_MODEL` | Model for OCR in other languages | `qwen/qwen3.8-27b` |
| `ADS_ENABLED` | `false` builds an app without any ads | `true` |
| `ADS_CONFIG_URL` | Optional remote JSON with the ad rules (see §6 Ads) | — |
| `ADMOB_*` | AdMob App / ad unit IDs (see §6 Ads) | Google test IDs |

On 503/498 or a missing model the app falls back to `qwen/qwen3.8-27b`, then `openai/gpt-oss-20b`.
On 429 it waits for `retry-after` (bounded), then shows a clear limit message with Retry.

### Signing

Release APKs are signed with one fixed key (`android/app/docuai-release.p12`, settings in
`android/app/release-signing.properties`) so each new APK installs as an update and keeps the
user's library. It is a test-distribution key, not a Play Store upload key.

### Key on the device

A key compiled into the app can be extracted from the APK. For a public release, put the key
behind your own server and rotate it in the Groq console if it leaks.

### Syncfusion licence
The PDF viewer/editor packages are free under the Syncfusion **Community Licence** (individuals and
companies under $1M revenue). Register at syncfusion.com and, if you get a key, call
`SyncfusionLicense.registerLicense('KEY')` in `main()`.

---

## 2. Architecture

```
lib/
  main.dart
  app/
    core/
      config/env.dart              build-time config (no secrets in source)
      constants/                   AppColors, AppFonts, AppStrings, AppImages, AppIcons,
                                   AppDimensions, AppStyles, AppTheme, AppGradients, AppConstants
      utils/                       text_chunker (chunking + BM25 retrieval), formatters, ui_helpers, doc_opener
      initial_binding.dart         registers services
    data/
      models/                      DocumentModel, DocumentText, ChatMessage, SummaryResult, Language
      repositories/                DocumentRepository, ChatRepository
    services/                      FileManagerService, PdfReaderService, PdfToolsService,
                                   DocumentParserService, DocumentScannerService, OcrService,
                                   AiService, DocAiService (summaries), TranslationService,
                                   DocumentChatService, ExportService, StorageService,
                                   PermissionService, AiConsentService
    modules/<feature>/             view + controller (GetX) per screen
    routes/                        app_routes.dart, app_pages.dart (bindings per route)
    widgets/                       shared UI
tool/setup_platforms.sh            regenerates/patches android & ios
```

GetX is used consistently: `GetxService` for app-wide services, `GetxController` per screen,
bindings per route. Business logic lives in services; views only render state.

---

## 3. Features

**Home** — greeting (name set in Settings), live search, AI hero card, quick actions (Import, Scan,
Translate, Image→text, PDF tools, Ask AI, Bill to Excel, Convert), **Recent files** (newest
imports, scans, bills and converted files, opened or not), recently opened, favorites, storage
breakdown by type.

**Documents** — list/grid, type filters, sort by date/name/size (asc/desc), search, folders
(create/rename/delete), multi-select (favorite, move, copy, share, delete), per-file sheet
(open, summarize, chat, translate, favorite, rename, move, copy, share, open in another app, details, delete).

**PDF reader** (Syncfusion) — continuous or single-page, vertical/horizontal scroll, zoom, page
jump, table of contents, thumbnails (cached), bookmarks, text search with next/prev, text selection,
highlight / underline / strikethrough / squiggly, sticky notes, undo, drawn signatures stamped into
the page, light / sepia / night themes, password-protected PDFs, print, share, export page as image,
OCR for scanned PDFs. Annotations are saved into the app's copy; your original file is never touched.

**Selection menu** — Copy · Highlight · Underline · Translate · Explain (AI) · Summarize (AI) · Ask AI · Share.

**Spreadsheets** (XLSX, legacy XLS, CSV) open as a real grid: column letters and row numbers
(both frozen), scrolling in both directions, one tab per sheet, merged cells, the file's column
widths, bold headers, dates shown as dates, zoom, long-press to copy a cell. "Show as text"
switches to the searchable text view. Parsed in pure Dart (`services/office/`), off the UI thread.

**Presentations** (PPTX, legacy PPT) open as slides: swipe or use the arrows, "Slide 3 / 12",
pinch to zoom. PPTX slides are drawn at their real size with text boxes where the file puts them
(own position or inherited from the layout/master placeholder), font sizes, bold/italic/colour,
bullets, shape fills, pictures, simple tables, group shapes, backgrounds and the master's logos.
Legacy PPT is best effort: each slide's text (title + body) and the file's pictures after the
slides, with a clear note and "Open in another app" for the original design.

**Other formats** — DOCX, ODT, RTF, TXT/MD, ODS, ODP, EPUB, HTML, JSON/XML are parsed
on-device into searchable, selectable text (by page/slide/sheet/chapter) and work with every AI
feature and "Convert to PDF". Images (JPG/PNG/WEBP/HEIC) open in a zoomable viewer with OCR.
Legacy binary DOC can't be parsed in Dart — it opens in an external app (clearly labelled).

**Compressed / damaged PDFs** — PDFs written with object streams and cross-reference streams
(online compressors, scanner apps) sometimes carry offsets that don't match the file; Syncfusion
refuses those ("corrupted or not a PDF"). The reader now falls back in steps: load from memory →
rebuild the cross-reference in pure Dart (`services/pdf_repair.dart`, an incremental update to the
app's own copy, so text/AI/tools work too) → "Simple view" with pages rendered as pictures by the
platform renderer (`printing`). Only when all fail is the error shown, with "Open in another app".

**First run** — a splash with the DocuAI logo (same logo and colour as the native Android/iOS launch
screens, so no white flash), then three onboarding screens (Next / Skip / Get started) on the first
install only. People updating from an older version skip the onboarding.

**Scanner** — Android: Google ML Kit Document Scanner (auto edge detection, perspective correction,
crop/rotate, cleanup, multi-page, gallery import). iOS: camera capture. Then: filters (original,
enhance, grayscale, B&W), brightness, contrast, rotate, reorder (drag), delete (long-press), add
pages, save as PDF or images, extract text.

**OCR** — ML Kit Text Recognition, fully on device. Latin, Chinese, Devanagari, Japanese, Korean
scripts (choose in Settings). Reading-order layout keeps paragraphs and line breaks. Results can
be edited, searched, copied, shared, translated, summarized, exported as TXT / PDF / DOCX.

**Translation (Groq AI)** — selected text, a page, a whole document, OCR text. Auto-detect or manual
source, 40+ target languages in a searchable picker , swap, progress for long
texts (chunked), side-by-side on wide screens / Original-Translated switch on phones, copy, share,
save as new PDF / DOCX / TXT (Urdu/Arabic exported right-to-left with Noto Naskh Arabic; Devanagari
with Noto Sans Devanagari). Cached on device by content hash.

**Summaries (Groq AI)** — whole document, page, page range, selection, or OCR text. Quick / Detailed /
Key points. Structured output: overview, key takeaways, important points, chapter-by-chapter,
important terms, dates, names, action items, conclusion. Long documents use map-reduce (page-tagged
chunk notes → merged summary). Copy, share, export (PDF/DOCX/TXT), regenerate. Cached per document+mode.

**Chat with your document (Groq AI)** — grounded on extracted text with `[Page N]` tags; small docs
are sent whole, long docs use on-device BM25 retrieval to pick the relevant pages. Answers cite
pages, tappable chips jump to the page, and the model is instructed to say
"The document does not contain this information." when it doesn't. Suggested questions, copy,
regenerate, retry on error, clear; one saved conversation per document, reopen from AI Assistant.

**PDF tools** — merge (ordered), split every N pages, extract pages (`1,3,5-8`), compress, images→PDF,
PDF→PNG images, document info/metadata. All outputs are new files.

**Scan bill to Excel** (v1.0.12; Home → *Bill to Excel*, Tools → *Scan bill to Excel*) — photo from
the camera (ML Kit document scanner) or the gallery → text recognition (the existing `OcrService`:
on device, or AI when Settings → OCR is *All languages*, after consent) → the Groq AI turns the
text into strict JSON (shop, date, bill/invoice no., currency, items `{description, qty, unit
price, amount}`, subtotal, tax, discount, total) after the usual "Send to AI" consent. The answer
is parsed defensively (code fences, numbers as text like `"Rs 1,250.00"`, other key spellings);
when the AI is not set up, declined, fails or finds nothing, each recognised line becomes a row
(a trailing number becomes its amount). Everything is shown in an editable form (details, items
with add/remove, totals; "Type it in instead" starts empty) → **Create Excel file** writes a real
`.xlsx` (`services/office/xlsx_writer.dart`: bold header row, numbers as numeric cells with a
`#,##0.00` format, a `SUM()` formula for the items total with its cached value, a formula total
when the bill has none, frozen header, column widths) into the library → preview in the existing
spreadsheet grid → Open, **Save to device** (system save dialog → Downloads or any folder, no
storage permission), Share, Edit (saves over the same file).

**File converter** (v1.0.12; Home → *Convert*, Tools → *Convert & create*) — Select file (from
Documents or imported from the phone) → Select format → Convert → Open / Save to device / Share.
Outputs are new library documents (Documents and Home → Recent files); originals are untouched.

| From | To | How | Kept / approximate |
|---|---|---|---|
| Word (DOCX) | PDF | paragraphs, headings, bold, tables, page breaks on A4 | pictures, fonts, colours not kept |
| Word (DOC, ODT, RTF) | PDF | extracted text | text only |
| DOCX / DOC / ODT / RTF | TXT | extracted text | text only |
| PDF | Word (DOCX) | page text rebuilt into paragraphs, one page break per page | **text only** (no images/layout); scanned PDFs need OCR first |
| PDF | Excel (XLSX) | text lines → rows, words far apart → columns, one sheet per page (≤ 50) | approximate for complex tables |
| PDF | PowerPoint (PPTX) | each page rendered (110 dpi JPEG) as a full-slide picture, slide size = page size | slides are pictures, not editable text |
| PDF | Images (PNG) | each page at 150 dpi | — |
| PDF | TXT | page text | text only |
| Excel (XLSX, XLS), CSV | PDF | each sheet as a table, header row bold and repeated, wide sheets split into 8-column landscape pages | colours, charts, formulas (values only) not kept |
| CSV | Excel (XLSX) | real workbook, numbers as numbers, first row bold | — |
| XLSX / XLS | CSV | one UTF-8 CSV (with BOM) per non-empty sheet | values only |
| PowerPoint (PPTX) | PDF | one page per slide: backgrounds, fills, pictures, text boxes (size, bold/italic, colour, alignment), tables | charts, SmartArt, gradients, effects not drawn |
| PowerPoint (PPT, legacy) | PDF | slide text and pictures | layout approximate |
| Images (JPG/PNG/WEBP) | PDF | one page | HEIC may fail |
| TXT / MD | PDF, Word | paragraphs | — |
| HTML, EPUB, ODS, ODP, JSON, XML | PDF, TXT | extracted text | text only |

Pure-Dart writers: `services/office/xlsx_writer.dart`, `docx_writer.dart`, `pptx_writer.dart`
(minimal valid packages, verified with openpyxl / python-docx / python-pptx and the app's own
readers); conversions in `services/convert/convert_core.dart` (background isolates, Noto fonts for
non-Latin text), orchestration in `services/converter_service.dart`.

**Settings** — Ads settings (§6), name, theme (system/light/dark), default translation language, OCR script, AI
connection + test, model, ask-before-sending toggle, keep-history toggle, delete AI conversations,
clear AI cache, clear reading history, clear caches, **Legal → Privacy Policy / Terms &
Conditions** (v1.0.12: rendered in the app from `assets/legal/privacy.md` and `terms.md` with
flutter_markdown_plus, works offline; *Open in browser* uses `AppConstants.privacyUrl` /
`termsUrl` — empty placeholders until the pages are published, which shows a short notice).

---

## 4. Privacy & security

* Files are copied into app storage on import and stay on device. Originals are never modified.
* The library index (`<app documents>/DocuAI/library.json`, atomic writes) records each file's
  id, name, path, ext, type, size, import date (`addedAt`), favourite, folder, bookmarks and last
  page; files live in `<app documents>/DocuAI/Library` (never cache/temp).
* Files shared to DocuAI from other apps are copied to `cache/incoming` and imported once Home is
  shown. Since v1.0.12 a copy left there by a run that ended first (app closed during the
  splash/ad/onboarding, or killed) is imported on the next start instead of being lost.
* OCR, parsing, scanning, PDF tools and search run locally.
* Only **text** (or, for OCR in other languages, the page image) is sent to Groq, only when you tap
  an AI/translation/OCR action, after a disclosure dialog (can be turned off). Groq's terms say it
  does not train on API inputs or outputs and does not retain them by default (it may log them for
  up to 30 days for reliability or abuse checks unless zero data retention is on in the console).
* No API key in source code; request/response text is never logged.
* Users can delete chats, cached AI results, reading history and caches at any time.

---

## 5. Groq free tier notes

* About 8,000 tokens per minute per model on the free tier. Long documents are split into
  ~10k-character parts and condensed, so a very long summary may pause briefly between parts.
* Model ids change; check `GET /openai/v1/models` if you see "model not found".

---

## 6. Ads (Google AdMob)

Package `google_mobile_ads`. Everything is driven by one registry and one service:

* `lib/app/core/config/ads_config.dart` — ad unit IDs (Google's **test** IDs by default), the
  `AdPlacement` registry (every placement has a key, a label and a kind) and default frequency.
* `lib/app/services/ads_service.dart` — SDK start, consent (Google UMP), the rules, banner per
  screen, interstitial frequency/cooldown, app-open ads and lifecycle.
* `lib/app/widgets/ad_banner_host.dart` — the one adaptive anchored banner, under every screen.
* `lib/app/modules/settings/ads_settings_view.dart` — Settings → **Ads settings**.

### Placements

| Kind | Keys |
|---|---|
| Banner (bottom of each screen) | `banner_home`, `banner_documents`, `banner_scan`, `banner_assistant`, `banner_settings`, `banner_reader`, `banner_viewer`, `banner_scan_editor`, `banner_text_result`, `banner_translate`, `banner_summary`, `banner_chat`, `banner_tools`, `banner_folder`, `banner_ads_settings` |
| Interstitial (on actions) | `interstitial_open_document`, `interstitial_import`, `interstitial_scan`, `interstitial_ocr`, `interstitial_summary`, `interstitial_translate`, `interstitial_chat_open`, `interstitial_chat_send`, `interstitial_tools`, `interstitial_export`, `interstitial_share` |
| App open | `app_open_cold_start` (after the splash, never on the first launch), `app_open_resume` (back from background) |

* **Banners** sit *below* the screen (the screen gets a little less height), so they never
  cover the bottom navigation, the chat composer or the reader toolbars. Hidden on the splash,
  onboarding, full-screen pages and while the keyboard is open. No space is reserved when no ad
  is loaded.
* **Interstitials** go through `AdsService.to.maybeShowInterstitial(AdPlacement.x, then: …)`:
  the action always runs — after the ad closes, or at once when no ad is due, loaded or allowed.
  Shown on every Nth eligible action (default 3, per-placement overrides), never more often than
  the cooldown (default 60 s); the next ad is preloaded after each show.
* **App open** ads: cold start (waits ≤ 3 s for the ad) and resume, with a cooldown (default 120 s)
  and 4-hour expiry; never while another full-screen ad is up, and never when coming back from
  the file picker, camera/scanner, share sheet, print dialog or "Open in another app"
  (`AdsService.external(...)` wraps those).
* **Consent**: Google UMP form (EEA/UK) during the splash; "Ad privacy choices" appears in Ads
  settings when the user must be able to change it. Ads are requested only when
  `canRequestAds()` is true.

### Real AdMob IDs (no code changes)

1. `config/dart_defines.json` (used by CI and `--dart-define-from-file`):

```json
{
  "ADMOB_ANDROID_APP_ID": "ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY",
  "ADMOB_ANDROID_BANNER_ID": "ca-app-pub-XXXXXXXXXXXXXXXX/1111111111",
  "ADMOB_ANDROID_INTERSTITIAL_ID": "ca-app-pub-XXXXXXXXXXXXXXXX/2222222222",
  "ADMOB_ANDROID_APP_OPEN_ID": "ca-app-pub-XXXXXXXXXXXXXXXX/3333333333",
  "ADMOB_IOS_BANNER_ID": "…", "ADMOB_IOS_INTERSTITIAL_ID": "…", "ADMOB_IOS_APP_OPEN_ID": "…",
  "ADMOB_TEST_DEVICE_IDS": "",
  "ADS_CONFIG_URL": "https://example.com/docuai/ads_config.json"
}
```

   Empty or missing values fall back to Google's test IDs. The Android **App ID** goes into the
   manifest through `android/app/build.gradle.kts` (it decodes Flutter's `dart-defines`).
2. iOS App ID: `ADMOB_IOS_APP_ID` in `ios/Flutter/Debug.xcconfig` and `Release.xcconfig`
   (Info.plist reads `$(ADMOB_IOS_APP_ID)`; SKAdNetwork IDs are already listed).

### Remote config (optional)

Build with `ADS_CONFIG_URL` pointing at a JSON file you host. It is fetched at start-up
(5 s limit), cached on the device, and the cached copy is used when offline or on errors.
Sample: `config/ads_config.json`.

```json
{
  "enabled": true,
  "placements": { "banner_home": true, "interstitial_chat_send": false, "app_open_resume": true },
  "interstitial_every": 3,
  "interstitial_every_overrides": { "interstitial_open_document": 2 },
  "interstitial_cooldown_seconds": 60,
  "app_open_cooldown_seconds": 120
}
```

Every key is optional. An ad shows only when the build allows it, the in-app master switch and
its in-app switch are on, **and** the remote config doesn't switch it (or `enabled`) off. Numbers
in the remote config take precedence over the numbers set in the app (the Ads screen marks them
"(remote)"). `ADS_ENABLED=false` removes ads from a build entirely.

### Firebase Remote Config (planned; not wired yet)

Firebase is **not** in the build yet (there is no Firebase project or `google-services.json`, and
adding `firebase_core` without them breaks the build). Every ad setting is already read from one
model, `AdsRemoteConfig` (`lib/app/core/config/ads_config.dart`), whose defaults are today's
values, so with no remote config nothing changes. `AdsConfig` takes the unit IDs from it (remote →
build define → Google test unit), `AdsService` takes the kind switches, master switch, placement
switches and frequency defaults from it, and `AdsService.applyRemoteConfig(map)` applies a new set
at run time. The `ADS_CONFIG_URL` JSON feeds the same model.

To wire Firebase later (see the `TODO(firebase-remote-config)` on `AdsRemoteConfig`):

1. Create the Firebase project, add `android/app/google-services.json` (and the iOS plist), add
   `firebase_core` + `firebase_remote_config` and the Google services Gradle plugin.
2. `await Firebase.initializeApp()` in `main()`.
3. After `FirebaseRemoteConfig.instance.fetchAndActivate()` (and on `onConfigUpdated`), call
   `AdsService.to.applyRemoteConfig({for (final k in AdsRemoteConfig.keys) k: rc.getValue(k).asString()}..removeWhere((_, v) => v.isEmpty))`.

Remote Config parameters (all optional; strings are parsed, JSON parameters may be JSON text):

| Key | Type | Default | Meaning |
|---|---|---|---|
| `ads_enabled` | bool | `true` | master switch for every ad |
| `banner_enabled` | bool | `true` | all banners |
| `interstitial_enabled` | bool | `true` | all interstitials |
| `app_open_enabled` | bool | `true` | app-open ads |
| `admob_android_banner_id` | string | `""` | AdMob unit ID; empty = build define, then Google's test ID |
| `admob_android_interstitial_id` | string | `""` | 〃 |
| `admob_android_app_open_id` | string | `""` | 〃 |
| `admob_ios_banner_id` / `admob_ios_interstitial_id` / `admob_ios_app_open_id` | string | `""` | 〃 (iOS) |
| `interstitial_every` | int | `3` | show on every Nth eligible action |
| `interstitial_cooldown_seconds` | int | `60` | minimum gap between interstitials |
| `app_open_cooldown_seconds` | int | `120` | minimum gap between app-open ads |
| `app_open_expiry_minutes` | int | `240` | discard a loaded app-open ad after this |
| `placements` | JSON object | `{}` | per-placement switches by key (§6 Placements), e.g. `{"banner_home": false}` |
| `interstitial_every_overrides` | JSON object | `{}` | per-placement N, e.g. `{"interstitial_open_document": 2}` |

The AdMob **App ID** cannot change at run time (it is in the Android manifest / iOS Info.plist).
Full sample: `config/ads_remote_config.json`. The older `ADS_CONFIG_URL` keys (`enabled`,
`placements`, `interstitial_every`, …) keep working.

