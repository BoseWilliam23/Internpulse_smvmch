-- ==============================================================================
-- INTERNPULSE (SMVMCH) — MIGRATION 019: PROVISION 5 AHS FACULTY MENTOR LOGINS
-- Creates 5 verified mentor accounts in auth.users, auth.identities,
-- public.profiles (via handle_new_user trigger), and public.mentors.
-- Each mentor is flagged must_change_password = true on first login.
--
-- BEFORE RUNNING IN SUPABASE SQL EDITOR:
-- Replace 'REPLACE_WITH_TEMP_PASSWORD' below with your chosen temporary password
-- (minimum 8 characters, e.g. letters + numbers).
-- ==============================================================================

DO $$
DECLARE
    v_temp_password TEXT := 'REPLACE_WITH_TEMP_PASSWORD';
    v_inst_id UUID := 'a0000000-0000-0000-0000-000000000001'::uuid;
    v_dept_id UUID;
    v_user_id UUID;
    v_encrypted_pw TEXT;
    v_mentor RECORD;
BEGIN
    IF v_temp_password = 'REPLACE_WITH_TEMP_PASSWORD' OR LENGTH(TRIM(v_temp_password)) < 8 THEN
        RAISE EXCEPTION 'Set v_temp_password to a private temporary password (min 8 chars) before running this script.';
    END IF;

    SELECT id INTO v_dept_id
    FROM public.departments
    WHERE institution_id = v_inst_id AND UPPER(code) = 'ALLIED'
    LIMIT 1;

    v_encrypted_pw := extensions.crypt(v_temp_password, extensions.gen_salt('bf'));

    FOR v_mentor IN
        SELECT * FROM (VALUES
            ('MENTOR_AHS_01', 'mentor1@smvmch.ac.in', 'AHS Clinical Mentor 1', 'Clinical Coordinator — Critical & Cardiac Care'),
            ('MENTOR_AHS_02', 'mentor2@smvmch.ac.in', 'AHS Clinical Mentor 2', 'Faculty Mentor — Emergency & Trauma'),
            ('MENTOR_AHS_03', 'mentor3@smvmch.ac.in', 'AHS Clinical Mentor 3', 'Faculty Mentor — Medical Lab & Blood Bank'),
            ('MENTOR_AHS_04', 'mentor4@smvmch.ac.in', 'AHS Clinical Mentor 4', 'Faculty Mentor — OT, Anesthesia & Imaging'),
            ('MENTOR_AHS_05', 'mentor5@smvmch.ac.in', 'AHS Clinical Mentor 5', 'Faculty Mentor — Dialysis, Neuro & Embryology')
        ) AS t(mentor_code, email, full_name, designation)
    LOOP
        SELECT id INTO v_user_id
        FROM auth.users
        WHERE LOWER(email) = LOWER(v_mentor.email)
        LIMIT 1;

        IF v_user_id IS NULL THEN
            v_user_id := gen_random_uuid();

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
                v_mentor.email,
                v_encrypted_pw,
                NOW(),
                jsonb_build_object('provider', 'email', 'providers', ARRAY['email']),
                jsonb_build_object(
                    'full_name', v_mentor.full_name,
                    'role', 'mentor',
                    'institution_id', v_inst_id::text,
                    'department_code', 'ALLIED',
                    'mentor_id', v_mentor.mentor_code,
                    'designation', v_mentor.designation,
                    'must_change_password', true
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
                jsonb_build_object('sub', v_user_id::text, 'email', v_mentor.email),
                'email',
                v_user_id::text,
                NOW(),
                NOW(),
                NOW()
            )
            ON CONFLICT DO NOTHING;
        END IF;

        INSERT INTO public.mentors (
            profile_id,
            institution_id,
            department_id,
            department_code,
            mentor_id,
            name,
            email,
            designation,
            max_capacity,
            status
        ) VALUES (
            v_user_id,
            v_inst_id,
            v_dept_id,
            'ALLIED',
            v_mentor.mentor_code,
            v_mentor.full_name,
            v_mentor.email,
            v_mentor.designation,
            25,
            'active'
        )
        ON CONFLICT (mentor_id) DO UPDATE SET
            profile_id = EXCLUDED.profile_id,
            name = EXCLUDED.name,
            email = EXCLUDED.email,
            designation = EXCLUDED.designation,
            department_code = 'ALLIED',
            status = 'active',
            updated_at = timezone('utc'::text, now());
    END LOOP;
END $$;
