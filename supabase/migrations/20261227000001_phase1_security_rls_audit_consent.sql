-- ============================================================================
-- PHASE 1 SECURITY HARDENING, AUDIT TRAIL & RME COMPLIANCE (Permenkes 24/2022)
-- ============================================================================
-- Fixes:
--   SEC-01: Drop universal permissive policies ("Allow authenticated full access",
--           "Allow anon read access") on all public tables.
--   SEC-02: Prevent privilege escalation on public.profiles (role / is_active).
--   SEC-06: Lock search_path on SECURITY DEFINER functions.
--   RME-01: Activate append-only PostgreSQL audit trail triggers on clinical,
--           billing, and profile tables -> public.audit_logs.
--   RME-02: Add patient_consents table (General Consent & Informed Consent).
--   RME-03: Add PPA verification / TTE columns on cppt & discharge_summaries.
-- ============================================================================

-- 1. Drop universal permissive RLS policies across all public tables (SEC-01)
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT tablename
    FROM pg_tables
    WHERE schemaname = 'public'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS "Allow authenticated full access" ON public.%I;', r.tablename);
    EXECUTE format('DROP POLICY IF EXISTS "Allow anon read access" ON public.%I;', r.tablename);
  END LOOP;
END $$;

-- 2. Lock search_path on SECURITY DEFINER helper functions (SEC-06)
CREATE OR REPLACE FUNCTION public.get_user_role()
RETURNS TEXT AS $$
  SELECT role FROM public.profiles WHERE id = auth.uid();
$$ LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public;

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin' AND is_active = true
  );
$$ LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO public.profiles (id, full_name, role, is_active)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    'registration',
    true
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- 3. Prevent privilege escalation on public.profiles (SEC-02)
DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
  FOR UPDATE TO authenticated
  USING (id = auth.uid())
  WITH CHECK (
    id = auth.uid()
    AND role = (SELECT p.role FROM public.profiles p WHERE p.id = auth.uid())
    AND is_active = (SELECT p.is_active FROM public.profiles p WHERE p.id = auth.uid())
  );

-- 4. Enforce append-only on public.audit_logs (RME-01)
REVOKE UPDATE, DELETE ON public.audit_logs FROM authenticated, anon;

CREATE OR REPLACE FUNCTION public.log_audit_event()
RETURNS TRIGGER AS $$
DECLARE
  v_row JSONB;
  v_record_id TEXT;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_row := to_jsonb(OLD);
    v_record_id := COALESCE(v_row->>'id', v_row->>'patient_id', v_row->>'visit_id', v_row->>'invoice_id', v_row->>'prescription_id', '');
    INSERT INTO public.audit_logs (user_id, action, table_name, record_id, old_data, new_data)
    VALUES (auth.uid(), TG_OP, TG_TABLE_NAME, v_record_id, v_row, NULL);
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    v_row := to_jsonb(NEW);
    v_record_id := COALESCE(v_row->>'id', v_row->>'patient_id', v_row->>'visit_id', v_row->>'invoice_id', v_row->>'prescription_id', '');
    INSERT INTO public.audit_logs (user_id, action, table_name, record_id, old_data, new_data)
    VALUES (auth.uid(), TG_OP, TG_TABLE_NAME, v_record_id, to_jsonb(OLD), v_row);
    RETURN NEW;
  ELSE
    v_row := to_jsonb(NEW);
    v_record_id := COALESCE(v_row->>'id', v_row->>'patient_id', v_row->>'visit_id', v_row->>'invoice_id', v_row->>'prescription_id', '');
    INSERT INTO public.audit_logs (user_id, action, table_name, record_id, old_data, new_data)
    VALUES (auth.uid(), TG_OP, TG_TABLE_NAME, v_record_id, NULL, v_row);
    RETURN NEW;
  END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Attach audit triggers to core clinical, billing, and profile tables
DO $$
DECLARE
  t TEXT;
  audited_tables TEXT[] := ARRAY[
    'patients',
    'patient_visitations',
    'cppt',
    'assessments',
    'patient_diagnoses',
    'prescriptions',
    'lab_analysis',
    'radiology_orders',
    'billing_invoices',
    'treatment_bills',
    'profiles'
  ];
BEGIN
  FOREACH t IN ARRAY audited_tables LOOP
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = t) THEN
      EXECUTE format('DROP TRIGGER IF EXISTS trg_audit_%I ON public.%I;', t, t);
      EXECUTE format(
        'CREATE TRIGGER trg_audit_%I AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.log_audit_event();',
        t, t
      );
    END IF;
  END LOOP;
END $$;

-- 5. General Consent & Informed Consent table (RME-02)
CREATE TABLE IF NOT EXISTS public.patient_consents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id TEXT NOT NULL REFERENCES public.patients(patient_id) ON DELETE CASCADE,
  visitation_id TEXT REFERENCES public.patient_visitations(visit_id) ON DELETE SET NULL,
  consent_type TEXT NOT NULL CHECK (consent_type IN ('general_consent', 'informed_consent', 'refusal_consent')),
  procedure_name TEXT,
  signer_name TEXT NOT NULL,
  signer_relation TEXT NOT NULL DEFAULT 'Pasien',
  witness_name TEXT,
  is_agreed BOOLEAN NOT NULL DEFAULT true,
  notes TEXT,
  recorded_by UUID REFERENCES auth.users(id),
  signed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.patient_consents ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "patient_consents_read" ON public.patient_consents;
CREATE POLICY "patient_consents_read" ON public.patient_consents
  FOR SELECT TO authenticated
  USING (public.get_user_role() IN ('admin', 'registration', 'doctor', 'nurse', 'igd'));

DROP POLICY IF EXISTS "patient_consents_insert" ON public.patient_consents;
CREATE POLICY "patient_consents_insert" ON public.patient_consents
  FOR INSERT TO authenticated
  WITH CHECK (public.get_user_role() IN ('admin', 'registration', 'doctor', 'nurse', 'igd'));

DROP TRIGGER IF EXISTS trg_audit_patient_consents ON public.patient_consents;
CREATE TRIGGER trg_audit_patient_consents
  AFTER INSERT OR UPDATE OR DELETE ON public.patient_consents
  FOR EACH ROW EXECUTE FUNCTION public.log_audit_event();

-- 6. PPA Verification / TTE columns on cppt & discharge_summaries (RME-03)
ALTER TABLE public.cppt
  ADD COLUMN IF NOT EXISTS ppa_verified_by UUID REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS ppa_verified_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS ppa_role TEXT;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'discharge_summaries') THEN
    ALTER TABLE public.discharge_summaries
      ADD COLUMN IF NOT EXISTS dpjp_verified_by UUID REFERENCES auth.users(id),
      ADD COLUMN IF NOT EXISTS dpjp_verified_at TIMESTAMPTZ;
  END IF;
END $$;
