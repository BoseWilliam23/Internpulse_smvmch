/// Centralized Supabase Backend Configuration for InternPulse
/// Sri Manakula Vinayagar Medical College & Hospital (SMVMCH)
class SupabaseConfig {
  SupabaseConfig._();

  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://ydigmtvjmutskcfnjxhh.supabase.co',
  );

  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'sb_publishable_TtCu-0WvtO8IwNbMNPMX0Q_v-HmEEiT',
  );

  static const Duration requestTimeout = Duration(seconds: 20);
  static const int maxRetryAttempts = 3;
  static const Duration initialRetryDelay = Duration(milliseconds: 500);

  static bool get isConfigured {
    return supabaseUrl.isNotEmpty &&
        supabaseAnonKey.isNotEmpty &&
        !supabaseUrl.contains('your-project-ref');
  }
}
