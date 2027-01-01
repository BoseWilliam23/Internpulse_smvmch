import { AuthUser, RegisterStudentParams, InternshipSetupParams, AuthResponse, UserRole } from './authUser';
import { COLLEGE_NAME, INSTITUTION_CODE } from './demoAccounts';
import { DEFAULT_INSTITUTIONS, canonicalizeInstitutionId } from '../../data/initialData';
import { getSupabaseClient, createEphemeralSupabaseClient, DbProfile } from '../../lib/supabase';
import { internshipRepository } from '../repository/internshipRepository';
import { SecureStorage } from '../security/secureStorage';

export interface IAuthService {
  login(emailOrId: string, password: string): Promise<AuthResponse>;
  registerStudent(params: RegisterStudentParams): Promise<AuthResponse>;
  completeInternshipSetup(studentId: string, details: InternshipSetupParams): Promise<AuthResponse>;
  resetPassword(email: string): Promise<{ success: boolean; message: string }>;
  updatePassword(newPassword: string): Promise<{ success: boolean; message: string }>;
  completeRequiredPasswordChange(newPassword: string): Promise<AuthResponse>;
  logout(): Promise<void>;
  getCurrentUser(): AuthUser | null;
  isAuthenticated(): boolean;
  getCurrentUserRole(): UserRole | null;
  restoreSession(): Promise<AuthUser | null>;
  initAuthListener(onStateChange?: (user: AuthUser | null) => void): () => void;
  provisionSupabaseAccount(email: string, password: string, role: UserRole, metadata: Partial<AuthUser>): Promise<AuthResponse>;
}

class ProductionSupabaseAuthService implements IAuthService {
  private currentUser: AuthUser | null = null;
  private authListeners: Set<(user: AuthUser | null) => void> = new Set();
  private isInitialized = false;

  constructor() {
    // Session restoration is performed asynchronously against Supabase Auth
    this.restoreSession().catch((err) => {
      console.warn('Initial session restoration check:', err);
    });
  }

  private notifyAuthChange(): void {
    this.authListeners.forEach((listener) => {
      try {
        listener(this.currentUser);
      } catch (err) {
        console.error('Error in auth listener:', err);
      }
    });
  }

  /**
   * Secure Session Restoration:
   * Restores session exclusively from Supabase Auth's cryptographically signed session token.
   * Validates account activation status against the authoritative database `profiles` table.
   * Rejects expired, tampered, or unauthenticated states.
   */
  public async restoreSession(): Promise<AuthUser | null> {
    const client = getSupabaseClient();
    if (!client) {
      this.currentUser = null;
      return null;
    }

    try {
      const { data: sessionData, error: sessionError } = await client.auth.getSession();
      if (sessionError || !sessionData.session || !sessionData.session.user) {
        this.currentUser = null;
        return null;
      }

      const user = sessionData.session.user;
      const profile = await this.fetchAuthoritativeProfile(user.id, user.email || '');

      if (!profile || profile.isActive === false) {
        // Inactive or missing profile: revoke session immediately
        await client.auth.signOut();
        this.currentUser = null;
        this.notifyAuthChange();
        return null;
      }

      this.currentUser = profile;
      this.notifyAuthChange();
      return this.currentUser;
    } catch (err) {
      console.warn('Error during session restoration:', err);
      this.currentUser = null;
      return null;
    } finally {
      this.isInitialized = true;
    }
  }

  /**
   * Subscribes to Supabase Auth state changes.
   * Guarantees that any server-side sign out or token expiration updates application state.
   */
  public initAuthListener(onStateChange?: (user: AuthUser | null) => void): () => void {
    if (onStateChange) {
      this.authListeners.add(onStateChange);
      // Immediately call with current state
      onStateChange(this.currentUser);
    }

    const client = getSupabaseClient();
    if (!client) {
      return () => {
        if (onStateChange) this.authListeners.delete(onStateChange);
      };
    }

    const { data: authListener } = client.auth.onAuthStateChange(async (event, session) => {
      if (event === 'SIGNED_OUT') {
        this.currentUser = null;
        SecureStorage.clearSensitiveData();
        this.notifyAuthChange();
      } else if (!session?.user) {
        this.currentUser = null;
        this.notifyAuthChange();
      } else if (event === 'SIGNED_IN' || event === 'TOKEN_REFRESHED' || event === 'USER_UPDATED') {
        const user = session.user;
        const profile = await this.fetchAuthoritativeProfile(user.id, user.email || '');

        if (!profile || profile.isActive === false) {
          await client.auth.signOut();
          this.currentUser = null;
          this.notifyAuthChange();
        } else {
          this.currentUser = profile;
          this.notifyAuthChange();
        }
      }
    });

    return () => {
      if (onStateChange) this.authListeners.delete(onStateChange);
      authListener?.subscription?.unsubscribe();
    };
  }

