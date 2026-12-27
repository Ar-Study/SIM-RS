<script>
  import { onMount } from 'svelte';
  import { supabase } from '$lib/supabase.js';
  import { getClinicMap } from '$lib/utils/clinics.js';
  import { formatQueueTicket, withBasePath } from '$lib/utils/helpers.js';

  let now = $state(new Date());
  let loading = $state(true);
  let clinics = $state([]);
  let selectedClinicId = $state('ALL');
  let soundEnabled = $state(false);
  let isFullscreen = $state(false);

  let activeCalls = $state([]);
  let waitingQueue = $state([]);
  let lastAnnouncedId = $state(null);

  let clockTimer;
  let refreshTimer;

  const formattedDate = $derived(
    now.toLocaleDateString('id-ID', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
  );
  const formattedTime = $derived(
    now.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit', second: '2-digit' })
  );

  const filteredActive = $derived(
    selectedClinicId === 'ALL'
      ? activeCalls
      : activeCalls.filter((v) => v.clinic_id === selectedClinicId)
  );

  const filteredWaiting = $derived(
    selectedClinicId === 'ALL'
      ? waitingQueue
      : waitingQueue.filter((v) => v.clinic_id === selectedClinicId)
  );

  const primaryCall = $derived(filteredActive[0] || null);
  const secondaryCalls = $derived(filteredActive.slice(1, 5));

  function announceTicket(visit) {
    if (!soundEnabled || typeof window === 'undefined' || !('speechSynthesis' in window)) return;
    try {
      window.speechSynthesis.cancel();
      const ticketText = visit.formatted_ticket.split('').join(' ');
      const utterance = new SpeechSynthesisUtterance(
        `Nomor antrean ${ticketText}, silakan menuju ${visit.clinic_name}`
      );
      utterance.lang = 'id-ID';
      utterance.rate = 0.92;
      window.speechSynthesis.speak(utterance);
    } catch (err) {
      console.warn('TTS announcement failed:', err);
    }
  }

  function toggleFullscreen() {
    if (typeof document === 'undefined') return;
    if (!document.fullscreenElement) {
      document.documentElement.requestFullscreen?.();
      isFullscreen = true;
    } else {
      document.exitFullscreen?.();
      isFullscreen = false;
    }
  }

  async function fetchQueueData() {
    try {
      const todayStart = new Date();
      todayStart.setHours(0, 0, 0, 0);
      const todayEnd = new Date();
      todayEnd.setHours(23, 59, 59, 999);

      const [clinicMap, visitsRes] = await Promise.all([
        getClinicMap(),
        supabase
          .from('patient_visitations')
          .select(`
            visit_id,
            visit_date,
            clinic_id,
            ticket_no,
            status_periksa,
            status_keluar,
            patients:patient_id ( full_name, no_registration ),
            employees:doctor_id ( full_name )
          `)
          .eq('visit_type', 'rawat_jalan')
          .eq('status_keluar', '0')
          .gte('visit_date', todayStart.toISOString())
          .lte('visit_date', todayEnd.toISOString())
          .order('visit_date', { ascending: true })
      ]);

      const clinicEntries = Object.entries(clinicMap)
        .map(([id, name]) => ({ id, name }))
        .sort((a, b) => a.name.localeCompare(b.name));
      clinics = clinicEntries;

      const mapped = (visitsRes.data || []).map((v) => ({
        ...v,
        formatted_ticket: formatQueueTicket(v.ticket_no),
        patient_name: v.patients?.full_name || 'Pasien',
        patient_no: v.patients?.no_registration || '-',
        doctor_name: v.employees?.full_name || 'Dokter Jaga',
        clinic_name: clinicMap[v.clinic_id] || v.clinic_id || 'Poliklinik'
      }));

      const inProgress = mapped.filter((v) => v.status_periksa === '1').reverse();
      const waiting = mapped.filter((v) => v.status_periksa === '0');

      if (inProgress.length > 0 && inProgress[0].visit_id !== lastAnnouncedId) {
        if (lastAnnouncedId !== null) {
          announceTicket(inProgress[0]);
        }
        lastAnnouncedId = inProgress[0].visit_id;
      }

      activeCalls = inProgress;
      waitingQueue = waiting;
    } catch (err) {
      console.error('TV Queue fetch error:', err);
    } finally {
      loading = false;
    }
  }

  onMount(() => {
    fetchQueueData();

    clockTimer = setInterval(() => {
      now = new Date();
    }, 1000);

    refreshTimer = setInterval(() => {
      fetchQueueData();
    }, 15000);

    const channel = supabase
      .channel('tv-queue-display')
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'patient_visitations' },
        () => {
          fetchQueueData();
        }
      )
      .subscribe();

    return () => {
      clearInterval(clockTimer);
      clearInterval(refreshTimer);
      supabase.removeChannel(channel);
    };
  });
