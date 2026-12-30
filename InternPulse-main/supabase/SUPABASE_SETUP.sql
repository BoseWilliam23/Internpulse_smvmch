-- >>> FILE: 001_supabase_smvmch_schema.sql
-- ==============================================================================
-- INTERNPULSE (SMVMCH MEDICAL COLLEGE EDITION) Ã¢â‚¬â€ SUPABASE POSTGRES SCHEMA
-- Sri Manakula Vinayagar Medical College & Hospital (SMVMCH)
-- Consolidated, Idempotent Schema + Triggers + PL/pgSQL RPCs (Zero Dummy Data)
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "postgis";

-- 1. UTILITY FUNCTIONS (Native Supabase auth.users / auth.uid() used)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.set_current_timestamp_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = timezone('utc'::text, now());
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ==============================================================================
-- 3. INSTITUTIONS & ALIASES (Canonical SMVMCH Anchor)
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.institutions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code VARCHAR(50) NOT NULL UNIQUE,
    name VARCHAR(255) NOT NULL,
    short_name VARCHAR(100),
    address TEXT,
    city VARCHAR(100) DEFAULT 'Madagadipet, Puducherry',
    state VARCHAR(100) DEFAULT 'Puducherry',
    country VARCHAR(100) DEFAULT 'India',
    postal_code VARCHAR(20) DEFAULT '605107',
    contact_email VARCHAR(255),
    contact_phone VARCHAR(50),
    website VARCHAR(255),
    status VARCHAR(20) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended', 'inactive')),
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.institution_id_aliases (
    alias TEXT PRIMARY KEY,
    canonical_institution_id UUID NOT NULL REFERENCES public.institutions(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

INSERT INTO public.institutions (
    id, code, name, short_name, address, city, state, country, postal_code, website, status
) VALUES (
    'a0000000-0000-0000-0000-000000000001'::uuid,
    'SMVMCH',
    'Sri Manakula Vinayagar Medical College & Hospital',
    'SMVMCH',
    'Kalitheerthalkuppam, Madagadipet, Puducherry - 605 107',
    'Madagadipet, Puducherry',
    'Puducherry',
    'India',
    '605107',
    'https://smvmch.ac.in',
    'active'
) ON CONFLICT (id) DO UPDATE SET
    code = 'SMVMCH',
    name = 'Sri Manakula Vinayagar Medical College & Hospital',
    short_name = 'SMVMCH',
    address = 'Kalitheerthalkuppam, Madagadipet, Puducherry - 605 107',
    website = 'https://smvmch.ac.in',
    status = 'active',
    updated_at = timezone('utc'::text, now());

INSERT INTO public.institution_id_aliases (alias, canonical_institution_id) VALUES
    ('a0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001'::uuid),
    ('a0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001'::uuid),
    ('inst-smvec-001', 'a0000000-0000-0000-0000-000000000001'::uuid),
    ('inst-smvmch-001', 'a0000000-0000-0000-0000-000000000001'::uuid),
    ('SMVMCH', 'a0000000-0000-0000-0000-000000000001'::uuid),
    ('SMVEC', 'a0000000-0000-0000-0000-000000000001'::uuid)
ON CONFLICT (alias) DO NOTHING;

CREATE OR REPLACE FUNCTION public.resolve_canonical_institution_id(p_raw TEXT)
RETURNS UUID
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(
        (SELECT canonical_institution_id FROM public.institution_id_aliases WHERE alias = TRIM(COALESCE(p_raw, '')) LIMIT 1),
        CASE WHEN TRIM(COALESCE(p_raw, '')) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             THEN TRIM(p_raw)::UUID
             ELSE 'a0000000-0000-0000-0000-000000000001'::uuid
        END
    );
$$;

-- ==============================================================================
-- 4. PROFILES (Authoritative User Identity & 3-Role Model)
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    role VARCHAR(30) NOT NULL CHECK (role IN ('hod', 'mentor', 'student', 'admin', 'super_admin', 'platform_super_admin')),
    full_name VARCHAR(255) NOT NULL,
    email VARCHAR(255) NOT NULL UNIQUE,
    phone VARCHAR(50),
    institution_id UUID NOT NULL DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id),
    department_id UUID,
    department_code VARCHAR(50) NOT NULL DEFAULT 'GENERAL',
    student_id VARCHAR(50),
    mentor_id VARCHAR(50),
    account_status VARCHAR(30) NOT NULL DEFAULT 'active',
    is_active BOOLEAN NOT NULL DEFAULT true,
    must_change_password BOOLEAN NOT NULL DEFAULT false,
    avatar_url TEXT,
    address TEXT,
    designation VARCHAR(150),
    bio TEXT,
    privacy_settings JSONB NOT NULL DEFAULT '{"showEmailToPeers":false,"showPhoneToPeers":false,"showPhotoToPeers":true}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_profiles_role ON public.profiles(role);
CREATE INDEX IF NOT EXISTS idx_profiles_dept ON public.profiles(department_code);
CREATE INDEX IF NOT EXISTS idx_profiles_inst ON public.profiles(institution_id);
CREATE INDEX IF NOT EXISTS idx_profiles_student_id ON public.profiles(student_id);
CREATE INDEX IF NOT EXISTS idx_profiles_mentor_id ON public.profiles(mentor_id);

DROP TRIGGER IF EXISTS trigger_profiles_updated_at ON public.profiles;
CREATE TRIGGER trigger_profiles_updated_at
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.set_current_timestamp_updated_at();

CREATE OR REPLACE FUNCTION public.get_auth_user_role()
RETURNS TEXT
LANGUAGE sql
STABLE SECURITY DEFINER SET search_path = public
AS $
    SELECT COALESCE(
        (SELECT role FROM public.profiles WHERE id = auth.uid() LIMIT 1),
        auth.role(),
        'anon'
    );
$$;

CREATE OR REPLACE FUNCTION public.get_auth_user_institution_id()
RETURNS UUID
LANGUAGE sql
STABLE SECURITY DEFINER SET search_path = public
AS $
    SELECT COALESCE(
        (SELECT public.resolve_canonical_institution_id(institution_id::TEXT) FROM public.profiles WHERE id = auth.uid() LIMIT 1),
        'a0000000-0000-0000-0000-000000000001'::uuid
    );
$$;

CREATE OR REPLACE FUNCTION public.get_auth_user_department_code()
RETURNS TEXT
LANGUAGE sql
STABLE SECURITY DEFINER SET search_path = public
AS $
    SELECT COALESCE((SELECT department_code FROM public.profiles WHERE id = auth.uid() LIMIT 1), '');
$$;

-- ==============================================================================
-- 5. DYNAMIC DEPARTMENTS (HOD-Managed, Zero Hardcoded Engineering Departments)
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.departments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID NOT NULL DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id) ON DELETE RESTRICT,
    code VARCHAR(50) NOT NULL,
    name VARCHAR(255) NOT NULL,
    description TEXT,
    hod_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    contact_email VARCHAR(255),
    status VARCHAR(20) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    CONSTRAINT uq_dept_institution_code UNIQUE (institution_id, code)
);

CREATE INDEX IF NOT EXISTS idx_departments_inst ON public.departments(institution_id);
CREATE INDEX IF NOT EXISTS idx_departments_code ON public.departments(code);
CREATE INDEX IF NOT EXISTS idx_departments_status ON public.departments(status);

-- ==============================================================================
-- 6. MENTORS & STUDENTS DOMAIN ENTITIES
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.mentors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_id UUID UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    institution_id UUID NOT NULL DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id) ON DELETE RESTRICT,
    department_id UUID REFERENCES public.departments(id) ON DELETE SET NULL,
    department_code VARCHAR(50),
    mentor_id VARCHAR(50) UNIQUE,
    employee_id VARCHAR(50) UNIQUE,
    name VARCHAR(255),
    email VARCHAR(255),
    phone VARCHAR(50),
    designation VARCHAR(100) NOT NULL DEFAULT 'Faculty Mentor',
    academic_years JSONB DEFAULT '[]'::jsonb,
    max_capacity INTEGER NOT NULL DEFAULT 25 CHECK (max_capacity >= 0),
    current_mentee_count INTEGER NOT NULL DEFAULT 0 CHECK (current_mentee_count >= 0),
    status VARCHAR(20) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'on_leave', 'inactive')),
    office_location VARCHAR(150),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.students (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_id UUID UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    institution_id UUID NOT NULL DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id) ON DELETE RESTRICT,
    department_id UUID REFERENCES public.departments(id) ON DELETE SET NULL,
    department_code VARCHAR(50),
    student_id VARCHAR(50) UNIQUE,
    register_number VARCHAR(50) UNIQUE,
    name VARCHAR(255),
    email VARCHAR(255),
    phone VARCHAR(50),
    academic_year VARCHAR(50) NOT NULL DEFAULT 'CRRI / Intern',
    current_semester INTEGER,
    batch_year VARCHAR(20),
    company VARCHAR(255),
    mentor_id TEXT,
    location_id TEXT,
    internship_start_date DATE,
    internship_end_date DATE,
    attendance_rate NUMERIC(5,2) DEFAULT 0.0,
    geofence_compliance NUMERIC(5,2) DEFAULT 0.0,
    risk_level VARCHAR(20) DEFAULT 'low',
    status VARCHAR(30) NOT NULL DEFAULT 'active',
    account_status VARCHAR(30) NOT NULL DEFAULT 'active',
    cgpa NUMERIC(4,2),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_students_dept_code ON public.students(department_code);
CREATE INDEX IF NOT EXISTS idx_students_mentor_id ON public.students(mentor_id);
CREATE INDEX IF NOT EXISTS idx_students_inst ON public.students(institution_id);

-- ==============================================================================
-- 7. INTERNSHIP LOCATIONS & PERMANENT LOCKED SMVMCH GEOFENCE
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.internship_locations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id) ON DELETE RESTRICT,
    location_name VARCHAR(255),
    company_name VARCHAR(255) NOT NULL,
    address TEXT NOT NULL,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    geofence_radius_meters DOUBLE PRECISION NOT NULL DEFAULT 150.0,
    internship_start_date DATE,
    internship_end_date DATE,
    monitoring_start_time TIME DEFAULT '08:00:00',
    monitoring_end_time TIME DEFAULT '18:00:00',
    department_code VARCHAR(50) DEFAULT 'ALL',
    status VARCHAR(30) NOT NULL DEFAULT 'active',
    is_active BOOLEAN NOT NULL DEFAULT true,
    is_locked BOOLEAN NOT NULL DEFAULT false,
    is_permanent_institutional BOOLEAN NOT NULL DEFAULT false,
    maps_url TEXT,
    locked_by TEXT,
    locked_at TIMESTAMPTZ,
    approved_by TEXT,
    approved_at TIMESTAMPTZ,
    contact_person_name VARCHAR(150),
    contact_person_phone VARCHAR(50),
    contact_person_email VARCHAR(255),
    created_by TEXT,
    updated_by TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.location_departments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    location_id UUID NOT NULL REFERENCES public.internship_locations(id) ON DELETE CASCADE,
    department_id UUID NOT NULL REFERENCES public.departments(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    CONSTRAINT uq_loc_dept UNIQUE (location_id, department_id)
);

CREATE TABLE IF NOT EXISTS public.location_change_history (
    id TEXT PRIMARY KEY DEFAULT gen_random_uuid()::TEXT,
    location_id UUID NOT NULL REFERENCES public.internship_locations(id) ON DELETE CASCADE,
    institution_id UUID,
    changed_by TEXT,
    change_type VARCHAR(50) NOT NULL,
    previous_state JSONB,
    new_state JSONB,
    remarks TEXT,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_permanent_geofence_radius') THEN
    ALTER TABLE public.internship_locations
    ADD CONSTRAINT chk_permanent_geofence_radius
    CHECK (NOT is_permanent_institutional OR (geofence_radius_meters >= 50.0 AND geofence_radius_meters <= 1000.0));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_smvmch_canonical_coordinates') THEN
    ALTER TABLE public.internship_locations
    ADD CONSTRAINT chk_smvmch_canonical_coordinates
    CHECK (
      NOT is_permanent_institutional OR (
        ABS(latitude - 11.9213856) < 0.0000001 AND
        ABS(longitude - 79.6282350) < 0.0000001
      )
    );
  END IF;
END $$;

INSERT INTO public.internship_locations (
    id, institution_id, location_name, company_name, address,
    latitude, longitude, geofence_radius_meters,
    internship_start_date, internship_end_date,
    monitoring_start_time, monitoring_end_time,
    department_code, status, is_active, is_locked, is_permanent_institutional,
    maps_url, locked_by, locked_at, approved_by, approved_at
) VALUES (
    'c0000000-0000-0000-0000-000000000099'::uuid,
    'a0000000-0000-0000-0000-000000000001'::uuid,
    'Sri Manakula Vinayagar Medical College and Hospital (SMVMCH)',
    'Sri Manakula Vinayagar Medical College and Hospital',
    'Kalitheerthalkuppam, Madagadipet, Puducherry - 605 107',
    11.9213856,
    79.6282350,
    150.0,
    '2026-01-01',
    '2026-12-31',
    '08:00:00',
    '18:00:00',
    'ALL',
    'active',
    true,
    true,
    true,
    'https://maps.app.goo.gl/mscJ9XW8PCtCVoFj7',
    'Institutional Governance Authority (SMVMCH)',
    timezone('utc'::text, now()),
    'SMVMCH Governing Council & Dean',
    timezone('utc'::text, now())
) ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.fn_protect_permanent_geofence_deletion()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.is_permanent_institutional = TRUE OR OLD.id = 'c0000000-0000-0000-0000-000000000099'::uuid THEN
        RAISE EXCEPTION 'CANNOT_DELETE_PERMANENT_GEOFENCE: Permanent institutional geofence for SMVMCH cannot be deleted.';
    END IF;
    RETURN OLD;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_protect_permanent_geofence_deletion ON public.internship_locations;
CREATE TRIGGER trg_protect_permanent_geofence_deletion
    BEFORE DELETE ON public.internship_locations
    FOR EACH ROW EXECUTE FUNCTION public.fn_protect_permanent_geofence_deletion();

CREATE OR REPLACE FUNCTION public.fn_protect_permanent_geofence_update()
RETURNS TRIGGER AS $$
DECLARE
    v_caller_uid UUID;
    v_caller_role TEXT;
    v_reason TEXT;
BEGIN
    IF OLD.is_permanent_institutional = TRUE OR OLD.id = 'c0000000-0000-0000-0000-000000000099'::uuid THEN
        IF ABS(NEW.latitude - 11.9213856) > 0.0000001 OR
           ABS(NEW.longitude - 79.6282350) > 0.0000001 OR
           NEW.id IS DISTINCT FROM OLD.id OR
           NEW.institution_id IS DISTINCT FROM OLD.institution_id OR
           NEW.is_permanent_institutional IS DISTINCT FROM TRUE OR
           NEW.is_locked IS DISTINCT FROM TRUE OR
           NEW.status IS DISTINCT FROM 'active' OR
           NEW.is_active IS DISTINCT FROM TRUE THEN
            RAISE EXCEPTION 'CANNOT_MODIFY_PERMANENT_COORDINATES: Canonical coordinates and identity of SMVMCH permanent geofence are immutable.';
        END IF;

        IF NEW.geofence_radius_meters IS DISTINCT FROM OLD.geofence_radius_meters THEN
            IF NEW.geofence_radius_meters IS NULL OR NEW.geofence_radius_meters < 50.0 OR NEW.geofence_radius_meters > 1000.0 THEN
                RAISE EXCEPTION 'INVALID_GEOFENCE_RADIUS: Radius must be between 50m and 1000m.';
            END IF;

            v_caller_uid := auth.uid();
            IF v_caller_uid IS NOT NULL THEN
                SELECT role INTO v_caller_role FROM public.profiles WHERE id = v_caller_uid;
                IF v_caller_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
                    RAISE EXCEPTION 'FORBIDDEN_RADIUS_UPDATE: Only authorized SMVMCH HOD administrators can update geofence radius.';
                END IF;
            END IF;

            v_reason := NULLIF(TRIM(COALESCE(current_setting('app.geofence_change_reason', true), '')), '');
            IF v_reason IS NULL OR LENGTH(v_reason) < 5 THEN
                RAISE EXCEPTION 'CHANGE_REASON_REQUIRED: Radius changes require a justification (minimum 5 characters).';
            END IF;

            INSERT INTO public.location_change_history (
                id, location_id, institution_id, changed_by, change_type, previous_state, new_state, remarks, created_at
            ) VALUES (
                'lch-db-' || gen_random_uuid()::TEXT,
                OLD.id,
                OLD.institution_id,
                COALESCE(v_caller_uid::TEXT, NEW.updated_by, 'SYSTEM_SQL'),
                'geofence_updated',
                jsonb_build_object('geofenceRadiusMeters', OLD.geofence_radius_meters, 'latitude', OLD.latitude, 'longitude', OLD.longitude),
                jsonb_build_object('geofenceRadiusMeters', NEW.geofence_radius_meters, 'latitude', 11.9213856, 'longitude', 79.6282350),
                'Geofence radius updated from ' || OLD.geofence_radius_meters || 'm to ' || NEW.geofence_radius_meters || 'm: ' || v_reason,
                NOW()
            );
        END IF;

        NEW.latitude := 11.9213856;
        NEW.longitude := 79.6282350;
        NEW.is_locked := TRUE;
        NEW.is_permanent_institutional := TRUE;
        NEW.status := 'active';
        NEW.is_active := TRUE;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_protect_permanent_geofence_update ON public.internship_locations;
CREATE TRIGGER trg_protect_permanent_geofence_update
    BEFORE UPDATE ON public.internship_locations
    FOR EACH ROW EXECUTE FUNCTION public.fn_protect_permanent_geofence_update();

CREATE OR REPLACE FUNCTION public.fn_protect_location_change_history_immutable()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'IMMUTABLE_AUDIT_HISTORY: Location change history records cannot be modified or deleted.';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_protect_location_change_history_immutable ON public.location_change_history;
CREATE TRIGGER trg_protect_location_change_history_immutable
    BEFORE UPDATE OR DELETE ON public.location_change_history
    FOR EACH ROW EXECUTE FUNCTION public.fn_protect_location_change_history_immutable();

-- ==============================================================================
-- 8. INTERNSHIPS, ASSIGNMENTS, ATTENDANCE, VERIFICATIONS, NOTIFICATIONS, AUDIT
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.internship_batches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id),
    department_id UUID REFERENCES public.departments(id),
    name VARCHAR(150) NOT NULL,
    academic_year VARCHAR(50),
    start_date DATE,
    end_date DATE,
    status VARCHAR(20) DEFAULT 'active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.internship_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid REFERENCES public.institutions(id),
    department_id UUID REFERENCES public.departments(id),
    batch_id UUID REFERENCES public.internship_batches(id) ON DELETE SET NULL,
    batch_name VARCHAR(100),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    mentor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    location_id UUID REFERENCES public.internship_locations(id) ON DELETE SET NULL,
    role_title VARCHAR(150) NOT NULL DEFAULT 'Medical Intern',
    start_date DATE NOT NULL DEFAULT CURRENT_DATE,
    end_date DATE NOT NULL DEFAULT (CURRENT_DATE + INTERVAL '90 days')::date,
    status VARCHAR(20) NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed', 'terminated')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.student_daily_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    log_date DATE NOT NULL DEFAULT CURRENT_DATE,
    hours_worked DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    work_summary TEXT NOT NULL,
    blockers_faced TEXT,
    review_status VARCHAR(20) NOT NULL DEFAULT 'pending' CHECK (review_status IN ('pending', 'approved', 'needs_revision')),
    mentor_feedback TEXT,
    reviewed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.attendance_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid,
    assignment_id UUID REFERENCES public.internship_assignments(id) ON DELETE SET NULL,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    student_name VARCHAR(255),
    department_code VARCHAR(50) DEFAULT 'ALL',
    session_date DATE NOT NULL DEFAULT CURRENT_DATE,
    check_in_at TIMESTAMPTZ,
    check_out_at TIMESTAMPTZ,
    scheduled_start_time TIME DEFAULT '08:00:00',
    scheduled_end_time TIME DEFAULT '18:00:00',
    check_in_location_id UUID REFERENCES public.internship_locations(id) ON DELETE SET NULL,
    check_out_location_id UUID REFERENCES public.internship_locations(id) ON DELETE SET NULL,
    location_name VARCHAR(255),
    total_hours NUMERIC(5,2) DEFAULT 0.0,
    required_hours NUMERIC(5,2) DEFAULT 8.0,
    status VARCHAR(30) NOT NULL DEFAULT 'present',
    is_verified BOOLEAN NOT NULL DEFAULT false,
    geofence_status VARCHAR(30) DEFAULT 'pending',
    check_in_distance_meters DOUBLE PRECISION,
    check_out_distance_meters DOUBLE PRECISION,
    compliance_rate NUMERIC(5,2) DEFAULT 100.0,
    offline_queued BOOLEAN DEFAULT false,
    client_timestamp TIMESTAMPTZ,
    notes TEXT,
    exception_reason TEXT,
    mentor_reviewed_at TIMESTAMPTZ,
    mentor_reviewed_by UUID,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    CONSTRAINT uq_student_session_date UNIQUE (student_id, session_date)
);

