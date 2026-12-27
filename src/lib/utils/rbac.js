// Role-Based Access Control (RBAC) for SIM-RS routes and sidebar navigation

export const ROLE_ALLOWED_PREFIXES = {
  admin: ['*'],
  registration: ['/', '/apm', '/registrasi', '/rekam-medis'],
  doctor: ['/', '/rawat-jalan', '/rawat-inap', '/igd', '/rekam-medis', '/operasi', '/ibs', '/icu', '/nicu', '/vk', '/obsygn', '/hd', '/laporan'],
  nurse: ['/', '/rawat-jalan', '/rawat-inap', '/igd', '/rekam-medis', '/icu', '/nicu', '/vk', '/obsygn', '/hd'],
  pharmacist: ['/', '/farmasi', '/laporan'],
  lab_tech: ['/', '/laboratorium', '/rekam-medis'],
  radiology_tech: ['/', '/radiologi', '/rekam-medis'],
  cashier: ['/', '/kasir', '/laporan'],
  warehouse: ['/', '/farmasi'],
  igd: ['/', '/igd', '/rawat-jalan', '/registrasi', '/rekam-medis']
};

export function canAccessPath(role, pathname) {
  if (!pathname || pathname === '/' || pathname.startsWith('/login') || pathname.startsWith('/apm') || pathname.startsWith('/antrian-tv')) {
    return true;
  }
  if (!role) return false;
  const allowed = ROLE_ALLOWED_PREFIXES[role] || ['/'];
  if (allowed.includes('*')) return true;
  return allowed.some((prefix) => {
    if (prefix === '/') return pathname === '/';
    return pathname === prefix || pathname.startsWith(`${prefix}/`);
  });
}
