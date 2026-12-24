class AppStrings {
  AppStrings._();
  static const appName = 'DocuAI';
  static const home = 'Home';
  static const documents = 'Documents';
  static const files = 'Files';
  static const scan = 'Scan';
  static const assistant = 'AI Assistant';
  static const settings = 'Settings';
  static const importFile = 'Import file';
  static const scanDocument = 'Scan document';
  static const translate = 'Translate';
  static const summarize = 'Summarize';
  static const askAi = 'Ask AI';
  static const explainAi = 'Explain with AI';
  static const aiLabel =
      'AI-generated — verify important details against the document.';
  static const aiDisclosureTitle = 'Send text to the AI?';
  static const aiDisclosureBody =
      'To do this, text from your document (or the page image, for OCR in other languages) '
      'is sent to the Groq AI service. Your file itself stays on this device. Avoid sending '
      'sensitive documents.';
  static const noApiKey =
      'AI is not set up. Open Settings > AI and privacy and paste a Groq API key from console.groq.com/keys.';
  static const emptyDocs = 'No documents yet';
  static const emptyDocsSub = 'Import a file or scan a page to get started.';
  static const notInDocument =
      'The document does not contain this information.';
}