CREATE TABLE IF NOT EXISTS public.location_verifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID REFERENCES public.attendance_sessions(id) ON DELETE SET NULL,
    assignment_id UUID REFERENCES public.internship_assignments(id) ON DELETE SET NULL,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    location_id UUID REFERENCES public.internship_locations(id) ON DELETE SET NULL,
    event_type VARCHAR(30) NOT NULL DEFAULT 'random_ping',
    requested_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    responded_at TIMESTAMPTZ,
    captured_latitude DOUBLE PRECISION,
    captured_longitude DOUBLE PRECISION,
    captured_location geography(Point, 4326),
    accuracy_meters DOUBLE PRECISION,
    distance_to_center_meters DOUBLE PRECISION,
    is_within_geofence BOOLEAN,
    is_mock_location BOOLEAN NOT NULL DEFAULT false,
    status VARCHAR(30) NOT NULL DEFAULT 'pending',
    device_metadata JSONB DEFAULT '{}'::jsonb,
    remarks TEXT,
    verified_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.verification_schedules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    assignment_id UUID REFERENCES public.internship_assignments(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    target_date DATE NOT NULL DEFAULT CURRENT_DATE,
    check_index INT,
    window_start TIMESTAMPTZ NOT NULL,
    window_end TIMESTAMPTZ NOT NULL,
    status VARCHAR(30) NOT NULL DEFAULT 'SCHEDULED',
    result_state TEXT,
    distance_meters DOUBLE PRECISION,
    completed_at TIMESTAMPTZ,
    failure_reason TEXT,
    verification_id UUID REFERENCES public.location_verifications(id) ON DELETE SET NULL,
    dispatched_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_verification_schedules_student_date_check
    ON public.verification_schedules(student_id, target_date, check_index)
    WHERE check_index IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID REFERENCES public.institutions(id) ON DELETE CASCADE,
    recipient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    sender_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    title VARCHAR(255) NOT NULL,
    message TEXT NOT NULL,
    notification_type VARCHAR(50) NOT NULL DEFAULT 'system_announcement',
    category VARCHAR(50) DEFAULT 'system',
    action_url VARCHAR(255),
    payload JSONB DEFAULT '{}'::jsonb,
    is_read BOOLEAN NOT NULL DEFAULT false,
    read_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.user_notification_preferences (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    attendance_reminders BOOLEAN NOT NULL DEFAULT true,
    verification_updates BOOLEAN NOT NULL DEFAULT true,
    geofence_alerts BOOLEAN NOT NULL DEFAULT true,
    institutional_announcements BOOLEAN NOT NULL DEFAULT true,
    security_alerts BOOLEAN NOT NULL DEFAULT true,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.fcm_device_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    device_id VARCHAR(255) NOT NULL,
    token TEXT NOT NULL,
    platform VARCHAR(20) NOT NULL,
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    CONSTRAINT uq_user_device UNIQUE (user_id, device_id)
);

CREATE TABLE IF NOT EXISTS public.audit_logs (
    id TEXT PRIMARY KEY DEFAULT gen_random_uuid()::TEXT,
    institution_id UUID,
    actor_id TEXT,
    actor_role TEXT,
    action VARCHAR(100) NOT NULL,
    entity_type VARCHAR(100),
    entity_id VARCHAR(150),
    resource_type VARCHAR(100),
    resource_id VARCHAR(150),
    old_values JSONB,
    new_values JSONB,
    details JSONB,
    status VARCHAR(30) DEFAULT 'SUCCESS',
    ip_address TEXT,
    user_agent TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.platform_audit_logs (
    id TEXT PRIMARY KEY DEFAULT gen_random_uuid()::TEXT,
    actor_id TEXT,
    action VARCHAR(100) NOT NULL,
    details JSONB DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.report_export_logs (
    id TEXT PRIMARY KEY DEFAULT gen_random_uuid()::TEXT,
    institution_id UUID,
    exported_by TEXT,
    report_type VARCHAR(100),
    format VARCHAR(20),
    record_count INT DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.institution_registration_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_name VARCHAR(255) NOT NULL,
    institution_code VARCHAR(50) NOT NULL,
    contact_email VARCHAR(255) NOT NULL,
    status VARCHAR(30) DEFAULT 'pending',
    payload JSONB DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.institution_lifecycle_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID,
    action VARCHAR(100) NOT NULL,
    details JSONB DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.system_health_checks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    status VARCHAR(30) NOT NULL,
    details JSONB DEFAULT '{}'::jsonb,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- ==============================================================================
-- 9. AUTHORITATIVE PL/pgSQL RPC FUNCTIONS
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.get_public_registration_departments(
    p_institution_id UUID DEFAULT 'a0000000-0000-0000-0000-000000000001'::uuid
)
RETURNS TABLE (id UUID, code VARCHAR, name VARCHAR)
LANGUAGE sql
STABLE
AS $$
    SELECT d.id, d.code, d.name
    FROM public.departments d
    WHERE d.status = 'active'
      AND public.resolve_canonical_institution_id(d.institution_id::TEXT) = public.resolve_canonical_institution_id(p_institution_id::TEXT)
    ORDER BY d.code ASC;
$$;

CREATE OR REPLACE FUNCTION public.complete_initial_password_change()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
    v_uid UUID := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;
    UPDATE public.profiles SET must_change_password = false, updated_at = NOW() WHERE id = v_uid;
    UPDATE auth.users
    SET raw_app_meta_data = raw_app_meta_data || '{"must_change_password": false}'::jsonb,
        raw_user_meta_data = raw_user_meta_data || '{"must_change_password": false}'::jsonb,
        updated_at = NOW()
    WHERE id = v_uid;
    RETURN jsonb_build_object('success', true, 'user_id', v_uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_canonical_geofence()
RETURNS JSONB AS $$
DECLARE
    v_loc RECORD;
BEGIN
    SELECT id, institution_id, location_name, address, latitude, longitude,
           geofence_radius_meters, maps_url, monitoring_start_time, monitoring_end_time,
           is_permanent_institutional, is_locked, status, updated_at
    INTO v_loc
    FROM public.internship_locations
    WHERE id = 'c0000000-0000-0000-0000-000000000099'::uuid OR is_permanent_institutional = TRUE
    ORDER BY is_permanent_institutional DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'id', 'c0000000-0000-0000-0000-000000000099',
            'institution_id', 'a0000000-0000-0000-0000-000000000001',
            'location_name', 'Sri Manakula Vinayagar Medical College and Hospital (SMVMCH)',
            'latitude', 11.9213856,
            'longitude', 79.6282350,
            'geofence_radius_meters', 150,
            'maps_url', 'https://maps.app.goo.gl/mscJ9XW8PCtCVoFj7',
            'is_permanent_institutional', true,
            'is_locked', true
        );
    END IF;

    RETURN jsonb_build_object(
        'id', v_loc.id,
        'institution_id', v_loc.institution_id,
        'location_name', v_loc.location_name,
        'address', v_loc.address,
        'latitude', 11.9213856,
        'longitude', 79.6282350,
        'geofence_radius_meters', v_loc.geofence_radius_meters,
        'maps_url', COALESCE(v_loc.maps_url, 'https://maps.app.goo.gl/mscJ9XW8PCtCVoFj7'),
        'monitoring_start_time', v_loc.monitoring_start_time,
        'monitoring_end_time', v_loc.monitoring_end_time,
        'is_permanent_institutional', true,
        'is_locked', true,
        'status', v_loc.status,
        'updated_at', v_loc.updated_at
    );
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION public.generate_daily_verification_schedule(
    p_student_id UUID,
    p_assignment_id UUID DEFAULT NULL,
    p_target_date DATE DEFAULT CURRENT_DATE,
    p_start_time TIME DEFAULT '09:00:00',
    p_end_time TIME DEFAULT '17:00:00'
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_existing_count INT;
    v_total_minutes INT;
    v_stratum_minutes INT;
    v_window_duration INT := 15;
    v_offset INT;
    v_start_ts TIMESTAMPTZ;
    v_end_ts TIMESTAMPTZ;
    v_i INT;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    IF v_caller <> p_student_id AND v_caller_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin', 'mentor') THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot generate verification schedule for another user.';
    END IF;

    SELECT COUNT(*) INTO v_existing_count
    FROM public.verification_schedules
    WHERE student_id = p_student_id AND target_date = p_target_date AND check_index BETWEEN 1 AND 5;

    IF v_existing_count = 5 THEN
        RETURN jsonb_build_object('generated', false, 'existing', true, 'count', 5, 'target_date', p_target_date);
    END IF;

    DELETE FROM public.verification_schedules WHERE student_id = p_student_id AND target_date = p_target_date;

    v_total_minutes := GREATEST(100, EXTRACT(EPOCH FROM (p_end_time - p_start_time))::INT / 60);
    v_stratum_minutes := v_total_minutes / 5;

    FOR v_i IN 1..5 LOOP
        v_offset := ((v_i - 1) * v_stratum_minutes) + floor(random() * GREATEST(1, v_stratum_minutes - v_window_duration))::INT;
        v_start_ts := ((p_target_date::TEXT || ' ' || p_start_time::TEXT)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata') + (v_offset || ' minutes')::INTERVAL;
        v_end_ts := v_start_ts + (v_window_duration || ' minutes')::INTERVAL;

        INSERT INTO public.verification_schedules (
            id, student_id, assignment_id, target_date, check_index, window_start, window_end, status
        ) VALUES (
            gen_random_uuid(), p_student_id, p_assignment_id, p_target_date, v_i, v_start_ts, v_end_ts, 'SCHEDULED'
        );
    END LOOP;

    RETURN jsonb_build_object('generated', true, 'existing', false, 'count', 5, 'target_date', p_target_date);
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION public.get_student_attendance_session_progress(
    p_student_id UUID,
    p_target_date DATE DEFAULT CURRENT_DATE
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_is_student BOOLEAN;
    v_checks JSONB;
    v_total INT := 0;
    v_inside INT := 0;
    v_outside INT := 0;
    v_tech_fail INT := 0;
    v_final_status TEXT := 'IN_PROGRESS';
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    v_is_student := (v_caller_role = 'student' OR (v_caller = p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin')));

    IF v_caller <> p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Unauthorized access to student verification progress.';
    END IF;

    SELECT
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', s.id,
                'check_index', s.check_index,
                'status', s.status,
                'result_state', s.result_state,
                'distance_meters', s.distance_meters,
                'completed_at', s.completed_at,
                'failure_reason', s.failure_reason,
                'window_start', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_start END,
                'window_end', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_end END
            )
            ORDER BY s.check_index ASC
        ), '[]'::jsonb),
        COUNT(*),
        COUNT(*) FILTER (WHERE s.result_state = 'WITHIN_GEOFENCE'),
        COUNT(*) FILTER (WHERE s.result_state = 'OUTSIDE_GEOFENCE'),
        COUNT(*) FILTER (WHERE s.result_state IN ('LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'TECHNICAL_FAILURE'))
    INTO v_checks, v_total, v_inside, v_outside, v_tech_fail
    FROM public.verification_schedules s
    WHERE s.student_id = p_student_id AND s.target_date = p_target_date AND s.check_index BETWEEN 1 AND 5;

    IF v_outside > 0 THEN
        v_final_status := 'ABSENT';
    ELSIF v_tech_fail > 0 THEN
        v_final_status := 'PENDING_REVIEW';
    ELSIF v_total = 5 AND v_inside = 5 THEN
        v_final_status := 'PRESENT';
    ELSE
        v_final_status := 'IN_PROGRESS';
    END IF;

    RETURN jsonb_build_object(
        'student_id', p_student_id,
        'target_date', p_target_date,
        'total_checks', v_total,
        'completed_checks', v_inside + v_outside + v_tech_fail,
        'inside_count', v_inside,
        'outside_count', v_outside,
        'technical_failure_count', v_tech_fail,
        'attendance_status', v_final_status,
        'checks', v_checks
    );
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION public.submit_geofence_check_result(
    p_schedule_id UUID,
    p_captured_latitude DOUBLE PRECISION,
    p_captured_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION,
    p_timestamp TIMESTAMPTZ DEFAULT timezone('utc'::text, now()),
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_failure_reason TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_sched RECORD;
    v_distance_meters DOUBLE PRECISION := NULL;
    v_radius_meters DOUBLE PRECISION := 150.0;
    v_result_state TEXT;
    v_message TEXT;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    SELECT * INTO v_sched FROM public.verification_schedules WHERE id = p_schedule_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_FOUND: Verification check schedule not found.';
    END IF;
    IF v_sched.student_id <> v_caller THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot submit verification check for another student.';
    END IF;

    IF v_sched.result_state IS NOT NULL AND v_sched.completed_at IS NOT NULL THEN
        RETURN jsonb_build_object(
            'id', v_sched.id, 'check_index', v_sched.check_index, 'result_state', v_sched.result_state,
            'distance_meters', v_sched.distance_meters, 'idempotent_replay', true,
            'message', 'Check already finalized; duplicate submission ignored.'
        );
    END IF;

    IF p_timestamp > (v_now + INTERVAL '60 seconds') THEN
        v_result_state := 'LOCATION_UNAVAILABLE';
        v_message := 'Future-dated GPS timestamp rejected.';
    ELSIF p_timestamp < (v_now - INTERVAL '10 minutes') THEN
        v_result_state := 'LOCATION_UNAVAILABLE';
        v_message := 'Stale GPS timestamp rejected (exceeded freshness window).';
    ELSIF p_is_mock_location THEN
        v_result_state := 'LOCATION_UNAVAILABLE';
        v_message := 'Mock location provider detected. Physical GPS required.';
    ELSIF NOT p_permission_granted THEN
        v_result_state := 'PERMISSION_DENIED';
        v_message := COALESCE(p_failure_reason, 'Location permission not granted.');
    ELSIF NOT p_gps_available OR p_captured_latitude IS NULL OR p_captured_longitude IS NULL THEN
        v_result_state := 'LOCATION_UNAVAILABLE';
        v_message := COALESCE(p_failure_reason, 'GPS location unavailable.');
    ELSE
        SELECT geofence_radius_meters INTO v_radius_meters
        FROM public.internship_locations
        WHERE id = 'c0000000-0000-0000-0000-000000000099'::uuid OR is_permanent_institutional = TRUE
        ORDER BY is_permanent_institutional DESC LIMIT 1;
        v_radius_meters := COALESCE(v_radius_meters, 150.0);

        v_dlat := radians(p_captured_latitude - 11.9213856);
        v_dlon := radians(p_captured_longitude - 79.6282350);
        v_a := sin(v_dlat / 2)^2 + cos(radians(11.9213856)) * cos(radians(p_captured_latitude)) * sin(v_dlon / 2)^2;
        v_distance_meters := 6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a));

        IF v_distance_meters <= v_radius_meters THEN
            v_result_state := 'WITHIN_GEOFENCE';
            v_message := 'You are inside the institutional attendance zone.';
        ELSE
            v_result_state := 'OUTSIDE_GEOFENCE';
            v_message := 'You are currently outside the institutional attendance zone.';
        END IF;
    END IF;

    UPDATE public.verification_schedules
    SET status = CASE WHEN v_result_state IN ('WITHIN_GEOFENCE', 'OUTSIDE_GEOFENCE') THEN 'VERIFIED' ELSE 'TECHNICAL_FAILURE' END,
        result_state = v_result_state,
        distance_meters = v_distance_meters,
        completed_at = v_now,
        failure_reason = CASE WHEN v_result_state IN ('WITHIN_GEOFENCE', 'OUTSIDE_GEOFENCE') THEN NULL ELSE v_message END,
        updated_at = v_now
    WHERE id = p_schedule_id;

    RETURN jsonb_build_object(
        'id', v_sched.id, 'check_index', v_sched.check_index, 'result_state', v_result_state,
        'distance_meters', v_distance_meters, 'geofence_radius_meters', v_radius_meters,
        'idempotent_replay', false, 'message', v_message
    );
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION public.review_attendance_exception(
    p_student_id UUID,
    p_target_date DATE,
    p_new_status TEXT,
    p_reason TEXT
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;
    v_caller_role := public.get_auth_user_role();
    IF v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Only authorized mentors or HODs can review attendance exceptions.';
    END IF;
    IF p_new_status NOT IN ('PRESENT', 'ABSENT', 'PENDING_REVIEW') THEN
        RAISE EXCEPTION 'INVALID_STATUS: Status must be PRESENT, ABSENT, or PENDING_REVIEW.';
    END IF;
    IF v_clean_reason IS NULL OR LENGTH(v_clean_reason) < 5 THEN
        RAISE EXCEPTION 'REASON_REQUIRED: Attendance review requires a documented reason (minimum 5 characters).';
    END IF;

    INSERT INTO public.audit_logs (
        actor_id, actor_role, action, resource_type, resource_id, entity_type, entity_id, details, new_values, status
    ) VALUES (
        v_caller::TEXT, v_caller_role, 'ATTENDANCE_EXCEPTION_REVIEW', 'AttendanceSession',
        p_student_id::TEXT || ':' || p_target_date::TEXT, 'AttendanceSession',
        p_student_id::TEXT || ':' || p_target_date::TEXT,
        jsonb_build_object('student_id', p_student_id, 'target_date', p_target_date, 'new_status', p_new_status, 'reason', v_clean_reason),
        jsonb_build_object('student_id', p_student_id, 'target_date', p_target_date, 'new_status', p_new_status, 'reason', v_clean_reason),
        'SUCCESS'
    );

    RETURN jsonb_build_object(
        'success', true, 'student_id', p_student_id, 'target_date', p_target_date,
        'new_status', p_new_status, 'reason', v_clean_reason, 'reviewed_by', v_caller
    );
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION public.update_smvmch_geofence_radius(
    p_new_radius DOUBLE PRECISION,
    p_reason TEXT
)
RETURNS public.internship_locations
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT;
    v_updated public.internship_locations;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required to update SMVMCH geofence radius.';
    END IF;
    SELECT role INTO v_role FROM public.profiles WHERE id = v_uid;
    IF v_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN_RADIUS_UPDATE: Only authorized SMVMCH HOD administrators can update geofence radius.';
    END IF;
    IF p_new_radius IS NULL OR p_new_radius < 50.0 OR p_new_radius > 1000.0 THEN
        RAISE EXCEPTION 'INVALID_GEOFENCE_RADIUS: Geofence radius must be between 50m and 1000m.';
    END IF;
    IF p_reason IS NULL OR LENGTH(TRIM(p_reason)) < 5 THEN
        RAISE EXCEPTION 'CHANGE_REASON_REQUIRED: Justification (minimum 5 characters) is required.';
    END IF;

    PERFORM set_config('app.geofence_change_reason', TRIM(p_reason), true);

    UPDATE public.internship_locations
    SET geofence_radius_meters = p_new_radius,
        updated_by = v_uid::TEXT,
        updated_at = NOW()
    WHERE id = 'c0000000-0000-0000-0000-000000000099'::uuid
    RETURNING * INTO v_updated;

    RETURN v_updated;
END;
$$;


-- ==============================================================================
-- SUPABASE AUTH PROFILE TRIGGER & IDENTIFIER LOGIN HELPER
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_meta JSONB := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
    v_role TEXT := LOWER(COALESCE(NULLIF(v_meta->>'role', ''), 'student'));
    v_inst UUID := public.resolve_canonical_institution_id(COALESCE(v_meta->>'institution_id', 'a0000000-0000-0000-0000-000000000001'));
    v_dept_code TEXT := UPPER(COALESCE(NULLIF(v_meta->>'department_code', ''), NULLIF(v_meta->>'department', ''), 'ALLIED'));
    v_dept_id UUID;
BEGIN
    IF v_role NOT IN ('hod', 'mentor', 'student', 'admin', 'super_admin', 'platform_super_admin') THEN
        v_role := 'student';
    END IF;

    SELECT id INTO v_dept_id
    FROM public.departments
    WHERE institution_id = v_inst AND UPPER(code) = v_dept_code
    LIMIT 1;

    INSERT INTO public.profiles (
        id, role, full_name, email, phone, institution_id, department_id, department_code,
        student_id, mentor_id, account_status, is_active, must_change_password
    ) VALUES (
        NEW.id,
        v_role,
        COALESCE(NULLIF(v_meta->>'full_name', ''), NULLIF(v_meta->>'name', ''), SPLIT_PART(COALESCE(NEW.email, 'user'), '@', 1)),
        COALESCE(NEW.email, ''),
        NULLIF(v_meta->>'phone', ''),
        v_inst,
        v_dept_id,
        v_dept_code,
        NULLIF(v_meta->>'student_id', ''),
        NULLIF(v_meta->>'mentor_id', ''),
        'active',
        true,
        COALESCE((v_meta->>'must_change_password')::boolean, false)
    )
    ON CONFLICT (id) DO UPDATE SET
        full_name = COALESCE(NULLIF(EXCLUDED.full_name, ''), public.profiles.full_name),
        phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
        department_code = COALESCE(NULLIF(EXCLUDED.department_code, ''), public.profiles.department_code),
        student_id = COALESCE(EXCLUDED.student_id, public.profiles.student_id),
        mentor_id = COALESCE(EXCLUDED.mentor_id, public.profiles.mentor_id),
        updated_at = NOW();

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

CREATE OR REPLACE FUNCTION public.resolve_login_email(p_identifier TEXT)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT email
    FROM public.profiles
    WHERE is_active = true
      AND (
        LOWER(email) = LOWER(TRIM(p_identifier))
        OR UPPER(COALESCE(student_id, '')) = UPPER(TRIM(p_identifier))
        OR UPPER(COALESCE(mentor_id, '')) = UPPER(TRIM(p_identifier))
      )
    ORDER BY (LOWER(email) = LOWER(TRIM(p_identifier))) DESC
    LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.resolve_login_email(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_public_registration_departments(UUID) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_canonical_geofence() TO anon, authenticated;


-- >>> FILE: 002_supabase_column_enhancements.sql
-- ==============================================================================
-- 002: Additional compatibility columns and reporting views on Supabase Postgres
-- ==============================================================================

ALTER TABLE public.location_verifications
    ADD COLUMN IF NOT EXISTS verification_result VARCHAR(40),
    ADD COLUMN IF NOT EXISTS within_monitoring_window BOOLEAN DEFAULT true,
    ADD COLUMN IF NOT EXISTS consent_verified BOOLEAN DEFAULT true;

CREATE INDEX IF NOT EXISTS idx_verifications_result ON public.location_verifications(verification_result);

CREATE OR REPLACE VIEW public.attendance_records AS
SELECT
    s.id,
    s.assignment_id,
    s.student_id,
    s.session_date AS date,
    s.check_in_at,
    s.check_out_at,
    s.total_hours,
    s.status,
    s.is_verified,
    s.notes,
    s.created_at,
    s.updated_at
FROM public.attendance_sessions s;

CREATE OR REPLACE VIEW public.verification_logs AS
SELECT
    v.id,
    v.session_id,
    v.assignment_id,
    v.student_id,
    v.location_id,
    v.event_type,
    v.requested_at,
    v.responded_at,
    v.captured_latitude,
    v.captured_longitude,
    v.accuracy_meters,
    v.distance_to_center_meters,
    v.is_within_geofence,
    v.is_mock_location,
    v.status,
    v.verification_result,
    v.remarks,
    v.verified_at,
    v.created_at
FROM public.location_verifications v;



-- >>> FILE: 003_supabase_storage_and_rls.sql
-- ==============================================================================
-- INTERNPULSE (SMVMCH) â€” SUPABASE STORAGE BUCKETS & ROW LEVEL SECURITY (RLS)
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


-- >>> FILE: 004_department_capacity_col.sql
-- 004: Ensure departments.max_student_capacity column exists for Flutter department manager
ALTER TABLE public.departments
    ADD COLUMN IF NOT EXISTS max_student_capacity INTEGER DEFAULT 120;



-- >>> FILE: 005_seed_allied_sciences_department.sql
-- 005: Configure SMVMCH with its sole institutional department: Department of Allied Sciences
DELETE FROM public.departments
WHERE institution_id = 'a0000000-0000-0000-0000-000000000001'::uuid
  AND UPPER(code) <> 'ALLIED';

INSERT INTO public.departments (
    institution_id,
    code,
    name,
    description,
    hod_id,
    contact_email,
    status,
    max_student_capacity
)
VALUES (
    'a0000000-0000-0000-0000-000000000001'::uuid,
    'ALLIED',
    'Department of Allied Sciences',
    'Department of Allied Sciences â€” Sri Manakula Vinayagar Medical College & Hospital (SMVMCH)',
    (SELECT id FROM public.profiles WHERE LOWER(email) = 'hod@smvmch.ac.in' LIMIT 1),
    'hod@smvmch.ac.in',
    'active',
    120
)
ON CONFLICT (institution_id, code) DO UPDATE SET
    name = EXCLUDED.name,
    description = EXCLUDED.description,
    hod_id = COALESCE(EXCLUDED.hod_id, public.departments.hod_id),
    contact_email = COALESCE(EXCLUDED.contact_email, public.departments.contact_email),
    status = 'active',
    max_student_capacity = EXCLUDED.max_student_capacity,
    updated_at = timezone('utc'::text, now());



-- >>> FILE: 006_three_check_session_management.sql
-- ==============================================================================
-- 006: Student Internship Session Management with Exactly 3 Random Geofence Checks
-- Sri Manakula Vinayagar Medical College & Hospital (SMVMCH)
-- Replaces 5-check-per-shift scheduling with authoritative 3-check-per-session
-- server-side scheduling, immutable verification audit trail, notifications, and RLS.
-- ==============================================================================

-- 1. Session Lifecycle & Summary Columns on public.attendance_sessions
ALTER TABLE public.attendance_sessions
    ADD COLUMN IF NOT EXISTS session_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',
    ADD COLUMN IF NOT EXISTS started_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS ended_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS start_distance_meters DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS end_distance_meters DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS checks_total INT NOT NULL DEFAULT 3,
    ADD COLUMN IF NOT EXISTS checks_completed INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS checks_passed INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS checks_outside INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS checks_failed INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS checks_missed INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS summary_json JSONB NOT NULL DEFAULT '{}'::jsonb;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_attendance_session_status') THEN
        ALTER TABLE public.attendance_sessions
        ADD CONSTRAINT chk_attendance_session_status
        CHECK (session_status IN ('ACTIVE', 'COMPLETED'));
    END IF;
END $$;

UPDATE public.attendance_sessions
SET session_status = CASE WHEN check_out_at IS NOT NULL THEN 'COMPLETED' ELSE 'ACTIVE' END,
    started_at = COALESCE(started_at, check_in_at, created_at),
    ended_at = COALESCE(ended_at, check_out_at),
    checks_total = 3
WHERE started_at IS NULL OR (check_out_at IS NOT NULL AND session_status <> 'COMPLETED');

CREATE UNIQUE INDEX IF NOT EXISTS uq_one_active_session_per_student
    ON public.attendance_sessions(student_id)
    WHERE session_status = 'ACTIVE';

-- 2. 3-Check Verification Schedule Enhancements
ALTER TABLE public.verification_schedules
    ADD COLUMN IF NOT EXISTS session_id UUID REFERENCES public.attendance_sessions(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS scheduled_for TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS cancelled_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS notification_dispatched BOOLEAN NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS connectivity_status VARCHAR(20);

CREATE UNIQUE INDEX IF NOT EXISTS idx_verification_schedules_session_check
    ON public.verification_schedules(session_id, check_index)
    WHERE session_id IS NOT NULL AND check_index IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_verification_schedules_due_sweep
    ON public.verification_schedules(status, window_start, window_end)
    WHERE status IN ('SCHEDULED', 'OPEN');

-- Clean up any legacy pending 4th/5th checks from deprecated 5-check schedules
DELETE FROM public.verification_schedules
WHERE check_index > 3 AND completed_at IS NULL AND result_state IS NULL;

-- 3. Verification Audit Columns + Immutability Protections
ALTER TABLE public.location_verifications
    ADD COLUMN IF NOT EXISTS connectivity_status VARCHAR(20),
    ADD COLUMN IF NOT EXISTS battery_optimization_status VARCHAR(30),
    ADD COLUMN IF NOT EXISTS geofence_radius_meters DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS verification_result VARCHAR(40),
    ADD COLUMN IF NOT EXISTS within_monitoring_window BOOLEAN DEFAULT true,
    ADD COLUMN IF NOT EXISTS consent_verified BOOLEAN DEFAULT true;

CREATE OR REPLACE FUNCTION public.fn_protect_location_verifications_immutable()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'IMMUTABLE_VERIFICATION_LOG: Location verification records are immutable and cannot be modified or deleted.';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_protect_location_verifications_immutable ON public.location_verifications;
CREATE TRIGGER trg_protect_location_verifications_immutable
    BEFORE UPDATE OR DELETE ON public.location_verifications
    FOR EACH ROW EXECUTE FUNCTION public.fn_protect_location_verifications_immutable();

CREATE OR REPLACE FUNCTION public.fn_protect_verification_schedule_tampering()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.completed_at IS NOT NULL AND OLD.result_state IS NOT NULL THEN
        IF NEW.result_state IS DISTINCT FROM OLD.result_state
           OR NEW.completed_at IS DISTINCT FROM OLD.completed_at
           OR NEW.distance_meters IS DISTINCT FROM OLD.distance_meters
           OR NEW.verification_id IS DISTINCT FROM OLD.verification_id THEN
            RAISE EXCEPTION 'IMMUTABLE_CHECK_RESULT: Finalized verification check results cannot be manipulated or overwritten.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_protect_verification_schedule_tampering ON public.verification_schedules;
CREATE TRIGGER trg_protect_verification_schedule_tampering
    BEFORE UPDATE ON public.verification_schedules
    FOR EACH ROW EXECUTE FUNCTION public.fn_protect_verification_schedule_tampering();

-- 4. Row-Level Security Policies
ALTER TABLE public.attendance_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.verification_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS rls_attendance_sessions_select ON public.attendance_sessions;
CREATE POLICY rls_attendance_sessions_select ON public.attendance_sessions
    FOR SELECT USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
        OR (
            public.get_auth_user_role() = 'mentor'
            AND EXISTS (
                SELECT 1 FROM public.profiles sp
                JOIN public.profiles mp ON mp.id = auth.uid()
                WHERE sp.id = public.attendance_sessions.student_id
                  AND (
                      (mp.mentor_id IS NOT NULL AND sp.mentor_id = mp.mentor_id)
                      OR EXISTS (
                          SELECT 1 FROM public.internship_assignments ia
                          WHERE ia.student_id = sp.id AND ia.mentor_id = auth.uid() AND ia.status = 'active'
                      )
                  )
            )
        )
    );

DROP POLICY IF EXISTS rls_attendance_sessions_student_insert ON public.attendance_sessions;
CREATE POLICY rls_attendance_sessions_student_insert ON public.attendance_sessions
    FOR INSERT WITH CHECK (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS rls_attendance_sessions_update ON public.attendance_sessions;
CREATE POLICY rls_attendance_sessions_update ON public.attendance_sessions
    FOR UPDATE USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin', 'mentor')
    );

DROP POLICY IF EXISTS rls_verification_schedules_select ON public.verification_schedules;
CREATE POLICY rls_verification_schedules_select ON public.verification_schedules
    FOR SELECT USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
        OR (
            public.get_auth_user_role() = 'mentor'
            AND EXISTS (
                SELECT 1 FROM public.profiles sp
                JOIN public.profiles mp ON mp.id = auth.uid()
                WHERE sp.id = public.verification_schedules.student_id
                  AND (
                      (mp.mentor_id IS NOT NULL AND sp.mentor_id = mp.mentor_id)
                      OR EXISTS (
                          SELECT 1 FROM public.internship_assignments ia
                          WHERE ia.student_id = sp.id AND ia.mentor_id = auth.uid() AND ia.status = 'active'
                      )
                  )
            )
        )
    );

DROP POLICY IF EXISTS rls_verification_schedules_mutate ON public.verification_schedules;
CREATE POLICY rls_verification_schedules_mutate ON public.verification_schedules
    FOR ALL USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS rls_location_verifications_select ON public.location_verifications;
CREATE POLICY rls_location_verifications_select ON public.location_verifications
    FOR SELECT USING (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
        OR (
            public.get_auth_user_role() = 'mentor'
            AND EXISTS (
                SELECT 1 FROM public.profiles sp
                JOIN public.profiles mp ON mp.id = auth.uid()
                WHERE sp.id = public.location_verifications.student_id
                  AND (
                      (mp.mentor_id IS NOT NULL AND sp.mentor_id = mp.mentor_id)
                      OR EXISTS (
                          SELECT 1 FROM public.internship_assignments ia
                          WHERE ia.student_id = sp.id AND ia.mentor_id = auth.uid() AND ia.status = 'active'
                      )
                  )
            )
        )
    );

DROP POLICY IF EXISTS rls_location_verifications_insert ON public.location_verifications;
CREATE POLICY rls_location_verifications_insert ON public.location_verifications
    FOR INSERT WITH CHECK (
        student_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS rls_notifications_select ON public.notifications;
CREATE POLICY rls_notifications_select ON public.notifications
    FOR SELECT USING (
        recipient_id = auth.uid()
        OR sender_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    );

DROP POLICY IF EXISTS rls_notifications_insert ON public.notifications;
CREATE POLICY rls_notifications_insert ON public.notifications
    FOR INSERT WITH CHECK (
        auth.uid() IS NOT NULL
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin', 'system')
    );

DROP POLICY IF EXISTS rls_notifications_update ON public.notifications;
CREATE POLICY rls_notifications_update ON public.notifications
    FOR UPDATE USING (
        recipient_id = auth.uid()
        OR public.get_auth_user_role() IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
    );

-- 5. Internal Helper: Notify Student's Assigned Mentor and HODs on Geofence / Hardware Events
CREATE OR REPLACE FUNCTION public._notify_student_supervisors(
    p_student_id UUID,
    p_institution_id UUID,
    p_notification_type TEXT,
    p_category TEXT,
    p_title TEXT,
    p_message TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS INT
LANGUAGE plpgsql
AS $$
DECLARE
    v_recipient UUID;
    v_count INT := 0;
BEGIN
    FOR v_recipient IN (
        -- Assigned mentor(s) via internship_assignments or profile mentor_id code
        SELECT DISTINCT p.id
        FROM public.profiles p
        WHERE p.is_active = true
          AND (
              p.id IN (
                  SELECT ia.mentor_id FROM public.internship_assignments ia
                  WHERE ia.student_id = p_student_id AND ia.status = 'active' AND ia.mentor_id IS NOT NULL
              )
              OR (
                  p.role = 'mentor'
                  AND p.mentor_id IS NOT NULL
                  AND p.mentor_id = (SELECT sp.mentor_id FROM public.profiles sp WHERE sp.id = p_student_id LIMIT 1)
              )
              OR (
                  p.role IN ('hod', 'admin')
                  AND (
                      p_institution_id IS NULL
                      OR public.resolve_canonical_institution_id(p.institution_id::TEXT) = public.resolve_canonical_institution_id(p_institution_id::TEXT)
                  )
              )
          )
    ) LOOP
        INSERT INTO public.notifications (
            institution_id, recipient_id, sender_id, title, message,
            notification_type, category, payload
        ) VALUES (
            COALESCE(p_institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
            v_recipient,
            p_student_id,
            p_title,
            p_message,
            p_notification_type,
            p_category,
            p_payload
        );
        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$$;

-- 6. Server-Side Transition Sweep: Opens Due Random Checks & Marks Expired Windows MISSED
CREATE OR REPLACE FUNCTION public.process_due_verification_checks(
    p_session_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_opened INT := 0;
    v_missed INT := 0;
    v_row RECORD;
    v_student_name TEXT;
    v_inst_id UUID;
BEGIN
    -- A. Open scheduled checks whose random time has arrived on ACTIVE sessions
    FOR v_row IN (
        SELECT vs.id, vs.session_id, vs.student_id, vs.check_index, vs.window_start, vs.window_end,
               vs.notification_dispatched, s.institution_id, s.student_name
        FROM public.verification_schedules vs
        JOIN public.attendance_sessions s ON s.id = vs.session_id
        WHERE s.session_status = 'ACTIVE'
          AND vs.status = 'SCHEDULED'
          AND vs.completed_at IS NULL
          AND v_now >= vs.window_start
          AND v_now <= vs.window_end
          AND (p_session_id IS NULL OR vs.session_id = p_session_id)
        FOR UPDATE OF vs
    ) LOOP
        UPDATE public.verification_schedules
        SET status = 'OPEN',
            dispatched_at = COALESCE(dispatched_at, v_now),
            notification_dispatched = true,
            updated_at = v_now
        WHERE id = v_row.id;

        IF NOT v_row.notification_dispatched THEN
            INSERT INTO public.notifications (
                institution_id, recipient_id, sender_id, title, message,
                notification_type, category, payload
            ) VALUES (
                COALESCE(v_row.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
                v_row.student_id,
                NULL,
                'Location Verification Check #' || v_row.check_index,
                'A random geofence verification check is now open. Please confirm your location inside SMVMCH.',
                'verification_request',
                'ACTION_REQUIRED',
                jsonb_build_object(
                    'session_id', v_row.session_id,
                    'schedule_id', v_row.id,
                    'check_index', v_row.check_index
                )
            );
        END IF;

        v_opened := v_opened + 1;
    END LOOP;

    -- B. Expire unanswered checks past window_end (mark MISSED, NEVER OUTSIDE_GEOFENCE)
    FOR v_row IN (
        SELECT vs.id, vs.session_id, vs.student_id, vs.assignment_id, vs.check_index,
               s.institution_id, s.student_name
        FROM public.verification_schedules vs
        JOIN public.attendance_sessions s ON s.id = vs.session_id
        WHERE s.session_status = 'ACTIVE'
          AND vs.status IN ('SCHEDULED', 'OPEN')
          AND vs.completed_at IS NULL
          AND v_now > vs.window_end
          AND (p_session_id IS NULL OR vs.session_id = p_session_id)
        FOR UPDATE OF vs
    ) LOOP
        v_student_name := COALESCE(v_row.student_name, (SELECT full_name FROM public.profiles WHERE id = v_row.student_id LIMIT 1), 'Student');
        v_inst_id := COALESCE(v_row.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid);

        UPDATE public.verification_schedules
        SET status = 'MISSED',
            result_state = 'MISSED',
            completed_at = v_now,
            failure_reason = 'Verification check window expired without response.',
            updated_at = v_now
        WHERE id = v_row.id;

        INSERT INTO public.location_verifications (
            session_id, assignment_id, student_id, location_id,
            event_type, requested_at, responded_at, is_within_geofence,
            is_mock_location, status, verification_result, remarks, verified_at
        ) VALUES (
            v_row.session_id,
            v_row.assignment_id,
            v_row.student_id,
            'c0000000-0000-0000-0000-000000000099'::uuid,
            'random_check_' || v_row.check_index,
            v_now,
            v_now,
            NULL,
            false,
            'timeout',
            'MISSED',
            'Verification window expired before response (classified as MISSED, not outside geofence).',
            v_now
        );

        UPDATE public.attendance_sessions
        SET checks_completed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_row.session_id AND completed_at IS NOT NULL),
            checks_missed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_row.session_id AND result_state = 'MISSED'),
            updated_at = v_now
        WHERE id = v_row.session_id;

        PERFORM public._notify_student_supervisors(
            v_row.student_id,
            v_inst_id,
            'missed_verification',
            'TECHNICAL_FAILURE',
            'Missed Check #' || v_row.check_index || ': ' || v_student_name,
            v_student_name || ' missed random verification check #' || v_row.check_index || ' before window expiration.',
            jsonb_build_object(
                'session_id', v_row.session_id,
                'schedule_id', v_row.id,
                'check_index', v_row.check_index,
                'result_state', 'MISSED'
            )
        );

        v_missed := v_missed + 1;
    END LOOP;

    RETURN jsonb_build_object('opened_count', v_opened, 'missed_count', v_missed, 'processed_at', v_now);
END;
$$;

-- 7. Start Internship Session + Schedule Exactly 3 Random Checks Server-Side
CREATE OR REPLACE FUNCTION public.start_internship_session(
    p_latitude DOUBLE PRECISION,
    p_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION DEFAULT 15.0,
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_duration_minutes INT DEFAULT 480,
    p_failure_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_today DATE := (v_now AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_profile RECORD;
    v_assignment RECORD;
    v_existing RECORD;
    v_loc RECORD;
    v_radius DOUBLE PRECISION := 150.0;
    v_distance DOUBLE PRECISION := NULL;
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_session public.attendance_sessions;
    v_duration INT;
    v_lead_minutes INT;
    v_usable_minutes INT;
    v_stratum_minutes DOUBLE PRECISION;
    v_min_gap_minutes DOUBLE PRECISION;
    v_window_minutes INT;
    v_prev_end DOUBLE PRECISION := 0;
    v_stratum_start DOUBLE PRECISION;
    v_earliest DOUBLE PRECISION;
    v_latest DOUBLE PRECISION;
    v_chosen_start DOUBLE PRECISION;
    v_sched_ts TIMESTAMPTZ;
    v_end_ts TIMESTAMPTZ;
    v_i INT;
    v_checks JSONB;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required to start internship session.';
    END IF;

    SELECT id, role, full_name, department_code, institution_id, mentor_id, is_active
    INTO v_profile
    FROM public.profiles
    WHERE id = v_uid
    LIMIT 1;

    IF NOT FOUND OR NOT v_profile.is_active THEN
        RAISE EXCEPTION 'FORBIDDEN: Active institutional profile is required.';
    END IF;

    -- Prevent duplicate active sessions across dates and block restarting completed sessions today
    SELECT id, session_status, session_date, started_at, ended_at
    INTO v_existing
    FROM public.attendance_sessions
    WHERE student_id = v_uid
      AND (session_status = 'ACTIVE' OR session_date = v_today)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;

    IF FOUND THEN
        IF v_existing.session_status = 'ACTIVE' THEN
            RAISE EXCEPTION 'ACTIVE_SESSION_EXISTS: An active internship session is already running.';
        ELSIF v_existing.session_status = 'COMPLETED' AND v_existing.session_date = v_today THEN
            RAISE EXCEPTION 'SESSION_ALREADY_COMPLETED: Today''s internship session is already completed and cannot be restarted.';
        END IF;
    END IF;

    -- Retrieve authoritative permanent SMVMCH geofence
    SELECT id, location_name, latitude, longitude, geofence_radius_meters,
           monitoring_start_time, monitoring_end_time
    INTO v_loc
    FROM public.internship_locations
    WHERE id = 'c0000000-0000-0000-0000-000000000099'::uuid OR is_permanent_institutional = TRUE
    ORDER BY is_permanent_institutional DESC
    LIMIT 1;

    v_radius := COALESCE(v_loc.geofence_radius_meters, 150.0);

    SELECT id, location_id
    INTO v_assignment
    FROM public.internship_assignments
    WHERE student_id = v_uid AND status = 'active'
    ORDER BY created_at DESC
    LIMIT 1;

    -- Validate location permission, GPS fix, mock spoofing, and inside-geofence requirement
    IF NOT COALESCE(p_permission_granted, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, COALESCE(v_loc.id, 'c0000000-0000-0000-0000-000000000099'::uuid),
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'PERMISSION_DENIED', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'Location permission denied when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'permission_denied', 'TECHNICAL_FAILURE',
            'Session Start Permission Denied: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session without location permission.',
            jsonb_build_object('result_state', 'PERMISSION_DENIED')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'PERMISSION_DENIED',
            'message', 'PERMISSION_DENIED: Grant location permission and enable GPS to start your internship session.'
        );
    END IF;

    IF COALESCE(p_is_mock_location, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, COALESCE(v_loc.id, 'c0000000-0000-0000-0000-000000000099'::uuid),
            'session_start_denied', v_now, v_now, NULL, true,
            'spoof_detected', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            'Mock GPS provider rejected at session start.', v_now
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'MOCK_LOCATION_DETECTED',
            'message', 'MOCK_LOCATION_DETECTED: Physical device GPS is required to start your internship session.'
        );
    END IF;

    IF NOT COALESCE(p_gps_available, false) OR p_latitude IS NULL OR p_longitude IS NULL THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, COALESCE(v_loc.id, 'c0000000-0000-0000-0000-000000000099'::uuid),
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'GPS unavailable when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'gps_disabled', 'TECHNICAL_FAILURE',
            'Session Start GPS Unavailable: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session with GPS disabled or unavailable.',
            jsonb_build_object('result_state', 'GPS_UNAVAILABLE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'GPS_UNAVAILABLE',
            'message', 'GPS_UNAVAILABLE: Enable GPS/Location services to start your internship session.'
        );
    END IF;

    -- Compute Haversine distance against authoritative SMVMCH geofence center
    v_dlat := radians(p_latitude - 11.9213856);
    v_dlon := radians(p_longitude - 79.6282350);
    v_a := sin(v_dlat / 2)^2 + cos(radians(11.9213856)) * cos(radians(p_latitude)) * sin(v_dlon / 2)^2;
    v_distance := ROUND((6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a)))::numeric, 2)::DOUBLE PRECISION;

    IF v_distance > v_radius THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, captured_latitude, captured_longitude,
            accuracy_meters, distance_to_center_meters, geofence_radius_meters,
            is_within_geofence, is_mock_location, status, verification_result,
            connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, COALESCE(v_loc.id, 'c0000000-0000-0000-0000-000000000099'::uuid),
            'session_start_denied', v_now, v_now, p_latitude, p_longitude,
            p_accuracy_meters, v_distance, v_radius,
            false, false, 'out_of_bounds', 'OUTSIDE_GEOFENCE',
            COALESCE(p_connectivity_status, 'WIFI'),
            'Start session blocked: ' || ROUND(v_distance)::TEXT || 'm from SMVMCH center (limit ' || ROUND(v_radius)::TEXT || 'm).',
            v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'outside_geofence_start_attempt', 'VIOLATION',
            'Out-of-Bounds Start Blocked: ' || v_profile.full_name,
            v_profile.full_name || ' tried starting an internship session ' || ROUND(v_distance)::TEXT || 'm away (allowed radius: ' || ROUND(v_radius)::TEXT || 'm).',
            jsonb_build_object('distance_meters', v_distance, 'radius_meters', v_radius, 'result_state', 'OUTSIDE_GEOFENCE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'OUTSIDE_GEOFENCE',
            'distance_meters', v_distance,
            'radius_meters', v_radius,
            'message', 'OUTSIDE_GEOFENCE: You must be inside the SMVMCH geofence (' || ROUND(v_radius)::INT || ' m radius) to start a session. Current distance: ' || ROUND(v_distance)::INT || ' m.'
        );
    END IF;

    -- Student is verified inside SMVMCH geofence -> create ACTIVE session with server timestamp
    INSERT INTO public.attendance_sessions (
        institution_id, assignment_id, student_id, student_name, department_code,
        session_date, check_in_at, started_at, scheduled_start_time, scheduled_end_time,
        check_in_location_id, location_name, status, session_status, is_verified,
        geofence_status, check_in_distance_meters, start_distance_meters,
        checks_total, checks_completed, checks_passed, checks_outside, checks_failed, checks_missed,
        created_by, updated_by
    ) VALUES (
        COALESCE(v_profile.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
        v_assignment.id,
        v_uid,
        v_profile.full_name,
        COALESCE(v_profile.department_code, 'ALLIED'),
        v_today,
        v_now,
        v_now,
        COALESCE(v_loc.monitoring_start_time, '08:00:00'::TIME),
        COALESCE(v_loc.monitoring_end_time, '18:00:00'::TIME),
        COALESCE(v_loc.id, 'c0000000-0000-0000-0000-000000000099'::uuid),
        COALESCE(v_loc.location_name, 'Sri Manakula Vinayagar Medical College and Hospital (SMVMCH)'),
        'present',
        'ACTIVE',
        true,
        'verified',
        v_distance,
        v_distance,
        3, 0, 0, 0, 0, 0,
        v_uid, v_uid
    )
    RETURNING * INTO v_session;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at, captured_latitude, captured_longitude,
        accuracy_meters, distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_session.id, v_assignment.id, v_uid,
        COALESCE(v_loc.id, 'c0000000-0000-0000-0000-000000000099'::uuid),
        'session_start', v_now, v_now, p_latitude, p_longitude,
        p_accuracy_meters, v_distance, v_radius,
        true, false, 'verified', 'WITHIN_GEOFENCE',
        COALESCE(p_connectivity_status, 'WIFI'),
        'Internship session started inside SMVMCH geofence (' || ROUND(v_distance)::TEXT || 'm).',
        v_now
    );

    -- Remove any stale schedules on today's date for safety, then generate EXACTLY 3 non-consecutive random checks
    DELETE FROM public.verification_schedules
    WHERE student_id = v_uid AND target_date = v_today AND completed_at IS NULL;

    v_duration := GREATEST(45, LEAST(COALESCE(p_duration_minutes, 480), 720));
    v_window_minutes := CASE WHEN v_duration >= 120 THEN 15 ELSE 10 END;
    v_lead_minutes := GREATEST(3, LEAST(15, FLOOR(v_duration * 0.04)::INT));
    v_usable_minutes := GREATEST(30, v_duration - v_lead_minutes - v_window_minutes);
    v_stratum_minutes := v_usable_minutes::DOUBLE PRECISION / 3.0;
    v_min_gap_minutes := GREATEST(5.0, LEAST(25.0, v_stratum_minutes * 0.30));
    v_prev_end := v_lead_minutes::DOUBLE PRECISION;

    FOR v_i IN 1..3 LOOP
        v_stratum_start := v_lead_minutes::DOUBLE PRECISION + ((v_i - 1) * v_stratum_minutes);
        v_earliest := CASE WHEN v_i = 1 THEN v_stratum_start ELSE GREATEST(v_stratum_start, v_prev_end + v_min_gap_minutes) END;
        v_latest := LEAST(v_lead_minutes::DOUBLE PRECISION + (v_i * v_stratum_minutes) - v_window_minutes, (v_duration - v_window_minutes)::DOUBLE PRECISION);
        IF v_latest < v_earliest THEN
            v_latest := v_earliest;
        END IF;

        v_chosen_start := v_earliest + (random() * GREATEST(0.0, v_latest - v_earliest));
        v_prev_end := v_chosen_start + v_window_minutes;

        v_sched_ts := v_now + (FLOOR(v_chosen_start * 60)::INT || ' seconds')::INTERVAL + (FLOOR(random() * 45)::INT || ' seconds')::INTERVAL;
        v_end_ts := v_sched_ts + (v_window_minutes || ' minutes')::INTERVAL;

        INSERT INTO public.verification_schedules (
            id, session_id, assignment_id, student_id, target_date, check_index,
            scheduled_for, window_start, window_end, status, created_by
        ) VALUES (
            gen_random_uuid(), v_session.id, v_assignment.id, v_uid, v_today, v_i,
            v_sched_ts, v_sched_ts, v_end_ts, 'SCHEDULED', v_uid
        );
    END LOOP;

    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        v_session.institution_id, v_uid::TEXT, v_profile.role, 'INTERNSHIP_SESSION_STARTED',
        'AttendanceSession', v_session.id::TEXT, 'AttendanceSession', v_session.id::TEXT,
        jsonb_build_object('started_at', v_now, 'distance_meters', v_distance, 'checks_scheduled', 3),
        'SUCCESS'
    );

    -- Return student-safe progress (upcoming SCHEDULED timestamps masked as NULL)
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', vs.id,
            'check_index', vs.check_index,
            'status', vs.status,
            'result_state', vs.result_state,
            'distance_meters', vs.distance_meters,
            'completed_at', vs.completed_at,
            'failure_reason', vs.failure_reason,
            'window_start', NULL,
            'window_end', NULL
        ) ORDER BY vs.check_index ASC
    ), '[]'::jsonb)
    INTO v_checks
    FROM public.verification_schedules vs
    WHERE vs.session_id = v_session.id;

    RETURN jsonb_build_object(
        'session', jsonb_build_object(
            'id', v_session.id,
            'student_id', v_session.student_id,
            'session_date', v_session.session_date,
            'session_status', v_session.session_status,
            'started_at', v_session.started_at,
            'ended_at', v_session.ended_at,
            'start_distance_meters', v_session.start_distance_meters,
            'checks_total', 3,
            'checks_completed', 0
        ),
        'geofence', public.get_canonical_geofence(),
        'checks', v_checks
    );
END;
$$;

-- 8. Replace 5-check daily generator with 3-check compatibility wrapper
CREATE OR REPLACE FUNCTION public.generate_daily_verification_schedule(
    p_student_id UUID,
    p_assignment_id UUID DEFAULT NULL,
    p_target_date DATE DEFAULT CURRENT_DATE,
    p_start_time TIME DEFAULT '09:00:00',
    p_end_time TIME DEFAULT '17:00:00'
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_existing_count INT;
    v_total_minutes INT;
    v_stratum_minutes INT;
    v_window_duration INT := 15;
    v_offset INT;
    v_start_ts TIMESTAMPTZ;
    v_end_ts TIMESTAMPTZ;
    v_session_id UUID;
    v_i INT;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    IF v_caller <> p_student_id AND v_caller_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin', 'mentor') THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot generate verification schedule for another user.';
    END IF;

    SELECT id INTO v_session_id
    FROM public.attendance_sessions
    WHERE student_id = p_student_id AND session_date = p_target_date
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;

    SELECT COUNT(*) INTO v_existing_count
    FROM public.verification_schedules
    WHERE student_id = p_student_id AND target_date = p_target_date AND check_index BETWEEN 1 AND 3;

    IF v_existing_count = 3 THEN
        RETURN jsonb_build_object('generated', false, 'existing', true, 'count', 3, 'target_date', p_target_date);
    END IF;

    DELETE FROM public.verification_schedules WHERE student_id = p_student_id AND target_date = p_target_date;

    v_total_minutes := GREATEST(90, EXTRACT(EPOCH FROM (p_end_time - p_start_time))::INT / 60);
    v_stratum_minutes := v_total_minutes / 3;

    FOR v_i IN 1..3 LOOP
        v_offset := ((v_i - 1) * v_stratum_minutes) + floor(random() * GREATEST(1, v_stratum_minutes - v_window_duration - 15))::INT;
        v_start_ts := ((p_target_date::TEXT || ' ' || p_start_time::TEXT)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata') + (v_offset || ' minutes')::INTERVAL;
        v_end_ts := v_start_ts + (v_window_duration || ' minutes')::INTERVAL;

        INSERT INTO public.verification_schedules (
            id, session_id, student_id, assignment_id, target_date, check_index,
            scheduled_for, window_start, window_end, status, created_by
        ) VALUES (
            gen_random_uuid(), v_session_id, p_student_id, p_assignment_id, p_target_date, v_i,
            v_start_ts, v_start_ts, v_end_ts, 'SCHEDULED', v_caller
        );
    END LOOP;

    RETURN jsonb_build_object('generated', true, 'existing', false, 'count', 3, 'target_date', p_target_date);
END;
$$ LANGUAGE plpgsql;

-- 9. Submit Verification Check Result (With PASS / OUTSIDE / GPS_UNAVAILABLE / PERMISSION_DENIED / NETWORK_UNAVAILABLE + Alerts)
CREATE OR REPLACE FUNCTION public.submit_geofence_check_result(
    p_schedule_id UUID,
    p_captured_latitude DOUBLE PRECISION,
    p_captured_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION,
    p_timestamp TIMESTAMPTZ DEFAULT timezone('utc'::text, now()),
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_failure_reason TEXT DEFAULT NULL,
    p_network_unavailable BOOLEAN DEFAULT false
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_sched RECORD;
    v_session RECORD;
    v_profile RECORD;
    v_distance_meters DOUBLE PRECISION := NULL;
    v_radius_meters DOUBLE PRECISION := 150.0;
    v_result_state TEXT;
    v_status TEXT;
    v_ver_status TEXT;
    v_message TEXT;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_ver_id UUID;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    SELECT * INTO v_sched FROM public.verification_schedules WHERE id = p_schedule_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_FOUND: Verification check schedule not found.';
    END IF;
    IF v_sched.student_id <> v_caller THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot submit verification check for another student.';
    END IF;

    IF v_sched.status = 'CANCELLED' THEN
        RAISE EXCEPTION 'SESSION_ENDED: Verification check was cancelled when the internship session ended.';
    END IF;

    IF v_sched.session_id IS NOT NULL THEN
        SELECT * INTO v_session FROM public.attendance_sessions WHERE id = v_sched.session_id;
        IF FOUND AND v_session.session_status <> 'ACTIVE' THEN
            RAISE EXCEPTION 'SESSION_ENDED: Cannot submit verification checks on a completed session.';
        END IF;
    END IF;

    -- Idempotent duplicate prevention
    IF v_sched.result_state IS NOT NULL AND v_sched.completed_at IS NOT NULL THEN
        RETURN jsonb_build_object(
            'id', v_sched.id,
            'session_id', v_sched.session_id,
            'check_index', v_sched.check_index,
            'result_state', v_sched.result_state,
            'distance_meters', v_sched.distance_meters,
            'idempotent_replay', true,
            'message', 'Check already finalized; duplicate submission ignored.'
        );
    END IF;

    SELECT id, full_name, institution_id INTO v_profile FROM public.profiles WHERE id = v_caller LIMIT 1;

    -- Fair, strict classification (hardware/network failures NEVER become OUTSIDE_GEOFENCE)
    IF COALESCE(p_network_unavailable, false) OR UPPER(COALESCE(p_connectivity_status, 'WIFI')) = 'OFFLINE' THEN
        v_result_state := 'NETWORK_UNAVAILABLE';
        v_status := 'TECHNICAL_FAILURE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'Network connection unavailable during check window.');
    ELSIF p_timestamp > (v_now + INTERVAL '60 seconds') THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := 'Future-dated GPS timestamp rejected.';
    ELSIF p_timestamp < (v_now - INTERVAL '15 minutes') THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := 'Stale GPS timestamp rejected (exceeded freshness window).';
    ELSIF COALESCE(p_is_mock_location, false) THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'spoof_detected';
        v_message := 'Mock location provider detected. Physical GPS required.';
    ELSIF NOT COALESCE(p_permission_granted, false) THEN
        v_result_state := 'PERMISSION_DENIED';
        v_status := 'TECHNICAL_FAILURE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'Location permission not granted.');
    ELSIF NOT COALESCE(p_gps_available, false) OR p_captured_latitude IS NULL OR p_captured_longitude IS NULL THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'GPS location unavailable.');
    ELSE
        SELECT geofence_radius_meters INTO v_radius_meters
        FROM public.internship_locations
        WHERE id = 'c0000000-0000-0000-0000-000000000099'::uuid OR is_permanent_institutional = TRUE
        ORDER BY is_permanent_institutional DESC LIMIT 1;
        v_radius_meters := COALESCE(v_radius_meters, 150.0);

        v_dlat := radians(p_captured_latitude - 11.9213856);
        v_dlon := radians(p_captured_longitude - 79.6282350);
        v_a := sin(v_dlat / 2)^2 + cos(radians(11.9213856)) * cos(radians(p_captured_latitude)) * sin(v_dlon / 2)^2;
        v_distance_meters := ROUND((6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a)))::numeric, 2)::DOUBLE PRECISION;

        IF v_distance_meters <= v_radius_meters THEN
            v_result_state := 'PASS';
            v_status := 'VERIFIED';
            v_ver_status := 'verified';
            v_message := 'PASS: Verified inside the authorized SMVMCH geofence.';
        ELSE
            v_result_state := 'OUTSIDE';
            v_status := 'VERIFIED';
            v_ver_status := 'out_of_bounds';
            v_message := 'OUTSIDE: Detected outside the authorized SMVMCH geofence.';
        END IF;
    END IF;

    -- Write immutable location verification audit entry
    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at,
        captured_latitude, captured_longitude, accuracy_meters,
        distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_sched.session_id,
        v_sched.assignment_id,
        v_caller,
        'c0000000-0000-0000-0000-000000000099'::uuid,
        'random_check_' || COALESCE(v_sched.check_index::TEXT, '1'),
        COALESCE(v_sched.window_start, v_now),
        v_now,
        CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN NULL ELSE p_captured_latitude END,
        CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN NULL ELSE p_captured_longitude END,
        p_accuracy_meters,
        v_distance_meters,
        v_radius_meters,
        CASE WHEN v_result_state = 'PASS' THEN true WHEN v_result_state = 'OUTSIDE' THEN false ELSE NULL END,
        COALESCE(p_is_mock_location, false),
        v_ver_status,
        v_result_state,
        COALESCE(p_connectivity_status, 'WIFI'),
        v_message,
        v_now
    )
    RETURNING id INTO v_ver_id;

    UPDATE public.verification_schedules
    SET status = v_status,
        result_state = v_result_state,
        distance_meters = v_distance_meters,
        completed_at = v_now,
        verification_id = v_ver_id,
        connectivity_status = COALESCE(p_connectivity_status, 'WIFI'),
        failure_reason = CASE WHEN v_result_state IN ('PASS', 'OUTSIDE') THEN NULL ELSE v_message END,
        updated_at = v_now
    WHERE id = p_schedule_id;

    -- Refresh summary counters on parent session
    IF v_sched.session_id IS NOT NULL THEN
        UPDATE public.attendance_sessions
        SET checks_completed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND completed_at IS NOT NULL),
            checks_passed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('PASS', 'WITHIN_GEOFENCE')),
            checks_outside = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
            checks_failed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
            checks_missed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state = 'MISSED'),
            updated_at = v_now
        WHERE id = v_sched.session_id;
    END IF;

    -- Dispatch immediate notifications to HOD and assigned Mentor for violations & failures
    IF v_result_state = 'OUTSIDE' THEN
        PERFORM public._notify_student_supervisors(
            v_caller, v_profile.institution_id, 'confirmed_outside_geofence', 'VIOLATION',
            'Geofence Violation (Check #' || v_sched.check_index || '): ' || COALESCE(v_profile.full_name, 'Student'),
            COALESCE(v_profile.full_name, 'Student') || ' verified OUTSIDE SMVMCH geofence (' || ROUND(v_distance_meters)::TEXT || 'm vs ' || ROUND(v_radius_meters)::TEXT || 'm limit).',
            jsonb_build_object('session_id', v_sched.session_id, 'schedule_id', v_sched.id, 'check_index', v_sched.check_index, 'distance_meters', v_distance_meters, 'radius_meters', v_radius_meters)
        );
    ELSIF v_result_state IN ('GPS_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE') THEN
        PERFORM public._notify_student_supervisors(
            v_caller,
            v_profile.institution_id,
            CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN 'permission_denied' WHEN v_result_state = 'NETWORK_UNAVAILABLE' THEN 'network_unavailable' ELSE 'gps_disabled' END,
            'TECHNICAL_FAILURE',
            'Verification Alert (' || v_result_state || '): ' || COALESCE(v_profile.full_name, 'Student'),
            COALESCE(v_profile.full_name, 'Student') || ' encountered ' || v_result_state || ' on Check #' || v_sched.check_index || ': ' || v_message,
            jsonb_build_object('session_id', v_sched.session_id, 'schedule_id', v_sched.id, 'check_index', v_sched.check_index, 'result_state', v_result_state)
        );
    END IF;

    RETURN jsonb_build_object(
        'id', v_sched.id,
        'session_id', v_sched.session_id,
        'check_index', v_sched.check_index,
        'result_state', v_result_state,
        'distance_meters', v_distance_meters,
        'geofence_radius_meters', v_radius_meters,
        'verified_at', v_now,
        'idempotent_replay', false,
        'message', v_message
    );
END;
$$ LANGUAGE plpgsql;

-- 10. End Internship Session + Cancel Remaining Checks + Generate Final Attendance Summary
CREATE OR REPLACE FUNCTION public.end_internship_session(
    p_session_id UUID DEFAULT NULL,
    p_latitude DOUBLE PRECISION DEFAULT NULL,
    p_longitude DOUBLE PRECISION DEFAULT NULL,
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_session public.attendance_sessions;
    v_distance DOUBLE PRECISION := NULL;
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_cancelled INT := 0;
    v_passed INT := 0;
    v_outside INT := 0;
    v_failed INT := 0;
    v_missed INT := 0;
    v_hours NUMERIC(5,2);
    v_final_status TEXT;
    v_summary JSONB;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;
    v_role := public.get_auth_user_role();

    SELECT * INTO v_session
    FROM public.attendance_sessions
    WHERE (p_session_id IS NOT NULL AND id = p_session_id)
       OR (p_session_id IS NULL AND student_id = v_uid AND session_status = 'ACTIVE')
    ORDER BY created_at DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NO_ACTIVE_SESSION: No internship session found to end.';
    END IF;

    IF v_session.student_id <> v_uid AND v_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot end another student''s internship session.';
    END IF;

    IF v_session.session_status = 'COMPLETED' THEN
        RAISE EXCEPTION 'SESSION_ALREADY_COMPLETED: Internship session has already ended.';
    END IF;

    IF p_latitude IS NOT NULL AND p_longitude IS NOT NULL AND p_gps_available AND p_permission_granted THEN
        v_dlat := radians(p_latitude - 11.9213856);
        v_dlon := radians(p_longitude - 79.6282350);
        v_a := sin(v_dlat / 2)^2 + cos(radians(11.9213856)) * cos(radians(p_latitude)) * sin(v_dlon / 2)^2;
        v_distance := ROUND((6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a)))::numeric, 2)::DOUBLE PRECISION;
    END IF;

    -- Cancel ALL remaining SCHEDULED or OPEN verification checks immediately
    WITH cancelled_rows AS (
        UPDATE public.verification_schedules
        SET status = 'CANCELLED',
            cancelled_at = v_now,
            failure_reason = 'Cancelled automatically upon student session end.',
            updated_at = v_now
        WHERE session_id = v_session.id
          AND status IN ('SCHEDULED', 'OPEN')
          AND completed_at IS NULL
        RETURNING id
    )
    SELECT COUNT(*) INTO v_cancelled FROM cancelled_rows;

    SELECT
        COUNT(*) FILTER (WHERE result_state IN ('PASS', 'WITHIN_GEOFENCE')),
        COUNT(*) FILTER (WHERE result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
        COUNT(*) FILTER (WHERE result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
        COUNT(*) FILTER (WHERE result_state = 'MISSED')
    INTO v_passed, v_outside, v_failed, v_missed
    FROM public.verification_schedules
    WHERE session_id = v_session.id;

    v_hours := ROUND(GREATEST(0.0, EXTRACT(EPOCH FROM (v_now - COALESCE(v_session.started_at, v_session.check_in_at, v_now))) / 3600.0)::numeric, 2);

    IF v_outside > 0 THEN
        v_final_status := 'absent';
    ELSIF v_failed > 0 OR v_missed > 0 THEN
        v_final_status := 'flagged';
    ELSIF v_passed = 3 THEN
        v_final_status := 'present';
    ELSE
        v_final_status := 'half_day';
    END IF;

    v_summary := jsonb_build_object(
        'session_status', 'COMPLETED',
        'attendance_outcome', UPPER(v_final_status),
        'started_at', COALESCE(v_session.started_at, v_session.check_in_at),
        'ended_at', v_now,
        'total_hours', v_hours,
        'checks_total', 3,
        'checks_completed', v_passed + v_outside + v_failed + v_missed,
        'passed_count', v_passed,
        'outside_count', v_outside,
        'failed_count', v_failed,
        'missed_count', v_missed,
        'cancelled_count', v_cancelled
    );

    UPDATE public.attendance_sessions
    SET session_status = 'COMPLETED',
        ended_at = v_now,
        check_out_at = v_now,
        check_out_location_id = 'c0000000-0000-0000-0000-000000000099'::uuid,
        end_distance_meters = v_distance,
        check_out_distance_meters = v_distance,
        total_hours = v_hours,
        status = v_final_status,
        checks_completed = v_passed + v_outside + v_failed + v_missed,
        checks_passed = v_passed,
        checks_outside = v_outside,
        checks_failed = v_failed,
        checks_missed = v_missed,
        summary_json = v_summary,
        updated_by = v_uid,
        updated_at = v_now
    WHERE id = v_session.id
    RETURNING * INTO v_session;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at, captured_latitude, captured_longitude,
        distance_to_center_meters, is_within_geofence, is_mock_location,
        status, verification_result, remarks, verified_at
    ) VALUES (
        v_session.id, v_session.assignment_id, v_session.student_id,
        'c0000000-0000-0000-0000-000000000099'::uuid,
        'session_end', v_now, v_now, p_latitude, p_longitude,
        v_distance,
        CASE WHEN v_distance IS NULL THEN NULL ELSE (v_distance <= 150.0) END,
        false, 'verified', 'SESSION_ENDED',
        'Session completed (' || v_hours::TEXT || 'h; passed=' || v_passed || ', cancelled=' || v_cancelled || ').',
        v_now
    );

    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        v_session.institution_id, v_uid::TEXT, v_role, 'INTERNSHIP_SESSION_ENDED',
        'AttendanceSession', v_session.id::TEXT, 'AttendanceSession', v_session.id::TEXT,
        v_summary, 'SUCCESS'
    );

    RETURN jsonb_build_object(
        'session', row_to_json(v_session),
        'summary', v_summary
    );
END;
$$;

-- 11. Student & Supervisor Session Progress RPC (3 Checks + Anti-Prediction Masking)
CREATE OR REPLACE FUNCTION public.get_student_attendance_session_progress(
    p_student_id UUID,
    p_target_date DATE DEFAULT CURRENT_DATE
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_is_student BOOLEAN;
    v_session public.attendance_sessions;
    v_has_session BOOLEAN := false;
    v_checks JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_inside INT := 0;
    v_outside INT := 0;
    v_tech_fail INT := 0;
    v_missed INT := 0;
    v_cancelled INT := 0;
    v_final_status TEXT := 'NOT_STARTED';
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    v_is_student := (v_caller_role = 'student' OR (v_caller = p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin')));

    IF v_caller <> p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Unauthorized access to student verification progress.';
    END IF;

    -- Find active session first, else session on p_target_date
    SELECT * INTO v_session
    FROM public.attendance_sessions
    WHERE student_id = p_student_id
      AND (session_status = 'ACTIVE' OR session_date = p_target_date)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;
    v_has_session := FOUND;

    IF v_has_session AND v_session.session_status = 'ACTIVE' THEN
        PERFORM public.process_due_verification_checks(v_session.id);
        SELECT * INTO v_session FROM public.attendance_sessions WHERE id = v_session.id;
    END IF;

    SELECT
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', s.id,
                'session_id', s.session_id,
                'check_index', s.check_index,
                'status', s.status,
                'result_state', s.result_state,
                'distance_meters', s.distance_meters,
                'completed_at', s.completed_at,
                'cancelled_at', s.cancelled_at,
                'failure_reason', s.failure_reason,
                'window_start', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_start END,
                'window_end', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_end END
            )
            ORDER BY s.check_index ASC
        ), '[]'::jsonb),
        COUNT(*),
        COUNT(*) FILTER (WHERE s.result_state IN ('PASS', 'WITHIN_GEOFENCE')),
        COUNT(*) FILTER (WHERE s.result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
        COUNT(*) FILTER (WHERE s.result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
        COUNT(*) FILTER (WHERE s.result_state = 'MISSED'),
        COUNT(*) FILTER (WHERE s.status = 'CANCELLED')
    INTO v_checks, v_total, v_inside, v_outside, v_tech_fail, v_missed, v_cancelled
    FROM public.verification_schedules s
    WHERE (v_has_session AND s.session_id = v_session.id)
       OR (NOT v_has_session AND s.student_id = p_student_id AND s.target_date = p_target_date AND s.check_index BETWEEN 1 AND 3);

    IF NOT v_has_session THEN
        v_final_status := 'NOT_STARTED';
    ELSIF v_session.session_status = 'COMPLETED' THEN
        IF v_outside > 0 THEN v_final_status := 'ABSENT';
        ELSIF v_tech_fail > 0 OR v_missed > 0 THEN v_final_status := 'PENDING_REVIEW';
        ELSIF v_inside = 3 THEN v_final_status := 'PRESENT';
        ELSE v_final_status := 'COMPLETED';
        END IF;
    ELSE
        IF v_outside > 0 THEN v_final_status := 'ABSENT';
        ELSIF v_tech_fail > 0 OR v_missed > 0 THEN v_final_status := 'PENDING_REVIEW';
        ELSIF v_total = 3 AND v_inside = 3 THEN v_final_status := 'PRESENT';
        ELSE v_final_status := 'IN_PROGRESS';
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'student_id', p_student_id,
        'target_date', p_target_date,
        'has_session', v_has_session,
        'session', CASE WHEN v_has_session THEN row_to_json(v_session)::jsonb ELSE NULL END,
        'geofence', public.get_canonical_geofence(),
        'total_checks', CASE WHEN v_has_session THEN 3 ELSE v_total END,
        'completed_checks', v_inside + v_outside + v_tech_fail + v_missed,
        'inside_count', v_inside,
        'outside_count', v_outside,
        'technical_failure_count', v_tech_fail,
        'missed_count', v_missed,
        'cancelled_count', v_cancelled,
        'attendance_status', v_final_status,
        'checks', v_checks
    );
END;
$$ LANGUAGE plpgsql;

-- 12. Supervisor Oversight RPC (HOD = Institution-Wide; Mentor = Assigned/Department Students Only)
CREATE OR REPLACE FUNCTION public.get_supervisor_session_oversight(
    p_department_code TEXT DEFAULT NULL,
    p_target_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT;
    v_caller_prof RECORD;
    v_sessions JSONB := '[]'::jsonb;
    v_alerts JSONB := '[]'::jsonb;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;
    v_role := public.get_auth_user_role();
    IF v_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin', 'mentor') THEN
        RAISE EXCEPTION 'FORBIDDEN: Supervisor privileges required.';
    END IF;

    SELECT id, mentor_id, department_code, institution_id INTO v_caller_prof
    FROM public.profiles WHERE id = v_uid LIMIT 1;

    -- Keep scheduled/expired windows synchronized server-side
    PERFORM public.process_due_verification_checks(NULL);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', s.id,
            'student_id', s.student_id,
            'register_number', sp.student_id,
            'student_name', COALESCE(sp.full_name, s.student_name, 'Student'),
            'department_code', COALESCE(sp.department_code, s.department_code),
            'mentor_id', sp.mentor_id,
            'session_date', s.session_date,
            'session_status', s.session_status,
            'status', s.status,
            'started_at', COALESCE(s.started_at, s.check_in_at),
            'ended_at', COALESCE(s.ended_at, s.check_out_at),
            'total_hours', s.total_hours,
            'start_distance_meters', COALESCE(s.start_distance_meters, s.check_in_distance_meters),
            'end_distance_meters', COALESCE(s.end_distance_meters, s.check_out_distance_meters),
            'checks_total', 3,
            'checks_completed', s.checks_completed,
            'checks_passed', s.checks_passed,
            'checks_outside', s.checks_outside,
            'checks_failed', s.checks_failed,
            'checks_missed', s.checks_missed,
            'summary_json', s.summary_json,
            'checks', COALESCE((
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id', vs.id,
                        'check_index', vs.check_index,
                        'status', vs.status,
                        'result_state', vs.result_state,
                        'distance_meters', vs.distance_meters,
                        'window_start', vs.window_start,
                        'window_end', vs.window_end,
                        'completed_at', vs.completed_at,
                        'cancelled_at', vs.cancelled_at,
                        'failure_reason', vs.failure_reason
                    ) ORDER BY vs.check_index ASC
                )
                FROM public.verification_schedules vs
                WHERE vs.session_id = s.id
                   OR (vs.session_id IS NULL AND vs.student_id = s.student_id AND vs.target_date = s.session_date AND vs.check_index BETWEEN 1 AND 3)
            ), '[]'::jsonb)
        )
        ORDER BY (s.session_status = 'ACTIVE') DESC, COALESCE(s.started_at, s.check_in_at, s.created_at) DESC
    ), '[]'::jsonb)
    INTO v_sessions
    FROM public.attendance_sessions s
    JOIN public.profiles sp ON sp.id = s.student_id
    WHERE (p_target_date IS NULL OR s.session_date = p_target_date)
      AND (p_department_code IS NULL OR p_department_code = 'ALL' OR sp.department_code = p_department_code)
      AND (
          v_role IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
          OR (
              v_role = 'mentor'
              AND (
                  (v_caller_prof.mentor_id IS NOT NULL AND sp.mentor_id = v_caller_prof.mentor_id)
                  OR EXISTS (
                      SELECT 1 FROM public.internship_assignments ia
                      WHERE ia.student_id = sp.id AND ia.mentor_id = v_uid AND ia.status = 'active'
                  )
              )
          )
      );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', lv.id,
            'session_id', lv.session_id,
            'student_id', lv.student_id,
            'student_name', sp.full_name,
            'register_number', sp.student_id,
            'event_type', lv.event_type,
            'verification_result', lv.verification_result,
            'distance_meters', lv.distance_to_center_meters,
            'remarks', lv.remarks,
            'verified_at', COALESCE(lv.verified_at, lv.created_at)
        )
        ORDER BY COALESCE(lv.verified_at, lv.created_at) DESC
    ), '[]'::jsonb)
    INTO v_alerts
    FROM (
        SELECT * FROM public.location_verifications
        WHERE verification_result IN ('OUTSIDE_GEOFENCE', 'OUTSIDE', 'GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE', 'MISSED')
        ORDER BY COALESCE(verified_at, created_at) DESC
        LIMIT 50
    ) lv
    JOIN public.profiles sp ON sp.id = lv.student_id
    WHERE v_role IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
       OR (
           v_role = 'mentor'
           AND (
               (v_caller_prof.mentor_id IS NOT NULL AND sp.mentor_id = v_caller_prof.mentor_id)
               OR EXISTS (
                   SELECT 1 FROM public.internship_assignments ia
                   WHERE ia.student_id = sp.id AND ia.mentor_id = v_uid AND ia.status = 'active'
               )
           )
       );

    RETURN jsonb_build_object(
        'sessions', v_sessions,
        'alerts', v_alerts,
        'geofence', public.get_canonical_geofence()
    );
