-- ==============================================================================
-- INTERNPULSE (SMVMCH) — SUPABASE STORAGE BUCKETS & ROW LEVEL SECURITY (RLS)
-- Replaces Neon public.storage_objects with native Supabase Storage + RLS.
-- ==============================================================================

-- 1. Provision native Supabase Storage buckets
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('profile-avatars', 'profile-avatars', true, 5242880, ARRAY['image/png', 'image/jpeg', 'image/jpg', 'image/webp', 'image/gif']),
  ('attendance-proofs', 'attendance-proofs', false, 5242880, ARRAY['image/png', 'image/jpeg', 'image/jpg', 'image/webp', 'application/pdf'])
ON CONFLICT (id) DO UPDATE SET
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Storage RLS Policies (Owner prefix `${auth.uid()}/...` or HOD/Admin)
DROP POLICY IF EXISTS "profile_avatars_public_read" ON storage.objects;
CREATE POLICY "profile_avatars_public_read" ON storage.objects
  FOR SELECT USING (bucket_id = 'profile-avatars');

DROP POLICY IF EXISTS "profile_avatars_owner_insert" ON storage.objects;
CREATE POLICY "profile_avatars_owner_insert" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id IN ('profile-avatars', 'attendance-proofs')
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    )
  );

DROP POLICY IF EXISTS "profile_avatars_owner_update" ON storage.objects;
CREATE POLICY "profile_avatars_owner_update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (
    bucket_id IN ('profile-avatars', 'attendance-proofs')
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    )
  );

DROP POLICY IF EXISTS "profile_avatars_owner_delete" ON storage.objects;
CREATE POLICY "profile_avatars_owner_delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id IN ('profile-avatars', 'attendance-proofs')
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    )
  );

-- 2. Enable RLS on all public domain tables
ALTER TABLE public.institutions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_id_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.mentors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.internship_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_change_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.internship_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.internship_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_daily_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.verification_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_notification_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fcm_device_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_export_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_registration_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_lifecycle_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.system_health_checks ENABLE ROW LEVEL SECURITY;

-- 3. Public / Institutional Read Policies
DROP POLICY IF EXISTS "institutions_read_all" ON public.institutions;
CREATE POLICY "institutions_read_all" ON public.institutions FOR SELECT USING (true);

DROP POLICY IF EXISTS "institutions_hod_write" ON public.institutions;
CREATE POLICY "institutions_hod_write" ON public.institutions FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "departments_read_all" ON public.departments;
CREATE POLICY "departments_read_all" ON public.departments FOR SELECT USING (true);

DROP POLICY IF EXISTS "departments_hod_write" ON public.departments;
CREATE POLICY "departments_hod_write" ON public.departments FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

-- 4. Profiles RLS (Users read same-institution profiles, update only self; HOD manages institution)
DROP POLICY IF EXISTS "profiles_select_institution" ON public.profiles;
CREATE POLICY "profiles_select_institution" ON public.profiles FOR SELECT TO authenticated
  USING (
    id = auth.uid()
    OR public.resolve_canonical_institution_id(institution_id::text) = public.get_auth_user_institution_id()
  );