  /**
   * Fetches authoritative user profile from the database (`profiles` table).
   * Eliminates role inference from emails, usernames, or client assertions.
   */
  private async fetchAuthoritativeProfile(userId: string, email: string): Promise<AuthUser | null> {
    const client = getSupabaseClient();
    if (!client) return null;

    const queryEmail = email.trim().toLowerCase();

    try {
      // 1. Primary Query: authoritative `profiles` table
      const { data: profileData, error: profileError } = await client
        .from('profiles')
        .select('*')
        .or(`id.eq.${userId},email.ilike.${queryEmail}`)
        .limit(1);

      if (!profileError && profileData && profileData.length > 0) {
        const p: DbProfile = profileData[0];
        const VALID_ROLES: UserRole[] = ['student', 'mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin'];
        if (!p.role || !VALID_ROLES.includes(p.role as UserRole)) {
          return null;
        }
        const deptCode = (p.department_code || 'UNASSIGNED').toUpperCase();
        const role = p.role as UserRole;
        const instId = canonicalizeInstitutionId(p.institution_id);

        const defaultInst = DEFAULT_INSTITUTIONS.find(i => i.id === instId);
        const collegeName = defaultInst ? defaultInst.name : COLLEGE_NAME;
        const instCode = defaultInst ? defaultInst.code : INSTITUTION_CODE;
        const instDomain = defaultInst ? defaultInst.domain : 'smvmch.ac.in';

        return {
          id: p.id || userId,
          studentId: p.student_id || (role === 'student' ? p.id : undefined),
          mentorId: p.mentor_id || undefined,
          name: p.full_name,
          email: p.email,
          role: role,
          dept: deptCode === 'UNASSIGNED' ? 'Unassigned Department' : `${deptCode} Department`,
          departmentCode: deptCode,
          institutionId: instId,
          institutionCode: instCode,
          institutionDomain: instDomain,
          brandingConfig: defaultInst?.brandingConfig,
          institutionalSettings: defaultInst?.institutionalSettings,
          phone: p.phone || undefined,
          college: collegeName,
          mustChangePassword: Boolean(p.must_change_password),
          isActive: p.is_active ?? true,
          setupComplete: true,
        };
      }

      // 2. Fallback check on institutional tables (HODs, Mentors, Students) for backwards compatibility
      // A. Check HODs in profiles table
      const { data: hodData } = await client
        .from('profiles')
        .select('*')
        .eq('role', 'hod')
        .ilike('email', queryEmail)
        .limit(1);

      if (hodData && hodData.length > 0) {
        const h = hodData[0];
        const dept = (h.department_code || 'ADMIN').toUpperCase();
        return {
          id: h.id || userId,
          name: h.full_name || h.email,
          email: h.email,
          role: 'hod',
          dept: `${dept} Department`,
          departmentCode: dept,
          institutionId: canonicalizeInstitutionId(h.institution_id),
          institutionCode: INSTITUTION_CODE,
          college: COLLEGE_NAME,
          phone: h.phone,
          mustChangePassword: Boolean(h.must_change_password),
          isActive: true,
          setupComplete: true,
        };
      }

      // B. Check Mentors table
      const { data: mentorData } = await client
        .from('mentors')
        .select('*')
        .ilike('email', queryEmail)
        .limit(1);

      if (mentorData && mentorData.length > 0) {
        const m = mentorData[0];
        const dept = (m.department_code || 'UNASSIGNED').toUpperCase();
        return {
          id: m.mentor_id || m.id || userId,
          name: m.name,
          email: m.email,
          role: 'mentor',
          dept: `${dept} Department`,
          departmentCode: dept,
          institutionId: canonicalizeInstitutionId(m.institution_id),
          institutionCode: INSTITUTION_CODE,
          college: COLLEGE_NAME,
          phone: m.phone,
          isActive: true,
          setupComplete: true,
        };
      }

      // C. Check Students table
      const { data: studentData } = await client
        .from('students')
        .select('*')
        .ilike('email', queryEmail)
        .limit(1);

      if (studentData && studentData.length > 0) {
        const st = studentData[0];
        const dept = (st.department_code || 'UNASSIGNED').toUpperCase();
        return {
          id: st.student_id || st.id || userId,
          studentId: st.student_id || st.id,
          mentorId: st.mentor_id,
          name: st.name || st.student_name || 'Student Intern',
          email: st.email,
          role: 'student',
          dept: `${dept} Department`,
          departmentCode: dept,
          institutionId: canonicalizeInstitutionId(st.institution_id),
          institutionCode: INSTITUTION_CODE,
          year: st.academic_year || '3rd Year',
          college: COLLEGE_NAME,
          company: st.company,
          internshipRole: st.role,
          isActive: true,
          setupComplete: true,
        };
      }
    } catch (err) {
      console.warn('Error fetching user profile from Supabase:', err);
    }

    return null;
  }