END;
$$;



-- >>> FILE: 007_student_batch_column.sql
-- ==============================================================================
-- 007: Student Batch Selection Support (batch_name on students & profiles)
-- ==============================================================================

ALTER TABLE public.students
    ADD COLUMN IF NOT EXISTS batch_name VARCHAR(100);

ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS batch_name VARCHAR(100);



-- >>> FILE: 008_sync_mentors_and_students_columns.sql
-- ==============================================================================
-- 008: Synchronize Mentor & Student Relational Columns + Backfill Existing Profiles
-- Ensures HOD-created mentors and students link cleanly via mentor_id and profile_id.
-- ==============================================================================

-- 1. Backfill missing public.mentors rows from public.profiles (role = 'mentor')
INSERT INTO public.mentors (
    profile_id,
    institution_id,
    department_id,
    department_code,
    mentor_id,
    name,
    email,
    phone,
    designation,
    max_capacity,
    status
)
SELECT
    p.id,
    COALESCE(p.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
    p.department_id,
    COALESCE(NULLIF(p.department_code, ''), 'ALLIED'),
    COALESCE(NULLIF(p.mentor_id, ''), p.id::TEXT),
    COALESCE(NULLIF(p.full_name, ''), 'Faculty Mentor'),
    p.email,
    p.phone,
    COALESCE(NULLIF(p.designation, ''), 'Faculty Mentor'),
    15,
    CASE WHEN p.is_active THEN 'active' ELSE 'inactive' END
FROM public.profiles p
WHERE p.role = 'mentor'
  AND NOT EXISTS (
      SELECT 1 FROM public.mentors m WHERE m.profile_id = p.id OR m.mentor_id = COALESCE(NULLIF(p.mentor_id, ''), p.id::TEXT)
  )
ON CONFLICT (profile_id) DO UPDATE SET
    mentor_id = COALESCE(EXCLUDED.mentor_id, public.mentors.mentor_id),
    name = COALESCE(EXCLUDED.name, public.mentors.name),
    email = COALESCE(EXCLUDED.email, public.mentors.email),
    department_code = COALESCE(EXCLUDED.department_code, public.mentors.department_code),
    updated_at = timezone('utc'::text, now());

-- 2. Backfill / repair public.students rows from public.profiles (role = 'student')
INSERT INTO public.students (
    profile_id,
    institution_id,
    department_id,
    department_code,
    student_id,
    register_number,
    name,
    email,
    phone,
    batch_name,
    mentor_id,
    company,
    status,
    account_status
)
SELECT
    p.id,
    COALESCE(p.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
    p.department_id,
    COALESCE(NULLIF(p.department_code, ''), 'ALLIED'),
    COALESCE(NULLIF(p.student_id, ''), p.id::TEXT),
    COALESCE(NULLIF(p.student_id, ''), p.id::TEXT),
    COALESCE(NULLIF(p.full_name, ''), 'Student Intern'),
    p.email,
    p.phone,
    p.batch_name,
    p.mentor_id,
    'SMVMCH',
    'active',
    COALESCE(NULLIF(p.account_status, ''), 'active')
FROM public.profiles p
WHERE p.role = 'student'
ON CONFLICT (profile_id) DO UPDATE SET
    department_code = COALESCE(NULLIF(public.students.department_code, ''), EXCLUDED.department_code),
    student_id = COALESCE(NULLIF(public.students.student_id, ''), EXCLUDED.student_id),
    register_number = COALESCE(NULLIF(public.students.register_number, ''), EXCLUDED.register_number),
    name = COALESCE(NULLIF(public.students.name, ''), EXCLUDED.name),
    email = COALESCE(NULLIF(public.students.email, ''), EXCLUDED.email),
    phone = COALESCE(NULLIF(public.students.phone, ''), EXCLUDED.phone),
    batch_name = COALESCE(NULLIF(public.students.batch_name, ''), EXCLUDED.batch_name),
    mentor_id = COALESCE(NULLIF(public.students.mentor_id, ''), EXCLUDED.mentor_id),
    company = COALESCE(NULLIF(public.students.company, ''), EXCLUDED.company),
    updated_at = timezone('utc'::text, now());



-- >>> FILE: 009_student_connection_status.sql
-- ==============================================================================
-- 009: Student Permission & Connection Telemetry
-- Tracks real student Location & GPS readiness in Supabase Postgres so Admin/HOD/Mentor
-- panels show "Connected" only when required permissions are enabled, else "Offline".
-- ==============================================================================

ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS location_permission_granted BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS gps_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS notifications_permission_granted BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS permissions_updated_at TIMESTAMPTZ;

CREATE OR REPLACE FUNCTION public.report_student_connection_status(
    p_location_granted BOOLEAN DEFAULT FALSE,
    p_gps_enabled BOOLEAN DEFAULT FALSE,
    p_notifications_granted BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_is_connected BOOLEAN := COALESCE(p_location_granted, FALSE) AND COALESCE(p_gps_enabled, FALSE);
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    UPDATE public.profiles
    SET
        location_permission_granted = COALESCE(p_location_granted, FALSE),
        gps_enabled = COALESCE(p_gps_enabled, FALSE),
        notifications_permission_granted = COALESCE(p_notifications_granted, FALSE),
        permissions_updated_at = v_now,
        updated_at = v_now
    WHERE id = v_uid;

    RETURN jsonb_build_object(
        'success', TRUE,
        'is_connected', v_is_connected,
        'location_permission_granted', COALESCE(p_location_granted, FALSE),
        'gps_enabled', COALESCE(p_gps_enabled, FALSE),
        'notifications_permission_granted', COALESCE(p_notifications_granted, FALSE),
        'permissions_updated_at', v_now
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_supervisor_session_oversight(
    p_department_code TEXT DEFAULT NULL,
    p_target_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT;
    v_caller_prof RECORD;
    v_sessions JSONB := '[]'::jsonb;
    v_alerts JSONB := '[]'::jsonb;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;
    v_role := public.get_auth_user_role();
    IF v_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin', 'mentor') THEN
        RAISE EXCEPTION 'FORBIDDEN: Supervisor privileges required.';
    END IF;

    SELECT id, mentor_id, department_code, institution_id INTO v_caller_prof
    FROM public.profiles WHERE id = v_uid LIMIT 1;

    -- Keep scheduled/expired windows synchronized server-side
    PERFORM public.process_due_verification_checks(NULL);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', s.id,
            'student_id', s.student_id,
            'register_number', sp.student_id,
            'student_name', COALESCE(sp.full_name, s.student_name, 'Student'),
            'department_code', COALESCE(sp.department_code, s.department_code),
            'mentor_id', sp.mentor_id,
            'session_date', s.session_date,
            'session_status', s.session_status,
            'status', s.status,
            'is_connected', (COALESCE(sp.location_permission_granted, FALSE) AND COALESCE(sp.gps_enabled, FALSE)),
            'location_permission_granted', COALESCE(sp.location_permission_granted, FALSE),
            'gps_enabled', COALESCE(sp.gps_enabled, FALSE),
            'notifications_permission_granted', COALESCE(sp.notifications_permission_granted, FALSE),
            'permissions_updated_at', sp.permissions_updated_at,
            'started_at', COALESCE(s.started_at, s.check_in_at),
            'ended_at', COALESCE(s.ended_at, s.check_out_at),
            'total_hours', s.total_hours,
            'start_distance_meters', COALESCE(s.start_distance_meters, s.check_in_distance_meters),
            'end_distance_meters', COALESCE(s.end_distance_meters, s.check_out_distance_meters),
            'checks_total', 3,
            'checks_completed', s.checks_completed,
            'checks_passed', s.checks_passed,
            'checks_outside', s.checks_outside,
            'checks_failed', s.checks_failed,
            'checks_missed', s.checks_missed,
            'summary_json', s.summary_json,
            'checks', COALESCE((
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id', vs.id,
                        'check_index', vs.check_index,
                        'status', vs.status,
                        'result_state', vs.result_state,
                        'distance_meters', vs.distance_meters,
                        'window_start', vs.window_start,
                        'window_end', vs.window_end,
                        'completed_at', vs.completed_at,
                        'cancelled_at', vs.cancelled_at,
                        'failure_reason', vs.failure_reason
                    ) ORDER BY vs.check_index ASC
                )
                FROM public.verification_schedules vs
                WHERE vs.session_id = s.id
                   OR (vs.session_id IS NULL AND vs.student_id = s.student_id AND vs.target_date = s.session_date AND vs.check_index BETWEEN 1 AND 3)
            ), '[]'::jsonb)
        )
        ORDER BY (s.session_status = 'ACTIVE') DESC, COALESCE(s.started_at, s.check_in_at, s.created_at) DESC
    ), '[]'::jsonb)
    INTO v_sessions
    FROM public.attendance_sessions s
    JOIN public.profiles sp ON sp.id = s.student_id
    WHERE (p_target_date IS NULL OR s.session_date = p_target_date)
      AND (p_department_code IS NULL OR p_department_code = 'ALL' OR sp.department_code = p_department_code)
      AND (
          v_role IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
          OR (
              v_role = 'mentor'
              AND (
                  (v_caller_prof.mentor_id IS NOT NULL AND sp.mentor_id = v_caller_prof.mentor_id)
                  OR EXISTS (
                      SELECT 1 FROM public.internship_assignments ia
                      WHERE ia.student_id = sp.id AND ia.mentor_id = v_uid AND ia.status = 'active'
                  )
              )
          )
      );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', lv.id,
            'session_id', lv.session_id,
            'student_id', lv.student_id,
            'student_name', sp.full_name,
            'register_number', sp.student_id,
            'event_type', lv.event_type,
            'verification_result', lv.verification_result,
            'distance_meters', lv.distance_to_center_meters,
            'remarks', lv.remarks,
            'verified_at', COALESCE(lv.verified_at, lv.created_at)
        )
        ORDER BY COALESCE(lv.verified_at, lv.created_at) DESC
    ), '[]'::jsonb)
    INTO v_alerts
    FROM (
        SELECT * FROM public.location_verifications
        WHERE verification_result IN ('OUTSIDE_GEOFENCE', 'OUTSIDE', 'GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE', 'MISSED')
        ORDER BY COALESCE(verified_at, created_at) DESC
        LIMIT 50
    ) lv
    JOIN public.profiles sp ON sp.id = lv.student_id
    WHERE v_role IN ('hod', 'admin', 'super_admin', 'platform_super_admin')
       OR (
           v_role = 'mentor'
           AND (
               (v_caller_prof.mentor_id IS NOT NULL AND sp.mentor_id = v_caller_prof.mentor_id)
               OR EXISTS (
                   SELECT 1 FROM public.internship_assignments ia
                   WHERE ia.student_id = sp.id AND ia.mentor_id = v_uid AND ia.status = 'active'
               )
           )
       );

    RETURN jsonb_build_object(
        'sessions', v_sessions,
        'alerts', v_alerts,
        'geofence', public.get_canonical_geofence()
    );
