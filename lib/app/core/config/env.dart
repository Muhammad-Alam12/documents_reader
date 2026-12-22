/// Build-time configuration. Nothing secret is written in source; values
/// come from config/dart_defines.json:
///   flutter run --dart-define-from-file=config/dart_defines.json
class Env {
  Env._();

  /// Groq API key (OpenAI-compatible API).
  static const aiApiKey = String.fromEnvironment('GROQ_API_KEY');
  static const aiModel = String.fromEnvironment(
    'GROQ_MODEL',
    defaultValue: 'openai/gpt-oss-120b',
  );

  /// Reads text in images for OCR in any language.
  static const aiVisionModel = String.fromEnvironment(
    'GROQ_VISION_MODEL',
    defaultValue: 'qwen/qwen3.8-27b',
  );
  static const aiBaseUrl = 'https://api.groq.com/openai/v1/chat/completions';

  static bool get isAiConfigured => aiApiKey.isNotEmpty;
}
