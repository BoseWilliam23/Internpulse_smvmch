-- ==============================================================================
-- 010: HOD Notice Board for Students and Mentors
-- Enables HOD/Admin to publish announcements/notices targeted to All, Students,
-- or Mentors with priority levels, visible across Web and Flutter mobile apps.
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.notices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID NOT NULL DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid,
    department_code VARCHAR(50) NOT NULL DEFAULT 'ALLIED',
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    target_audience VARCHAR(20) NOT NULL DEFAULT 'all'
        CHECK (target_audience IN ('all', 'students', 'mentors')),
    priority VARCHAR(20) NOT NULL DEFAULT 'normal'
        CHECK (priority IN ('normal', 'important', 'urgent')),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_by_name VARCHAR(150) NOT NULL DEFAULT 'Head of Department',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_notices_active_created
    ON public.notices (is_active, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notices_dept_audience
    ON public.notices (department_code, target_audience, created_at DESC);

-- Supabase RLS for notices
ALTER TABLE public.notices ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "notices_select_inst" ON public.notices;
CREATE POLICY "notices_select_inst" ON public.notices FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "notices_hod_write" ON public.notices;
CREATE POLICY "notices_hod_write" ON public.notices FOR ALL TO authenticated
  USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
  WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));