END;
$$;



-- >>> FILE: 010_hod_notice_board.sql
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


-- >>> FILE: 011_student_assigned_geofence.sql
-- =============================================================================
-- Migration 011: Per-Student Assigned Geofence Resolution
-- =============================================================================
-- Ensures that when an Admin or HOD updates a student's assigned internship
-- location (`public.students.location_id`), all geofence attendance RPCs
-- (`start_internship_session`, `submit_geofence_check_result`,
-- `end_internship_session`, `get_student_attendance_session_progress`)
-- evaluate against the student's assigned active location, falling back to
-- the permanent SMVMCH Hospital geofence only when no custom location is set.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.get_student_geofence(
    p_student_profile_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
AS $$
DECLARE
    v_profile RECORD;
    v_loc_id_text TEXT := NULL;
    v_loc RECORD;
BEGIN
    IF p_student_profile_id IS NOT NULL THEN
        SELECT id, student_id, email
        INTO v_profile
        FROM public.profiles
        WHERE id = p_student_profile_id
        LIMIT 1;

        SELECT NULLIF(TRIM(s.location_id), '')
        INTO v_loc_id_text
        FROM public.students s
        WHERE s.profile_id = p_student_profile_id
           OR (
               v_profile.student_id IS NOT NULL
               AND TRIM(v_profile.student_id) <> ''
               AND (
                   LOWER(COALESCE(s.student_id, '')) = LOWER(TRIM(v_profile.student_id))
                   OR LOWER(COALESCE(s.register_number, '')) = LOWER(TRIM(v_profile.student_id))
               )
           )
           OR (
               v_profile.email IS NOT NULL
               AND TRIM(v_profile.email) <> ''
               AND LOWER(COALESCE(s.email, '')) = LOWER(TRIM(v_profile.email))
           )
        ORDER BY
            (s.profile_id = p_student_profile_id) DESC,
            s.updated_at DESC NULLS LAST,
            s.created_at DESC NULLS LAST
        LIMIT 1;
    END IF;

    IF v_loc_id_text = 'loc-smvmch-permanent-001' THEN
        v_loc_id_text := 'c0000000-0000-0000-0000-000000000099';
    END IF;

    IF v_loc_id_text IS NOT NULL THEN
        SELECT id, location_name, company_name, address, latitude, longitude,
               geofence_radius_meters, monitoring_start_time, monitoring_end_time,
               is_permanent_institutional
        INTO v_loc
        FROM public.internship_locations
        WHERE id::TEXT = v_loc_id_text
          AND is_active = TRUE
        LIMIT 1;

        IF FOUND THEN
            RETURN jsonb_build_object(
                'id', v_loc.id,
                'location_name', v_loc.location_name,
                'company_name', v_loc.company_name,
                'address', v_loc.address,
                'latitude', v_loc.latitude,
                'longitude', v_loc.longitude,
                'geofence_radius_meters', COALESCE(v_loc.geofence_radius_meters, 150.0),
                'monitoring_start_time', COALESCE(v_loc.monitoring_start_time, '08:00:00'::TIME),
                'monitoring_end_time', COALESCE(v_loc.monitoring_end_time, '18:00:00'::TIME),
                'is_permanent_institutional', COALESCE(v_loc.is_permanent_institutional, false)
            );
        END IF;
    END IF;

    RETURN public.get_canonical_geofence();
END;
$$;

-- Update start_internship_session to evaluate against the student's assigned geofence
CREATE OR REPLACE FUNCTION public.start_internship_session(
    p_latitude DOUBLE PRECISION,
    p_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION DEFAULT 15.0,
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_duration_minutes INT DEFAULT 480,
    p_failure_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_today DATE := (v_now AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_profile RECORD;
    v_assignment RECORD;
    v_existing RECORD;
    v_geofence JSONB;
    v_loc_id UUID;
    v_loc_name TEXT;
    v_target_lat DOUBLE PRECISION;
    v_target_lng DOUBLE PRECISION;
    v_radius DOUBLE PRECISION := 150.0;
    v_mon_start TIME := '08:00:00'::TIME;
    v_mon_end TIME := '18:00:00'::TIME;
    v_distance DOUBLE PRECISION := NULL;
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_session public.attendance_sessions;
    v_duration INT;
    v_lead_minutes INT;
    v_usable_minutes INT;
    v_stratum_minutes DOUBLE PRECISION;
    v_min_gap_minutes DOUBLE PRECISION;
    v_window_minutes INT;
    v_prev_end DOUBLE PRECISION := 0;
    v_stratum_start DOUBLE PRECISION;
    v_earliest DOUBLE PRECISION;
    v_latest DOUBLE PRECISION;
    v_chosen_start DOUBLE PRECISION;
    v_sched_ts TIMESTAMPTZ;
    v_end_ts TIMESTAMPTZ;
    v_i INT;
    v_checks JSONB;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required to start internship session.';
    END IF;

    SELECT id, role, full_name, department_code, institution_id, mentor_id, is_active
    INTO v_profile
    FROM public.profiles
    WHERE id = v_uid
    LIMIT 1;

    IF NOT FOUND OR NOT v_profile.is_active THEN
        RAISE EXCEPTION 'FORBIDDEN: Active institutional profile is required.';
    END IF;

    SELECT id, session_status, session_date, started_at, ended_at
    INTO v_existing
    FROM public.attendance_sessions
    WHERE student_id = v_uid
      AND (session_status = 'ACTIVE' OR session_date = v_today)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;

    IF FOUND THEN
        IF v_existing.session_status = 'ACTIVE' THEN
            RAISE EXCEPTION 'ACTIVE_SESSION_EXISTS: An active internship session is already running.';
        ELSIF v_existing.session_status = 'COMPLETED' AND v_existing.session_date = v_today THEN
            RAISE EXCEPTION 'SESSION_ALREADY_COMPLETED: Today''s internship session is already completed and cannot be restarted.';
        END IF;
    END IF;

    -- Resolve the student's assigned active geofence (falls back to permanent SMVMCH Hospital)
    v_geofence := public.get_student_geofence(v_uid);
    v_loc_id := COALESCE((v_geofence->>'id')::UUID, 'c0000000-0000-0000-0000-000000000099'::uuid);
    v_loc_name := COALESCE(v_geofence->>'location_name', 'Sri Manakula Vinayagar Medical College and Hospital (SMVMCH)');
    v_target_lat := COALESCE((v_geofence->>'latitude')::DOUBLE PRECISION, 11.9213856);
    v_target_lng := COALESCE((v_geofence->>'longitude')::DOUBLE PRECISION, 79.6282350);
    v_radius := COALESCE((v_geofence->>'geofence_radius_meters')::DOUBLE PRECISION, 150.0);
    v_mon_start := COALESCE((v_geofence->>'monitoring_start_time')::TIME, '08:00:00'::TIME);
    v_mon_end := COALESCE((v_geofence->>'monitoring_end_time')::TIME, '18:00:00'::TIME);

    SELECT id, location_id
    INTO v_assignment
    FROM public.internship_assignments
    WHERE student_id = v_uid AND status = 'active'
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT COALESCE(p_permission_granted, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'PERMISSION_DENIED', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'Location permission denied when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'permission_denied', 'TECHNICAL_FAILURE',
            'Session Start Permission Denied: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session without location permission.',
            jsonb_build_object('result_state', 'PERMISSION_DENIED')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'PERMISSION_DENIED',
            'message', 'PERMISSION_DENIED: Grant location permission and enable GPS to start your internship session.'
        );
    END IF;

    IF COALESCE(p_is_mock_location, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, true,
            'spoof_detected', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            'Mock GPS provider rejected at session start.', v_now
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'MOCK_LOCATION_DETECTED',
            'message', 'MOCK_LOCATION_DETECTED: Physical device GPS is required to start your internship session.'
        );
    END IF;

    IF NOT COALESCE(p_gps_available, false) OR p_latitude IS NULL OR p_longitude IS NULL THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'GPS unavailable when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'gps_disabled', 'TECHNICAL_FAILURE',
            'Session Start GPS Unavailable: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session with GPS disabled or unavailable.',
            jsonb_build_object('result_state', 'GPS_UNAVAILABLE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'GPS_UNAVAILABLE',
            'message', 'GPS_UNAVAILABLE: Enable GPS/Location services to start your internship session.'
        );
    END IF;

    -- Compute Haversine distance against student's assigned geofence center
    v_dlat := radians(p_latitude - v_target_lat);
    v_dlon := radians(p_longitude - v_target_lng);
    v_a := sin(v_dlat / 2)^2 + cos(radians(v_target_lat)) * cos(radians(p_latitude)) * sin(v_dlon / 2)^2;
    v_distance := ROUND((6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a)))::numeric, 2)::DOUBLE PRECISION;

    IF v_distance > v_radius THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, captured_latitude, captured_longitude,
            accuracy_meters, distance_to_center_meters, geofence_radius_meters,
            is_within_geofence, is_mock_location, status, verification_result,
            connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, p_latitude, p_longitude,
            p_accuracy_meters, v_distance, v_radius,
            false, false, 'out_of_bounds', 'OUTSIDE_GEOFENCE',
            COALESCE(p_connectivity_status, 'WIFI'),
            'Start session blocked: ' || ROUND(v_distance)::TEXT || 'm from ' || v_loc_name || ' (limit ' || ROUND(v_radius)::TEXT || 'm).',
            v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'outside_geofence_start_attempt', 'VIOLATION',
            'Out-of-Bounds Start Blocked: ' || v_profile.full_name,
            v_profile.full_name || ' tried starting an internship session ' || ROUND(v_distance)::TEXT || 'm away from ' || v_loc_name || ' (allowed radius: ' || ROUND(v_radius)::TEXT || 'm).',
            jsonb_build_object('distance_meters', v_distance, 'radius_meters', v_radius, 'location_name', v_loc_name, 'result_state', 'OUTSIDE_GEOFENCE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'OUTSIDE_GEOFENCE',
            'distance_meters', v_distance,
            'radius_meters', v_radius,
            'geofence', v_geofence,
            'message', 'OUTSIDE_GEOFENCE: You must be inside ' || v_loc_name || ' (' || ROUND(v_radius)::INT || ' m radius) to start a session. Current distance: ' || ROUND(v_distance)::INT || ' m.'
        );
    END IF;

    INSERT INTO public.attendance_sessions (
        institution_id, assignment_id, student_id, student_name, department_code,
        session_date, check_in_at, started_at, scheduled_start_time, scheduled_end_time,
        check_in_location_id, location_name, status, session_status, is_verified,
        geofence_status, check_in_distance_meters, start_distance_meters,
        checks_total, checks_completed, checks_passed, checks_outside, checks_failed, checks_missed,
        created_by, updated_by
    ) VALUES (
        COALESCE(v_profile.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
        v_assignment.id,
        v_uid,
        v_profile.full_name,
        COALESCE(v_profile.department_code, 'ALLIED'),
        v_today,
        v_now,
        v_now,
        v_mon_start,
        v_mon_end,
        v_loc_id,
        v_loc_name,
        'present',
        'ACTIVE',
        true,
        'verified',
        v_distance,
        v_distance,
        3, 0, 0, 0, 0, 0,
        v_uid, v_uid
    )
    RETURNING * INTO v_session;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at, captured_latitude, captured_longitude,
        accuracy_meters, distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_session.id, v_assignment.id, v_uid,
        v_loc_id,
        'session_start', v_now, v_now, p_latitude, p_longitude,
        p_accuracy_meters, v_distance, v_radius,
        true, false, 'verified', 'WITHIN_GEOFENCE',
        COALESCE(p_connectivity_status, 'WIFI'),
        'Internship session started inside ' || v_loc_name || ' (' || ROUND(v_distance)::TEXT || 'm).',
        v_now
    );

    DELETE FROM public.verification_schedules
    WHERE student_id = v_uid AND target_date = v_today AND completed_at IS NULL;

    v_duration := GREATEST(45, LEAST(COALESCE(p_duration_minutes, 480), 720));
    v_window_minutes := CASE WHEN v_duration >= 120 THEN 15 ELSE 10 END;
    v_lead_minutes := GREATEST(3, LEAST(15, FLOOR(v_duration * 0.04)::INT));
    v_usable_minutes := GREATEST(30, v_duration - v_lead_minutes - v_window_minutes);
    v_stratum_minutes := v_usable_minutes::DOUBLE PRECISION / 3.0;
    v_min_gap_minutes := GREATEST(5.0, LEAST(25.0, v_stratum_minutes * 0.30));
    v_prev_end := v_lead_minutes::DOUBLE PRECISION;

    FOR v_i IN 1..3 LOOP
        v_stratum_start := v_lead_minutes::DOUBLE PRECISION + ((v_i - 1) * v_stratum_minutes);
        v_earliest := CASE WHEN v_i = 1 THEN v_stratum_start ELSE GREATEST(v_stratum_start, v_prev_end + v_min_gap_minutes) END;
        v_latest := LEAST(v_lead_minutes::DOUBLE PRECISION + (v_i * v_stratum_minutes) - v_window_minutes, (v_duration - v_window_minutes)::DOUBLE PRECISION);
        IF v_latest < v_earliest THEN
            v_latest := v_earliest;
        END IF;

        v_chosen_start := v_earliest + (random() * GREATEST(0.0, v_latest - v_earliest));
        v_prev_end := v_chosen_start + v_window_minutes;

        v_sched_ts := v_now + (FLOOR(v_chosen_start * 60)::INT || ' seconds')::INTERVAL + (FLOOR(random() * 45)::INT || ' seconds')::INTERVAL;
        v_end_ts := v_sched_ts + (v_window_minutes || ' minutes')::INTERVAL;

        INSERT INTO public.verification_schedules (
            id, session_id, assignment_id, student_id, target_date, check_index,
            scheduled_for, window_start, window_end, status, created_by
        ) VALUES (
            gen_random_uuid(), v_session.id, v_assignment.id, v_uid, v_today, v_i,
            v_sched_ts, v_sched_ts, v_end_ts, 'SCHEDULED', v_uid
        );
    END LOOP;

    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        v_session.institution_id, v_uid::TEXT, v_profile.role, 'INTERNSHIP_SESSION_STARTED',
        'AttendanceSession', v_session.id::TEXT, 'AttendanceSession', v_session.id::TEXT,
        jsonb_build_object('started_at', v_now, 'distance_meters', v_distance, 'location_id', v_loc_id, 'location_name', v_loc_name, 'checks_scheduled', 3),
        'SUCCESS'
    );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', vs.id,
            'check_index', vs.check_index,
            'status', vs.status,
            'result_state', vs.result_state,
            'distance_meters', vs.distance_meters,
            'completed_at', vs.completed_at,
            'failure_reason', vs.failure_reason,
            'window_start', NULL,
            'window_end', NULL
        ) ORDER BY vs.check_index ASC
    ), '[]'::jsonb)
    INTO v_checks
    FROM public.verification_schedules vs
    WHERE vs.session_id = v_session.id;

    RETURN jsonb_build_object(
        'started', true,
        'session', jsonb_build_object(
            'id', v_session.id,
            'student_id', v_session.student_id,
            'session_date', v_session.session_date,
            'session_status', v_session.session_status,
            'started_at', v_session.started_at,
            'ended_at', v_session.ended_at,
            'start_distance_meters', v_session.start_distance_meters,
            'checks_total', 3,
            'checks_completed', 0
        ),
        'geofence', v_geofence,
        'checks', v_checks
    );
