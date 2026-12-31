import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;
import '../../models/user_model.dart';
import '../../models/user_role.dart';
import '../config/supabase_config.dart';
import '../network/network_retry.dart';
import 'auth_state.dart';

class SupabaseAuthService {
  static final SupabaseAuthService _instance = SupabaseAuthService._internal();
  factory SupabaseAuthService() => _instance;
  SupabaseAuthService._internal();

  SupabaseClient? _customClient;
  bool _initialized = false;
  UserModel? _cachedProfile;

  UserModel? get cachedProfile => _cachedProfile;

  /// Initialize official Supabase Flutter SDK
  Future<void> initialize({String? url, String? anonKey}) async {
    if (_initialized) return;
    await Supabase.initialize(
      url: url ?? SupabaseConfig.supabaseUrl,
      anonKey: anonKey ?? SupabaseConfig.supabaseAnonKey,
    );
    _initialized = true;
    if (kDebugMode) {
      debugPrint(
          '[SupabaseAuthService] Initialized with ${url ?? SupabaseConfig.supabaseUrl}');
    }
  }

  SupabaseClient? get client {
    if (_customClient != null) return _customClient;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Sets custom client (for testing or dependency injection)
  void setClient(SupabaseClient? customClient) {
    _customClient = customClient;
  }

  bool get isAuthenticated {
    final session = client?.auth.currentSession;
    if (session == null) return false;
    return !session.isExpired;
  }

  Future<UserModel?> restoreSession() async {
    final c = client;
    if (c == null) return null;

    return NetworkRetry.execute(() async {
      final session = c.auth.currentSession;
      if (session == null) {
        return null;
      }

      if (session.isExpired) {
        try {
          await c.auth.refreshSession();
        } catch (e) {
          debugPrint('[SupabaseAuthService] Session refresh error: $e');
          await signOut();
          return null;
        }
      }

      final user = c.auth.currentUser ?? session.user;
      final profile =
          await fetchAuthoritativeProfile(user.id, user.email ?? '');
      if (profile == null || !profile.isActive) {
        await signOut();
        return null;
      }

      return profile;
    }, operationName: 'restoreSession');
  }

  Future<UserModel> login({
    required String emailOrId,
    required String password,
  }) async {
    final c = client;
    if (c == null) {
      throw const ServerException(
          'Backend client is not initialized. Please restart the application.');
    }

    final query = emailOrId.trim();
    if (query.isEmpty) {
      throw const ServerException(
          'Please enter your institutional Email or Student ID.');
    }
    if (password.isEmpty) {
      throw const ServerException('Please enter your account password.');
    }

    return NetworkRetry.execute(() async {
      String targetEmail = query;

      if (!query.contains('@')) {
        String? resolvedEmail;
        try {
          final resolved = await c.rpc(
            'resolve_login_email',
            params: {'p_identifier': query},
          );
          if (resolved is String && resolved.contains('@')) {
            resolvedEmail = resolved.trim().toLowerCase();
          }
        } catch (e) {
          debugPrint('[SupabaseAuthService] ID to email RPC note: $e');
        }
        if (resolvedEmail == null) {
          try {
            final row = await c
                .from('students')
                .select('email')
                .or('student_id.ilike.$query,register_number.ilike.$query')
                .limit(1)
                .maybeSingle();
            if (row != null &&
                row['email'] is String &&
                (row['email'] as String).contains('@')) {
              resolvedEmail = (row['email'] as String).trim().toLowerCase();
            }
          } catch (_) {}
        }
        targetEmail = resolvedEmail ?? '${query.toLowerCase()}@smvmch.ac.in';
      } else {
        targetEmail = query.toLowerCase();
      }

      final AuthResponse res = await c.auth.signInWithPassword(
        email: targetEmail,
        password: password,
      );

      if (res.session == null || res.user == null) {
        throw const ServerException(
            'Invalid institutional credentials. Please check your email and password.');
      }

      final profile = await fetchAuthoritativeProfile(
          res.user!.id, res.user!.email ?? targetEmail);

      if (profile == null) {
        await signOut();
        throw const ServerException(
            'Institutional profile record not found. Please contact your Department HOD.');
      }

      if (!profile.isActive) {
        await signOut();
        throw const ServerException(
            'Your institutional account has been deactivated. Please contact your HOD.');
      }

      return profile;
    }, operationName: 'login');
  }

  Future<UserModel?> fetchAuthoritativeProfile(
      String userId, String email) async {
    final c = client;
    if (c == null) return null;

    try {
      final res = await c
          .from('profiles')
          .select()
          .or('id.eq.$userId,email.ilike.$email')
          .limit(1)
          .maybeSingle();

      if (res != null) {
        _cachedProfile = UserModel.fromMap(res, res['id'] ?? userId);
        return _cachedProfile;
      }
    } catch (e) {
      debugPrint(
          '[SupabaseAuthService] Error fetching authoritative profile: $e');
    }

    // Fallback 1: check `students` table when `profiles` row is missing
    try {
      final studentRow = await c
          .from('students')
          .select()
          .or('profile_id.eq.$userId,email.ilike.$email')
          .limit(1)
          .maybeSingle();
      if (studentRow != null) {
        _cachedProfile = UserModel.fromMap({
          ...studentRow,
          'role': 'student',
          'email': studentRow['email'] ?? email,
          'full_name': studentRow['name'] ??
              studentRow['student_name'] ??
              email.split('@').first,
          'student_id':
              studentRow['student_id'] ?? studentRow['register_number'],
          'is_active': (studentRow['account_status'] ?? 'active') == 'active',
        }, userId);
        return _cachedProfile;
      }
    } catch (e) {
      debugPrint('[SupabaseAuthService] Fallback students lookup note: $e');
    }

    // Fallback 2: construct from authenticated Supabase Auth user metadata
    final authUser = c.auth.currentUser;
    if (authUser != null && authUser.id == userId) {
      final meta = authUser.userMetadata ?? {};
      final appMeta = authUser.appMetadata;
      final roleVal = (meta['role'] ?? appMeta['role'] ?? 'student').toString();
      _cachedProfile = UserModel.fromMap({
        'id': userId,
        'email': authUser.email ?? email,
        'role': roleVal,
        'full_name': meta['full_name'] ??
            meta['fullName'] ??
            meta['name'] ??
            email.split('@').first,
        'department_code':
            meta['department_code'] ?? meta['departmentCode'] ?? 'ALLIED',
        'student_id': meta['student_id'] ?? meta['studentId'],
        'mentor_id': meta['mentor_id'] ?? meta['mentorId'],
        'must_change_password':
            meta['mustChangePassword'] ?? meta['must_change_password'] ?? false,
        'is_active': true,
      }, userId);
      return _cachedProfile;
    }

    return null;
  }

  /// Registers an authorized HOD administrator account via Supabase Auth API
  Future<UserModel> registerHod({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    String departmentCode = 'ADMIN',
  }) async {
    final c = client;
    if (c == null) {
      throw const ServerException('Supabase backend client is not connected.');
    }

    final cleanEmail = email.trim().toLowerCase();

    return NetworkRetry.execute(() async {
      final res = await c.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': fullName.trim(),
          'fullName': fullName.trim(),
          'role': 'hod',
          'phone': phone.trim(),
          'department_code': departmentCode.trim().toUpperCase(),
          'departmentCode': departmentCode.trim().toUpperCase(),
        },
      );

      if (res.user == null) {
        throw const ServerException(
            'HOD registration failed. Please verify credentials and try again.');
      }

      return UserModel(
        id: res.user!.id,
        email: cleanEmail,
        displayName: fullName.trim(),
        role: UserRole.hod,
        departmentCode: departmentCode.trim().toUpperCase(),
        phoneNumber: phone.trim(),
        isActive: true,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
    }, operationName: 'registerHod');
  }

