import { supabase } from './supabase';

/**
 * Record a General Consent, Informed Consent, or Refusal Consent (Permenkes 24/2022).
 */
export async function recordPatientConsent({
  patientId,
  visitationId = null,
  consentType = 'general_consent',
  procedureName = null,
  signerName,
  signerRelation = 'Pasien',
  witnessName = null,
  isAgreed = true,
  notes = null,
  recordedBy = null
}) {
  if (!patientId) throw new Error('patientId wajib diisi');
  if (!signerName?.trim()) throw new Error('Nama penanda tangan wajib diisi');

  const validTypes = ['general_consent', 'informed_consent', 'refusal_consent'];
  if (!validTypes.includes(consentType)) {
    throw new Error(`Jenis consent tidak valid: ${consentType}`);
  }

  const { data, error } = await supabase
    .from('patient_consents')
    .insert({
      patient_id: patientId,
      visitation_id: visitationId,
      consent_type: consentType,
      procedure_name: procedureName,
      signer_name: signerName.trim(),
      signer_relation: signerRelation,
      witness_name: witnessName?.trim() || null,
      is_agreed: Boolean(isAgreed),
      notes: notes?.trim() || null,
      recorded_by: recordedBy
    })
    .select()
    .single();

  if (error) throw error;
  return data;
}

/**
 * Fetch all consents for a patient (optionally filtered by visitationId).
 */
export async function getPatientConsents(patientId, visitationId = null) {
  let query = supabase
    .from('patient_consents')
    .select('*')
    .eq('patient_id', patientId)
    .order('signed_at', { ascending: false });

  if (visitationId) {
    query = query.eq('visitation_id', visitationId);
  }

  const { data, error } = await query;
  if (error) throw error;
  return data || [];
}

/**
 * Verify a CPPT entry by PPA (Dokter/Perawat/Apoteker) with timestamp.
 */
export async function verifyCpptByPpa({ cpptId, userId, role }) {
  if (!cpptId || !userId) throw new Error('cpptId dan userId wajib diisi');
  const { data, error } = await supabase
    .from('cppt')
    .update({
      ppa_verified_by: userId,
      ppa_verified_at: new Date().toISOString(),
      ppa_role: role || 'doctor'
    })
    .eq('id', cpptId)
    .select()
    .single();

  if (error) throw error;
  return data;
}