END;
$$;

-- Update submit_geofence_check_result to evaluate against the student's assigned geofence
CREATE OR REPLACE FUNCTION public.submit_geofence_check_result(
    p_schedule_id UUID,
    p_captured_latitude DOUBLE PRECISION,
    p_captured_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION,
    p_timestamp TIMESTAMPTZ DEFAULT timezone('utc'::text, now()),
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_failure_reason TEXT DEFAULT NULL,
    p_network_unavailable BOOLEAN DEFAULT false
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_sched RECORD;
    v_session RECORD;
    v_profile RECORD;
    v_geofence JSONB;
    v_loc_id UUID;
    v_loc_name TEXT;
    v_target_lat DOUBLE PRECISION;
    v_target_lng DOUBLE PRECISION;
    v_distance_meters DOUBLE PRECISION := NULL;
    v_radius_meters DOUBLE PRECISION := 150.0;
    v_result_state TEXT;
    v_status TEXT;
    v_ver_status TEXT;
    v_message TEXT;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_ver_id UUID;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    SELECT * INTO v_sched FROM public.verification_schedules WHERE id = p_schedule_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_FOUND: Verification check schedule not found.';
    END IF;
    IF v_sched.student_id <> v_caller THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot submit verification check for another student.';
    END IF;

    IF v_sched.status = 'CANCELLED' THEN
        RAISE EXCEPTION 'SESSION_ENDED: Verification check was cancelled when the internship session ended.';
    END IF;

    IF v_sched.session_id IS NOT NULL THEN
        SELECT * INTO v_session FROM public.attendance_sessions WHERE id = v_sched.session_id;
        IF FOUND AND v_session.session_status <> 'ACTIVE' THEN
            RAISE EXCEPTION 'SESSION_ENDED: Cannot submit verification checks on a completed session.';
        END IF;
    END IF;

    IF v_sched.result_state IS NOT NULL AND v_sched.completed_at IS NOT NULL THEN
        RETURN jsonb_build_object(
            'id', v_sched.id,
            'session_id', v_sched.session_id,
            'check_index', v_sched.check_index,
            'result_state', v_sched.result_state,
            'distance_meters', v_sched.distance_meters,
            'idempotent_replay', true,
            'message', 'Check already finalized; duplicate submission ignored.'
        );
    END IF;

    SELECT id, full_name, institution_id INTO v_profile FROM public.profiles WHERE id = v_caller LIMIT 1;

    v_geofence := public.get_student_geofence(v_caller);
    v_loc_id := COALESCE((v_geofence->>'id')::UUID, 'c0000000-0000-0000-0000-000000000099'::uuid);
    v_loc_name := COALESCE(v_geofence->>'location_name', 'SMVMCH geofence');
    v_target_lat := COALESCE((v_geofence->>'latitude')::DOUBLE PRECISION, 11.9213856);
    v_target_lng := COALESCE((v_geofence->>'longitude')::DOUBLE PRECISION, 79.6282350);
    v_radius_meters := COALESCE((v_geofence->>'geofence_radius_meters')::DOUBLE PRECISION, 150.0);

    IF COALESCE(p_network_unavailable, false) OR UPPER(COALESCE(p_connectivity_status, 'WIFI')) = 'OFFLINE' THEN
        v_result_state := 'NETWORK_UNAVAILABLE';
        v_status := 'TECHNICAL_FAILURE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'Network connection unavailable during check window.');
    ELSIF p_timestamp > (v_now + INTERVAL '60 seconds') THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := 'Future-dated GPS timestamp rejected.';
    ELSIF p_timestamp < (v_now - INTERVAL '15 minutes') THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := 'Stale GPS timestamp rejected (exceeded freshness window).';
    ELSIF COALESCE(p_is_mock_location, false) THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'spoof_detected';
        v_message := 'Mock location provider detected. Physical GPS required.';
    ELSIF NOT COALESCE(p_permission_granted, false) THEN
        v_result_state := 'PERMISSION_DENIED';
        v_status := 'TECHNICAL_FAILURE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'Location permission not granted.');
    ELSIF NOT COALESCE(p_gps_available, false) OR p_captured_latitude IS NULL OR p_captured_longitude IS NULL THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'GPS location unavailable.');
    ELSE
        v_dlat := radians(p_captured_latitude - v_target_lat);
        v_dlon := radians(p_captured_longitude - v_target_lng);
        v_a := sin(v_dlat / 2)^2 + cos(radians(v_target_lat)) * cos(radians(p_captured_latitude)) * sin(v_dlon / 2)^2;
        v_distance_meters := ROUND((6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a)))::numeric, 2)::DOUBLE PRECISION;

        IF v_distance_meters <= v_radius_meters THEN
            v_result_state := 'PASS';
            v_status := 'VERIFIED';
            v_ver_status := 'verified';
            v_message := 'PASS: Verified inside ' || v_loc_name || '.';
        ELSE
            v_result_state := 'OUTSIDE';
            v_status := 'VERIFIED';
            v_ver_status := 'out_of_bounds';
            v_message := 'OUTSIDE: Detected outside ' || v_loc_name || '.';
        END IF;
    END IF;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at,
        captured_latitude, captured_longitude, accuracy_meters,
        distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_sched.session_id,
        v_sched.assignment_id,
        v_caller,
        v_loc_id,
        'random_check_' || COALESCE(v_sched.check_index::TEXT, '1'),
        COALESCE(v_sched.window_start, v_now),
        v_now,
        CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN NULL ELSE p_captured_latitude END,
        CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN NULL ELSE p_captured_longitude END,
        p_accuracy_meters,
        v_distance_meters,
        v_radius_meters,
        CASE WHEN v_result_state = 'PASS' THEN true WHEN v_result_state = 'OUTSIDE' THEN false ELSE NULL END,
        COALESCE(p_is_mock_location, false),
        v_ver_status,
        v_result_state,
        COALESCE(p_connectivity_status, 'WIFI'),
        v_message,
        v_now
    )
    RETURNING id INTO v_ver_id;

    UPDATE public.verification_schedules
    SET status = v_status,
        result_state = v_result_state,
        distance_meters = v_distance_meters,
        completed_at = v_now,
        verification_id = v_ver_id,
        connectivity_status = COALESCE(p_connectivity_status, 'WIFI'),
        failure_reason = CASE WHEN v_result_state IN ('PASS', 'OUTSIDE') THEN NULL ELSE v_message END,
        updated_at = v_now
    WHERE id = p_schedule_id;

    IF v_sched.session_id IS NOT NULL THEN
        UPDATE public.attendance_sessions
        SET checks_completed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND completed_at IS NOT NULL),
            checks_passed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('PASS', 'WITHIN_GEOFENCE')),
            checks_outside = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
            checks_failed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
            checks_missed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state = 'MISSED'),
            updated_at = v_now
        WHERE id = v_sched.session_id;
    END IF;

    IF v_result_state = 'OUTSIDE' THEN
        PERFORM public._notify_student_supervisors(
            v_caller, v_profile.institution_id, 'confirmed_outside_geofence', 'VIOLATION',
            'Geofence Violation (Check #' || v_sched.check_index || '): ' || COALESCE(v_profile.full_name, 'Student'),
            COALESCE(v_profile.full_name, 'Student') || ' verified OUTSIDE ' || v_loc_name || ' (' || ROUND(v_distance_meters)::TEXT || 'm vs ' || ROUND(v_radius_meters)::TEXT || 'm limit).',
            jsonb_build_object('session_id', v_sched.session_id, 'schedule_id', v_sched.id, 'check_index', v_sched.check_index, 'distance_meters', v_distance_meters, 'radius_meters', v_radius_meters, 'location_name', v_loc_name)
        );
    ELSIF v_result_state IN ('GPS_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE') THEN
        PERFORM public._notify_student_supervisors(
            v_caller,
            v_profile.institution_id,
            CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN 'permission_denied' WHEN v_result_state = 'NETWORK_UNAVAILABLE' THEN 'network_unavailable' ELSE 'gps_disabled' END,
            'TECHNICAL_FAILURE',
            'Verification Alert (' || v_result_state || '): ' || COALESCE(v_profile.full_name, 'Student'),
            COALESCE(v_profile.full_name, 'Student') || ' encountered ' || v_result_state || ' on Check #' || v_sched.check_index || ': ' || v_message,
            jsonb_build_object('session_id', v_sched.session_id, 'schedule_id', v_sched.id, 'check_index', v_sched.check_index, 'result_state', v_result_state)
        );
    END IF;

    RETURN jsonb_build_object(
        'id', v_sched.id,
        'session_id', v_sched.session_id,
        'check_index', v_sched.check_index,
        'result_state', v_result_state,
        'distance_meters', v_distance_meters,
        'geofence_radius_meters', v_radius_meters,
        'verified_at', v_now,
        'idempotent_replay', false,
        'message', v_message
    );
