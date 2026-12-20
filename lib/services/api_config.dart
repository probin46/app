/// API configuration for client-side integrations.
///
/// The release workflow replaces this file with the repository secret.
/// Local builds may provide GEMINI_API_KEY using --dart-define.
class ApiConfig {
  static const String geminiApiKey =
      String.fromEnvironment('GEMINI_API_KEY', defaultValue: '');
}
