# DocuAI v1.0.4 — Gap audit

Traced UI → controller → service for each item of the repair spec, before and
after this pass. Status is the state **after** v1.0.4; "was" notes what the
v1.0.3 code did when it differed. Line numbers refer to v1.0.4 sources.

Legend: **Works** · **Partial** (works, with a stated gap) · **Missing** · **Fake** (pretends to work)

No item was found **Fake**: no canned AI answers, no dummy buttons.

## 0. Real-device bug reports (top priority)

| Report | Root cause | Fix | Status |
|---|---|---|---|
| Every bottom sheet transparent (Home ⋯ menu, reader AI/Annotate/View) | `Get.bottomSheet` (get 4.7.2, `extension_navigation.dart:47`) passes `backgroundColor: backgroundColor ?? Colors.transparent`, overriding `bottomSheetTheme`. No call site passed a colour, and `SheetBody` paints nothing. | All 15 sheets go through `Ui.sheet` (`core/utils/ui_helpers.dart`): `showModalBottomSheet` on the **root navigator**, `backgroundColor: colorScheme.surface`, drag handle, `useSafeArea` + bottom SafeArea, `maxHeight` 85 %, `onSurface` text. | **Works** (pixel test `test/sheets_test.dart`, fails on the old colour) |
| Reader sheets under the reader toolbar; Syncfusion "Bookmarks" panel stays open underneath and is inverted in Night mode | Transparent sheet + the built-in bookmark view lives *inside* the viewer's `ColorFiltered` night/sepia filter | Root-navigator sheets cover the toolbar; **Contents** is now the app's own themed sheet (`reader_view.dart` `_contentsSheet`) listing the PDF outline (parsed in an isolate, `PdfReaderService.outline`) and the user's bookmarks; Syncfusion's panel is no longer opened. Night/sepia tint only the page. | **Works** |
| Imported files gone after app restart | The document index lived only in GetStorage. `GetStorage.write` returns **before** data reaches disk (`_tryFlush` → `microtask.exec`, not awaited), and its queue stops on an `Error`; a quick close after import lost the index. Files themselves were already in `getApplicationDocumentsDirectory()/DocuAI/Library`. | `DocumentRepository` (`data/repositories/document_repository.dart`) now writes an awaited, serialised, **atomic** JSON index (`DocuAI/library.json`, temp + rename) and mirrors to GetStorage. `init()` is awaited before `runApp`, migrates old GetStorage data, re-points entries whose container path changed, **rescans the Library folder** to re-register orphaned files, and flags (never deletes) entries whose file is gone. | **Works** (`test/persistence_test.dart`: three restarts incl. mirror loss and index loss) |
| New scans / tool outputs / saved translations not permanent | Outputs were written to `Directory.systemTemp` then renamed; same index problem as above | `FileManagerService.addBytes` writes **directly** into the Library and registers it; content:// imports stream straight into the Library (no temp copy). Every writer (scanner, tools, export, reader page image, viewer To-PDF) goes through `addBytes`/`addFile`. | **Works** (persistence test covers scan output, saved translation, tool copy) |
| AI slow | Gemini 3 "thinking" on by default; non-streaming `generateContent`; 90 s timeout retried 3× on the same model before falling back; map-reduce summaries ran parts one by one; chat context 24 k chars | `GeminiService`: `thinkingConfig` per family (`thinkingLevel: minimal` Flash 3+, `low` Pro 3+, `thinkingBudget: 0` 2.x Flash / aliases), auto-retry without it on a 400 that names thinking; all requests use `streamGenerateContent?alt=sse`; **20 s to first chunk** then next model; 30 s idle limit; chat/translation stream text into the UI; summaries show live progress and read long documents 3 parts at a time; chat context 16 k chars (top-k chunks); summaries/translations cached by content hash; extracted text cached per doc. | **Works** (unit-tested with mock HTTP; real latency not measurable here) |

## 1. Home

