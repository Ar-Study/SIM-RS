-- Migration: Fix RLS policies for billing_invoices & treatment_bills,
-- allow NULL tariff_id + add billing source columns so Lab/Rad/Obat enter Kasir,
-- prevent duplicate paid invoices per visit, and enforce unique NIK on patients.

-- 1. Fix treatment_bills schema so addLabBill, addRadiologyBill, addDrugBill, addTreatmentBill work
ALTER TABLE public.treatment_bills
  ALTER COLUMN tariff_id DROP NOT NULL;

ALTER TABLE public.treatment_bills
  ADD COLUMN IF NOT EXISTS unit_price NUMERIC DEFAULT 0,
  ADD COLUMN IF NOT EXISTS source_type TEXT,
  ADD COLUMN IF NOT EXISTS source_id TEXT;

CREATE INDEX IF NOT EXISTS idx_treatment_bills_source ON public.treatment_bills (visit_id, source_type, source_id);

-- 2. Fix RLS policies on billing_invoices & treatment_bills
DROP POLICY IF EXISTS "invoices_insert" ON public.billing_invoices;
DROP POLICY IF EXISTS "invoices_update" ON public.billing_invoices;
CREATE POLICY "invoices_insert" ON public.billing_invoices
  FOR INSERT WITH CHECK (
    auth.role() = 'authenticated'
    AND public.get_user_role() IN ('admin','cashier','registration','doctor','nurse','pharmacist','igd')
  );
CREATE POLICY "invoices_update" ON public.billing_invoices
  FOR UPDATE USING (
    auth.role() = 'authenticated'
    AND public.get_user_role() IN ('admin','cashier','registration','doctor','nurse','pharmacist','igd')
  );

DROP POLICY IF EXISTS "bills_insert" ON public.treatment_bills;
DROP POLICY IF EXISTS "bills_update" ON public.treatment_bills;
DROP POLICY IF EXISTS "bills_delete" ON public.treatment_bills;
CREATE POLICY "bills_insert" ON public.treatment_bills
  FOR INSERT WITH CHECK (
    auth.role() = 'authenticated'
    AND public.get_user_role() IN ('admin','doctor','nurse','cashier','igd','lab_tech','radiology_tech','pharmacist','registration')
  );
CREATE POLICY "bills_update" ON public.treatment_bills
  FOR UPDATE USING (
    auth.role() = 'authenticated'
    AND public.get_user_role() IN ('admin','doctor','nurse','cashier','igd','lab_tech','radiology_tech','pharmacist')
  );
CREATE POLICY "bills_delete" ON public.treatment_bills
  FOR DELETE USING (
    auth.role() = 'authenticated'
    AND public.get_user_role() IN ('admin','doctor','nurse','cashier','igd')
  );

-- 3. Prevent duplicate paid invoices for the same visit_id
CREATE UNIQUE INDEX IF NOT EXISTS idx_billing_invoices_visit_paid
  ON public.billing_invoices (visit_id)
  WHERE status = 'paid';

-- 4. Prevent duplicate NIK on public.patients (clean any accidental empty strings first)
UPDATE public.patients SET nik = NULL WHERE nik IS NOT NULL AND trim(nik) = '';

CREATE UNIQUE INDEX IF NOT EXISTS idx_patients_nik_unique
  ON public.patients (nik)
  WHERE nik IS NOT NULL AND trim(nik) <> '';
