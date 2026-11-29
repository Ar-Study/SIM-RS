-- Migration: Atomic admin_create_user RPC to prevent profiles_id_fkey violations
-- Fixes: "insert or update on table profiles violates foreign key constraint profiles_id_fkey"
-- when supabase.auth.signUp returns a fake UUID for existing emails or unconfirmed users.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE OR REPLACE FUNCTION public.admin_create_user(
  p_email TEXT,
  p_password TEXT,
  p_full_name TEXT,
  p_role TEXT DEFAULT 'registration',
  p_phone TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_email TEXT := lower(trim(COALESCE(p_email, '')));
  v_password TEXT := COALESCE(p_password, '');
  v_name TEXT := trim(COALESCE(p_full_name, ''));
  v_role TEXT := COALESCE(NULLIF(trim(p_role), ''), 'registration');
  v_phone TEXT := NULLIF(trim(COALESCE(p_phone, '')), '');
  v_uid UUID;
  v_pw_hash TEXT;
BEGIN
  -- 1. Only admin can call this RPC
  IF public.get_user_role() <> 'admin' THEN
    RAISE EXCEPTION 'Hanya admin yang dapat menambahkan pengguna baru';
  END IF;

  -- 2. Validate inputs
  IF v_email = '' THEN
    RAISE EXCEPTION 'Email wajib diisi';
  END IF;

  IF v_name = '' THEN
    RAISE EXCEPTION 'Nama lengkap wajib diisi';
  END IF;

  IF length(v_password) < 6 THEN
    RAISE EXCEPTION 'Password minimal 6 karakter';
  END IF;

  -- 3. Check if email already exists in auth.users
  SELECT id INTO v_uid FROM auth.users WHERE lower(email) = v_email LIMIT 1;

  IF v_uid IS NOT NULL THEN
    -- If profile also already exists, reject duplicate email clearly
    IF EXISTS (SELECT 1 FROM public.profiles WHERE id = v_uid) THEN
      RAISE EXCEPTION 'Email % sudah terdaftar', v_email;
    END IF;
  ELSE
    -- Create new confirmed auth user + identity
    v_uid := gen_random_uuid();
    v_pw_hash := extensions.crypt(v_password, extensions.gen_salt('bf'));

    INSERT INTO auth.users (
      instance_id, id, aud, role, email, encrypted_password,
      email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
      created_at, updated_at, confirmation_token, recovery_token,
      email_change_token_new, email_change
    ) VALUES (
      '00000000-0000-0000-0000-000000000000',
      v_uid, 'authenticated', 'authenticated', v_email, v_pw_hash,
      now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('full_name', v_name, 'role', v_role),
      now(), now(), '', '', '', ''
    );

    INSERT INTO auth.identities (
      id, user_id, identity_data, provider, provider_id,
      last_sign_in_at, created_at, updated_at
    ) VALUES (
      gen_random_uuid(), v_uid,
      jsonb_build_object('sub', v_uid::text, 'email', v_email, 'email_verified', true, 'phone_verified', false),
      'email', v_uid::text, now(), now(), now()
    );
  END IF;

  -- 4. Upsert matching profile row
  INSERT INTO public.profiles (id, full_name, email, phone, role, is_active)
  VALUES (v_uid, v_name, v_email, v_phone, v_role, true)
  ON CONFLICT (id) DO UPDATE SET
    full_name = EXCLUDED.full_name,
    email = EXCLUDED.email,
    phone = EXCLUDED.phone,
    role = EXCLUDED.role,
    is_active = true;

  RETURN v_uid;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_create_user(TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_create_user(TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated;