| Feature | Evidence | Status |
|---|---|---|
| Greeting (name from Settings) | `home_view.dart:40` `Fmt.greeting()` | Works |
| Search across library | `home_view.dart:27` | Works |
| Recently opened | `home_view.dart:128`, `DocumentRepository.recent` | Works |
| Favorites (persisted) | `home_view.dart:153`, `DocumentModel.isFavorite` in index | Works |
| Quick actions Import / Scan / Translate / Ask AI | `home_view.dart:86–120` | Works |
| Storage overview (real sizes) | `home_view.dart:170`, `home_controller.dart:38` `dirSize` | Works |
| Recent activity feed | `home_view.dart` "Recent activity" from `ActivityItem.compose` (`data/models/activity_item.dart`): document added/opened, AI chats (`ChatRepository.conversations`, refreshed via `revision`), translations (history). Tapping reopens the document, the chat, or the saved translation. | Works (new; was Partial) |
| Empty states | `home_view.dart:133,159` hints | Works |

## 2. Documents

| Feature | Evidence | Status |
|---|---|---|
| Import + type detection | `file_manager_service.dart` `importFiles`, `DocumentModel.kindFor` | Works |
| Grid/list (persisted) | `documents_controller.dart:59` | Works |
| Search / sort / type filter | `documents_controller.dart:10,37` | Works |
| Folders create / navigate / rename / delete | `documents_controller.dart:125+` | Works |
| Rename, move, copy, delete (confirm), multi-select, share, details | `doc_actions.dart:57–201` | Works |
| Duplicate names | `FileManagerService._uniquePath` → "name (1).ext" | Works |
| Missing files | Startup reconcile flags them; tile shows "File missing on this device"; opening offers removal (`doc_opener.dart`) | Works (new) |

## 3. PDF reader

| Feature | Evidence | Status |
|---|---|---|
| Render, page nav, go-to, continuous/single, horizontal, zoom | `reader_view.dart` `_viewer`, `_viewSheet`; `reader_controller.dart` | Works |
| Thumbnails | `thumbnails_sheet.dart` (cached PNGs) | Works |
| Search with next/prev/count | `reader_controller.dart` `search` | Works |
| Table of contents | App sheet from PDF outline (new) | Works |
| Text selection → copy/highlight/underline/translate/explain/ask | `_selectionBar` | Works |
| Bookmarks persist across restart | `DocumentModel.bookmarks` in index; listed in Contents (new) | Works |
| Highlight/underline/strike/squiggly/notes saved into the PDF | `saveAnnotations` writes `pdf.saveDocument()` to the library copy | Works |
| Ink / free drawing | Syncfusion viewer 35.2 `PdfAnnotationMode` has no ink mode | Missing (not feasible with this viewer API) |
| Signatures | Drawn pad → stamped bottom-right of current page | Partial (no drag-to-place) |
| Night/sepia | Page-only colour filter; chrome and sheets keep app theme | Works |
| Share / export page image / print | `share`, `exportPageImage`, `printDoc` | Works |
| Password PDFs, wrong-password retry | `onLoadFailed` prompt loop | Works |
| Large PDFs | Syncfusion renders pages lazily but reads the file into memory; text extraction runs in an isolate | Partial |
| Reopen restores last page | `onPageChanged` → `doc.lastPage`; `onLoaded` jumps | Works |

## 4. Scanner / OCR

| Feature | Evidence | Status |
|---|---|---|
| ML Kit document scanner, camera fallback | `document_scanner_service.dart:25,48` | Works |
| Camera permission + settings shortcut | `permission_service.dart:23` | Works |
| Crop / perspective | ML Kit scanner UI (Android, auto edges + perspective). Every page in the scan editor (incl. camera fallback and imported photos) now has a manual **Crop** screen (`scanner/crop_view.dart`; corner handles, move, reset; applied in the processing isolate with `image.copyCrop`, kept through rotation). No perspective correction on the fallback. | Works for crop (new); perspective Partial |
| Rotate, filters (grayscale/B&W), brightness/contrast, reorder, remove, multi-page | `scan_editor_controller.dart:45–99` | Works |
| Export PDF / images, saved permanently | `_savePdf`, `saveImages` → `addBytes` | Works |
| OCR images, scanned PDFs (rasterised per page, page order kept) | `ocr_service.dart` `recognizePdf` | Works |
| No-text state, never fabricated | `text_result_view.dart:46`, reader toast | Works |
| Urdu/Arabic OCR | ML Kit has no Arabic-script model | Missing (platform limit) |