END;
$$ LANGUAGE plpgsql;

-- Update end_internship_session to compute checkout distance against the student's assigned geofence
CREATE OR REPLACE FUNCTION public.end_internship_session(
    p_session_id UUID DEFAULT NULL,
    p_latitude DOUBLE PRECISION DEFAULT NULL,
    p_longitude DOUBLE PRECISION DEFAULT NULL,
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_role TEXT;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_session public.attendance_sessions;
    v_geofence JSONB;
    v_loc_id UUID;
    v_target_lat DOUBLE PRECISION;
    v_target_lng DOUBLE PRECISION;
    v_radius DOUBLE PRECISION := 150.0;
    v_distance DOUBLE PRECISION := NULL;
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_cancelled INT := 0;
    v_passed INT := 0;
    v_outside INT := 0;
    v_failed INT := 0;
    v_missed INT := 0;
    v_hours NUMERIC(5,2);
    v_final_status TEXT;
    v_summary JSONB;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;
    v_role := public.get_auth_user_role();

    SELECT * INTO v_session
    FROM public.attendance_sessions
    WHERE (p_session_id IS NOT NULL AND id = p_session_id)
       OR (p_session_id IS NULL AND student_id = v_uid AND session_status = 'ACTIVE')
    ORDER BY created_at DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'NO_ACTIVE_SESSION: No internship session found to end.';
    END IF;

    IF v_session.student_id <> v_uid AND v_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot end another student''s internship session.';
    END IF;

    IF v_session.session_status = 'COMPLETED' THEN
        RAISE EXCEPTION 'SESSION_ALREADY_COMPLETED: Internship session has already ended.';
    END IF;

    v_geofence := public.get_student_geofence(v_session.student_id);
    v_loc_id := COALESCE((v_geofence->>'id')::UUID, 'c0000000-0000-0000-0000-000000000099'::uuid);
    v_target_lat := COALESCE((v_geofence->>'latitude')::DOUBLE PRECISION, 11.9213856);
    v_target_lng := COALESCE((v_geofence->>'longitude')::DOUBLE PRECISION, 79.6282350);
    v_radius := COALESCE((v_geofence->>'geofence_radius_meters')::DOUBLE PRECISION, 150.0);

    IF p_latitude IS NOT NULL AND p_longitude IS NOT NULL AND p_gps_available AND p_permission_granted THEN
        v_dlat := radians(p_latitude - v_target_lat);
        v_dlon := radians(p_longitude - v_target_lng);
        v_a := sin(v_dlat / 2)^2 + cos(radians(v_target_lat)) * cos(radians(p_latitude)) * sin(v_dlon / 2)^2;
        v_distance := ROUND((6371000.0 * 2.0 * atan2(sqrt(v_a), sqrt(1.0 - v_a)))::numeric, 2)::DOUBLE PRECISION;
    END IF;

    WITH cancelled_rows AS (
        UPDATE public.verification_schedules
        SET status = 'CANCELLED',
            cancelled_at = v_now,
            failure_reason = 'Cancelled automatically upon student session end.',
            updated_at = v_now
        WHERE session_id = v_session.id
          AND status IN ('SCHEDULED', 'OPEN')
          AND completed_at IS NULL
        RETURNING id
    )
    SELECT COUNT(*) INTO v_cancelled FROM cancelled_rows;

    SELECT
        COUNT(*) FILTER (WHERE result_state IN ('PASS', 'WITHIN_GEOFENCE')),
        COUNT(*) FILTER (WHERE result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
        COUNT(*) FILTER (WHERE result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
        COUNT(*) FILTER (WHERE result_state = 'MISSED')
    INTO v_passed, v_outside, v_failed, v_missed
    FROM public.verification_schedules
    WHERE session_id = v_session.id;

    v_hours := ROUND(GREATEST(0.0, EXTRACT(EPOCH FROM (v_now - COALESCE(v_session.started_at, v_session.check_in_at, v_now))) / 3600.0)::numeric, 2);

    IF v_outside > 0 THEN
        v_final_status := 'absent';
    ELSIF v_failed > 0 OR v_missed > 0 THEN
        v_final_status := 'flagged';
    ELSIF v_passed = 3 THEN
        v_final_status := 'present';
    ELSE
        v_final_status := 'half_day';
    END IF;

    v_summary := jsonb_build_object(
        'session_status', 'COMPLETED',
        'attendance_outcome', UPPER(v_final_status),
        'started_at', COALESCE(v_session.started_at, v_session.check_in_at),
        'ended_at', v_now,
        'total_hours', v_hours,
        'checks_total', 3,
        'checks_completed', v_passed + v_outside + v_failed + v_missed,
        'passed_count', v_passed,
        'outside_count', v_outside,
        'failed_count', v_failed,
        'missed_count', v_missed,
        'cancelled_count', v_cancelled
    );

    UPDATE public.attendance_sessions
    SET session_status = 'COMPLETED',
        ended_at = v_now,
        check_out_at = v_now,
        check_out_location_id = v_loc_id,
        end_distance_meters = v_distance,
        check_out_distance_meters = v_distance,
        total_hours = v_hours,
        status = v_final_status,
        checks_completed = v_passed + v_outside + v_failed + v_missed,
        checks_passed = v_passed,
        checks_outside = v_outside,
        checks_failed = v_failed,
        checks_missed = v_missed,
        summary_json = v_summary,
        updated_by = v_uid,
        updated_at = v_now
    WHERE id = v_session.id
    RETURNING * INTO v_session;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at, captured_latitude, captured_longitude,
        distance_to_center_meters, is_within_geofence, is_mock_location,
        status, verification_result, remarks, verified_at
    ) VALUES (
        v_session.id, v_session.assignment_id, v_session.student_id,
        v_loc_id,
        'session_end', v_now, v_now, p_latitude, p_longitude,
        v_distance,
        CASE WHEN v_distance IS NULL THEN NULL ELSE (v_distance <= v_radius) END,
        false, 'verified', 'SESSION_ENDED',
        'Session completed (' || v_hours::TEXT || 'h; passed=' || v_passed || ', cancelled=' || v_cancelled || ').',
        v_now
    );

    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        v_session.institution_id, v_uid::TEXT, v_role, 'INTERNSHIP_SESSION_ENDED',
        'AttendanceSession', v_session.id::TEXT, 'AttendanceSession', v_session.id::TEXT,
        v_summary, 'SUCCESS'
    );

    RETURN jsonb_build_object(
        'session', row_to_json(v_session),
        'summary', v_summary
    );
END;
$$;

-- Update get_student_attendance_session_progress to return the student's assigned geofence
CREATE OR REPLACE FUNCTION public.get_student_attendance_session_progress(
    p_student_id UUID,
    p_target_date DATE DEFAULT CURRENT_DATE
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_is_student BOOLEAN;
    v_session public.attendance_sessions;
    v_has_session BOOLEAN := false;
    v_checks JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_inside INT := 0;
    v_outside INT := 0;
    v_tech_fail INT := 0;
    v_missed INT := 0;
    v_cancelled INT := 0;
    v_final_status TEXT := 'NOT_STARTED';
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    v_is_student := (v_caller_role = 'student' OR (v_caller = p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin')));

    IF v_caller <> p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Unauthorized access to student verification progress.';
    END IF;

    SELECT * INTO v_session
    FROM public.attendance_sessions
    WHERE student_id = p_student_id
      AND (session_status = 'ACTIVE' OR session_date = p_target_date)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;
    v_has_session := FOUND;

    IF v_has_session AND v_session.session_status = 'ACTIVE' THEN
        PERFORM public.process_due_verification_checks(v_session.id);
        SELECT * INTO v_session FROM public.attendance_sessions WHERE id = v_session.id;
    END IF;

    SELECT
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', s.id,
                'session_id', s.session_id,
                'check_index', s.check_index,
                'status', s.status,
                'result_state', s.result_state,
                'distance_meters', s.distance_meters,
                'completed_at', s.completed_at,
                'cancelled_at', s.cancelled_at,
                'failure_reason', s.failure_reason,
                'window_start', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_start END,
                'window_end', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_end END
            )
            ORDER BY s.check_index ASC
        ), '[]'::jsonb),
        COUNT(*),
        COUNT(*) FILTER (WHERE s.result_state IN ('PASS', 'WITHIN_GEOFENCE')),
        COUNT(*) FILTER (WHERE s.result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
        COUNT(*) FILTER (WHERE s.result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
        COUNT(*) FILTER (WHERE s.result_state = 'MISSED'),
        COUNT(*) FILTER (WHERE s.status = 'CANCELLED')
    INTO v_checks, v_total, v_inside, v_outside, v_tech_fail, v_missed, v_cancelled
    FROM public.verification_schedules s
    WHERE (v_has_session AND s.session_id = v_session.id)
       OR (NOT v_has_session AND s.student_id = p_student_id AND s.target_date = p_target_date AND s.check_index BETWEEN 1 AND 3);

    IF NOT v_has_session THEN
        v_final_status := 'NOT_STARTED';
    ELSIF v_session.session_status = 'COMPLETED' THEN
        IF v_outside > 0 THEN v_final_status := 'ABSENT';
        ELSIF v_tech_fail > 0 OR v_missed > 0 THEN v_final_status := 'PENDING_REVIEW';
        ELSIF v_inside = 3 THEN v_final_status := 'PRESENT';
        ELSE v_final_status := 'COMPLETED';
        END IF;
    ELSE
        IF v_outside > 0 THEN v_final_status := 'ABSENT';
        ELSIF v_tech_fail > 0 OR v_missed > 0 THEN v_final_status := 'PENDING_REVIEW';
        ELSIF v_total = 3 AND v_inside = 3 THEN v_final_status := 'PRESENT';
        ELSE v_final_status := 'IN_PROGRESS';
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'student_id', p_student_id,
        'target_date', p_target_date,
        'has_session', v_has_session,
        'session', CASE WHEN v_has_session THEN row_to_json(v_session)::jsonb ELSE NULL END,
        'geofence', public.get_student_geofence(p_student_id),
        'total_checks', CASE WHEN v_has_session THEN 3 ELSE v_total END,
        'completed_checks', v_inside + v_outside + v_tech_fail + v_missed,
        'inside_count', v_inside,
        'outside_count', v_outside,
        'technical_failure_count', v_tech_fail,
        'missed_count', v_missed,
        'cancelled_count', v_cancelled,
        'attendance_status', v_final_status,
        'checks', v_checks
    );
END;
$$ LANGUAGE plpgsql;



-- >>> FILE: 012_hod_manual_schedule_check.sql
-- =============================================================================
-- Migration 012: HOD-Initiated Schedule Check for Specific Students
-- =============================================================================
-- Allows an authorized HOD or Admin to immediately trigger (or schedule at a
-- chosen delay) a geofence verification check for a specific student.
-- - If the student has a pending SCHEDULED check in today's active session,
--   that check is moved to the HOD-requested window (OPEN immediately if delay=0).
-- - Otherwise, a new HOD-initiated spot check is inserted into
--   public.verification_schedules for today.
-- - Notifies the student and writes an immutable audit log entry.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.hod_trigger_student_check(
    p_student_identifier TEXT,
    p_delay_minutes INT DEFAULT 0,
    p_window_minutes INT DEFAULT 15,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_caller_profile RECORD;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_today DATE := (v_now AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_clean_id TEXT := TRIM(COALESCE(p_student_identifier, ''));
    v_student_profile RECORD;
    v_session RECORD;
    v_has_active_session BOOLEAN := false;
    v_pending_sched_id UUID := NULL;
    v_sched public.verification_schedules;
    v_delay INT := GREATEST(0, LEAST(COALESCE(p_delay_minutes, 0), 240));
    v_window INT := GREATEST(5, LEAST(COALESCE(p_window_minutes, 15), 30));
    v_start TIMESTAMPTZ;
    v_end TIMESTAMPTZ;
    v_new_status TEXT;
    v_next_index INT;
    v_action_mode TEXT;
    v_reason_text TEXT;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    IF v_caller_role NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Only an authorized HOD or Admin can trigger a student schedule check.';
    END IF;

    IF v_clean_id = '' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Student identifier is required.';
    END IF;

    SELECT id, full_name, role, institution_id, department_code
    INTO v_caller_profile
    FROM public.profiles
    WHERE id = v_caller
    LIMIT 1;

    -- Resolve target student profile by UUID, student_id, register_number, or email
    SELECT p.id, p.full_name, p.student_id, p.email, p.department_code, p.institution_id
    INTO v_student_profile
    FROM public.profiles p
    LEFT JOIN public.students s
      ON s.profile_id = p.id
      OR (p.student_id IS NOT NULL AND LOWER(COALESCE(s.student_id, '')) = LOWER(p.student_id))
      OR (p.email IS NOT NULL AND LOWER(COALESCE(s.email, '')) = LOWER(p.email))
    WHERE p.role = 'student'
      AND (
          p.id::TEXT = v_clean_id
          OR LOWER(COALESCE(p.student_id, '')) = LOWER(v_clean_id)
          OR LOWER(COALESCE(p.email, '')) = LOWER(v_clean_id)
          OR LOWER(COALESCE(s.student_id, '')) = LOWER(v_clean_id)
          OR LOWER(COALESCE(s.register_number, '')) = LOWER(v_clean_id)
      )
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'STUDENT_NOT_FOUND: No active student profile found for "%".', v_clean_id;
    END IF;

    -- Check if student has an active session today
    SELECT *
    INTO v_session
    FROM public.attendance_sessions
    WHERE student_id = v_student_profile.id
      AND session_status = 'ACTIVE'
    ORDER BY created_at DESC
    LIMIT 1;
    v_has_active_session := FOUND;

    v_start := v_now + (v_delay || ' minutes')::INTERVAL;
    v_end := v_start + (v_window || ' minutes')::INTERVAL;
    v_new_status := CASE WHEN v_delay = 0 THEN 'OPEN' ELSE 'SCHEDULED' END;
    v_reason_text := NULLIF(TRIM(COALESCE(p_reason, '')), '');

    -- If the student has an existing pending SCHEDULED check in today's active session, pull/update it
    IF v_has_active_session THEN
        SELECT id
        INTO v_pending_sched_id
        FROM public.verification_schedules
        WHERE session_id = v_session.id
          AND status = 'SCHEDULED'
          AND completed_at IS NULL
        ORDER BY check_index ASC
        LIMIT 1
        FOR UPDATE;
    END IF;

    IF v_pending_sched_id IS NOT NULL THEN
        UPDATE public.verification_schedules
        SET scheduled_for = v_start,
            window_start = v_start,
            window_end = v_end,
            status = v_new_status,
            failure_reason = NULL,
            updated_at = v_now
        WHERE id = v_pending_sched_id
        RETURNING * INTO v_sched;

        v_action_mode := CASE WHEN v_delay = 0 THEN 'TRIGGERED_EXISTING_NOW' ELSE 'RESCHEDULED_EXISTING' END;
    ELSE
        SELECT COALESCE(MAX(check_index), 0) + 1
        INTO v_next_index
        FROM public.verification_schedules
        WHERE student_id = v_student_profile.id
          AND target_date = v_today;

        INSERT INTO public.verification_schedules (
            id, session_id, assignment_id, student_id, target_date, check_index,
            scheduled_for, window_start, window_end, status, created_by
        ) VALUES (
            gen_random_uuid(),
            CASE WHEN v_has_active_session THEN v_session.id ELSE NULL END,
            CASE WHEN v_has_active_session THEN v_session.assignment_id ELSE NULL END,
            v_student_profile.id,
            v_today,
            v_next_index,
            v_start,
            v_start,
            v_end,
            v_new_status,
            v_caller
        )
        RETURNING * INTO v_sched;

        IF v_has_active_session THEN
            UPDATE public.attendance_sessions
            SET checks_total = GREATEST(COALESCE(checks_total, 3), v_next_index),
                updated_at = v_now
            WHERE id = v_session.id;
        END IF;

        v_action_mode := CASE WHEN v_delay = 0 THEN 'CREATED_SPOT_CHECK_NOW' ELSE 'CREATED_SCHEDULED_CHECK' END;
    END IF;

    -- Notify the student
    INSERT INTO public.notifications (
        institution_id, recipient_id, sender_id, title, message,
        notification_type, category, payload
    ) VALUES (
        COALESCE(v_student_profile.institution_id, v_caller_profile.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
        v_student_profile.id,
        v_caller,
        CASE WHEN v_delay = 0 THEN 'HOD Geofence Check Active Now' ELSE 'HOD Geofence Check Scheduled' END,
        COALESCE(v_caller_profile.full_name, 'Your HOD') ||
            CASE WHEN v_delay = 0
                 THEN ' triggered an immediate geofence verification check (Check #' || v_sched.check_index || ', ' || v_window || ' min window).'
                 ELSE ' scheduled a geofence verification check (Check #' || v_sched.check_index || ') in ' || v_delay || ' min (' || v_window || ' min window).'
            END ||
            CASE WHEN v_reason_text IS NOT NULL THEN ' Note: ' || v_reason_text ELSE '' END,
        'hod_schedule_check',
        'attendance',
        jsonb_build_object(
            'schedule_id', v_sched.id,
            'check_index', v_sched.check_index,
            'action_mode', v_action_mode,
            'delay_minutes', v_delay,
            'window_minutes', v_window,
            'reason', v_reason_text
        )
    );

    -- Write immutable audit log
    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        COALESCE(v_student_profile.institution_id, v_caller_profile.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
        v_caller::TEXT,
        v_caller_role,
        'HOD_MANUAL_SCHEDULE_CHECK',
        'VerificationSchedule',
        v_sched.id::TEXT,
        'VerificationSchedule',
        v_sched.id::TEXT,
        jsonb_build_object(
            'student_profile_id', v_student_profile.id,
            'student_id', v_student_profile.student_id,
            'student_name', v_student_profile.full_name,
            'check_index', v_sched.check_index,
            'status', v_sched.status,
            'window_start', v_sched.window_start,
            'window_end', v_sched.window_end,
            'action_mode', v_action_mode,
            'reason', v_reason_text
        ),
        'SUCCESS'
    );

    RETURN jsonb_build_object(
        'triggered', true,
        'action_mode', v_action_mode,
        'student_profile_id', v_student_profile.id,
        'student_id', COALESCE(v_student_profile.student_id, v_clean_id),
        'student_name', v_student_profile.full_name,
        'schedule', jsonb_build_object(
            'id', v_sched.id,
            'session_id', v_sched.session_id,
            'check_index', v_sched.check_index,
            'status', v_sched.status,
            'window_start', v_sched.window_start,
            'window_end', v_sched.window_end
        ),
        'message', CASE WHEN v_delay = 0
            THEN 'Check #' || v_sched.check_index || ' is now OPEN for ' || v_student_profile.full_name || ' (' || v_window || ' min window).'
            ELSE 'Check #' || v_sched.check_index || ' scheduled for ' || v_student_profile.full_name || ' in ' || v_delay || ' min.'
        END
    );
END;
$$;

-- Ensure get_student_attendance_session_progress includes HOD-initiated spot checks (>3 or pre-session)
CREATE OR REPLACE FUNCTION public.get_student_attendance_session_progress(
    p_student_id UUID,
    p_target_date DATE DEFAULT CURRENT_DATE
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_caller_role TEXT;
    v_is_student BOOLEAN;
    v_session public.attendance_sessions;
    v_has_session BOOLEAN := false;
    v_checks JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_inside INT := 0;
    v_outside INT := 0;
    v_tech_fail INT := 0;
    v_missed INT := 0;
    v_cancelled INT := 0;
    v_final_status TEXT := 'NOT_STARTED';
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    v_caller_role := public.get_auth_user_role();
    v_is_student := (v_caller_role = 'student' OR (v_caller = p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin')));

    IF v_caller <> p_student_id AND v_caller_role NOT IN ('mentor', 'hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'FORBIDDEN: Unauthorized access to student verification progress.';
    END IF;

    SELECT * INTO v_session
    FROM public.attendance_sessions
    WHERE student_id = p_student_id
      AND (session_status = 'ACTIVE' OR session_date = p_target_date)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;
    v_has_session := FOUND;

    IF v_has_session AND v_session.session_status = 'ACTIVE' THEN
        PERFORM public.process_due_verification_checks(v_session.id);
        SELECT * INTO v_session FROM public.attendance_sessions WHERE id = v_session.id;
    END IF;

    SELECT
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', s.id,
                'session_id', s.session_id,
                'check_index', s.check_index,
                'status', s.status,
                'result_state', s.result_state,
                'distance_meters', s.distance_meters,
                'completed_at', s.completed_at,
                'cancelled_at', s.cancelled_at,
                'failure_reason', s.failure_reason,
                'window_start', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_start END,
                'window_end', CASE WHEN v_is_student AND s.status = 'SCHEDULED' THEN NULL ELSE s.window_end END
            )
            ORDER BY s.check_index ASC
        ), '[]'::jsonb),
        COUNT(*),
        COUNT(*) FILTER (WHERE s.result_state IN ('PASS', 'WITHIN_GEOFENCE')),
        COUNT(*) FILTER (WHERE s.result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
        COUNT(*) FILTER (WHERE s.result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
        COUNT(*) FILTER (WHERE s.result_state = 'MISSED'),
        COUNT(*) FILTER (WHERE s.status = 'CANCELLED')
    INTO v_checks, v_total, v_inside, v_outside, v_tech_fail, v_missed, v_cancelled
    FROM public.verification_schedules s
    WHERE (v_has_session AND s.session_id = v_session.id)
       OR (NOT v_has_session AND s.student_id = p_student_id AND s.target_date = p_target_date);

    IF NOT v_has_session THEN
        v_final_status := 'NOT_STARTED';
    ELSIF v_session.session_status = 'COMPLETED' THEN
        IF v_outside > 0 THEN v_final_status := 'ABSENT';
        ELSIF v_tech_fail > 0 OR v_missed > 0 THEN v_final_status := 'PENDING_REVIEW';
        ELSIF v_inside >= GREATEST(3, v_total) THEN v_final_status := 'PRESENT';
        ELSE v_final_status := 'COMPLETED';
        END IF;
    ELSE
        IF v_outside > 0 THEN v_final_status := 'ABSENT';
        ELSIF v_tech_fail > 0 OR v_missed > 0 THEN v_final_status := 'PENDING_REVIEW';
        ELSIF v_total >= 3 AND v_inside >= v_total THEN v_final_status := 'PRESENT';
        ELSE v_final_status := 'IN_PROGRESS';
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'student_id', p_student_id,
        'target_date', p_target_date,
        'has_session', v_has_session,
        'session', CASE WHEN v_has_session THEN row_to_json(v_session)::jsonb ELSE NULL END,
        'geofence', public.get_student_geofence(p_student_id),
        'total_checks', CASE WHEN v_has_session THEN GREATEST(3, v_total) ELSE v_total END,
        'completed_checks', v_inside + v_outside + v_tech_fail + v_missed,
        'inside_count', v_inside,
        'outside_count', v_outside,
        'technical_failure_count', v_tech_fail,
        'missed_count', v_missed,
        'cancelled_count', v_cancelled,
        'attendance_status', v_final_status,
        'checks', v_checks
    );
END;
$$ LANGUAGE plpgsql;



-- >>> FILE: 013_allow_location_delete_fk_set_null.sql
-- =============================================================================
-- Migration 013: Allow FK ON DELETE SET NULL on location_verifications.location_id
-- =============================================================================
-- Preserves full immutability of location_verifications telemetry/results while
-- allowing non-permanent internship_locations to be deleted cleanly when
-- PostgreSQL cascades ON DELETE SET NULL to location_verifications.location_id.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.fn_protect_location_verifications_immutable()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'UPDATE'
       AND OLD.location_id IS NOT NULL
       AND NEW.location_id IS NULL
       AND NEW.student_id IS NOT DISTINCT FROM OLD.student_id
       AND NEW.session_id IS NOT DISTINCT FROM OLD.session_id
       AND NEW.event_type IS NOT DISTINCT FROM OLD.event_type
       AND NEW.captured_latitude IS NOT DISTINCT FROM OLD.captured_latitude
       AND NEW.captured_longitude IS NOT DISTINCT FROM OLD.captured_longitude
       AND NEW.distance_to_center_meters IS NOT DISTINCT FROM OLD.distance_to_center_meters
       AND NEW.is_within_geofence IS NOT DISTINCT FROM OLD.is_within_geofence
       AND NEW.status IS NOT DISTINCT FROM OLD.status
       AND NEW.verification_result IS NOT DISTINCT FROM OLD.verification_result
       AND NEW.remarks IS NOT DISTINCT FROM OLD.remarks
       AND NEW.verified_at IS NOT DISTINCT FROM OLD.verified_at THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION 'IMMUTABLE_VERIFICATION_LOG: Location verification records are immutable and cannot be modified or deleted.';
END;
$$ LANGUAGE plpgsql;



-- >>> FILE: 014_geofence_gps_accuracy_tolerance.sql
-- =============================================================================
-- Migration 014: GPS Accuracy-Aware Geofence Tolerance (Capped at 50m)
-- =============================================================================
-- Indoor hospital / Wi-Fi / mobile GPS fixes typically have 15m-50m horizontal
-- uncertainty. Without accounting for reported GPS accuracy (p_accuracy_meters),
-- a student standing inside the campus boundary can be falsely flagged as
-- OUTSIDE_GEOFENCE due to normal GPS jitter.
--
-- This migration applies a conservative, capped accuracy tolerance:
--   effective_radius = geofence_radius_meters + LEAST(GREATEST(accuracy, 0), 50)
-- so genuine indoor GPS drift does not falsely reject inside students, while
-- coarse/spoofed fixes far away remain strictly OUTSIDE_GEOFENCE.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.start_internship_session(
    p_latitude DOUBLE PRECISION,
    p_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION DEFAULT 15.0,
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_duration_minutes INT DEFAULT 480,
    p_failure_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_today DATE := (v_now AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_profile RECORD;
    v_assignment RECORD;
    v_existing RECORD;
    v_geofence JSONB;
    v_loc_id UUID;
    v_loc_name TEXT;
    v_target_lat DOUBLE PRECISION;
    v_target_lng DOUBLE PRECISION;
    v_radius DOUBLE PRECISION := 150.0;
    v_accuracy_buffer DOUBLE PRECISION := 0.0;
    v_effective_radius DOUBLE PRECISION := 150.0;
    v_mon_start TIME := '08:00:00'::TIME;
    v_mon_end TIME := '18:00:00'::TIME;
    v_distance DOUBLE PRECISION := NULL;
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_session public.attendance_sessions;
    v_duration INT;
    v_lead_minutes INT;
    v_usable_minutes INT;
    v_stratum_minutes DOUBLE PRECISION;
    v_min_gap_minutes DOUBLE PRECISION;
    v_window_minutes INT;
    v_prev_end DOUBLE PRECISION := 0;
    v_stratum_start DOUBLE PRECISION;
    v_earliest DOUBLE PRECISION;
    v_latest DOUBLE PRECISION;
    v_chosen_start DOUBLE PRECISION;
    v_sched_ts TIMESTAMPTZ;
    v_end_ts TIMESTAMPTZ;
    v_i INT;
    v_checks JSONB;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required to start internship session.';
    END IF;

    SELECT id, role, full_name, department_code, institution_id, mentor_id, is_active
    INTO v_profile
    FROM public.profiles
    WHERE id = v_uid
    LIMIT 1;

    IF NOT FOUND OR NOT v_profile.is_active THEN
        RAISE EXCEPTION 'FORBIDDEN: Active institutional profile is required.';
    END IF;

    SELECT id, session_status, session_date, started_at, ended_at
    INTO v_existing
    FROM public.attendance_sessions
    WHERE student_id = v_uid
      AND (session_status = 'ACTIVE' OR session_date = v_today)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;

    IF FOUND THEN
        IF v_existing.session_status = 'ACTIVE' THEN
            RAISE EXCEPTION 'ACTIVE_SESSION_EXISTS: An active internship session is already running.';
        ELSIF v_existing.session_status = 'COMPLETED' AND v_existing.session_date = v_today THEN
            RAISE EXCEPTION 'SESSION_ALREADY_COMPLETED: Today''s internship session is already completed and cannot be restarted.';
        END IF;
    END IF;

    v_geofence := public.get_student_geofence(v_uid);
    v_loc_id := COALESCE((v_geofence->>'id')::UUID, 'c0000000-0000-0000-0000-000000000099'::uuid);
    v_loc_name := COALESCE(v_geofence->>'location_name', 'Sri Manakula Vinayagar Medical College and Hospital (SMVMCH)');
    v_target_lat := COALESCE((v_geofence->>'latitude')::DOUBLE PRECISION, 11.9213856);
    v_target_lng := COALESCE((v_geofence->>'longitude')::DOUBLE PRECISION, 79.6282350);
    v_radius := COALESCE((v_geofence->>'geofence_radius_meters')::DOUBLE PRECISION, 150.0);
    v_accuracy_buffer := LEAST(GREATEST(COALESCE(p_accuracy_meters, 0.0), 0.0), 50.0);
    v_effective_radius := v_radius + v_accuracy_buffer;
    v_mon_start := COALESCE((v_geofence->>'monitoring_start_time')::TIME, '08:00:00'::TIME);
    v_mon_end := COALESCE((v_geofence->>'monitoring_end_time')::TIME, '18:00:00'::TIME);

    SELECT id, location_id
    INTO v_assignment
    FROM public.internship_assignments
    WHERE student_id = v_uid AND status = 'active'
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT COALESCE(p_permission_granted, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'PERMISSION_DENIED', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'Location permission denied when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'permission_denied', 'TECHNICAL_FAILURE',
            'Session Start Permission Denied: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session without location permission.',
            jsonb_build_object('result_state', 'PERMISSION_DENIED')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'PERMISSION_DENIED',
            'message', 'PERMISSION_DENIED: Grant location permission and enable GPS to start your internship session.'
        );
    END IF;

    IF COALESCE(p_is_mock_location, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, true,
            'spoof_detected', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            'Mock GPS provider rejected at session start.', v_now
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'MOCK_LOCATION_DETECTED',
            'message', 'MOCK_LOCATION_DETECTED: Physical device GPS is required to start your internship session.'
        );
    END IF;

    IF NOT COALESCE(p_gps_available, false) OR p_latitude IS NULL OR p_longitude IS NULL THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'GPS unavailable when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'gps_disabled', 'TECHNICAL_FAILURE',
            'Session Start GPS Unavailable: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session with GPS disabled or unavailable.',
            jsonb_build_object('result_state', 'GPS_UNAVAILABLE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'GPS_UNAVAILABLE',
            'message', 'GPS_UNAVAILABLE: Enable GPS/Location services to start your internship session.'
        );
    END IF;

    v_dlat := radians(p_latitude - v_target_lat);
    v_dlon := radians(p_longitude - v_target_lng);
    v_a := sin(v_dlat / 2)^2 + cos(radians(v_target_lat)) * cos(radians(p_latitude)) * sin(v_dlon / 2)^2;
    v_distance := ROUND((6371000.0 * 2.0 * atan2(sqrt(LEAST(1.0, v_a)), sqrt(GREATEST(0.0, 1.0 - v_a))))::numeric, 2)::DOUBLE PRECISION;

    IF v_distance > v_effective_radius THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, captured_latitude, captured_longitude,
            accuracy_meters, distance_to_center_meters, geofence_radius_meters,
            is_within_geofence, is_mock_location, status, verification_result,
            connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, p_latitude, p_longitude,
            p_accuracy_meters, v_distance, v_radius,
            false, false, 'out_of_bounds', 'OUTSIDE_GEOFENCE',
            COALESCE(p_connectivity_status, 'WIFI'),
            'Start session blocked: ' || ROUND(v_distance)::TEXT || 'm from ' || v_loc_name || ' (limit ' || ROUND(v_radius)::TEXT || 'm, GPS Â±' || ROUND(COALESCE(p_accuracy_meters, 0))::TEXT || 'm).',
            v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'outside_geofence_start_attempt', 'VIOLATION',
            'Out-of-Bounds Start Blocked: ' || v_profile.full_name,
            v_profile.full_name || ' tried starting an internship session ' || ROUND(v_distance)::TEXT || 'm away from ' || v_loc_name || ' (allowed radius: ' || ROUND(v_radius)::TEXT || 'm).',
            jsonb_build_object('distance_meters', v_distance, 'radius_meters', v_radius, 'accuracy_meters', p_accuracy_meters, 'location_name', v_loc_name, 'result_state', 'OUTSIDE_GEOFENCE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'OUTSIDE_GEOFENCE',
            'distance_meters', v_distance,
            'radius_meters', v_radius,
            'accuracy_meters', p_accuracy_meters,
            'geofence', v_geofence,
            'message', 'OUTSIDE_GEOFENCE: You must be inside ' || v_loc_name || ' (' || ROUND(v_radius)::INT || ' m radius) to start a session. Current distance: ' || ROUND(v_distance)::INT || ' m (GPS Â±' || ROUND(COALESCE(p_accuracy_meters, 0))::INT || ' m).'
        );
    END IF;

    INSERT INTO public.attendance_sessions (
        institution_id, assignment_id, student_id, student_name, department_code,
        session_date, check_in_at, started_at, scheduled_start_time, scheduled_end_time,
        check_in_location_id, location_name, status, session_status, is_verified,
        geofence_status, check_in_distance_meters, start_distance_meters,
        checks_total, checks_completed, checks_passed, checks_outside, checks_failed, checks_missed,
        created_by, updated_by
    ) VALUES (
        COALESCE(v_profile.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
        v_assignment.id,
        v_uid,
        v_profile.full_name,
        COALESCE(v_profile.department_code, 'ALLIED'),
        v_today,
        v_now,
        v_now,
        v_mon_start,
        v_mon_end,
        v_loc_id,
        v_loc_name,
        'present',
        'ACTIVE',
        true,
        'verified',
        v_distance,
        v_distance,
        3, 0, 0, 0, 0, 0,
        v_uid, v_uid
    )
    RETURNING * INTO v_session;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at, captured_latitude, captured_longitude,
        accuracy_meters, distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_session.id, v_assignment.id, v_uid,
        v_loc_id,
        'session_start', v_now, v_now, p_latitude, p_longitude,
        p_accuracy_meters, v_distance, v_radius,
        true, false, 'verified', 'WITHIN_GEOFENCE',
        COALESCE(p_connectivity_status, 'WIFI'),
        'Internship session started inside ' || v_loc_name || ' (' || ROUND(v_distance)::TEXT || 'm, GPS Â±' || ROUND(COALESCE(p_accuracy_meters, 0))::TEXT || 'm).',
        v_now
    );

    DELETE FROM public.verification_schedules
    WHERE student_id = v_uid AND target_date = v_today AND completed_at IS NULL;

    v_duration := GREATEST(45, LEAST(COALESCE(p_duration_minutes, 480), 720));
    v_window_minutes := CASE WHEN v_duration >= 120 THEN 15 ELSE 10 END;
    v_lead_minutes := GREATEST(3, LEAST(15, FLOOR(v_duration * 0.04)::INT));
    v_usable_minutes := GREATEST(30, v_duration - v_lead_minutes - v_window_minutes);
    v_stratum_minutes := v_usable_minutes::DOUBLE PRECISION / 3.0;
    v_min_gap_minutes := GREATEST(5.0, LEAST(25.0, v_stratum_minutes * 0.30));
    v_prev_end := v_lead_minutes::DOUBLE PRECISION;

    FOR v_i IN 1..3 LOOP
        v_stratum_start := v_lead_minutes::DOUBLE PRECISION + ((v_i - 1) * v_stratum_minutes);
        v_earliest := CASE WHEN v_i = 1 THEN v_stratum_start ELSE GREATEST(v_stratum_start, v_prev_end + v_min_gap_minutes) END;
        v_latest := LEAST(v_lead_minutes::DOUBLE PRECISION + (v_i * v_stratum_minutes) - v_window_minutes, (v_duration - v_window_minutes)::DOUBLE PRECISION);
        IF v_latest < v_earliest THEN
            v_latest := v_earliest;
        END IF;

        v_chosen_start := v_earliest + (random() * GREATEST(0.0, v_latest - v_earliest));
        v_prev_end := v_chosen_start + v_window_minutes;

        v_sched_ts := v_now + (FLOOR(v_chosen_start * 60)::INT || ' seconds')::INTERVAL + (FLOOR(random() * 45)::INT || ' seconds')::INTERVAL;
        v_end_ts := v_sched_ts + (v_window_minutes || ' minutes')::INTERVAL;

        INSERT INTO public.verification_schedules (
            id, session_id, assignment_id, student_id, target_date, check_index,
            scheduled_for, window_start, window_end, status, created_by
        ) VALUES (
            gen_random_uuid(), v_session.id, v_assignment.id, v_uid, v_today, v_i,
            v_sched_ts, v_sched_ts, v_end_ts, 'SCHEDULED', v_uid
        );
    END LOOP;

    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        v_session.institution_id, v_uid::TEXT, v_profile.role, 'INTERNSHIP_SESSION_STARTED',
        'AttendanceSession', v_session.id::TEXT, 'AttendanceSession', v_session.id::TEXT,
        jsonb_build_object('started_at', v_now, 'distance_meters', v_distance, 'accuracy_meters', p_accuracy_meters, 'location_id', v_loc_id, 'location_name', v_loc_name, 'checks_scheduled', 3),
        'SUCCESS'
    );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', vs.id,
            'check_index', vs.check_index,
            'status', vs.status,
            'result_state', vs.result_state,
            'distance_meters', vs.distance_meters,
            'completed_at', vs.completed_at,
            'failure_reason', vs.failure_reason,
            'window_start', NULL,
            'window_end', NULL
        ) ORDER BY vs.check_index ASC
    ), '[]'::jsonb)
    INTO v_checks
    FROM public.verification_schedules vs
    WHERE vs.session_id = v_session.id;

    RETURN jsonb_build_object(
        'started', true,
        'session', jsonb_build_object(
            'id', v_session.id,
            'student_id', v_session.student_id,
            'session_date', v_session.session_date,
            'session_status', v_session.session_status,
            'started_at', v_session.started_at,
            'ended_at', v_session.ended_at,
            'start_distance_meters', v_session.start_distance_meters,
            'checks_total', 3,
            'checks_completed', 0
        ),
        'geofence', v_geofence,
        'checks', v_checks
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_geofence_check_result(
    p_schedule_id UUID,
    p_captured_latitude DOUBLE PRECISION,
    p_captured_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION,
    p_timestamp TIMESTAMPTZ DEFAULT timezone('utc'::text, now()),
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_failure_reason TEXT DEFAULT NULL,
    p_network_unavailable BOOLEAN DEFAULT false
)
RETURNS JSONB AS $$
DECLARE
    v_caller UUID := auth.uid();
    v_sched RECORD;
    v_session RECORD;
    v_profile RECORD;
    v_geofence JSONB;
    v_loc_id UUID;
    v_loc_name TEXT;
    v_target_lat DOUBLE PRECISION;
    v_target_lng DOUBLE PRECISION;
    v_distance_meters DOUBLE PRECISION := NULL;
    v_radius_meters DOUBLE PRECISION := 150.0;
    v_accuracy_buffer DOUBLE PRECISION := 0.0;
    v_effective_radius DOUBLE PRECISION := 150.0;
    v_result_state TEXT;
    v_status TEXT;
    v_ver_status TEXT;
    v_message TEXT;
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_ver_id UUID;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required.';
    END IF;

    SELECT * INTO v_sched FROM public.verification_schedules WHERE id = p_schedule_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'NOT_FOUND: Verification check schedule not found.';
    END IF;
    IF v_sched.student_id <> v_caller THEN
        RAISE EXCEPTION 'FORBIDDEN: Cannot submit verification check for another student.';
    END IF;

    IF v_sched.status = 'CANCELLED' THEN
        RAISE EXCEPTION 'SESSION_ENDED: Verification check was cancelled when the internship session ended.';
    END IF;

    IF v_sched.session_id IS NOT NULL THEN
        SELECT * INTO v_session FROM public.attendance_sessions WHERE id = v_sched.session_id;
        IF FOUND AND v_session.session_status <> 'ACTIVE' THEN
            RAISE EXCEPTION 'SESSION_ENDED: Cannot submit verification checks on a completed session.';
        END IF;
    END IF;

    IF v_sched.result_state IS NOT NULL AND v_sched.completed_at IS NOT NULL THEN
        RETURN jsonb_build_object(
            'id', v_sched.id,
            'session_id', v_sched.session_id,
            'check_index', v_sched.check_index,
            'result_state', v_sched.result_state,
            'distance_meters', v_sched.distance_meters,
            'idempotent_replay', true,
            'message', 'Check already finalized; duplicate submission ignored.'
        );
    END IF;

    SELECT id, full_name, institution_id INTO v_profile FROM public.profiles WHERE id = v_caller LIMIT 1;

    v_geofence := public.get_student_geofence(v_caller);
    v_loc_id := COALESCE((v_geofence->>'id')::UUID, 'c0000000-0000-0000-0000-000000000099'::uuid);
    v_loc_name := COALESCE(v_geofence->>'location_name', 'SMVMCH geofence');
    v_target_lat := COALESCE((v_geofence->>'latitude')::DOUBLE PRECISION, 11.9213856);
    v_target_lng := COALESCE((v_geofence->>'longitude')::DOUBLE PRECISION, 79.6282350);
    v_radius_meters := COALESCE((v_geofence->>'geofence_radius_meters')::DOUBLE PRECISION, 150.0);
    v_accuracy_buffer := LEAST(GREATEST(COALESCE(p_accuracy_meters, 0.0), 0.0), 50.0);
    v_effective_radius := v_radius_meters + v_accuracy_buffer;

    IF COALESCE(p_network_unavailable, false) OR UPPER(COALESCE(p_connectivity_status, 'WIFI')) = 'OFFLINE' THEN
        v_result_state := 'NETWORK_UNAVAILABLE';
        v_status := 'TECHNICAL_FAILURE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'Network connection unavailable during check window.');
    ELSIF p_timestamp > (v_now + INTERVAL '60 seconds') THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := 'Future-dated GPS timestamp rejected.';
    ELSIF p_timestamp < (v_now - INTERVAL '15 minutes') THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := 'Stale GPS timestamp rejected (exceeded freshness window).';
    ELSIF COALESCE(p_is_mock_location, false) THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'spoof_detected';
        v_message := 'Mock location provider detected. Physical GPS required.';
    ELSIF NOT COALESCE(p_permission_granted, false) THEN
        v_result_state := 'PERMISSION_DENIED';
        v_status := 'TECHNICAL_FAILURE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'Location permission not granted.');
    ELSIF NOT COALESCE(p_gps_available, false) OR p_captured_latitude IS NULL OR p_captured_longitude IS NULL THEN
        v_result_state := 'GPS_UNAVAILABLE';
        v_status := 'LOCATION_UNAVAILABLE';
        v_ver_status := 'pending';
        v_message := COALESCE(p_failure_reason, 'GPS location unavailable.');
    ELSE
        v_dlat := radians(p_captured_latitude - v_target_lat);
        v_dlon := radians(p_captured_longitude - v_target_lng);
        v_a := sin(v_dlat / 2)^2 + cos(radians(v_target_lat)) * cos(radians(p_captured_latitude)) * sin(v_dlon / 2)^2;
        v_distance_meters := ROUND((6371000.0 * 2.0 * atan2(sqrt(LEAST(1.0, v_a)), sqrt(GREATEST(0.0, 1.0 - v_a))))::numeric, 2)::DOUBLE PRECISION;

        IF v_distance_meters <= v_effective_radius THEN
            v_result_state := 'PASS';
            v_status := 'VERIFIED';
            v_ver_status := 'verified';
            v_message := 'PASS: Verified inside ' || v_loc_name || '.';
        ELSE
            v_result_state := 'OUTSIDE';
            v_status := 'VERIFIED';
            v_ver_status := 'out_of_bounds';
            v_message := 'OUTSIDE: Detected outside ' || v_loc_name || '.';
        END IF;
    END IF;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at,
        captured_latitude, captured_longitude, accuracy_meters,
        distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_sched.session_id,
        v_sched.assignment_id,
        v_caller,
        v_loc_id,
        'random_check_' || COALESCE(v_sched.check_index::TEXT, '1'),
        COALESCE(v_sched.window_start, v_now),
        v_now,
        CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN NULL ELSE p_captured_latitude END,
        CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN NULL ELSE p_captured_longitude END,
        p_accuracy_meters,
        v_distance_meters,
        v_radius_meters,
        CASE WHEN v_result_state = 'PASS' THEN true WHEN v_result_state = 'OUTSIDE' THEN false ELSE NULL END,
        COALESCE(p_is_mock_location, false),
        v_ver_status,
        v_result_state,
        COALESCE(p_connectivity_status, 'WIFI'),
        v_message,
        v_now
    )
    RETURNING id INTO v_ver_id;

    UPDATE public.verification_schedules
    SET status = v_status,
        result_state = v_result_state,
        distance_meters = v_distance_meters,
        completed_at = v_now,
        verification_id = v_ver_id,
        connectivity_status = COALESCE(p_connectivity_status, 'WIFI'),
        failure_reason = CASE WHEN v_result_state IN ('PASS', 'OUTSIDE') THEN NULL ELSE v_message END,
        updated_at = v_now
    WHERE id = p_schedule_id;

    IF v_sched.session_id IS NOT NULL THEN
        UPDATE public.attendance_sessions
        SET checks_completed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND completed_at IS NOT NULL),
            checks_passed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('PASS', 'WITHIN_GEOFENCE')),
            checks_outside = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
            checks_failed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
            checks_missed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_sched.session_id AND result_state = 'MISSED'),
            updated_at = v_now
        WHERE id = v_sched.session_id;
    END IF;

    IF v_result_state = 'OUTSIDE' THEN
        PERFORM public._notify_student_supervisors(
            v_caller, v_profile.institution_id, 'confirmed_outside_geofence', 'VIOLATION',
            'Geofence Violation (Check #' || v_sched.check_index || '): ' || COALESCE(v_profile.full_name, 'Student'),
            COALESCE(v_profile.full_name, 'Student') || ' verified OUTSIDE ' || v_loc_name || ' (' || ROUND(v_distance_meters)::TEXT || 'm vs ' || ROUND(v_radius_meters)::TEXT || 'm limit).',
            jsonb_build_object('session_id', v_sched.session_id, 'schedule_id', v_sched.id, 'check_index', v_sched.check_index, 'distance_meters', v_distance_meters, 'radius_meters', v_radius_meters, 'accuracy_meters', p_accuracy_meters, 'location_name', v_loc_name)
        );
    ELSIF v_result_state IN ('GPS_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE') THEN
        PERFORM public._notify_student_supervisors(
            v_caller,
            v_profile.institution_id,
            CASE WHEN v_result_state = 'PERMISSION_DENIED' THEN 'permission_denied' WHEN v_result_state = 'NETWORK_UNAVAILABLE' THEN 'network_unavailable' ELSE 'gps_disabled' END,
            'TECHNICAL_FAILURE',
            'Verification Alert (' || v_result_state || '): ' || COALESCE(v_profile.full_name, 'Student'),
            COALESCE(v_profile.full_name, 'Student') || ' encountered ' || v_result_state || ' on Check #' || v_sched.check_index || ': ' || v_message,
            jsonb_build_object('session_id', v_sched.session_id, 'schedule_id', v_sched.id, 'check_index', v_sched.check_index, 'result_state', v_result_state)
        );
    END IF;

    RETURN jsonb_build_object(
        'id', v_sched.id,
        'session_id', v_sched.session_id,
        'check_index', v_sched.check_index,
        'result_state', v_result_state,
        'distance_meters', v_distance_meters,
        'geofence_radius_meters', v_radius_meters,
        'verified_at', v_now,
        'idempotent_replay', false,
        'message', v_message
    );
END;
$$ LANGUAGE plpgsql;



-- >>> FILE: 015_fix_start_session_schedule_conflict.sql
-- =============================================================================
-- Migration 015: Prevent Unique Constraint Collision on start_internship_session
-- =============================================================================
-- If a student already has a completed verification_schedule row on today's
-- date (for example, an HOD-triggered spot check completed prior to starting
-- the session), start_internship_session previously tried to insert
-- check_index 1..3 and hit idx_verification_schedules_student_date_check.
--
-- This migration attaches any pre-session completed checks for today to the
-- new session and schedules the 3 new random checks starting after MAX(check_index)
-- so unique constraint collisions can never occur.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.start_internship_session(
    p_latitude DOUBLE PRECISION,
    p_longitude DOUBLE PRECISION,
    p_accuracy_meters DOUBLE PRECISION DEFAULT 15.0,
    p_gps_available BOOLEAN DEFAULT true,
    p_permission_granted BOOLEAN DEFAULT true,
    p_is_mock_location BOOLEAN DEFAULT false,
    p_connectivity_status TEXT DEFAULT 'WIFI',
    p_duration_minutes INT DEFAULT 480,
    p_failure_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_now TIMESTAMPTZ := timezone('utc'::text, now());
    v_today DATE := (v_now AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_profile RECORD;
    v_assignment RECORD;
    v_existing RECORD;
    v_geofence JSONB;
    v_loc_id UUID;
    v_loc_name TEXT;
    v_target_lat DOUBLE PRECISION;
    v_target_lng DOUBLE PRECISION;
    v_radius DOUBLE PRECISION := 150.0;
    v_accuracy_buffer DOUBLE PRECISION := 0.0;
    v_effective_radius DOUBLE PRECISION := 150.0;
    v_mon_start TIME := '08:00:00'::TIME;
    v_mon_end TIME := '18:00:00'::TIME;
    v_distance DOUBLE PRECISION := NULL;
    v_dlat DOUBLE PRECISION;
    v_dlon DOUBLE PRECISION;
    v_a DOUBLE PRECISION;
    v_session public.attendance_sessions;
    v_duration INT;
    v_lead_minutes INT;
    v_usable_minutes INT;
    v_stratum_minutes DOUBLE PRECISION;
    v_min_gap_minutes DOUBLE PRECISION;
    v_window_minutes INT;
    v_prev_end DOUBLE PRECISION := 0;
    v_stratum_start DOUBLE PRECISION;
    v_earliest DOUBLE PRECISION;
    v_latest DOUBLE PRECISION;
    v_chosen_start DOUBLE PRECISION;
    v_sched_ts TIMESTAMPTZ;
    v_end_ts TIMESTAMPTZ;
    v_base_index INT := 0;
    v_total_checks INT := 3;
    v_completed_checks INT := 0;
    v_i INT;
    v_checks JSONB;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required to start internship session.';
    END IF;

    SELECT id, role, full_name, department_code, institution_id, mentor_id, is_active
    INTO v_profile
    FROM public.profiles
    WHERE id = v_uid
    LIMIT 1;

    IF NOT FOUND OR NOT v_profile.is_active THEN
        RAISE EXCEPTION 'FORBIDDEN: Active institutional profile is required.';
    END IF;

    SELECT id, session_status, session_date, started_at, ended_at
    INTO v_existing
    FROM public.attendance_sessions
    WHERE student_id = v_uid
      AND (session_status = 'ACTIVE' OR session_date = v_today)
    ORDER BY (session_status = 'ACTIVE') DESC, created_at DESC
    LIMIT 1;

    IF FOUND THEN
        IF v_existing.session_status = 'ACTIVE' THEN
            RAISE EXCEPTION 'ACTIVE_SESSION_EXISTS: An active internship session is already running.';
        ELSIF v_existing.session_status = 'COMPLETED' AND v_existing.session_date = v_today THEN
            RAISE EXCEPTION 'SESSION_ALREADY_COMPLETED: Today''s internship session is already completed and cannot be restarted.';
        END IF;
    END IF;

    v_geofence := public.get_student_geofence(v_uid);
    v_loc_id := COALESCE((v_geofence->>'id')::UUID, 'c0000000-0000-0000-0000-000000000099'::uuid);
    v_loc_name := COALESCE(v_geofence->>'location_name', 'Sri Manakula Vinayagar Medical College and Hospital (SMVMCH)');
    v_target_lat := COALESCE((v_geofence->>'latitude')::DOUBLE PRECISION, 11.9213856);
    v_target_lng := COALESCE((v_geofence->>'longitude')::DOUBLE PRECISION, 79.6282350);
    v_radius := COALESCE((v_geofence->>'geofence_radius_meters')::DOUBLE PRECISION, 150.0);
    v_accuracy_buffer := LEAST(GREATEST(COALESCE(p_accuracy_meters, 0.0), 0.0), 50.0);
    v_effective_radius := v_radius + v_accuracy_buffer;
    v_mon_start := COALESCE((v_geofence->>'monitoring_start_time')::TIME, '08:00:00'::TIME);
    v_mon_end := COALESCE((v_geofence->>'monitoring_end_time')::TIME, '18:00:00'::TIME);

    SELECT id, location_id
    INTO v_assignment
    FROM public.internship_assignments
    WHERE student_id = v_uid AND status = 'active'
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT COALESCE(p_permission_granted, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'PERMISSION_DENIED', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'Location permission denied when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'permission_denied', 'TECHNICAL_FAILURE',
            'Session Start Permission Denied: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session without location permission.',
            jsonb_build_object('result_state', 'PERMISSION_DENIED')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'PERMISSION_DENIED',
            'message', 'PERMISSION_DENIED: Grant location permission and enable GPS to start your internship session.'
        );
    END IF;

    IF COALESCE(p_is_mock_location, false) THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, true,
            'spoof_detected', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            'Mock GPS provider rejected at session start.', v_now
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'MOCK_LOCATION_DETECTED',
            'message', 'MOCK_LOCATION_DETECTED: Physical device GPS is required to start your internship session.'
        );
    END IF;

    IF NOT COALESCE(p_gps_available, false) OR p_latitude IS NULL OR p_longitude IS NULL THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, is_within_geofence, is_mock_location,
            status, verification_result, connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, NULL, false,
            'pending', 'GPS_UNAVAILABLE', COALESCE(p_connectivity_status, 'WIFI'),
            COALESCE(p_failure_reason, 'GPS unavailable when attempting to start session.'), v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'gps_disabled', 'TECHNICAL_FAILURE',
            'Session Start GPS Unavailable: ' || v_profile.full_name,
            v_profile.full_name || ' attempted to start a session with GPS disabled or unavailable.',
            jsonb_build_object('result_state', 'GPS_UNAVAILABLE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'GPS_UNAVAILABLE',
            'message', 'GPS_UNAVAILABLE: Enable GPS/Location services to start your internship session.'
        );
    END IF;

    v_dlat := radians(p_latitude - v_target_lat);
    v_dlon := radians(p_longitude - v_target_lng);
    v_a := sin(v_dlat / 2)^2 + cos(radians(v_target_lat)) * cos(radians(p_latitude)) * sin(v_dlon / 2)^2;
    v_distance := ROUND((6371000.0 * 2.0 * atan2(sqrt(LEAST(1.0, v_a)), sqrt(GREATEST(0.0, 1.0 - v_a))))::numeric, 2)::DOUBLE PRECISION;

    IF v_distance > v_effective_radius THEN
        INSERT INTO public.location_verifications (
            assignment_id, student_id, location_id, event_type,
            requested_at, responded_at, captured_latitude, captured_longitude,
            accuracy_meters, distance_to_center_meters, geofence_radius_meters,
            is_within_geofence, is_mock_location, status, verification_result,
            connectivity_status, remarks, verified_at
        ) VALUES (
            v_assignment.id, v_uid, v_loc_id,
            'session_start_denied', v_now, v_now, p_latitude, p_longitude,
            p_accuracy_meters, v_distance, v_radius,
            false, false, 'out_of_bounds', 'OUTSIDE_GEOFENCE',
            COALESCE(p_connectivity_status, 'WIFI'),
            'Start session blocked: ' || ROUND(v_distance)::TEXT || 'm from ' || v_loc_name || ' (limit ' || ROUND(v_radius)::TEXT || 'm, GPS Â±' || ROUND(COALESCE(p_accuracy_meters, 0))::TEXT || 'm).',
            v_now
        );
        PERFORM public._notify_student_supervisors(
            v_uid, v_profile.institution_id, 'outside_geofence_start_attempt', 'VIOLATION',
            'Out-of-Bounds Start Blocked: ' || v_profile.full_name,
            v_profile.full_name || ' tried starting an internship session ' || ROUND(v_distance)::TEXT || 'm away from ' || v_loc_name || ' (allowed radius: ' || ROUND(v_radius)::TEXT || 'm).',
            jsonb_build_object('distance_meters', v_distance, 'radius_meters', v_radius, 'accuracy_meters', p_accuracy_meters, 'location_name', v_loc_name, 'result_state', 'OUTSIDE_GEOFENCE')
        );
        RETURN jsonb_build_object(
            'started', false,
            'rejected', true,
            'error_code', 'OUTSIDE_GEOFENCE',
            'distance_meters', v_distance,
            'radius_meters', v_radius,
            'accuracy_meters', p_accuracy_meters,
            'geofence', v_geofence,
            'message', 'OUTSIDE_GEOFENCE: You must be inside ' || v_loc_name || ' (' || ROUND(v_radius)::INT || ' m radius) to start a session. Current distance: ' || ROUND(v_distance)::INT || ' m (GPS Â±' || ROUND(COALESCE(p_accuracy_meters, 0))::INT || ' m).'
        );
    END IF;

    INSERT INTO public.attendance_sessions (
        institution_id, assignment_id, student_id, student_name, department_code,
        session_date, check_in_at, started_at, scheduled_start_time, scheduled_end_time,
        check_in_location_id, location_name, status, session_status, is_verified,
        geofence_status, check_in_distance_meters, start_distance_meters,
        checks_total, checks_completed, checks_passed, checks_outside, checks_failed, checks_missed,
        created_by, updated_by
    ) VALUES (
        COALESCE(v_profile.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid),
        v_assignment.id,
        v_uid,
        v_profile.full_name,
        COALESCE(v_profile.department_code, 'ALLIED'),
        v_today,
        v_now,
        v_now,
        v_mon_start,
        v_mon_end,
        v_loc_id,
        v_loc_name,
        'present',
        'ACTIVE',
        true,
        'verified',
        v_distance,
        v_distance,
        3, 0, 0, 0, 0, 0,
        v_uid, v_uid
    )
    RETURNING * INTO v_session;

    INSERT INTO public.location_verifications (
        session_id, assignment_id, student_id, location_id, event_type,
        requested_at, responded_at, captured_latitude, captured_longitude,
        accuracy_meters, distance_to_center_meters, geofence_radius_meters,
        is_within_geofence, is_mock_location, status, verification_result,
        connectivity_status, remarks, verified_at
    ) VALUES (
        v_session.id, v_assignment.id, v_uid,
        v_loc_id,
        'session_start', v_now, v_now, p_latitude, p_longitude,
        p_accuracy_meters, v_distance, v_radius,
        true, false, 'verified', 'WITHIN_GEOFENCE',
        COALESCE(p_connectivity_status, 'WIFI'),
        'Internship session started inside ' || v_loc_name || ' (' || ROUND(v_distance)::TEXT || 'm, GPS Â±' || ROUND(COALESCE(p_accuracy_meters, 0))::TEXT || 'm).',
        v_now
    );

    -- Remove any uncompleted stale schedules on today's date, then attach any already-completed pre-session checks to this session
    DELETE FROM public.verification_schedules
    WHERE student_id = v_uid AND target_date = v_today AND completed_at IS NULL;

    UPDATE public.verification_schedules
    SET session_id = v_session.id,
        updated_at = v_now
    WHERE student_id = v_uid
      AND target_date = v_today
      AND session_id IS NULL
      AND completed_at IS NOT NULL;

    -- Start new check_index strictly after any existing checks today so unique constraint never collides
    SELECT COALESCE(MAX(check_index), 0)
    INTO v_base_index
    FROM public.verification_schedules
    WHERE student_id = v_uid AND target_date = v_today;

    v_duration := GREATEST(45, LEAST(COALESCE(p_duration_minutes, 480), 720));
    v_window_minutes := CASE WHEN v_duration >= 120 THEN 15 ELSE 10 END;
    v_lead_minutes := GREATEST(3, LEAST(15, FLOOR(v_duration * 0.04)::INT));
    v_usable_minutes := GREATEST(30, v_duration - v_lead_minutes - v_window_minutes);
    v_stratum_minutes := v_usable_minutes::DOUBLE PRECISION / 3.0;
    v_min_gap_minutes := GREATEST(5.0, LEAST(25.0, v_stratum_minutes * 0.30));
    v_prev_end := v_lead_minutes::DOUBLE PRECISION;

    FOR v_i IN 1..3 LOOP
        v_stratum_start := v_lead_minutes::DOUBLE PRECISION + ((v_i - 1) * v_stratum_minutes);
        v_earliest := CASE WHEN v_i = 1 THEN v_stratum_start ELSE GREATEST(v_stratum_start, v_prev_end + v_min_gap_minutes) END;
        v_latest := LEAST(v_lead_minutes::DOUBLE PRECISION + (v_i * v_stratum_minutes) - v_window_minutes, (v_duration - v_window_minutes)::DOUBLE PRECISION);
        IF v_latest < v_earliest THEN
            v_latest := v_earliest;
        END IF;

        v_chosen_start := v_earliest + (random() * GREATEST(0.0, v_latest - v_earliest));
        v_prev_end := v_chosen_start + v_window_minutes;

        v_sched_ts := v_now + (FLOOR(v_chosen_start * 60)::INT || ' seconds')::INTERVAL + (FLOOR(random() * 45)::INT || ' seconds')::INTERVAL;
        v_end_ts := v_sched_ts + (v_window_minutes || ' minutes')::INTERVAL;

        INSERT INTO public.verification_schedules (
            id, session_id, assignment_id, student_id, target_date, check_index,
            scheduled_for, window_start, window_end, status, created_by
        ) VALUES (
            gen_random_uuid(), v_session.id, v_assignment.id, v_uid, v_today, v_base_index + v_i,
            v_sched_ts, v_sched_ts, v_end_ts, 'SCHEDULED', v_uid
        )
        ON CONFLICT (student_id, target_date, check_index) WHERE check_index IS NOT NULL DO NOTHING;
    END LOOP;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE completed_at IS NOT NULL)
    INTO v_total_checks, v_completed_checks
    FROM public.verification_schedules
    WHERE session_id = v_session.id;

    UPDATE public.attendance_sessions
    SET checks_total = GREATEST(3, v_total_checks),
        checks_completed = v_completed_checks,
        checks_passed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_session.id AND result_state IN ('PASS', 'WITHIN_GEOFENCE')),
        checks_outside = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_session.id AND result_state IN ('OUTSIDE', 'OUTSIDE_GEOFENCE')),
        checks_failed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_session.id AND result_state IN ('GPS_UNAVAILABLE', 'LOCATION_UNAVAILABLE', 'PERMISSION_DENIED', 'NETWORK_UNAVAILABLE')),
        checks_missed = (SELECT COUNT(*) FROM public.verification_schedules WHERE session_id = v_session.id AND result_state = 'MISSED'),
        updated_at = v_now
    WHERE id = v_session.id;

    INSERT INTO public.audit_logs (
        institution_id, actor_id, actor_role, action, resource_type, resource_id,
        entity_type, entity_id, new_values, status
    ) VALUES (
        v_session.institution_id, v_uid::TEXT, v_profile.role, 'INTERNSHIP_SESSION_STARTED',
        'AttendanceSession', v_session.id::TEXT, 'AttendanceSession', v_session.id::TEXT,
        jsonb_build_object('started_at', v_now, 'distance_meters', v_distance, 'accuracy_meters', p_accuracy_meters, 'location_id', v_loc_id, 'location_name', v_loc_name, 'checks_scheduled', 3),
        'SUCCESS'
    );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', vs.id,
            'check_index', vs.check_index,
            'status', vs.status,
            'result_state', vs.result_state,
            'distance_meters', vs.distance_meters,
            'completed_at', vs.completed_at,
            'failure_reason', vs.failure_reason,
            'window_start', CASE WHEN vs.status = 'SCHEDULED' THEN NULL ELSE vs.window_start END,
            'window_end', CASE WHEN vs.status = 'SCHEDULED' THEN NULL ELSE vs.window_end END
        ) ORDER BY vs.check_index ASC
    ), '[]'::jsonb)
    INTO v_checks
    FROM public.verification_schedules vs
    WHERE vs.session_id = v_session.id;

    RETURN jsonb_build_object(
        'started', true,
        'session', jsonb_build_object(
            'id', v_session.id,
            'student_id', v_session.student_id,
            'session_date', v_session.session_date,
            'session_status', v_session.session_status,
            'started_at', v_session.started_at,
            'ended_at', v_session.ended_at,
            'start_distance_meters', v_session.start_distance_meters,
            'checks_total', GREATEST(3, v_total_checks),
            'checks_completed', v_completed_checks
        ),
        'geofence', v_geofence,
        'checks', v_checks
    );