  Future<UserModel> registerStudent({
    required String fullName,
    required String studentId,
    required String email,
    required String phone,
    required String password,
    required String departmentCode,
    required String academicYear,
  }) async {
    throw const ServerException(
      'Public student self-registration is disabled. Students must be registered by your SMVMCH HOD.',
    );
  }

  Future<void> resetPassword(String email) async {
    final c = client;
    if (c == null) {
      throw const ServerException('Backend client is not initialized.');
    }
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw const ServerException(
          'Please provide a valid institutional email address.');
    }
    await NetworkRetry.execute(
      () => c.auth.resetPasswordForEmail(cleanEmail),
      operationName: 'resetPassword',
    );
  }

  Future<void> provisionAccount({
    required String email,
    required String password,
    required String role,
    required String fullName,
    required String departmentCode,
    String? studentId,
    String? mentorId,
    String? phone,
  }) async {
    final c = client;
    if (c == null) return;

    final cleanEmail = email.trim().toLowerCase();
    // Ephemeral client prevents signUp() from overwriting the active HOD session
    final ephemeral = SupabaseClient(
      SupabaseConfig.supabaseUrl,
      SupabaseConfig.supabaseAnonKey,
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
      ),
    );
    try {
      final res = await ephemeral.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': fullName.trim(),
          'fullName': fullName.trim(),
          'role': role,
          'department_code': departmentCode,
          'departmentCode': departmentCode,
          'must_change_password': true,
          'mustChangePassword': true,
          if (studentId != null) 'student_id': studentId.trim().toUpperCase(),
          if (mentorId != null) 'mentor_id': mentorId.trim().toUpperCase(),
          if (phone != null) 'phone': phone.trim(),
        },
      );

      if (res.user != null) {
        await c.from('profiles').upsert({
          'id': res.user!.id,
          'role': role,
          'full_name': fullName.trim(),
          'email': cleanEmail,
          'phone': phone?.trim(),
          'department_code': departmentCode,
          'must_change_password': true,
          if (studentId != null) 'student_id': studentId.trim().toUpperCase(),
          if (mentorId != null) 'mentor_id': mentorId.trim().toUpperCase(),
          'is_active': true,
        }, onConflict: 'id');
      }
    } finally {
      await ephemeral.dispose();
    }
  }

  Future<void> completeRequiredPasswordChange(String newPassword) async {
    final c = client;
    if (c == null || c.auth.currentUser == null) {
      throw const ServerException('Authenticated session required.');
    }
    await c.auth.updateUser(
      UserAttributes(
        password: newPassword,
        data: {'mustChangePassword': false, 'must_change_password': false},
      ),
    );
    try {
      await c.rpc('complete_initial_password_change');
    } catch (_) {
      await c.from('profiles').update({'must_change_password': false}).eq(
          'id', c.auth.currentUser!.id);
    }
    if (_cachedProfile != null) {
      _cachedProfile = UserModel.fromMap(
        {..._cachedProfile!.toMap(), 'mustChangePassword': false},
        _cachedProfile!.id,
      );
    }
  }

  Future<void> signOut() async {
    _cachedProfile = null;
    final c = client;
    if (c != null) {
      try {
        await c.auth.signOut();
      } catch (e) {
        debugPrint('[SupabaseAuthService] Sign out notice: $e');
      }
    }
  }

  Stream<AuthState> get onAuthStateChange {
    final c = client;
    if (c == null) {
      return Stream.value(const Unauthenticated());
    }

    return c.auth.onAuthStateChange.asyncMap((data) async {
      final session = data.session;
      if (session == null || session.isExpired) {
        return const Unauthenticated();
      }

      final profile = await fetchAuthoritativeProfile(
        session.user.id,
        session.user.email ?? '',
      );

      if (profile == null || !profile.isActive) {
        return const Unauthenticated(
            'Account inactive or institutional profile not found.');
      }

      return Authenticated(profile);
    });
  }
}
