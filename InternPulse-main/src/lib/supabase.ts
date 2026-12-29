import { createClient, SupabaseClient } from '@supabase/supabase-js';

/**
 * InternPulse Supabase Client
 * Sri Manakula Vinayagar Medical College & Hospital (SMVMCH)
 */

function getEnvVar(key: string, fallback = ''): string {
  try {
    const metaEnv = (import.meta as any)?.env;
    if (metaEnv && metaEnv[key] !== undefined && metaEnv[key] !== '') {
      return String(metaEnv[key]);
    }
  } catch {
    // ignore
  }
  try {
    if (typeof process !== 'undefined' && process.env && process.env[key]) {
      return String(process.env[key]);
    }
  } catch {
    // ignore
  }
  return fallback;
}

const isTestRuntime =
  getEnvVar('VITEST') === 'true' ||
  (typeof process !== 'undefined' && (process.env?.VITEST === 'true' || process.env?.NODE_ENV === 'test'));

const DEFAULT_SUPABASE_URL = 'https://ydigmtvjmutskcfnjxhh.supabase.co';
const DEFAULT_SUPABASE_ANON_KEY = 'sb_publishable_TtCu-0WvtO8IwNbMNPMX0Q_v-HmEEiT';

const supabaseUrl = getEnvVar('VITE_SUPABASE_URL', isTestRuntime ? '' : DEFAULT_SUPABASE_URL);
const supabaseAnonKey = getEnvVar('VITE_SUPABASE_ANON_KEY', isTestRuntime ? '' : DEFAULT_SUPABASE_ANON_KEY);

export const isSupabaseConfigured: boolean = Boolean(
  (!isTestRuntime || getEnvVar('VITE_TEST_USE_LIVE_SUPABASE', '') === 'true') &&
    supabaseUrl &&
    supabaseAnonKey &&
    !supabaseUrl.includes('your-project-ref')
);

let supabaseInstance: SupabaseClient | null = null;

export function getSupabaseClient(): SupabaseClient | null {
  if (supabaseInstance) {
    return supabaseInstance;
  }
  if (!isSupabaseConfigured) {
    return null;
  }
  supabaseInstance = createClient(supabaseUrl, supabaseAnonKey, {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
    },
  });
  return supabaseInstance;
}

export function setCustomSupabaseClient(client: SupabaseClient | null): void {
  supabaseInstance = client;
}

/**
 * Ephemeral non-persisting Supabase client for HOD/Admin user provisioning.
 * Prevents auth.signUp() from overwriting the active HOD session in localStorage.
 */
export function createEphemeralSupabaseClient(): SupabaseClient | null {
  if (!isSupabaseConfigured) {
    return null;
  }
  return createClient(supabaseUrl, supabaseAnonKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });
}

export const supabase: SupabaseClient | null = isSupabaseConfigured ? getSupabaseClient() : null;

export interface DbProfile {
  id: string;
  role: 'student' | 'mentor' | 'hod' | 'admin' | 'super_admin' | 'platform_super_admin';
  full_name: string;
  email: string;
  phone?: string;
  institution_id?: string;
  department_id?: string;
  department_code?: string;
  student_id?: string;
  mentor_id?: string;
  account_status?: string;
  is_active: boolean;
  must_change_password?: boolean;
  avatar_url?: string | null;
  address?: string | null;
  designation?: string | null;
  bio?: string | null;
  privacy_settings?: Record<string, any> | null;
  created_at: string;
  updated_at: string;
}

export interface DbHod {
  id: string;
  profile_id: string;
  full_name: string;
  email: string;
  department_id?: string;
  department_code: string;
  designation?: string;
  is_active: boolean;
  created_at: string;
}

export interface DbMentor {
  id: string;
  profile_id: string;
  mentor_id?: string;
  full_name: string;
  name?: string;
  email: string;
  phone?: string;
  institution_id?: string;
  department_id?: string;
  department_code: string;
  designation?: string;
  max_students: number;
  max_capacity?: number;
  capacity?: number;
  current_students_count: number;
  is_active: boolean;
  created_at: string;
}

export interface DbStudent {
  id: string;
  profile_id: string;
  student_id: string;
  register_number?: string;
  full_name: string;
  email: string;
  phone?: string;
  institution_id?: string;
  department_id?: string;
  department_code: string;
  year_of_study: string;
  batch_name?: string;
  mentor_id?: string;
  internship_location_id?: string;
  internship_status: string;
  attendance_percentage: number;
  total_days_present: number;
  total_days_absent: number;
  is_active: boolean;
  created_at: string;
}

export interface DbInstitution {
  id: string;
  code: string;
  name: string;
  short_name?: string;
  address?: string;
  city?: string;
  state?: string;
  country?: string;
  postal_code?: string;
  contact_email?: string;
  contact_phone?: string;
  website?: string;
  status: 'active' | 'suspended' | 'inactive';
  created_at: string;
}

export interface DbDepartment {
  id: string;
  institution_id: string;
  code: string;
  name: string;
  hod_id?: string;
  hod_name?: string;
  hod_email?: string;
  status: 'active' | 'inactive';
  created_at: string;
}