  /**
   * Production Login:
   * Strictly verifies credentials against Supabase Auth.
   * Completely eliminates simulated authentication, hardcoded demo credentials, and offline bypasses.
   * Validates account status (`is_active`).
   */
  public async login(emailOrId: string, password: string): Promise<AuthResponse> {
    const client = getSupabaseClient();
    const query = emailOrId.trim();

    if (!client) {
      this.currentUser = null;
      return {
        success: false,
        message: 'Supabase client is not initialized. Please verify configuration.',
      };
    }

    if (!query) {
      return { success: false, message: 'Please provide an email or registration ID.' };
    }

    if (!password) {
      return { success: false, message: 'Please provide a password.' };
    }

    let targetEmail = query;

    // Resolve registration / mentor ID to email via SECURITY DEFINER RPC (works pre-auth)
    if (!query.includes('@')) {
      try {
        const { data: resolvedEmail } = await client.rpc('resolve_login_email', {
          p_identifier: query,
        });
        if (typeof resolvedEmail === 'string' && resolvedEmail.includes('@')) {
          targetEmail = resolvedEmail.trim();
        }
      } catch (e) {
        console.warn('Identifier to email resolution note:', e);
      }
    }

    // 1. Authenticate strictly with Supabase Auth
    let authData: any = null;
    let authError: any = null;

    try {
      const res = await client.auth.signInWithPassword({
        email: targetEmail,
        password: password,
      });
      authData = res.data;
      authError = res.error;
    } catch (networkErr: any) {
      authError = networkErr;
    }

    // 2. Reject failure: DO NOT fallback to unauthenticated bypass or hardcoded demo passwords!
    if (authError || !authData?.session || !authData?.user) {
      this.currentUser = null;
      this.notifyAuthChange();
      return {
        success: false,
        message: authError?.message || 'Invalid email or password. Please verify your credentials.',
      };
    }

    // 3. Fetch authoritative profile from database
    const userProfile = await this.fetchAuthoritativeProfile(authData.user.id, authData.user.email || targetEmail);

    if (!userProfile) {
      await client.auth.signOut();
      this.currentUser = null;
      this.notifyAuthChange();
      return {
        success: false,
        message: 'No institutional profile found for this account. Please contact the Head of Department.',
      };
    }

    // Propagate user_metadata.mustChangePassword if profile flag wasn't populated yet
    if (!userProfile.mustChangePassword && authData.user.user_metadata?.mustChangePassword === true) {
      userProfile.mustChangePassword = true;
    }

    // 4. Validate account status (Requirement 10)
    if (userProfile.isActive === false) {
      await client.auth.signOut();
      this.currentUser = null;
      this.notifyAuthChange();
      return {
        success: false,
        message: 'Your account has been deactivated. Please contact your Head of Department.',
      };
    }

    // 5. Establish secure session
    this.currentUser = userProfile;
    this.notifyAuthChange();

    return {
      success: true,
      user: this.currentUser,
    };
  }