## 5. Translation

| Feature | Evidence | Status |
|---|---|---|
| Auto-detect, target select, swap | `translate_controller.dart` `swap`, `setTarget` | Works |
| Progressive output (streaming) | `TranslationService.translate(onText:)` | Works (new) |
| Error + retry, quota message | `error`, `quotaError` | Works |
| Copy, share, save to file | `copy`, `share`, `save` | Works |
| Persisted history | `TranslationHistoryRepository` + History sheet | Works (new; was Missing) |
| Document / OCR text / reader selection translation | `_loadDoc`, text result, `translateSelection` | Works |
| Urdu target | `Language.all` incl. `ur`; RTL-aware PDF export font | Works |
| Cancel when leaving | `cancelled: () => isClosed` drops the stream | Works (new) |

## 6. AI (Gemini)

| Feature | Evidence | Status |
|---|---|---|
| Summaries: quick, detailed, key points, simple (new) + dates, names, terms, action items, chapters | `SummaryMode`, `GeminiAiService._schema` | Works |
| Selected pages / selected text | reader AI sheet page range; selection Explain/Summarize | Works |
| Summary cache per content hash | `gemini_ai_service.dart` `sum_<id>_<mode>_<sha1>` | Works |
| Chat history per document, persisted | `ChatRepository` (atomic JSON) | Works |
| Chunking + retrieval for large docs | `TextChunker.topChunks` within 16 k chars | Works |
| Page references only when known | prompt cites `[Page N]` tags; `ChatController.pagesIn` keeps only pages that exist | Works |
| "Not in document" behaviour | system prompt rule | Works (model-dependent) |
| Quick prompts: explain, quiz, translate (Settings language, Urdu default), compare (new) | `DocumentChatService.suggestions` | Works |
| Streaming answer, loading/error/retry/empty | `ChatController.partial`, error bubble + Regenerate | Works (new streaming) |
| Explicit consent before sending content | `AiConsentService.ensure()` | Works |
| Cancel on leaving chat | subscription cancelled in `onClose` | Works (new) |
| Cancel summary on leaving | request finishes and is cached for next open | Partial |
| Model configurable; key via dart-define / config file / Settings / proxy | `Env`, `StorageService.modelOverride/userApiKey`, `backend/worker.js` (now forwards streaming) | Works |

## 7. Settings

Theme light/dark/system applied live (`settings_controller.dart:71` `Get.changeThemeMode`) · default translation language · privacy: consent toggle, keep-history, delete chats & translation history, clear AI cache, clear reading history, clear text/thumbnail cache · OCR script · AI model/key/test · error log — **Works**. App UI language (localisation) — **Missing** (English only).

## 8. Navigation / state

Per-route tagged controllers (`routes/scoped_page.dart`) deleted on dispose · `Ui.back` pops reliably · bottom nav `IndexedStack` keeps tab state · lists are reactive (Obx on repository) · parsing, outline, info and text extraction in isolates (`Isolate.run`) · duplicate taps guarded (`_importing`, `Ui.busy`) — **Works**. OCR runs through ML Kit's native thread (not an isolate) — **Works**.

## 9. Android

`AndroidManifest.xml`: INTERNET + CAMERA only; storage/media permissions explicitly removed · FileProvider via share_plus · minSdk 24 · OCR temp images deleted in `finally` · import no longer uses temp files — **Works**. Release signing uses the debug key — **Partial** (needs an upload keystore for Play).

## 10. Design system

Tokens in `lib/app/core/constants/` (`app_colors`, `app_dimensions`, `app_styles`, `app_theme`, `app_gradients`) with light/dark `ColorScheme`; sheets now take their surface from the theme centrally — **Works**. Some widgets still use literal paddings/radii — **Partial**.
