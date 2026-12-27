import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { canAccessPath, ROLE_ALLOWED_PREFIXES } from '../src/lib/utils/rbac.js';

const ROOT = process.cwd();

test('RBAC: allows public paths without role', () => {
  assert.equal(canAccessPath(null, '/'), true);
  assert.equal(canAccessPath(null, '/login'), true);
  assert.equal(canAccessPath(null, '/apm'), true);
});

test('RBAC: denies protected paths without role', () => {
  assert.equal(canAccessPath(null, '/admin'), false);
  assert.equal(canAccessPath(undefined, '/kasir'), false);
  assert.equal(canAccessPath('', '/rawat-inap'), false);
  assert.equal(canAccessPath(null, '/rekam-medis'), false);
});

test('RBAC: enforces role boundaries across modules', () => {
  assert.equal(canAccessPath('admin', '/admin'), true);
  assert.equal(canAccessPath('admin', '/kasir'), true);

  assert.equal(canAccessPath('cashier', '/kasir'), true);
  assert.equal(canAccessPath('cashier', '/kasir/kuitansi/123'), true);
  assert.equal(canAccessPath('cashier', '/laporan'), true);
  assert.equal(canAccessPath('cashier', '/admin'), false);
  assert.equal(canAccessPath('cashier', '/rawat-jalan'), false);

  assert.equal(canAccessPath('doctor', '/rawat-jalan'), true);
  assert.equal(canAccessPath('doctor', '/rekam-medis/1'), true);
  assert.equal(canAccessPath('doctor', '/admin'), false);
  assert.equal(canAccessPath('doctor', '/kasir'), false);

  assert.equal(canAccessPath('pharmacist', '/farmasi'), true);
  assert.equal(canAccessPath('pharmacist', '/admin'), false);
  assert.ok(Array.isArray(ROLE_ALLOWED_PREFIXES.registration));
});

test('Auth: fail-closed (no admin fallback) and idle timeout present', () => {
  const authSrc = fs.readFileSync(path.join(ROOT, 'src/lib/auth.js'), 'utf8');
  assert.equal(authSrc.includes("role: 'admin'"), false, 'auth.js must not have fail-open admin fallback');
  assert.match(authSrc, /if\s*\(!profile\s*\|\|\s*profile\.is_active\s*===\s*false\)\s*\{\s*return null;/);
  assert.match(authSrc, /export function startIdleSessionTimer/);
});

test('Secrets hygiene: .env.example contains no hardcoded production secrets', () => {
  const envExample = fs.readFileSync(path.join(ROOT, '.env.example'), 'utf8');
  assert.equal(envExample.includes('S1mRS.S1mRS'), false, '.env.example must not contain hardcoded DB password');
  assert.equal(envExample.includes('iwqgnjxskbhmhmojhifr'), false, '.env.example must not contain real project ref');
  assert.equal(envExample.includes('sb_publishable_'), false, '.env.example must not contain real publishable key');
});

test('Phase 1 SQL migration: hardens RLS, search_path, audit trail, consent & PPA verification', () => {
  const sql = fs.readFileSync(
    path.join(ROOT, 'supabase/migrations/20261227000001_phase1_security_rls_audit_consent.sql'),
    'utf8'
  );
  assert.match(sql, /DROP POLICY IF EXISTS "Allow authenticated full access"/);
  assert.match(sql, /DROP POLICY IF EXISTS "Allow anon read access"/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.get_user_role[\s\S]*SET search_path = public/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.is_admin[\s\S]*SET search_path = public/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.handle_new_user[\s\S]*SET search_path = public/);
  assert.match(sql, /CREATE POLICY "profiles_update_own"[\s\S]*WITH CHECK/);
  assert.match(sql, /REVOKE UPDATE, DELETE ON public\.audit_logs/);
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.log_audit_event/);
  assert.match(sql, /CREATE TABLE IF NOT EXISTS public\.patient_consents/);
  assert.match(sql, /ADD COLUMN IF NOT EXISTS ppa_verified_by/);
});

test('Kasir: receipt print uses withBasePath', () => {
  const kasirSrc = fs.readFileSync(path.join(ROOT, 'src/routes/kasir/+page.svelte'), 'utf8');
  assert.match(kasirSrc, /window\.open\(withBasePath\(`\/kasir\/kuitansi\/\$\{invoiceId\}`\)/);
});

test('Layout sidebar: every active navSections icon has a matching SVG renderer branch', () => {
  const layoutSrc = fs.readFileSync(path.join(ROOT, 'src/routes/+layout.svelte'), 'utf8');
  const navMatch = layoutSrc.match(/const navSections = \[([\s\S]*?)\n  \];/);
  assert.ok(navMatch, 'navSections must exist in +layout.svelte');
  const activeNavLines = navMatch[1]
    .split('\n')
    .filter((line) => !line.trim().startsWith('//'))
    .join('\n');
  const icons = [...activeNavLines.matchAll(/icon:\s*'([^']+)'/g)].map((m) => m[1]);
  assert.ok(icons.includes('monitor'), 'Layar Antrean TV must use monitor icon');
  for (const icon of icons) {
    assert.ok(
      layoutSrc.includes(`item.icon === '${icon}'`),
      `Missing SVG icon renderer branch in +layout.svelte for icon: '${icon}'`
    );
  }
});