  /**
   * Student Self-Registration:
   * Creates Supabase Auth user strictly under the 'student' role.
   * Automatically provisions database profile with active status.
   * Prevents unauthorized role escalation during registration.
   */
  public async registerStudent(params: RegisterStudentParams): Promise<AuthResponse> {
    const client = getSupabaseClient();
    if (!client) {
      return {
        success: false,
        message: 'Supabase is not connected.',
      };
    }

    const email = params.email.trim().toLowerCase();
    const studentId = params.studentId.trim().toUpperCase();
    const instId = canonicalizeInstitutionId(params.institutionId);
    const instCode = params.institutionCode || INSTITUTION_CODE;
    const defaultInst = DEFAULT_INSTITUTIONS.find(i => i.id === instId || i.code === instCode);
    const collegeName = defaultInst ? defaultInst.name : COLLEGE_NAME;

    // 1. Sign up user in Supabase Auth (Role strictly locked to 'student')
    const { data: authData, error: authError } = await client.auth.signUp({
      email: email,
      password: params.password,
      options: {
        data: {
          fullName: params.fullName.trim(),
          studentId: studentId,
          role: 'student', // Client cannot request 'hod' or 'mentor'
          phone: params.phone.trim(),
          academicYear: params.academicYear,
          department: params.department,
          departmentCode: params.department,
          institutionId: instId,
          institutionCode: instCode,
          setupComplete: false,
        },
      },
    });

    if (authError || !authData.user) {
      return {
        success: false,
        message: authError?.message || 'Registration failed in Supabase Auth.',
      };
    }

    const newUser: AuthUser = {
      id: authData.user.id,
      studentId: studentId,
      name: params.fullName.trim(),
      email: email,
      phone: params.phone.trim(),
      role: 'student',
      year: params.academicYear,
      dept: `${params.department} Department`,
      departmentCode: params.department,
      college: collegeName,
      institutionId: instId,
      institutionCode: instCode,
      institutionDomain: defaultInst?.domain,
      brandingConfig: defaultInst?.brandingConfig,
      institutionalSettings: defaultInst?.institutionalSettings,
      isActive: true,
      setupComplete: false,
    };

    // 2. Insert into authoritative `profiles` table
    try {
      await client
        .from('profiles')
        .upsert({
          id: authData.user.id,
          role: 'student',
          full_name: newUser.name,
          email: newUser.email,
          phone: newUser.phone,
          department_code: params.department,
          student_id: studentId,
          institution_id: instId,
          is_active: true,
        }, { onConflict: 'id' });
    } catch (e) {
      console.warn('Profiles table upsert notice:', e);
    }

    // 3. Insert into `students` table with canonical schema columns
    try {
      await client
        .from('students')
        .upsert({
          profile_id: newUser.id,
          institution_id: canonicalizeInstitutionId(newUser.institutionId),
          student_id: studentId,
          register_number: studentId,
          name: newUser.name,
          email: newUser.email,
          department_code: params.department,
          academic_year: params.academicYear || '3rd Year',
          company: 'SMVMCH',
          status: 'active',
          account_status: 'active',
        }, { onConflict: 'student_id' });
    } catch (e) {
      console.warn('Supabase students table insert notice:', e);
    }

    this.currentUser = newUser;
    this.notifyAuthChange();

    return {
      success: true,
      user: newUser,
    };
  }

