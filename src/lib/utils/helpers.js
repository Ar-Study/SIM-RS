import { base } from '$app/paths';

/** Prefix an app-relative path with the configured SvelteKit base path. */
export function withBasePath(path) {
  if (!path?.startsWith('/')) return path;
  if (!base || base === '/') return path;
  if (path === base || path.startsWith(`${base}/`)) return path;
  return `${base}${path}`;
}

export function formatDate(date) {
  if (!date) return '-';
  return new Date(date).toLocaleDateString('id-ID', { day: '2-digit', month: 'short', year: 'numeric' });
}

export function formatDateTime(date) {
  if (!date) return '-';
  return new Date(date).toLocaleDateString('id-ID', {
    day: '2-digit', month: 'short', year: 'numeric',
    hour: '2-digit', minute: '2-digit'
  });
}

export function formatCurrency(amount) {
  return new Intl.NumberFormat('id-ID', { style: 'currency', currency: 'IDR', minimumFractionDigits: 0 }).format(amount || 0);
}

export function generateId(prefix = '') {
  const now = new Date();
  const ts = now.getFullYear().toString().slice(-2) +
    String(now.getMonth() + 1).padStart(2, '0') +
    String(now.getDate()).padStart(2, '0') +
    String(now.getHours()).padStart(2, '0') +
    String(now.getMinutes()).padStart(2, '0') +
    String(now.getSeconds()).padStart(2, '0');
  const rand = Math.random().toString(36).substring(2, 6).toUpperCase();
  return prefix ? `${prefix}-${ts}-${rand}` : `${ts}-${rand}`;
}

export function generateNoRegistration(seq) {
  const d = new Date();
  const y = d.getFullYear().toString().slice(-2);
  const m = String(d.getMonth() + 1).padStart(2, '0');
  return `REG${y}${m}${String(seq).padStart(5, '0')}`;
}

export function formatQueueTicket(ticketNo, visitDate = null) {
  if (ticketNo === null || ticketNo === undefined || ticketNo === '') return '-';
  const raw = String(ticketNo).trim();
  if (raw.length >= 6) return raw;
  const d = visitDate ? new Date(visitDate) : new Date();
  const validDate = Number.isNaN(d.getTime()) ? new Date() : d;
  const prefix =
    validDate.getFullYear().toString().slice(-2) +
    String(validDate.getMonth() + 1).padStart(2, '0') +
    String(validDate.getDate()).padStart(2, '0');
  return `${prefix}${raw.padStart(3, '0')}`;
}

export function generateVisitId() {
  const d = new Date();
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  const rand = Math.random().toString(36).substring(2, 8).toUpperCase();
  return `VIS${y}${m}${day}${rand}`;
}