END;
$$;



-- >>> FILE: 016_allow_location_delete_history_cascade.sql
-- =============================================================================
-- Migration 016: Preserve location_change_history on Custom Location Deletion
-- =============================================================================
-- Previously, location_change_history.location_id had ON DELETE CASCADE while
-- fn_protect_location_change_history_immutable() blocked all DELETEs, making it
-- impossible to delete any custom location that had a creation history row.
-- Changing the FK to ON DELETE SET NULL (and permitting only that nullification
-- in the immutability trigger) allows clean deletion of non-permanent locations
-- while keeping the audit history immutable.
-- =============================================================================

ALTER TABLE public.location_change_history
    ALTER COLUMN location_id DROP NOT NULL;

ALTER TABLE public.location_change_history
    DROP CONSTRAINT IF EXISTS location_change_history_location_id_fkey;

ALTER TABLE public.location_change_history
    ADD CONSTRAINT location_change_history_location_id_fkey
    FOREIGN KEY (location_id) REFERENCES public.internship_locations(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.fn_protect_location_change_history_immutable()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'UPDATE'
       AND OLD.location_id IS NOT NULL
       AND NEW.location_id IS NULL
       AND NEW.change_type IS NOT DISTINCT FROM OLD.change_type
       AND NEW.previous_state IS NOT DISTINCT FROM OLD.previous_state
       AND NEW.new_state IS NOT DISTINCT FROM OLD.new_state
       AND NEW.remarks IS NOT DISTINCT FROM OLD.remarks
       AND NEW.changed_by IS NOT DISTINCT FROM OLD.changed_by THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION 'IMMUTABLE_AUDIT_HISTORY: Location change history records cannot be modified or deleted.';
END;
$$ LANGUAGE plpgsql;



-- >>> FILE: 017_ahs_posting_schedules.sql
-- ==============================================================================
-- INTERNPULSE (SMVMCH) â€” MIGRATION 017: AHS STUDENT POSTINGS & PROVISIONING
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