</script>

<svelte:head>
  <title>Layar Antrean TV — SIMRS MediCare+</title>
</svelte:head>

<div class="min-h-screen bg-[#FAFCFF] text-[#0F172A] flex flex-col overflow-x-hidden">
  <!-- Top Clinical TV Header -->
  <header class="bg-white border-b-2 border-[#0077B6] px-4 md:px-8 py-4 shadow-card">
    <div class="max-w-7xl mx-auto flex flex-col lg:flex-row lg:items-center lg:justify-between gap-4">
      <div class="flex items-center gap-4">
        <div class="w-12 h-12 rounded-lg bg-[#0077B6] text-white flex items-center justify-center shrink-0" aria-hidden="true">
          <svg class="w-7 h-7" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <rect x="2" y="3" width="20" height="14" rx="2" />
            <line x1="8" y1="21" x2="16" y2="21" />
            <line x1="12" y1="17" x2="12" y2="21" />
          </svg>
        </div>
        <div>
          <p class="text-[11px] font-bold uppercase tracking-[0.08em] text-[#0077B6]">
            Layar Informasi Antrean Poliklinik
          </p>
          <h1 class="text-xl md:text-2xl font-bold text-[#0F172A]">SIMRS — Ruang Tunggu Rawat Jalan</h1>
        </div>
      </div>

      <div class="flex flex-wrap items-center gap-3">
        <label for="clinic-filter" class="sr-only">Filter Poliklinik</label>
        <select
          id="clinic-filter"
          bind:value={selectedClinicId}
          class="select-field w-full sm:w-52"
          aria-label="Filter Poliklinik"
        >
          <option value="ALL">Semua Poliklinik</option>
          {#each clinics as clinic}
            <option value={clinic.id}>{clinic.name}</option>
          {/each}
        </select>

        <button
          type="button"
          onclick={() => (soundEnabled = !soundEnabled)}
          class={soundEnabled ? 'btn-primary btn-sm' : 'btn-secondary btn-sm'}
          aria-pressed={soundEnabled}
        >
          {soundEnabled ? 'Suara: ON' : 'Suara: OFF'}
        </button>

        <button type="button" onclick={toggleFullscreen} class="btn-secondary btn-sm">
          {isFullscreen ? 'Keluar Layar Penuh' : 'Layar Penuh'}
        </button>

        <div class="sm:border-l border-[#E2E8F0] sm:pl-4 text-left sm:text-right">
          <p class="text-xs font-semibold text-[#475569]">{formattedDate}</p>
          <p class="text-2xl font-mono font-bold text-[#0077B6] tabular-nums">{formattedTime}</p>
        </div>
      </div>
    </div>
  </header>

  <!-- Main TV Display Area -->
  <main class="flex-1 max-w-7xl w-full mx-auto px-4 md:px-8 py-6 grid grid-cols-1 lg:grid-cols-12 gap-6">
    <!-- Left 7 Cols: Sedang Dipanggil (Primary Highlight) -->
    <section aria-label="Nomor Antrean Sedang Dipanggil" class="lg:col-span-7 flex flex-col gap-5">
      <div class="bg-white rounded-xl border-2 border-[#0077B6] shadow-card p-6 md:p-8 flex-1 flex flex-col justify-between">
        <div class="flex items-center justify-between gap-2">
          <span class="badge badge-info">Sedang Dipanggil / Diperiksa</span>
          {#if primaryCall}
            <button
              type="button"
              onclick={() => announceTicket(primaryCall)}
              class="btn-ghost btn-sm"
              title="Ulangi panggilan suara"
            >
              Panggil Ulang
            </button>
          {/if}
        </div>

        {#if loading}
          <div class="py-16 text-center text-[#475569]" role="status">
            <div class="animate-spin rounded-full h-10 w-10 border-2 border-[#E2E8F0] border-t-[#0077B6] mx-auto mb-3"></div>
            <p class="text-base font-medium">Memuat data antrean...</p>
          </div>
        {:else if !primaryCall}
          <div class="py-16 text-center">
            <p class="text-6xl md:text-8xl font-mono font-bold text-[#CBD5E1] tracking-wider">---</p>
            <p class="text-lg font-semibold text-[#475569] mt-4">Belum ada pasien yang sedang dipanggil</p>
            <p class="text-sm text-[#94A3B8] mt-1">Layar akan otomatis diperbarui saat perawat/dokter memanggil pasien.</p>
          </div>
        {:else}
          <div class="my-6 text-center">
            <p class="text-sm font-bold uppercase tracking-[0.12em] text-[#475569]">Nomor Antrean</p>
            <p class="text-7xl sm:text-8xl md:text-[120px] leading-none font-mono font-bold text-[#0077B6] tracking-wider my-3 tabular-nums">
              {primaryCall.formatted_ticket}
            </p>
            <p class="text-2xl md:text-3xl font-bold text-[#0F172A] mt-4">{primaryCall.clinic_name}</p>
            <p class="text-base md:text-lg text-[#475569] mt-1">
              {primaryCall.patient_name} &bull; <span class="font-mono">{primaryCall.patient_no}</span>
            </p>
          </div>

          <div class="pt-4 border-t border-[#E2E8F0] flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2 text-sm text-[#475569]">
            <span>Dokter: <strong class="text-[#0F172A]">{primaryCall.doctor_name}</strong></span>
            <span class="font-semibold text-[#059669]">Silakan menuju ruang pemeriksaan</span>
          </div>
        {/if}
      </div>

      <!-- Other Active Clinics -->
      {#if secondaryCalls.length > 0}
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
          {#each secondaryCalls as call}
            <article class="bg-white rounded-lg border border-[#E2E8F0] border-l-4 border-l-[#48CAE4] p-4 shadow-card flex items-center justify-between gap-3">
              <div class="min-w-0">
                <p class="text-xs font-bold uppercase tracking-wide text-[#0077B6] truncate">{call.clinic_name}</p>
                <p class="text-sm font-semibold text-[#0F172A] truncate mt-0.5">{call.patient_name}</p>
                <p class="text-xs text-[#475569] truncate">{call.doctor_name}</p>
              </div>
              <span class="text-3xl font-mono font-bold text-[#0077B6] shrink-0 tabular-nums">
                {call.formatted_ticket}
              </span>
            </article>
          {/each}
        </div>
      {/if}
    </section>

    <!-- Right 5 Cols: Daftar Antrean Menunggu -->
    <section aria-label="Antrean Menunggu Berikutnya" class="lg:col-span-5 bg-white rounded-xl border border-[#E2E8F0] shadow-card p-5 md:p-6 flex flex-col">
      <div class="flex items-center justify-between gap-2 pb-4 border-b border-[#E2E8F0]">
        <div>
          <h2 class="text-xl font-bold text-[#0F172A]">Antrean Berikutnya</h2>
          <p class="text-xs text-[#475569]">Daftar pasien menunggu hari ini</p>
        </div>
        <span class="badge badge-warning font-mono">{filteredWaiting.length} Menunggu</span>
      </div>

      <div class="flex-1 mt-4 space-y-3 overflow-y-auto max-h-[540px] pr-1 scrollbar-thin">
        {#if loading}
          <p class="text-sm text-[#475569] text-center py-8">Memuat antrean...</p>
        {:else if filteredWaiting.length === 0}
          <div class="text-center py-12 px-4 rounded-lg bg-[#FAFCFF] border border-dashed border-[#CBD5E1]">
            <p class="text-sm font-semibold text-[#0F172A]">Tidak ada antrean menunggu</p>
            <p class="text-xs text-[#475569] mt-1">Semua pasien poliklinik hari ini telah dipanggil.</p>
          </div>
        {:else}
          {#each filteredWaiting.slice(0, 12) as item, idx}
            <div class="flex items-center justify-between gap-3 p-3.5 rounded-lg border border-[#E2E8F0] bg-[#FAFCFF]">
              <div class="flex items-center gap-3 min-w-0">
                <span class="w-16 h-12 rounded-lg bg-[#F0F7FF] border border-[#90E0EF] text-[#0077B6] font-mono text-xl font-bold flex items-center justify-center shrink-0 tabular-nums">
                  {item.formatted_ticket}
                </span>
                <div class="min-w-0">
                  <p class="text-sm font-bold text-[#0F172A] truncate">{item.clinic_name}</p>
                  <p class="text-xs text-[#475569] truncate">{item.patient_name}</p>
                </div>
              </div>
              <span class="text-xs font-mono font-semibold text-[#475569] shrink-0">
                #{idx + 1}
              </span>
            </div>
          {/each}
        {/if}
      </div>
    </section>
  </main>

  <!-- Footer Info Bar -->
  <footer class="bg-[#023E8A] text-white px-4 md:px-8 py-3">
    <div class="max-w-7xl mx-auto flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2 text-xs md:text-sm">
      <p>Harap menunggu hingga nomor antrean Anda dipanggil. Terima kasih atas kesabaran Anda.</p>
      <a href={withBasePath('/')} class="text-[#90E0EF] hover:text-white font-semibold underline shrink-0">
        Kembali ke Dashboard
      </a>
    </div>
  </footer>
</div>