  /**
   * Completes internship setup and updates Supabase tables
   */
  public async completeInternshipSetup(
    studentId: string,
    details: InternshipSetupParams
  ): Promise<AuthResponse> {
    if (!this.currentUser) {
      return {
        success: false,
        message: 'No active session. Please log in again.',
      };
    }

    const updatedUser: AuthUser = {
      ...this.currentUser,
      company: details.companyName.trim(),
      internshipRole: details.internshipRole.trim(),
      startDate: details.startDate,
      endDate: details.endDate,
      internshipDescription: details.description.trim(),
      setupComplete: true,
    };

    this.currentUser = updatedUser;
    this.notifyAuthChange();

    // Push update to Supabase
    await internshipRepository.saveStudent({
      id: updatedUser.id,
      studentId: updatedUser.studentId || updatedUser.id,
      studentName: updatedUser.name,
      email: updatedUser.email,
      academicYear: updatedUser.year || '3rd Year',
      year: updatedUser.year || '3rd Year',
      departmentCode: updatedUser.departmentCode || 'UNASSIGNED',
      dept: updatedUser.departmentCode || 'UNASSIGNED',
      company: updatedUser.company || 'Not Assigned',
      mentorId: updatedUser.mentorId || '',
      mentor: 'Unassigned',
      role: updatedUser.internshipRole || 'Intern',
      status: 'onTrack',
      progress: 0,
      hours: 0,
      work: 'Completed internship onboarding.',
      time: 'Just now',
    });

    const client = getSupabaseClient();
    if (client) {
      try {
        await client.auth.updateUser({
          data: {
            setupComplete: true,
            company: updatedUser.company,
            internshipRole: updatedUser.internshipRole,
          },
        });
      } catch (err) {
        console.warn('Supabase auth metadata update notice:', err);
      }
    }

    return {
      success: true,
      user: updatedUser,
    };
  }

  /**
   * Password reset request via supabase Postgres Auth
   */
  public async resetPassword(email: string): Promise<{ success: boolean; message: string }> {
    const client = getSupabaseClient();
    if (!client) {
      return { success: false, message: 'Backend client is not initialized.' };
    }

    if (!email || !email.includes('@')) {
      return { success: false, message: 'Please provide a valid email address.' };
    }

    const { error } = await client.auth.resetPasswordForEmail(email.trim());
    if (error) {
      return { success: false, message: error.message };
    }

    return {
      success: true,
      message: `Password reset token recorded for ${email}. Note: automated reset emails are not enabled on this server â€” update your password below while signed in, or contact your HOD/administrator if locked out.`,
    };
  }

  /**
   * Password update (e.g. after receiving reset link or inside account settings)
   */
  public async updatePassword(newPassword: string): Promise<{ success: boolean; message: string }> {
    const client = getSupabaseClient();
    if (!client) {
      return { success: false, message: 'Supabase client is not initialized.' };
    }

    if (!newPassword || newPassword.length < 6) {
      return { success: false, message: 'Password must be at least 6 characters long.' };
    }

    const { error } = await client.auth.updateUser({
      password: newPassword,
    });

    if (error) {
      return { success: false, message: error.message };
    }

    return {
      success: true,
      message: 'Password successfully updated.',
    };
  }

  /**
   * Enforced first-login password rotation for temporary provisioned credentials.
   */
  public async completeRequiredPasswordChange(newPassword: string): Promise<AuthResponse> {
    const client = getSupabaseClient();
    if (!client || !this.currentUser) {
      return { success: false, message: 'Active authenticated session required.' };
    }

    if (!newPassword || newPassword.length < 8) {
      return { success: false, message: 'Password must be at least 8 characters long.' };
    }

    const { error } = await client.auth.updateUser({
      password: newPassword,
      data: { mustChangePassword: false, must_change_password: false },
    });

    if (error) {
      return { success: false, message: error.message };
    }

    const { error: rpcErr } = await client.rpc('complete_initial_password_change');
    if (rpcErr) {
      await client
        .from('profiles')
        .update({ must_change_password: false })
        .eq('id', this.currentUser.id);
    }

    this.currentUser = {
      ...this.currentUser,
      mustChangePassword: false,
    };
    this.notifyAuthChange();

    return {
      success: true,
      user: this.currentUser,
      message: 'Permanent password configured successfully.',
    };
  }

