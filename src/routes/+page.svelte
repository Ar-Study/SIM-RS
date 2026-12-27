<script>
  import { onMount } from 'svelte';
  import { supabase } from '$lib/supabase.js';
  import { getClinicMap } from '$lib/utils/clinics.js';
  import { getCurrentUser } from '$lib/auth.js';
  import { formatCurrency, formatDateTime, withBasePath } from '$lib/utils/helpers.js';
  import { VISIT_TYPES } from '$lib/utils/constants.js';

  let user = $state(null);
  let profile = $state(null);
  let now = $state(new Date());
  let loading = $state(true);

  let todayPatients = $state(0);
  let queueCount = $state(0);
  let inpatientCount = $state(0);
  let todayRevenue = $state(0);

  let recentVisits = $state([]);
  let bedAvailability = $state([]);
  let clinicStats = $state([]);

  let timer;

  const greeting = $derived.by(() => {
    const h = now.getHours();
    if (h < 12) return 'Selamat Pagi';
    if (h < 15) return 'Selamat Siang';
    if (h < 18) return 'Selamat Sore';
    return 'Selamat Malam';
  });

  const formattedDate = $derived(
    now.toLocaleDateString('id-ID', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
  );

  const formattedTime = $derived(
    now.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit', second: '2-digit' })
  );

  const maxClinicCount = $derived.by(() => {
    if (clinicStats.length === 0) return 1;
    return Math.max(...clinicStats.map(c => c.count), 1);
  });

  const quickActions = [
    { label: 'Registrasi Baru', desc: 'Daftar kunjungan', href: '/registrasi', tag: 'Front Office', isCritical: false },
    { label: 'IGD / Triase', desc: 'Gawat darurat', href: '/igd', tag: 'Darurat', isCritical: true },
    { label: 'Rawat Jalan', desc: 'Poliklinik aktif', href: '/rawat-jalan', tag: 'Klinis', isCritical: false },
    { label: 'Rawat Inap', desc: 'Bangsal & bed', href: '/rawat-inap', tag: 'Klinis', isCritical: false },
    { label: 'Farmasi', desc: 'Resep & obat', href: '/farmasi', tag: 'Penunjang', isCritical: false },
    { label: 'Kasir / Billing', desc: 'Pembayaran', href: '/kasir', tag: 'Keuangan', isCritical: false }
  ];

  function getVisitTypeBadge(type) {
    switch (type) {
      case 'rawat_jalan': return 'badge-info';
      case 'rawat_inap': return 'badge-warning';
      case 'igd': return 'badge-danger';
      default: return 'badge-gray';
    }
  }

  function getVisitTypeLabel(type) {
    return VISIT_TYPES[type] || type;
  }

  function getStatusLabel(visit) {
    if (visit.status_keluar === '1') return 'Selesai';
    if (visit.status_periksa === '1') return 'Diperiksa';
    return 'Menunggu';
  }

  function getStatusClass(visit) {
    if (visit.status_keluar === '1') return 'badge-success';
    if (visit.status_periksa === '1') return 'badge-info';
    return 'badge-warning';
  }

  function getBedBarColor(percentage) {
    if (percentage >= 90) return 'bg-[#DC2626]';
    if (percentage >= 70) return 'bg-[#D97706]';
    return 'bg-[#0077B6]';
  }

  async function fetchDashboardData() {
    loading = true;
    try {
      const todayStart = new Date();
      todayStart.setHours(0, 0, 0, 0);
      const todayEnd = new Date();
      todayEnd.setHours(23, 59, 59, 999);

      const [visitsResult, queueResult, inpatientResult, revenueResult, bedsResult, recentResult, clinicResult] = await Promise.all([
        supabase
          .from('patient_visitations')
          .select('visit_id', { count: 'exact', head: true })
          .gte('visit_date', todayStart.toISOString())
          .lte('visit_date', todayEnd.toISOString()),
        supabase
          .from('patient_visitations')
          .select('visit_id', { count: 'exact', head: true })
          .gte('visit_date', todayStart.toISOString())
          .lte('visit_date', todayEnd.toISOString())
          .eq('status_periksa', '0')
          .eq('status_keluar', '0'),
        supabase
          .from('patient_visitations')
          .select('visit_id', { count: 'exact', head: true })
          .eq('visit_type', 'rawat_inap')
          .eq('status_keluar', '0'),
        supabase
          .from('billing_invoices')
          .select('net_amount')
          .eq('status', 'paid')
          .gte('paid_at', todayStart.toISOString())
          .lte('paid_at', todayEnd.toISOString()),
        supabase
          .from('room_classes')
          .select(`
            class_id,
            name,
            rooms:rooms (
              room_id,
              beds:beds (
                bed_id,
                is_occupied,
                is_active
              )
            )
          `),
        supabase
          .from('patient_visitations')
          .select(`
            visit_id,
            visit_date,
            visit_type,
            clinic_id,
            status_periksa,
            status_keluar,
            ticket_no,
            patients:patient_id ( full_name, no_registration, nik )
          `)
          .order('visit_date', { ascending: false })
          .limit(10),
        supabase
          .from('patient_visitations')
          .select('clinic_id')
          .gte('visit_date', todayStart.toISOString())
          .lte('visit_date', todayEnd.toISOString())
      ]);

      todayPatients = visitsResult.count || 0;
      queueCount = queueResult.count || 0;
      inpatientCount = inpatientResult.count || 0;
      todayRevenue = (revenueResult.data || []).reduce((sum, inv) => sum + (inv.net_amount || 0), 0);

      const clinicMap = await getClinicMap();

      recentVisits = (recentResult.data || []).map(v => ({
        ...v,
        patient_name: v.patients?.full_name || '-',
        patient_no: v.patients?.no_registration || '-',
        patient_nik: v.patients?.nik || '-',
        clinic_name: clinicMap[v.clinic_id] || v.clinic_id || '-'
      }));

      bedAvailability = (bedsResult.data || []).map(rc => {
        const allBeds = (rc.rooms || []).flatMap(r => r.beds || []);
        const activeBeds = allBeds.filter(b => b.is_active);
        const occupiedBeds = activeBeds.filter(b => b.is_occupied);
        return {
          class_id: rc.class_id,
          name: rc.name,
          total: activeBeds.length,
          occupied: occupiedBeds.length,
          available: activeBeds.length - occupiedBeds.length,
          percentage: activeBeds.length > 0 ? Math.round((occupiedBeds.length / activeBeds.length) * 100) : 0
        };
      }).filter(rc => rc.total > 0);

      const clinicCounts = {};
      (clinicResult.data || []).forEach(v => {
        const name = clinicMap[v.clinic_id] || v.clinic_id || 'Tidak Diketahui';
        clinicCounts[name] = (clinicCounts[name] || 0) + 1;
      });
      clinicStats = Object.entries(clinicCounts)
        .map(([name, count]) => ({ name, count }))
        .sort((a, b) => b.count - a.count)
        .slice(0, 8);
    } catch (err) {
      console.error('Dashboard fetch error:', err);
    } finally {
      loading = false;
    }
  }

  onMount(async () => {
    try {
      const u = await getCurrentUser();
      user = u;
      profile = u?.profile || null;
    } catch (e) {
      console.error('Auth error:', e);
    }

    await fetchDashboardData();

    timer = setInterval(() => {
      now = new Date();
    }, 1000);

    return () => clearInterval(timer);
  });
</script>

<svelte:head>
  <title>Dashboard — SIMRS MediCare+</title>
</svelte:head>

<div class="min-h-screen bg-[#FAFCFF] overflow-x-hidden">
  <div class="max-w-7xl mx-auto px-4 py-5 md:p-6 lg:p-8 space-y-6">
    <!-- Clinical Welcome Header (MediCare+ Clean Surface, No Flashy Gradients) -->
    <header class="bg-white rounded-lg border border-[#E2E8F0] border-l-4 border-l-[#0077B6] shadow-card p-5 md:p-6">
      <div class="flex flex-col md:flex-row md:items-center md:justify-between gap-4">
        <div class="space-y-1">
          <p class="text-[11px] font-bold uppercase tracking-[0.08em] text-[#0077B6]">
            Portal Operasional Rumah Sakit
          </p>
          <h1 class="text-2xl md:text-[34px] md:leading-[1.2] font-bold text-[#0F172A] tracking-[0.01em]">
            {greeting}, {profile?.full_name || 'Pengguna'}
          </h1>
          <p class="text-sm md:text-base text-[#475569]">
            Pantau antrean, kunjungan pasien, dan ketersediaan tempat tidur secara real-time.
          </p>
        </div>

        <div class="flex flex-col sm:flex-row sm:items-center gap-3 md:gap-5 shrink-0">
          <div class="sm:text-right border-t sm:border-t-0 sm:border-r border-[#E2E8F0] pt-3 sm:pt-0 sm:pr-5">
            <p class="text-xs font-semibold text-[#475569]">{formattedDate}</p>
            <p class="text-xl md:text-2xl font-mono font-semibold text-[#0F172A] tabular-nums" aria-live="off">
              {formattedTime}
            </p>
          </div>
          <a href={withBasePath('/registrasi')} class="btn-primary w-full sm:w-auto">
            <svg class="w-4 h-4 shrink-0" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true">
              <path d="M12 5v14M5 12h14" />
            </svg>
            <span>Registrasi Pasien</span>
          </a>
        </div>
      </div>
    </header>

    <!-- KPI Stats Grid (Mobile-First: 1 col -> 2 cols -> 4 cols) -->
    <section aria-label="Ringkasan Operasional Hari Ini" class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
      <article class="card-hover">
        <div class="flex items-start justify-between gap-3">
          <div class="min-w-0 space-y-1">
            <p class="text-[11px] font-bold text-[#475569] uppercase tracking-[0.08em]">Pasien Hari Ini</p>
            <p class="text-2xl md:text-3xl font-mono font-semibold text-[#0F172A] tabular-nums">{todayPatients}</p>
            <p class="text-xs text-[#475569]">Total registrasi aktif</p>
          </div>
          <div class="shrink-0 w-11 h-11 rounded-lg bg-[#F0F7FF] border border-[#90E0EF] flex items-center justify-center text-[#0077B6]" aria-hidden="true">
            <svg class="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
              <path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" />
              <circle cx="9" cy="7" r="4" />
              <path d="M22 21v-2a4 4 0 0 0-3-3.87" />
              <path d="M16 3.13a4 4 0 0 1 0 7.75" />
            </svg>
          </div>
        </div>
      </article>

      <article class="card-hover">
        <div class="flex items-start justify-between gap-3">
          <div class="min-w-0 space-y-1">
            <p class="text-[11px] font-bold text-[#475569] uppercase tracking-[0.08em]">Antrean Menunggu</p>
            <p class="text-2xl md:text-3xl font-mono font-semibold text-[#0F172A] tabular-nums">{queueCount}</p>
            <p class="text-xs text-[#D97706] font-medium">Belum diperiksa</p>
          </div>
          <div class="shrink-0 w-11 h-11 rounded-lg bg-[#FFFBEB] border border-[#FDE68A] flex items-center justify-center text-[#D97706]" aria-hidden="true">
            <svg class="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
              <circle cx="12" cy="12" r="10" />
              <polyline points="12 6 12 12 16 14" />
            </svg>
          </div>
        </div>
      </article>

      <article class="card-hover">
        <div class="flex items-start justify-between gap-3">
          <div class="min-w-0 space-y-1">
            <p class="text-[11px] font-bold text-[#475569] uppercase tracking-[0.08em]">Rawat Inap Aktif</p>
            <p class="text-2xl md:text-3xl font-mono font-semibold text-[#0F172A] tabular-nums">{inpatientCount}</p>
            <p class="text-xs text-[#059669] font-medium">Sedang dirawat</p>
          </div>
          <div class="shrink-0 w-11 h-11 rounded-lg bg-[#ECFDF5] border border-[#A7F3D0] flex items-center justify-center text-[#059669]" aria-hidden="true">
            <svg class="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
              <path d="M2 4v16" />
              <path d="M2 8h18a2 2 0 0 1 2 2v10" />
              <path d="M2 17h20" />
              <path d="M6 8v9" />
            </svg>
          </div>
        </div>
      </article>

      <article class="card-hover">
        <div class="flex items-start justify-between gap-3">
          <div class="min-w-0 space-y-1">
            <p class="text-[11px] font-bold text-[#475569] uppercase tracking-[0.08em]">Pendapatan Hari Ini</p>
            <p class="text-xl md:text-2xl font-mono font-semibold text-[#0F172A] truncate tabular-nums">{formatCurrency(todayRevenue)}</p>
            <p class="text-xs text-[#475569]">Invoice lunas hari ini</p>
          </div>
          <div class="shrink-0 w-11 h-11 rounded-lg bg-[#F0F7FF] border border-[#90E0EF] flex items-center justify-center text-[#0077B6]" aria-hidden="true">
            <svg class="w-5 h-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
              <line x1="12" y1="1" x2="12" y2="23" />
              <path d="M17 5H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6" />
            </svg>
          </div>
        </div>
      </article>
    </section>

    <!-- Quick Actions (MediCare+ Clinical Tiles, >=44px touch targets) -->
    <section aria-label="Aksi Cepat Modul" class="card">
      <div class="flex items-center justify-between mb-4">
        <h2 class="text-lg md:text-xl font-semibold text-[#0F172A]">Aksi Cepat</h2>
        <span class="text-xs font-medium text-[#475569]">Navigasi unit utama</span>
      </div>
      <div class="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-6 gap-3">
        {#each quickActions as action}
          <a
            href={withBasePath(action.href)}
            class="group flex flex-col justify-between gap-2 min-h-[76px] p-4 rounded-lg border bg-white transition-all duration-150 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0077B6] focus-visible:ring-offset-2
              {action.isCritical
                ? 'border-[#FECACA] hover:border-[#DC2626] hover:bg-[#FEF2F2]/60'
                : 'border-[#E2E8F0] hover:border-[#0077B6] hover:bg-[#F0F7FF]'}"
          >
            <div class="flex items-center justify-between gap-2">
              <span
                class="text-[11px] font-bold uppercase tracking-[0.06em]
                  {action.isCritical ? 'text-[#DC2626]' : 'text-[#0077B6]'}"
              >
                {action.tag}
              </span>
              <svg class="w-4 h-4 text-[#94A3B8] group-hover:text-[#0077B6] transition-colors" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
                <path d="M9 18l6-6-6-6" />
              </svg>
            </div>
            <div>
              <p class="text-sm font-semibold text-[#0F172A]">{action.label}</p>
              <p class="text-xs text-[#475569]">{action.desc}</p>
            </div>
          </a>
        {/each}
      </div>
    </section>

    <!-- Main Data Grid: Recent Visits + Bed Availability -->
    <div class="grid grid-cols-1 lg:grid-cols-3 gap-6">
      <!-- Recent Visits Table (Left - 2 cols) -->
      <section aria-label="Kunjungan Terbaru" class="lg:col-span-2 card">
        <div class="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2 mb-4">
          <div>
            <h2 class="text-lg md:text-xl font-semibold text-[#0F172A]">Kunjungan Terbaru</h2>
            <p class="text-xs text-[#475569]">10 registrasi pasien terakhir di seluruh unit</p>
          </div>
          <a href={withBasePath('/rawat-jalan')} class="btn-ghost btn-sm w-full sm:w-auto">
            Lihat Semua
          </a>
        </div>

        <div class="overflow-x-auto -mx-4 md:mx-0">
          <div class="inline-block min-w-full align-middle px-4 md:px-0">
            {#if loading}
              <div class="flex flex-col items-center justify-center py-12 gap-3" role="status" aria-label="Memuat data kunjungan">
                <div class="animate-spin rounded-full h-8 w-8 border-2 border-[#E2E8F0] border-t-[#0077B6]"></div>
                <p class="text-sm text-[#475569]">Memuat kunjungan terbaru...</p>
              </div>
            {:else if recentVisits.length === 0}
              <div class="text-center py-12 px-4 rounded-lg bg-[#FAFCFF] border border-dashed border-[#CBD5E1]">
                <svg class="w-10 h-10 mx-auto mb-3 text-[#94A3B8]" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" aria-hidden="true">
                  <path d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2" />
                  <rect x="9" y="3" width="6" height="4" rx="1" />
                  <path d="M9 14l2 2 4-4" />
                </svg>
                <p class="text-sm font-semibold text-[#0F172A]">Belum ada kunjungan hari ini</p>
                <p class="text-xs text-[#475569] mt-1">Mulai dengan mendaftarkan pasien baru melalui tombol Registrasi Pasien.</p>
              </div>
            {:else}
              <table class="min-w-full divide-y divide-[#E2E8F0]">
                <thead>
                  <tr class="table-header">
                    <th scope="col" class="px-3 py-3">#</th>
                    <th scope="col" class="px-3 py-3">Pasien &amp; No. RM</th>
                    <th scope="col" class="px-3 py-3 hidden sm:table-cell">ID Kunjungan</th>
                    <th scope="col" class="px-3 py-3 hidden md:table-cell">Poli / Unit</th>
                    <th scope="col" class="px-3 py-3 hidden xl:table-cell">Waktu</th>
                    <th scope="col" class="px-3 py-3">Jenis</th>
                    <th scope="col" class="px-3 py-3">Status</th>
                  </tr>
                </thead>
                <tbody class="divide-y divide-[#E2E8F0] bg-white">
                  {#each recentVisits as visit, i}
                    <tr class="hover:bg-[#F0F7FF]/60 transition-colors">
                      <td class="px-3 py-3 font-mono text-xs text-[#475569]">{i + 1}</td>
                      <td class="px-3 py-3">
                        <p class="text-sm font-semibold text-[#0F172A]">{visit.patient_name}</p>
                        <p class="text-xs font-mono text-[#475569]">{visit.patient_no}</p>
                      </td>
                      <td class="px-3 py-3 hidden sm:table-cell font-mono text-xs text-[#475569]">{visit.visit_id}</td>
                      <td class="px-3 py-3 hidden md:table-cell text-sm text-[#475569]">{visit.clinic_name}</td>
                      <td class="px-3 py-3 hidden xl:table-cell font-mono text-xs text-[#475569]">{formatDateTime(visit.visit_date)}</td>
                      <td class="px-3 py-3">
                        <span class="badge {getVisitTypeBadge(visit.visit_type)}">{getVisitTypeLabel(visit.visit_type)}</span>
                      </td>
                      <td class="px-3 py-3">
                        <span class="badge {getStatusClass(visit)}">{getStatusLabel(visit)}</span>
                      </td>
                    </tr>
                  {/each}
                </tbody>
              </table>
            {/if}
          </div>
        </div>
      </section>

      <!-- Bed Availability (Right - 1 col) -->
      <section aria-label="Ketersediaan Tempat Tidur" class="card">
        <div class="flex items-center justify-between mb-4">
          <div>
            <h2 class="text-lg md:text-xl font-semibold text-[#0F172A]">Tempat Tidur</h2>
            <p class="text-xs text-[#475569]">Okupansi per kelas perawatan</p>
          </div>
          <a href={withBasePath('/rawat-inap')} class="text-xs font-semibold text-[#0077B6] hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0077B6] rounded">
            Detail
          </a>
        </div>

        <div class="space-y-4">
          {#if loading}
            <div class="flex items-center justify-center py-12" role="status" aria-label="Memuat ketersediaan tempat tidur">
              <div class="animate-spin rounded-full h-8 w-8 border-2 border-[#E2E8F0] border-t-[#0077B6]"></div>
            </div>
          {:else if bedAvailability.length === 0}
            <div class="text-center py-12 px-4 rounded-lg bg-[#FAFCFF] border border-dashed border-[#CBD5E1]">
              <p class="text-sm font-semibold text-[#0F172A]">Belum ada data kamar</p>
              <p class="text-xs text-[#475569] mt-1">Tambahkan kelas kamar dan bed di menu Admin.</p>
            </div>
          {:else}
            {#each bedAvailability as room}
              <div class="space-y-1.5">
                <div class="flex items-center justify-between gap-2">
                  <span class="text-sm font-semibold text-[#0F172A]">{room.name}</span>
                  <span class="text-xs font-mono text-[#475569]">{room.occupied}/{room.total} terisi</span>
                </div>
                <div class="w-full bg-[#E2E8F0] rounded-full h-2.5 overflow-hidden" role="progressbar" aria-valuenow={room.percentage} aria-valuemin="0" aria-valuemax="100" aria-label="Okupansi {room.name}">
                  <div
                    class="h-2.5 rounded-full transition-all duration-500 {getBedBarColor(room.percentage)}"
                    style="width: {room.percentage}%"
                  ></div>
                </div>
                <div class="flex justify-between text-xs">
                  <span class="font-mono text-[#475569]">{room.percentage}%</span>
                  <span class="font-semibold {room.available > 0 ? 'text-[#059669]' : 'text-[#DC2626]'}">
                    {room.available > 0 ? `${room.available} tersedia` : 'Penuh (0 tersedia)'}
                  </span>
                </div>
              </div>
            {/each}
          {/if}
        </div>
      </section>
    </div>

    <!-- Poli Stats Bar Chart -->
    <section aria-label="Statistik Poliklinik Hari Ini" class="card">
      <div class="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-1 mb-4">
        <h2 class="text-lg md:text-xl font-semibold text-[#0F172A]">Poli Paling Ramai Hari Ini</h2>
        <span class="text-xs font-mono font-medium text-[#475569]">{clinicStats.length} poli aktif</span>
      </div>
      <div class="space-y-3">
        {#if loading}
          <div class="flex items-center justify-center py-10" role="status" aria-label="Memuat statistik poliklinik">
            <div class="animate-spin rounded-full h-8 w-8 border-2 border-[#E2E8F0] border-t-[#0077B6]"></div>
          </div>
        {:else if clinicStats.length === 0}
          <div class="text-center py-10 px-4 rounded-lg bg-[#FAFCFF] border border-dashed border-[#CBD5E1]">
            <p class="text-sm text-[#475569]">Belum ada data kunjungan poliklinik hari ini</p>
          </div>
        {:else}
          {#each clinicStats as clinic, i}
            {@const barWidth = Math.max(Math.round((clinic.count / maxClinicCount) * 100), 12)}
            <div class="flex flex-col sm:flex-row sm:items-center gap-1.5 sm:gap-4">
              <div class="flex items-center gap-2 sm:w-52 shrink-0">
                <span class="text-xs font-mono text-[#475569] w-5 text-right">{i + 1}.</span>
                <span class="text-sm font-medium text-[#0F172A] truncate">{clinic.name}</span>
              </div>
              <div class="flex-1 bg-[#F0F7FF] border border-[#E2E8F0] rounded-lg h-7 overflow-hidden">
                <div
                  class="h-full rounded-md flex items-center px-3 transition-all duration-500
                    {i === 0 ? 'bg-[#0077B6]' : i === 1 ? 'bg-[#0096C7]' : i === 2 ? 'bg-[#48CAE4]' : 'bg-[#90E0EF]'}"
                  style="width: {barWidth}%"
                >
                  <span class="text-xs font-mono font-semibold {i < 2 ? 'text-white' : 'text-[#0F172A]'} whitespace-nowrap">
                    {clinic.count} pasien
                  </span>
                </div>
              </div>
            </div>
          {/each}
        {/if}
      </div>
    </section>
  </div>
</div>
