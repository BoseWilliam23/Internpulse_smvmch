-- ==============================================================================
-- INTERNPULSE (SMVMCH) — MIGRATION 017: AHS STUDENT POSTINGS & PROVISIONING
-- Preserves original Register No., Enrollment No., Posting Area & Posting Timing
-- without creating attendance records or starting sessions on import.
-- ==============================================================================

ALTER TABLE public.students
    ADD COLUMN IF NOT EXISTS enrollment_number VARCHAR(50),
    ADD COLUMN IF NOT EXISTS course_name VARCHAR(255),
    ADD COLUMN IF NOT EXISTS posting_area TEXT,
    ADD COLUMN IF NOT EXISTS posting_timing TEXT,
    ADD COLUMN IF NOT EXISTS temp_password_expires_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.student_postings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID NOT NULL DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid
        REFERENCES public.institutions(id) ON DELETE CASCADE,
    department_id UUID REFERENCES public.departments(id) ON DELETE SET NULL,
    department_code VARCHAR(50) NOT NULL,
    course_name VARCHAR(255) NOT NULL,
    student_profile_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
    serial_number VARCHAR(20),
    register_number VARCHAR(50) NOT NULL,
    enrollment_number VARCHAR(50),
    student_name VARCHAR(255) NOT NULL,
    posting_area TEXT,
    posting_timing TEXT,
    is_shared_department_posting BOOLEAN NOT NULL DEFAULT true,
    import_batch_id VARCHAR(120),
    source_row_number INTEGER,
    anomalies JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    UNIQUE (institution_id, register_number, source_row_number)
);

CREATE INDEX IF NOT EXISTS idx_student_postings_profile ON public.student_postings(student_profile_id);
CREATE INDEX IF NOT EXISTS idx_student_postings_reg ON public.student_postings(UPPER(register_number));
CREATE INDEX IF NOT EXISTS idx_student_postings_dept ON public.student_postings(department_code);

DROP TRIGGER IF EXISTS trigger_student_postings_updated_at ON public.student_postings;
CREATE TRIGGER trigger_student_postings_updated_at
    BEFORE UPDATE ON public.student_postings
    FOR EACH ROW
    EXECUTE FUNCTION public.set_current_timestamp_updated_at();

ALTER TABLE public.student_postings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "student_postings_select_scoped" ON public.student_postings;
CREATE POLICY "student_postings_select_scoped" ON public.student_postings
    FOR SELECT TO authenticated
    USING (
        student_profile_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'mentor', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS "student_postings_hod_write" ON public.student_postings;
CREATE POLICY "student_postings_hod_write" ON public.student_postings
    FOR ALL TO authenticated
    USING (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'))
    WITH CHECK (public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin'));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.student_postings TO authenticated;