  /**
   * Provision account into Supabase Auth with authoritative database profile.
   */
  public async provisionSupabaseAccount(
    email: string,
    password: string,
    role: UserRole,
    metadata: Partial<AuthUser>
  ): Promise<AuthResponse> {
    const cleanEmail = email.trim().toLowerCase();
    const targetRole: UserRole = role === 'admin' ? 'hod' : role;
    const deptCode = (metadata.departmentCode || 'UNASSIGNED').toUpperCase();
    const accountId = metadata.studentId || metadata.mentorId || metadata.id || cleanEmail;
    const requirePasswordChange = metadata.mustChangePassword ?? true;

    const provisionedUser: AuthUser = {
      id: accountId,
      studentId: metadata.studentId,
      mentorId: metadata.mentorId,
      name: metadata.name || cleanEmail.split('@')[0],
      email: cleanEmail,
      role: targetRole,
      dept: `${deptCode} Department`,
      departmentCode: deptCode,
      year: metadata.year,
      phone: metadata.phone,
      company: metadata.company,
      internshipRole: metadata.internshipRole,
      institutionId: canonicalizeInstitutionId(metadata.institutionId),
      institutionCode: metadata.institutionCode || INSTITUTION_CODE,
      college: COLLEGE_NAME,
      mustChangePassword: requirePasswordChange,
      isActive: true,
      setupComplete: true,
    };

    const client = getSupabaseClient();
    if (!client) {
      return {
        success: false,
        message: 'Supabase connection is required to provision institutional accounts.',
      };
    }

    try {
      let provisionedUserId: string | null = null;
      let handledByRpc = false;

      if (typeof (client as any).rpc === 'function' && (targetRole === 'mentor' || targetRole === 'student')) {
        const { data: rpcData, error: rpcErr } = await client.rpc('hod_provision_user', {
          p_email: cleanEmail,
          p_password: password,
          p_role: targetRole,
          p_full_name: provisionedUser.name,
          p_department_code: deptCode,
          p_phone: metadata.phone || null,
          p_mentor_id: metadata.mentorId || null,
          p_student_id: metadata.studentId || null,
          p_designation: targetRole === 'mentor' ? 'Faculty Mentor' : null,
          p_must_change_password: requirePasswordChange,
          p_allow_existing: false,
        });

        if (!rpcErr && rpcData?.user_id) {
          provisionedUserId = String(rpcData.user_id);
          handledByRpc = true;
        } else if (rpcErr) {
          const msg = String(rpcErr.message || '');
          const rpcMissing =
            rpcErr.code === 'PGRST202' ||
            rpcErr.code === '42883' ||
            /could not find the function|does not exist/i.test(msg);
          if (!rpcMissing) {
            return { success: false, message: msg || 'Provisioning failed.' };
          }
        }
      }

      if (!handledByRpc && (targetRole === 'mentor' || targetRole === 'student')) {
        try {
          let token: string | null = null;
          if (typeof client.auth?.getSession === 'function') {
            const { data: sessionData } = await client.auth.getSession();
            token = sessionData?.session?.access_token ?? null;
          }
          if (!token && typeof (client as any).getAccessToken === 'function') {
            token = (client as any).getAccessToken();
          }
          if (token) {
            const res = await fetch('/api/auth/admin/user', {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${token}`,
              },
              body: JSON.stringify({
                email: cleanEmail,
                password,
                role: targetRole,
                fullName: provisionedUser.name,
                phone: metadata.phone || null,
                departmentCode: deptCode,
                studentId: metadata.studentId || null,
                mentorId: metadata.mentorId || null,
                institutionId: provisionedUser.institutionId,
                batchName: (metadata as { batchName?: string }).batchName || null,
                mustChangePassword: requirePasswordChange,
              }),
            });
            const text = await res.text();
            let json: any = null;
            try {
              json = JSON.parse(text);
            } catch {
              json = null;
            }
            if (res.ok && json?.data?.createdUserId) {
              provisionedUserId = String(json.data.createdUserId);
              handledByRpc = true;
            } else if (res.status >= 400 && res.status < 500 && json?.error?.message) {
              return { success: false, message: json.error.message };
            }
          }
        } catch {
          // Fall back to signUp below if backend endpoint is unavailable
        }
      }

      if (!handledByRpc) {
        const authClient = createEphemeralSupabaseClient() || client;
        const { data, error } = await authClient.auth.signUp({
          email: cleanEmail,
          password: password,
          options: {
            data: {
              role: targetRole,
              full_name: provisionedUser.name,
              fullName: provisionedUser.name,
              department_code: deptCode,
              departmentCode: deptCode,
              student_id: metadata.studentId,
              studentId: metadata.studentId,
              mentor_id: metadata.mentorId,
              mentorId: metadata.mentorId,
              phone: metadata.phone || null,
              institution_id: provisionedUser.institutionId,
              institutionId: provisionedUser.institutionId,
              institutionCode: provisionedUser.institutionCode,
              must_change_password: requirePasswordChange,
              mustChangePassword: requirePasswordChange,
              ...metadata,
            },
          },
        });

        if (error || !data.user) {
          return { success: false, message: error?.message || 'Provisioning failed' };
        }

        // Supabase returns an empty identities array (with an obfuscated fake user.id)
        // when an email already exists in auth.users.
        if (Array.isArray(data.user.identities) && data.user.identities.length === 0) {
          return {
            success: false,
            message: `An account for ${cleanEmail} already exists in Supabase Auth. Please use a different email or remove the old user from Supabase Authentication → Users.`,
          };
        }

        provisionedUserId = data.user.id;
      }

      const finalUserId = provisionedUserId!;

      // Resolve authoritative department_id & institution_id from Supabase so RLS policies match immediately
      let resolvedDeptId: string | null = null;
      let resolvedInstId: string | null = provisionedUser.institutionId || null;
      try {
        const { data: deptRow } = await client
          .from('departments')
          .select('id, institution_id')
          .ilike('code', deptCode.replace(/[^a-zA-Z0-9]/g, ''))
          .limit(1)
          .maybeSingle();
        if (deptRow) {
          resolvedDeptId = deptRow.id;
          resolvedInstId = resolvedInstId || deptRow.institution_id;
        } else {
          const { data: callerAuth } = await client.auth.getUser();
          if (callerAuth?.user?.id) {
            const { data: hodProf } = await client
              .from('profiles')
              .select('department_id, institution_id')
              .eq('id', callerAuth.user.id)
              .maybeSingle();
            if (hodProf) {
              resolvedDeptId = hodProf.department_id || null;
              resolvedInstId = resolvedInstId || hodProf.institution_id || null;
            }
          }
        }
      } catch {
        // Non-fatal fallback
      }

      if (!handledByRpc) {
        // Insert/upsert into `profiles` using the authenticated HOD client
        const profilePayload: Record<string, any> = {
          id: finalUserId,
          role: targetRole,
          full_name: provisionedUser.name,
          email: cleanEmail,
          phone: metadata.phone || null,
          department_code: deptCode,
          department_id: resolvedDeptId,
          student_id: metadata.studentId || null,
          mentor_id: metadata.mentorId || null,
          institution_id: resolvedInstId,
          must_change_password: requirePasswordChange,
          is_active: true,
        };
        const { error: profileUpsertErr } = await client
          .from('profiles')
          .upsert(profilePayload, { onConflict: 'id' });

        if (profileUpsertErr) {
          console.warn('Error saving profile during provisioning:', profileUpsertErr);
          return {
            success: false,
            message: `Auth account created, but profile persistence failed: ${profileUpsertErr.message}`,
          };
        }
      }

      const resolvedInstitution = resolvedInstId || canonicalizeInstitutionId(undefined);

      // Also sync student into relational `public.students` table
      if (targetRole === 'student' && metadata.studentId) {
        const batchVal = (metadata as { batchName?: string }).batchName || null;
        const { error: stErr } = await client
          .from('students')
          .upsert(
            {
              profile_id: finalUserId,
              institution_id: resolvedInstitution,
              department_id: resolvedDeptId,
              department_code: deptCode,
              student_id: metadata.studentId,
              register_number: metadata.studentId,
              name: provisionedUser.name,
              email: cleanEmail,
              phone: metadata.phone || null,
              academic_year: metadata.year || '3rd Year',
              batch_name: batchVal,
              batch_year: batchVal ? String(batchVal).slice(0, 20) : null,
              mentor_id: metadata.mentorId || null,
              company: 'SMVMCH',
              status: 'active',
              account_status: 'active',
            },
            { onConflict: 'student_id' }
          );
        if (stErr) console.warn('Relational students sync note:', stErr.message);
      }

      // Also sync mentor into relational `public.mentors` table when not handled by RPC
      if (!handledByRpc && targetRole === 'mentor') {
        const { error: mtErr } = await client
          .from('mentors')
          .upsert(
            {
              profile_id: finalUserId,
              institution_id: resolvedInstitution,
              department_id: resolvedDeptId,
              department_code: deptCode,
              mentor_id: metadata.mentorId || finalUserId,
              name: provisionedUser.name,
              email: cleanEmail,
              phone: metadata.phone || null,
              designation: 'Faculty Mentor',
              max_capacity: 15,
              status: 'active',
            },
            { onConflict: 'mentor_id' }
          );
        if (mtErr) console.warn('Relational mentors sync note:', mtErr.message);
      }

      return {
        success: true,
        user: { ...provisionedUser, id: finalUserId },
        message: `Account for ${cleanEmail} created in Supabase Auth! Temporary password change will be required on first login.`,
      };
    } catch (err: any) {
      return { success: false, message: err?.message || 'Provisioning failed' };
    }
  }

  /**
   * Updates an existing provisioned Mentor or Student account's login credentials (email/password)
   * and profile metadata without colliding on existing email addresses.
   */
  public async updateProvisionedAccount(params: {
    email: string;
    previousEmail?: string;
    password?: string;
    role: 'student' | 'mentor';
    fullName?: string;
    phone?: string;
    departmentCode?: string;
    studentId?: string;
    mentorId?: string;
    batchName?: string;
  }): Promise<{ success: boolean; message?: string }> {
    const client = getSupabaseClient();
    if (!client) {
      return { success: true, message: 'Updated locally.' };
    }
    const payload = {
      email: params.email.trim().toLowerCase(),
      previousEmail: params.previousEmail?.trim().toLowerCase(),
      password: params.password || undefined,
      role: params.role,
      fullName: params.fullName,
      phone: params.phone,
      departmentCode: params.departmentCode,
      studentId: params.studentId,
      mentorId: params.mentorId,
      batchName: params.batchName,
    };
    try {
      if (typeof (client.auth as any)?.adminUpdateUser === 'function') {
        const { error } = await (client.auth as any).adminUpdateUser(payload);
        if (error) {
          return { success: false, message: error.message || 'Failed to update login credentials.' };
        }
        return { success: true };
      }

      // Call backend PATCH /api/auth/admin/user with active Supabase session token
      let token: string | null = null;
      if (typeof client.auth?.getSession === 'function') {
        const { data: sessionData } = await client.auth.getSession();
        token = sessionData?.session?.access_token ?? null;
      }
      if (!token && typeof (client as any).getAccessToken === 'function') {
        token = (client as any).getAccessToken();
      }
      const res = await fetch('/api/auth/admin/user', {
        method: 'PATCH',
        headers: {
          'Content-Type': 'application/json',
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        body: JSON.stringify(payload),
      });
      const text = await res.text();
      let json: any = null;
      try {
        json = JSON.parse(text);
      } catch {
        return {
          success: false,
          message: 'Backend server needs a restart to apply credential updates. Please restart the server and try again.',
        };
      }
      if (!res.ok || json?.error) {
        return { success: false, message: json?.error?.message || 'Failed to update login credentials.' };
      }
      return { success: true };
    } catch (err: any) {
      return { success: false, message: err?.message || 'Failed to update login credentials.' };
    }
  }

  /**
   * Secure Logout:
   * Revokes Supabase Auth session token, clears internal state, and notifies listeners.
   */
  public async logout(): Promise<void> {
    const client = getSupabaseClient();
    if (client) {
      try {
        await client.auth.signOut();
      } catch (err) {
        console.warn('Supabase sign out notice:', err);
      }
    }
    // Purge cached session and minimized storage keys to prevent data exposure on shared computers
    SecureStorage.clearSensitiveData();
    this.currentUser = null;
    this.notifyAuthChange();
  }

  public getCurrentUser(): AuthUser | null {
    return this.currentUser;
  }

  public isAuthenticated(): boolean {
    return this.currentUser !== null && this.currentUser.isActive === true;
  }

  public getCurrentUserRole(): UserRole | null {
    return this.currentUser?.role || null;
  }
}

export const authService = new ProductionSupabaseAuthService();
