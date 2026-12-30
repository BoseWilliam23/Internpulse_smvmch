-- ==============================================================================
-- INTERNPULSE (SMVMCH) — MIGRATION 020: SECURE HOD USER PROVISIONING RPC
-- Fixes Supabase GoTrue signUp rejecting institutional @smvmch.ac.in emails,
-- signup rate limits during bulk import, and profiles_id_fkey errors.
-- Runs as SECURITY DEFINER, strictly restricted to authenticated HOD/Admin callers.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.hod_provision_user(
    p_email TEXT,
    p_password TEXT,
    p_role TEXT,
    p_full_name TEXT,
    p_department_code TEXT DEFAULT 'ALLIED',
    p_phone TEXT DEFAULT NULL,
    p_mentor_id TEXT DEFAULT NULL,
    p_student_id TEXT DEFAULT NULL,
    p_designation TEXT DEFAULT 'Faculty Mentor',
    p_must_change_password BOOLEAN DEFAULT true,
    p_allow_existing BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_caller_id UUID := auth.uid();
    v_caller RECORD;
    v_email TEXT := LOWER(TRIM(COALESCE(p_email, '')));
    v_role TEXT := LOWER(TRIM(COALESCE(p_role, '')));
    v_dept_code TEXT := UPPER(TRIM(COALESCE(NULLIF(p_department_code, ''), 'ALLIED')));
    v_inst_id UUID;
    v_dept_id UUID;
    v_user_id UUID;
    v_created BOOLEAN := false;
    v_encrypted_pw TEXT;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required to provision accounts.';
    END IF;

    SELECT id, role, institution_id, is_active, account_status
    INTO v_caller
    FROM public.profiles
    WHERE id = v_caller_id
    LIMIT 1;

    -- Fallback: if profile row for auth.uid() is missing, check auth.users metadata / email match
    IF v_caller.id IS NULL THEN
        DECLARE
            v_auth_email TEXT;
            v_auth_role TEXT;
            v_auth_inst UUID;
        BEGIN
            SELECT email,
                   LOWER(COALESCE(NULLIF(raw_user_meta_data->>'role', ''), '')),
                   public.resolve_canonical_institution_id(COALESCE(raw_user_meta_data->>'institution_id', 'a0000000-0000-0000-0000-000000000001'))
            INTO v_auth_email, v_auth_role, v_auth_inst
            FROM auth.users
            WHERE id = v_caller_id
            LIMIT 1;

            IF v_auth_email IS NOT NULL THEN
                SELECT id, role, institution_id, is_active, account_status
                INTO v_caller
                FROM public.profiles
                WHERE LOWER(email) = LOWER(v_auth_email)
                LIMIT 1;

                IF v_caller.id IS NULL AND v_auth_role IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
                    INSERT INTO public.profiles (
                        id, role, full_name, email, institution_id, department_code, account_status, is_active
                    ) VALUES (
                        v_caller_id, v_auth_role, SPLIT_PART(v_auth_email, '@', 1), v_auth_email, v_auth_inst, 'ALLIED', 'active', true
                    )
                    ON CONFLICT (id) DO NOTHING;

                    SELECT id, role, institution_id, is_active, account_status
                    INTO v_caller
                    FROM public.profiles
                    WHERE id = v_caller_id
                    LIMIT 1;
                END IF;
            END IF;
        END;
    END IF;

    IF v_caller.id IS NULL THEN
        RAISE EXCEPTION 'Caller profile is missing for user %.', v_caller_id;
    END IF;

    IF v_caller.is_active = false OR LOWER(COALESCE(v_caller.account_status, 'active')) IN ('inactive', 'suspended', 'disabled') THEN
        RAISE EXCEPTION 'Caller profile is inactive.';
    END IF;

    IF LOWER(COALESCE(v_caller.role, '')) NOT IN ('hod', 'admin', 'super_admin', 'platform_super_admin') THEN
        RAISE EXCEPTION 'Forbidden: Only HOD or Administrator can provision accounts.';
    END IF;

    IF v_role NOT IN ('mentor', 'student') THEN
        RAISE EXCEPTION 'Invalid target role. Only mentor or student accounts can be provisioned.';
    END IF;

    IF v_email = '' OR v_email NOT LIKE '%_@__%.__%' THEN
        RAISE EXCEPTION 'Please enter a valid email address.';
    END IF;

    IF LENGTH(TRIM(COALESCE(p_password, ''))) < 8 THEN
        RAISE EXCEPTION 'Password must be at least 8 characters.';
    END IF;

    v_inst_id := COALESCE(v_caller.institution_id, 'a0000000-0000-0000-0000-000000000001'::uuid);

    SELECT id INTO v_dept_id
    FROM public.departments
    WHERE institution_id = v_inst_id AND UPPER(code) = v_dept_code
    LIMIT 1;

    SELECT id INTO v_user_id
    FROM auth.users
    WHERE LOWER(email) = v_email
    LIMIT 1;

    IF v_user_id IS NOT NULL AND NOT COALESCE(p_allow_existing, false) THEN
        RAISE EXCEPTION 'An account with email % already exists.', v_email;
    END IF;

    IF v_user_id IS NULL THEN
        v_user_id := gen_random_uuid();
        v_created := true;
        v_encrypted_pw := extensions.crypt(p_password, extensions.gen_salt('bf'));

        INSERT INTO auth.users (
            instance_id,
            id,
            aud,
            role,
            email,
            encrypted_password,
            email_confirmed_at,
            raw_app_meta_data,
            raw_user_meta_data,
            created_at,
            updated_at,
            confirmation_token,
            email_change,
            email_change_token_new,
            recovery_token
        ) VALUES (
            '00000000-0000-0000-0000-000000000000'::uuid,
            v_user_id,
            'authenticated',
            'authenticated',
            v_email,
            v_encrypted_pw,
            NOW(),
            jsonb_build_object('provider', 'email', 'providers', ARRAY['email']),
            jsonb_build_object(
                'role', v_role,
                'full_name', COALESCE(NULLIF(TRIM(p_full_name), ''), SPLIT_PART(v_email, '@', 1)),
                'department_code', v_dept_code,
                'institution_id', v_inst_id::text,
                'phone', NULLIF(TRIM(COALESCE(p_phone, '')), ''),
                'mentor_id', NULLIF(TRIM(COALESCE(p_mentor_id, '')), ''),
                'student_id', NULLIF(TRIM(COALESCE(p_student_id, '')), ''),
                'designation', NULLIF(TRIM(COALESCE(p_designation, '')), ''),
                'must_change_password', COALESCE(p_must_change_password, true)
            ),
            NOW(),
            NOW(),
            '',
            '',
            '',
            ''
        );

        INSERT INTO auth.identities (
            id,
            user_id,
            identity_data,
            provider,
            provider_id,
            last_sign_in_at,
            created_at,
            updated_at
        ) VALUES (
            gen_random_uuid(),
            v_user_id,
            jsonb_build_object('sub', v_user_id::text, 'email', v_email),
            'email',
            v_user_id::text,
            NOW(),
            NOW(),
            NOW()
        )
        ON CONFLICT DO NOTHING;
    END IF;

    INSERT INTO public.profiles (
        id,
        role,
        full_name,
        email,
        phone,
        institution_id,
        department_id,
        department_code,
        mentor_id,
        student_id,
        designation,
        account_status,
        is_active,
        must_change_password
    ) VALUES (
        v_user_id,
        v_role,
        COALESCE(NULLIF(TRIM(p_full_name), ''), SPLIT_PART(v_email, '@', 1)),
        v_email,
        NULLIF(TRIM(COALESCE(p_phone, '')), ''),
        v_inst_id,
        v_dept_id,
        v_dept_code,
        NULLIF(TRIM(COALESCE(p_mentor_id, '')), ''),
        NULLIF(TRIM(COALESCE(p_student_id, '')), ''),
        NULLIF(TRIM(COALESCE(p_designation, '')), ''),
        'active',
        true,
        COALESCE(p_must_change_password, true)
    )
    ON CONFLICT (id) DO UPDATE SET
        full_name = COALESCE(NULLIF(EXCLUDED.full_name, ''), public.profiles.full_name),
        phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
        department_id = COALESCE(EXCLUDED.department_id, public.profiles.department_id),
        department_code = COALESCE(NULLIF(EXCLUDED.department_code, ''), public.profiles.department_code),
        mentor_id = COALESCE(EXCLUDED.mentor_id, public.profiles.mentor_id),
        student_id = COALESCE(EXCLUDED.student_id, public.profiles.student_id),
        designation = COALESCE(EXCLUDED.designation, public.profiles.designation),
        is_active = true,
        updated_at = NOW();

    IF v_role = 'mentor' THEN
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
        ) VALUES (
            v_user_id,
            v_inst_id,
            v_dept_id,
            v_dept_code,
            COALESCE(NULLIF(TRIM(p_mentor_id), ''), v_user_id::text),
            COALESCE(NULLIF(TRIM(p_full_name), ''), SPLIT_PART(v_email, '@', 1)),
            v_email,
            NULLIF(TRIM(COALESCE(p_phone, '')), ''),
            COALESCE(NULLIF(TRIM(p_designation), ''), 'Faculty Mentor'),
            25,
            'active'
        )
        ON CONFLICT (mentor_id) DO UPDATE SET
            profile_id = EXCLUDED.profile_id,
            name = EXCLUDED.name,
            email = EXCLUDED.email,
            phone = COALESCE(EXCLUDED.phone, public.mentors.phone),
            department_code = EXCLUDED.department_code,
            designation = EXCLUDED.designation,
            status = 'active',
            updated_at = NOW();
    END IF;

    RETURN jsonb_build_object(
        'user_id', v_user_id,
        'email', v_email,
        'created', v_created
    );
END;
$$;

REVOKE ALL ON FUNCTION public.hod_provision_user(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.hod_provision_user(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, BOOLEAN, BOOLEAN) TO authenticated;