DROP POLICY IF EXISTS "profiles_update_self_or_hod" ON public.profiles;
CREATE POLICY "profiles_update_self_or_hod" ON public.profiles FOR UPDATE TO authenticated
  USING (
    id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
  )
  WITH CHECK (
    (id = auth.uid() AND role = public.get_auth_user_role())
    OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "profiles_insert_hod_or_self" ON public.profiles;
CREATE POLICY "profiles_insert_hod_or_self" ON public.profiles FOR INSERT TO authenticated
  WITH CHECK (
    id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "profiles_delete_hod" ON public.profiles;
CREATE POLICY "profiles_delete_hod" ON public.profiles FOR DELETE TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

-- 5. Mentors & Students RLS
DROP POLICY IF EXISTS "mentors_select_inst" ON public.mentors;
CREATE POLICY "mentors_select_inst" ON public.mentors FOR SELECT TO authenticated
  USING (public.resolve_canonical_institution_id(institution_id::text) = public.get_auth_user_institution_id());

DROP POLICY IF EXISTS "mentors_hod_write" ON public.mentors;
CREATE POLICY "mentors_hod_write" ON public.mentors FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "students_select_inst" ON public.students;
CREATE POLICY "students_select_inst" ON public.students FOR SELECT TO authenticated
  USING (
    profile_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "students_hod_write" ON public.students;
CREATE POLICY "students_hod_write" ON public.students FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

-- 6. Locations, Batches & Assignments
DROP POLICY IF EXISTS "locations_select_auth" ON public.internship_locations;
CREATE POLICY "locations_select_auth" ON public.internship_locations FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "locations_hod_write" ON public.internship_locations;
CREATE POLICY "locations_hod_write" ON public.internship_locations FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "loc_depts_select" ON public.location_departments;
CREATE POLICY "loc_depts_select" ON public.location_departments FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "loc_depts_hod_write" ON public.location_departments;
CREATE POLICY "loc_depts_hod_write" ON public.location_departments FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "loc_hist_select" ON public.location_change_history;
CREATE POLICY "loc_hist_select" ON public.location_change_history FOR SELECT TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "batches_select" ON public.internship_batches;
CREATE POLICY "batches_select" ON public.internship_batches FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "batches_hod_write" ON public.internship_batches;
CREATE POLICY "batches_hod_write" ON public.internship_batches FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "assignments_select" ON public.internship_assignments;
CREATE POLICY "assignments_select" ON public.internship_assignments FOR SELECT TO authenticated
  USING (
    student_id = auth.uid()
    OR mentor_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "assignments_hod_write" ON public.internship_assignments;
CREATE POLICY "assignments_hod_write" ON public.internship_assignments FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

-- 7. Attendance, Verifications, Schedules & Daily Logs
DROP POLICY IF EXISTS "daily_logs_owner_or_supervisor" ON public.student_daily_logs;
CREATE POLICY "daily_logs_owner_or_supervisor" ON public.student_daily_logs FOR ALL TO authenticated
  USING (
    student_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  )
  WITH CHECK (
    student_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "attendance_select" ON public.attendance_sessions;
CREATE POLICY "attendance_select" ON public.attendance_sessions FOR SELECT TO authenticated
  USING (
    student_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "attendance_hod_manage" ON public.attendance_sessions;
CREATE POLICY "attendance_hod_manage" ON public.attendance_sessions FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "verifications_select" ON public.location_verifications;
CREATE POLICY "verifications_select" ON public.location_verifications FOR SELECT TO authenticated
  USING (
    student_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "schedules_select" ON public.verification_schedules;
CREATE POLICY "schedules_select" ON public.verification_schedules FOR SELECT TO authenticated
  USING (
    student_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

-- 8. Notifications, Preferences, Tokens & Audit Logs
DROP POLICY IF EXISTS "notifications_owner_access" ON public.notifications;
CREATE POLICY "notifications_owner_access" ON public.notifications FOR ALL TO authenticated
  USING (
    recipient_id = auth.uid()
    OR sender_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
  )
  WITH CHECK (
    recipient_id = auth.uid()
    OR sender_id = auth.uid()
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "notif_prefs_owner" ON public.user_notification_preferences;
CREATE POLICY "notif_prefs_owner" ON public.user_notification_preferences FOR ALL TO authenticated
  USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "fcm_tokens_owner" ON public.fcm_device_tokens;
CREATE POLICY "fcm_tokens_owner" ON public.fcm_device_tokens FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.get_auth_user_role() IN ('hod', 'admin'))
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "audit_logs_read" ON public.audit_logs;
CREATE POLICY "audit_logs_read" ON public.audit_logs FOR SELECT TO authenticated
  USING (
    actor_id = auth.uid()::text
    OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
  );

DROP POLICY IF EXISTS "audit_logs_insert" ON public.audit_logs;
CREATE POLICY "audit_logs_insert" ON public.audit_logs FOR INSERT TO authenticated
  WITH CHECK (actor_id = auth.uid()::text OR actor_id IS NULL);

DROP POLICY IF EXISTS "export_logs_hod" ON public.report_export_logs;
CREATE POLICY "export_logs_hod" ON public.report_export_logs FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin'));

DROP POLICY IF EXISTS "health_checks_read" ON public.system_health_checks;
CREATE POLICY "health_checks_read" ON public.system_health_checks FOR SELECT TO authenticated USING (true);

-- 9. Grant schema, table, sequence & function privileges (RLS enforces row isolation)
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT ON public.institutions, public.institution_id_aliases, public.departments TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated;
