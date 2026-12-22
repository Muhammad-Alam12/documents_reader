class AppConstants {
  AppConstants._();
  static const pdfExt = ['pdf'];
  static const docExt = ['doc', 'docx', 'txt', 'rtf', 'odt', 'md'];
  static const sheetExt = ['xls', 'xlsx', 'csv', 'ods'];
  static const slideExt = ['ppt', 'pptx', 'odp'];
  static const imageExt = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'];
  static const otherExt = ['epub', 'html', 'htm', 'json', 'xml'];
  static List<String> get allExt => [
    ...pdfExt,
    ...docExt,
    ...sheetExt,
    ...slideExt,
    ...imageExt,
    ...otherExt,
  ];

  /// Chunking for AI. Groq's free tier allows about 8,000 tokens per minute
  /// per model (prompt plus answer), so every request stays well below that.
  static const chunkChars = 10000;
  static const chunkOverlap = 300;
  static const maxDirectContextChars = 14000; // below this, send the whole doc
  static const chatContextChars = 10000; // keeps chat prompts small and fast
  static const maxHistoryTurns = 8;

  static const storageBox = 'docu_ai';

  /// Keep in sync with `version:` in pubspec.yaml.
  static const version = '1.0.17';

  /// Web copies of the legal pages for "Open in browser". TODO: fill in
  /// once they are published (the app shows the bundled text in
  /// assets/legal/ either way; an empty URL shows a short notice).
  static const privacyUrl = '';
  static const termsUrl = '';
}
