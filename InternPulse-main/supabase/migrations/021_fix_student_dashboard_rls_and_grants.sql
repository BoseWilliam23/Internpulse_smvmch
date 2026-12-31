-- ==============================================================================
-- INTERNPULSE (SMVMCH) — MIGRATION 021: FIX STUDENT DASHBOARD RLS & GRANTS
-- Resolves "Access denied by institutional security policy." on student mobile
-- dashboard load by ensuring schema/table/function GRANTs and clean student
-- SELECT RLS policies on all dashboard tables.
-- ==============================================================================

-- 1. Ensure schema, table, sequence, and function privileges for authenticated users
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated;

ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO authenticated;

-- 2. Ensure get_auth_user_role() runs as SECURITY DEFINER to prevent recursive RLS checks
CREATE OR REPLACE FUNCTION public.get_auth_user_role()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT LOWER(COALESCE(role, 'student'))
    FROM public.profiles
    WHERE id = auth.uid()
    LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_auth_user_role() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_auth_user_role() TO authenticated, anon;

-- 3. Ensure authenticated students can read their own dashboard records + SMVMCH locations
DROP POLICY IF EXISTS "locations_select_auth" ON public.internship_locations;
CREATE POLICY "locations_select_auth" ON public.internship_locations
    FOR SELECT TO authenticated
    USING (true);

DROP POLICY IF EXISTS "assignments_select" ON public.internship_assignments;
CREATE POLICY "assignments_select" ON public.internship_assignments
    FOR SELECT TO authenticated
    USING (
        student_id = auth.uid()
        OR mentor_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS "attendance_select" ON public.attendance_sessions;
CREATE POLICY "attendance_select" ON public.attendance_sessions
    FOR SELECT TO authenticated
    USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS "verifications_select" ON public.location_verifications;
CREATE POLICY "verifications_select" ON public.location_verifications
    FOR SELECT TO authenticated
    USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS "schedules_select" ON public.verification_schedules;
CREATE POLICY "schedules_select" ON public.verification_schedules
    FOR SELECT TO authenticated
    USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS "notifications_owner_access" ON public.notifications;
CREATE POLICY "notifications_owner_access" ON public.notifications
    FOR ALL TO authenticated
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

DROP POLICY IF EXISTS "students_select_inst" ON public.students;
CREATE POLICY "students_select_inst" ON public.students
    FOR SELECT TO authenticated
    USING (
        profile_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
    );
