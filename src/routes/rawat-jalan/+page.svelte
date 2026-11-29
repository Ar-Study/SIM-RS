<script>
  import { goto } from '$app/navigation';
  import { onMount } from 'svelte';
  import { supabase } from '$lib/supabase.js';
  import { formatDateTime, formatQueueTicket, withBasePath } from '$lib/utils/helpers.js';

  let loading = $state(true);
  let visits = $state([]);
  let clinics = $state([]);
  let selectedClinic = $state('');
  let selectedDate = $state('');
  let searchQuery = $state('');
  let queueBoard = $state([]);
  let lastCalledByClinic = $state({});
  let callingVisitId = $state(null);
  let now = $state(new Date());
  let timer;

  const filteredVisits = $derived.by(() => {
    let result = visits;
    if (selectedClinic) {
      result = result.filter(v => v.clinic_id === selectedClinic);
    }
    if (searchQuery.trim()) {
      const q = searchQuery.toLowerCase();
      result = result.filter(v =>
        v.patient_name.toLowerCase().includes(q) ||
        v.ticket_no?.toLowerCase().includes(q) ||
        v.clinic_name?.toLowerCase().includes(q) ||
        v.doctor_name?.toLowerCase().includes(q)
      );
    }
    return result;
  });

  const stats = $derived({
    total: visits.length,
    menunggu: visits.filter(v => v.status_periksa === '0' && v.status_keluar === '0').length,
    diperiksa: visits.filter(v => v.status_periksa === '1' && v.status_keluar === '0').length,
    selesai: visits.filter(v => v.status_keluar === '1').length
  });

  const formattedDate = $derived(
    now.toLocaleDateString('id-ID', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
  );

  function getStatusConfig(visit) {
    if (visit.status_keluar === '1') return { label: 'Selesai', class: 'badge-info' };
    if (visit.status_periksa === '1') return { label: 'Diperiksa', class: 'badge-success' };
    return { label: 'Menunggu', class: 'badge-warning' };
  }

  function getVisitTime(dateStr) {
    if (!dateStr) return '-';
    const d = new Date(dateStr);
    return d.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' });
  }

  async function fetchVisits() {
    try {
      let query = supabase
        .from('patient_visitations')
        .select(`
          visit_id,
          visit_date,
          visit_type,
          ticket_no,
          description,
          status_periksa,
          status_keluar,
          call_times,
          patient_id,
          clinic_id,
          doctor_id,
          room_id,
          bed_id,
          patients:patient_id ( full_name, no_registration ),
          employees:doctor_id ( full_name ) 
        `)
        .in('visit_type', ['rawat_jalan', 'igd'])
        .order('visit_date', { ascending: false })
        .limit(200);

      if (selectedDate) {
        const start = new Date(selectedDate + 'T00:00:00');
        const end = new Date(selectedDate + 'T23:59:59.999');
        query = query.gte('visit_date', start.toISOString()).lte('visit_date', end.toISOString());
      }

      const { data, error } = await query;

      if (error) throw error;

      const clinicMap = Object.fromEntries(clinics.map(c => [c.clinic_id, c.name]));

      // REVISI: Sesuaikan pemetaan dengan perubahan nama kolom di atas
      visits = (data || []).map(v => {
        const patient = Array.isArray(v.patients) ? v.patients[0] : v.patients;
        const doctor = Array.isArray(v.employees) ? v.employees[0] : v.employees;
        const clinic = { name: clinicMap[v.clinic_id] || (v.clinic_id === 'POL-IGD' ? 'IGD' : v.clinic_id) };

        return {
          ...v,
          ticket_no: formatQueueTicket(v.ticket_no, v.visit_date),
          is_apm: (v.description || '').toUpperCase().startsWith('APM'),
          patient_name: patient?.full_name || '-',
          patient_no: patient?.no_registration || '-',
          clinic_name: clinic?.name || '-',
          doctor_name: doctor?.full_name || '-'
        };
      });
    } catch (err) {
      console.error('Fetch visits error:', err);
    }
  }

  async function fetchClinics() {
    try {
      const { data, error } = await supabase
        .from('clinics')
        .select('clinic_id, name')
        .eq('is_active', true)
        .order('name');

      if (error) throw error;
      clinics = data || [];
    } catch (err) {
      console.error('Fetch clinics error:', err);
    }
  }

  function playQueueChime() {
    try {
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      if (!AudioCtx) return;
      const ctx = new AudioCtx();
      const notes = [523.25, 659.25, 783.99]; // C5 - E5 - G5 chime
      notes.forEach((freq, idx) => {
        const osc = ctx.createOscillator();
        const gain = ctx.createGain();
        osc.type = 'sine';
        osc.frequency.setValueAtTime(freq, ctx.currentTime + idx * 0.16);
        gain.gain.setValueAtTime(0.001, ctx.currentTime + idx * 0.16);
        gain.gain.exponentialRampToValueAtTime(0.18, ctx.currentTime + idx * 0.16 + 0.03);
        gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + idx * 0.16 + 0.35);
        osc.connect(gain);
        gain.connect(ctx.destination);
        osc.start(ctx.currentTime + idx * 0.16);
        osc.stop(ctx.currentTime + idx * 0.16 + 0.36);
      });
    } catch (e) {
      console.warn('Audio chime unavailable:', e);
    }
  }

  function announceQueue(visit) {
    if (typeof window === 'undefined') return;
    playQueueChime();
    if ('speechSynthesis' in window) {
      try {
        window.speechSynthesis.cancel();
        const ticketSpoken = (visit.ticket_no || '')
          .replace(/-/g, ' ')
          .split('')
          .join(' ');
        const text = `Nomor antrean ${ticketSpoken || visit.visit_id}, atas nama ${visit.patient_name}, silakan menuju ${visit.clinic_name}.`;
        const utterance = new SpeechSynthesisUtterance(text);
        utterance.lang = 'id-ID';
        utterance.rate = 0.92;
        utterance.pitch = 1.0;
        const voices = window.speechSynthesis.getVoices();
        const idVoice = voices.find(v => v.lang?.toLowerCase().startsWith('id'));
        if (idVoice) utterance.voice = idVoice;
        setTimeout(() => {
          window.speechSynthesis.speak(utterance);
        }, 450);
      } catch (e) {
        console.warn('Speech synthesis unavailable:', e);
      }
    }
  }

  async function buildQueueBoard() {
    const poliMap = {};
    visits.forEach(v => {
      if (!poliMap[v.clinic_id]) {
        poliMap[v.clinic_id] = {
          clinic_id: v.clinic_id,
          clinic_name: v.clinic_name,
          tickets: [],
          current_call: null,
          total_waiting: 0
        };
      }
      poliMap[v.clinic_id].tickets.push(v);
    });

    queueBoard = Object.values(poliMap).map(poli => {
      const active = poli.tickets.filter(v => v.status_keluar === '0');
      const menunggu = active
        .filter(v => v.status_periksa === '0')
        .sort((a, b) => new Date(a.visit_date || 0) - new Date(b.visit_date || 0));
      const diperiksa = active
        .filter(v => v.status_periksa === '1')
        .sort((a, b) => (b.call_times || 0) - (a.call_times || 0));

      const lastCalledId = lastCalledByClinic[poli.clinic_id];
      let currentCall = lastCalledId ? active.find(v => v.visit_id === lastCalledId) : null;
      if (!currentCall) {
        if (diperiksa.length > 0) {
          currentCall = diperiksa[0];
        } else if (menunggu.length > 0) {
          currentCall = menunggu[0];
        }
      }

      const nextWaiting = menunggu.length > 0 ? menunggu[0] : null;

      return {
        clinic_id: poli.clinic_id,
        clinic_name: poli.clinic_name,
        current_call: currentCall,
        next_waiting: nextWaiting,
        current_ticket: currentCall?.ticket_no || '-',
        patient_name: currentCall?.patient_name || '-',
        call_times: currentCall?.call_times || 0,
        total_waiting: menunggu.length,
        next_ticket: nextWaiting ? nextWaiting.ticket_no : null
      };
    });
  }

  async function callVisit(visit) {
    if (!visit) return;
    callingVisitId = visit.visit_id;
    try {
      const newCallTimes = (visit.call_times || 0) + 1;

      const { error } = await supabase
        .from('patient_visitations')
        .update({
          call_times: newCallTimes,
          status_periksa: '1'
        })
        .eq('visit_id', visit.visit_id);

      if (error) throw error;

      lastCalledByClinic = {
        ...lastCalledByClinic,
        [visit.clinic_id]: visit.visit_id
      };

      announceQueue(visit);
      await refreshAll();
    } catch (err) {
      console.error('Call visit error:', err);
    } finally {
      setTimeout(() => {
        if (callingVisitId === visit.visit_id) callingVisitId = null;
      }, 2000);
    }
  }

  async function refreshAll() {
    await fetchVisits();
    await buildQueueBoard();
  }

  onMount(() => {
    loading = true;
    (async () => {
      await Promise.all([fetchVisits(), fetchClinics()]);
      await buildQueueBoard();
      loading = false;
    })();

    timer = setInterval(() => {
      now = new Date();
    }, 1000);

    return () => clearInterval(timer);
  });

  $effect(() => {
    if (visits.length >= 0) {
      buildQueueBoard();
    }
  });
</script>

<svelte:head>
  <title>Rawat Jalan - Antrian Hari Ini</title>
  <!-- <script
  src="https://otakweb.com/widget/v1/widget.js"
  data-token="wgt_03a8b9c22dd51138caee1fc495809415"
  data-theme="light"
  async
></script> -->
</svelte:head>

<div class="space-y-6">
  <div class="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
    <div>
      <h1 class="text-2xl font-bold text-gray-900">Rawat Jalan &amp; IGD - Antrean Pasien</h1>
      <p class="text-sm text-gray-500 mt-1">{formattedDate} • Poliklinik dan Pelayanan Gawat Darurat</p>
    </div>
    <div class="flex items-center gap-2">
      <button
        class="btn-icon-secondary"
        onclick={refreshAll}
        title="Refresh Data"
        aria-label="Refresh Data"
      >
        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M16.023 9.348h4.992v-.001M2.985 19.644v-4.992m0 0h4.992m-4.993 0 3.181 3.183a8.25 8.25 0 0 0 13.803-3.7M4.031 9.865a8.25 8.25 0 0 1 13.803-3.7l3.181 3.182" />
        </svg>
      </button>
      <a
        href={withBasePath('/rawat-inap/admit')}
        class="btn-icon-primary"
        title="Admit ke Rawat Inap"
        aria-label="Admit ke Rawat Inap"
      >
        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M12 4.5v15m7.5-7.5h-15" />
        </svg>
      </a>
    </div>
  </div>

  <div class="grid grid-cols-2 lg:grid-cols-4 gap-4">
    <div class="card p-4">
      <p class="text-xs text-gray-500 uppercase tracking-wide font-medium">Total</p>
      <p class="text-2xl font-bold text-gray-900 mt-1">{stats.total}</p>
    </div>
    <div class="card p-4">
      <p class="text-xs text-amber-600 uppercase tracking-wide font-medium">Menunggu</p>
      <p class="text-2xl font-bold text-amber-600 mt-1">{stats.menunggu}</p>
    </div>
    <div class="card p-4">
      <p class="text-xs text-emerald-600 uppercase tracking-wide font-medium">Diperiksa</p>
      <p class="text-2xl font-bold text-emerald-600 mt-1">{stats.diperiksa}</p>
    </div>
    <div class="card p-4">
      <p class="text-xs text-blue-600 uppercase tracking-wide font-medium">Selesai</p>
      <p class="text-2xl font-bold text-blue-600 mt-1">{stats.selesai}</p>
    </div>
  </div>

  <div class="grid grid-cols-1 xl:grid-cols-3 gap-6">
    <div class="xl:col-span-2 space-y-4">
      <div class="card">
        <div class="flex flex-col sm:flex-row sm:items-center gap-3 mb-4">
          <div class="flex-1">
            <div class="relative">
              <svg class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="m21 21-5.197-5.197m0 0A7.5 7.5 0 1 0 5.196 5.196a7.5 7.5 0 0 0 10.607 10.607Z" />
              </svg>
              <input
                type="text"
                class="input-field pl-10"
                placeholder="Cari nama pasien, tiket, poli, atau dokter..."
                bind:value={searchQuery}
              />
            </div>
          </div>
          <div class="w-full sm:w-44">
            <select class="select-field" bind:value={selectedClinic}>
              <option value="">Semua Poli</option>
              {#each clinics as clinic}
                <option value={clinic.clinic_id}>{clinic.name}</option>
              {/each}
            </select>
          </div>
          <div class="flex items-center gap-1.5">
            <input
              type="date"
              class="input-field w-40 text-sm"
              bind:value={selectedDate}
              onchange={fetchVisits}
              title="Filter tanggal kunjungan (kosongkan untuk semua tanggal)"
            />
            {#if selectedDate}
              <button
                type="button"
                class="btn-secondary btn-sm text-xs whitespace-nowrap"
                onclick={() => { selectedDate = ''; fetchVisits(); }}
              >
                Semua
              </button>
            {:else}
              <button
                type="button"
                class="btn-secondary btn-sm text-xs whitespace-nowrap"
                onclick={() => { selectedDate = new Date().toISOString().split('T')[0]; fetchVisits(); }}
              >
                Hari Ini
              </button>
            {/if}
          </div>
        </div>

        <div class="overflow-x-auto">
          {#if loading}
            <div class="flex items-center justify-center py-16">
              <div class="w-10 h-10 border-4 border-primary-200 border-t-primary-600 rounded-full animate-spin"></div>
            </div>
          {:else if filteredVisits.length === 0}
            <div class="text-center py-16 text-gray-400">
              <svg class="w-16 h-16 mx-auto mb-4 text-gray-300" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1">
                <path stroke-linecap="round" stroke-linejoin="round" d="M3.75 12h16.5m-16.5 3.75h16.5M3.75 19.5h16.5M5.625 4.5h12.75a1.875 1.875 0 0 1 0 3.75H5.625a1.875 1.875 0 0 1 0-3.75Z" />
              </svg>
              <p class="text-lg font-medium">Tidak ada antrian</p>
              <p class="text-sm mt-1">Belum ada pasien rawat jalan hari ini</p>
            </div>
          {:else}
            <table class="w-full">
              <thead>
                <tr class="table-header">
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase w-10">#</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Tiket</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Nama Pasien</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase hidden md:table-cell">Poli</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase hidden lg:table-cell">Dokter</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase hidden sm:table-cell">Jam Datang</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Status</th>
                  <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase text-right">Aksi</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-gray-100">
                {#each filteredVisits as visit, i}
                  {@const status = getStatusConfig(visit)}
                  <tr class="hover:bg-gray-50 transition-colors">
                    <td class="table-cell text-gray-400 font-mono text-xs">{i + 1}</td>
                    <td class="table-cell">
                      <div class="flex items-center gap-1.5">
                        <span class="font-mono text-sm font-semibold text-primary-700 bg-primary-50 px-2 py-0.5 rounded">
                          {visit.ticket_no || '-'}
                        </span>
                        {#if visit.is_apm}
                          <span class="badge badge-info text-[10px] px-1.5 py-0">APM</span>
                        {/if}
                      </div>
                    </td>
                    <td class="table-cell">
                      <div>
                        <p class="font-medium text-gray-900">{visit.patient_name}</p>
                        <p class="text-xs text-gray-400 font-mono">{visit.visit_id}</p>
                      </div>
                    </td>
                    <td class="table-cell text-gray-600 hidden md:table-cell">
                      <div class="flex items-center gap-1.5">
                        {#if visit.visit_type === 'igd'}
                          <span class="badge badge-danger text-[10px] px-1.5 py-0.5">IGD</span>
                        {/if}
                        <span>{visit.clinic_name}</span>
                      </div>
                    </td>
                    <td class="table-cell text-gray-600 hidden lg:table-cell">{visit.doctor_name}</td>
                    <td class="table-cell text-gray-500 hidden sm:table-cell font-mono text-xs">{getVisitTime(visit.visit_date)}</td>
                    <td class="table-cell">
                      <span class="badge {status.class}">{status.label}</span>
                    </td>
                    <td class="table-cell text-right">
                      <div class="flex items-center justify-end gap-1.5">
                        <a
                          href={withBasePath(visit.visit_type === 'igd' ? `/igd/${visit.visit_id}` : `/rawat-jalan/${visit.visit_id}`)}
                          class="btn-icon-sm btn-icon-primary"
                          title="Periksa Pasien"
                          aria-label="Periksa Pasien"
                        >
                          <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                            <path stroke-linecap="round" stroke-linejoin="round" d="M9 12h3.75M9 15h3.75M9 18h3.75m3 .75H18a2.25 2.25 0 0 0 2.25-2.25V6.108c0-1.135-.845-2.098-1.976-2.192a48.424 48.424 0 0 0-1.123-.08m-5.801 0c-.065.21-.1.433-.1.664 0 .414.336.75.75.75h4.5a.75.75 0 0 0 .75-.75 2.25 2.25 0 0 0-.1-.664m-5.8 0A2.251 2.251 0 0 1 13.5 2.25H15c1.012 0 1.867.668 2.15 1.586m-5.8 0c-.376.023-.75.05-1.124.08C9.095 4.01 8.25 4.973 8.25 6.108V8.25m0 0H4.875c-.621 0-1.125.504-1.125 1.125v11.25c0 .621.504 1.125 1.125 1.125h9.75c.621 0 1.125-.504 1.125-1.125V9.375c0-.621-.504-1.125-1.125-1.125H8.25Z" />
                          </svg>
                        </a>
                        {#if !visit.room_id}
                          <a
                            href={withBasePath(`/rawat-inap/admit?visit_id=${visit.visit_id}`)}
                            class="btn-icon-sm btn-icon-amber"
                            title="Admit ke Rawat Inap"
                            aria-label="Admit ke Rawat Inap"
                          >
                            <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                              <path stroke-linecap="round" stroke-linejoin="round" d="M2.25 12l8.954-8.955c.44-.439 1.152-.439 1.591 0L21.75 12M4.5 9.75v10.125c0 .621.504 1.125 1.125 1.125H9.75v-4.875c0-.621.504-1.125 1.125-1.125h2.25c.621 0 1.125.504 1.125 1.125V21h4.125c.621 0 1.125-.504 1.125-1.125V9.75M8.25 21h8.25" />
                            </svg>
                          </a>
                        {:else}
                          <span class="badge badge-warning text-[10px]">Ranap</span>
                        {/if}
                      </div>
                    </td>
                  </tr>
                {/each}
              </tbody>
            </table>
          {/if}
        </div>
      </div>
    </div>

    <div class="xl:col-span-1">
      <div class="card sticky top-24">
        <div class="flex items-center gap-2 mb-5">
          <svg class="w-5 h-5 text-primary-600" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M3.75 3v11.25A2.25 2.25 0 0 0 6 16.5h2.25M3.75 3h-1.5m1.5 0h16.5m0 0h1.5m-1.5 0v11.25A2.25 2.25 0 0 1 18 16.5h-2.25m-7.5 0h7.5m-7.5 0-1 3m8.5-3 1 3m0 0 .5 1.5m-.5-1.5h-9.5m0 0-.5 1.5M9 11.25v1.5M12 9v3.75m3-6v6" />
          </svg>
          <h2 class="text-lg font-semibold text-gray-900">Papan Antrian</h2>
        </div>

        {#if loading}
          <div class="flex items-center justify-center py-12">
            <div class="w-8 h-8 border-4 border-primary-200 border-t-primary-600 rounded-full animate-spin"></div>
          </div>
        {:else if queueBoard.length === 0}
          <div class="text-center py-12 text-gray-400">
            <svg class="w-12 h-12 mx-auto mb-3 text-gray-300" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1">
              <path stroke-linecap="round" stroke-linejoin="round" d="M3.75 3v11.25A2.25 2.25 0 0 0 6 16.5h2.25M3.75 3h-1.5m1.5 0h16.5m0 0h1.5m-1.5 0v11.25A2.25 2.25 0 0 1 18 16.5h-2.25m-7.5 0h7.5m-7.5 0-1 3m8.5-3 1 3m0 0 .5 1.5m-.5-1.5h-9.5m0 0-.5 1.5" />
            </svg>
            <p class="font-medium">Belum ada data poli</p>
          </div>
        {:else}
          <div class="space-y-4 max-h-[calc(100vh-20rem)] overflow-y-auto scrollbar-thin pr-1">
            {#each queueBoard as poli}
              <div class="rounded-xl border border-gray-200 overflow-hidden">
                <div class="bg-gradient-to-r from-primary-600 to-primary-700 px-4 py-3">
                  <p class="text-white font-semibold text-sm">{poli.clinic_name}</p>
                  <p class="text-primary-200 text-xs">{poli.total_waiting} menunggu</p>
                </div>

                <div class="p-4 bg-gray-50">
                  {#if poli.current_call && poli.current_ticket !== '-'}
                    <div class="text-center mb-3 {callingVisitId === poli.current_call.visit_id ? 'animate-pulse' : ''}">
                      <p class="text-xs text-gray-500 uppercase tracking-wide mb-1">
                        {poli.current_call.status_periksa === '1' ? 'Sedang Dipanggil' : 'Antrean Berikutnya'}
                      </p>
                      <p class="text-3xl font-bold text-primary-600 font-mono leading-none">{poli.current_ticket}</p>
                      <p class="text-sm font-medium text-gray-700 mt-1">{poli.patient_name}</p>
                      {#if poli.call_times > 0}
                        <p class="text-[11px] text-emerald-600 mt-0.5">Dipanggil {poli.call_times}x</p>
                      {/if}
                    </div>
                  {:else}
                    <div class="text-center mb-3">
                      <p class="text-xs text-gray-400 uppercase tracking-wide">Belum Ada</p>
                      <p class="text-2xl font-bold text-gray-300 mt-1">-</p>
                    </div>
                  {/if}

                  <div class="flex items-center gap-1.5">
                    {#if poli.next_waiting}
                      <button
                        class="flex-1 btn-success btn-sm text-xs flex items-center justify-center gap-1.5"
                        onclick={() => callVisit(poli.next_waiting)}
                        title="Panggil Antrean Berikutnya"
                      >
                        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                          <path stroke-linecap="round" stroke-linejoin="round" d="M19.114 5.636a9 9 0 0 1 0 12.728M16.463 8.288a5.25 5.25 0 0 1 0 7.424M6.75 8.25l4.72-4.72a.75.75 0 0 1 1.28.53v15.88a.75.75 0 0 1-1.28.53l-4.72-4.72H4.51c-.88 0-1.704-.507-1.938-1.354A9.009 9.009 0 0 1 2.25 12c0-.83.112-1.633.322-2.396C2.806 8.756 3.63 8.25 4.51 8.25H6.75Z" />
                        </svg>
                        Panggil Berikutnya
                      </button>
                    {:else}
                      <button class="flex-1 btn-secondary btn-sm text-xs" disabled>
                        Antrian Kosong
                      </button>
                    {/if}
                    {#if poli.current_call && poli.current_call.status_periksa === '1'}
                      <button
                        class="btn-icon-sm btn-icon-secondary shrink-0"
                        onclick={() => callVisit(poli.current_call)}
                        title="Panggil Ulang Pasien Ini"
                        aria-label="Panggil Ulang Pasien Ini"
                      >
                        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                          <path stroke-linecap="round" stroke-linejoin="round" d="M16.023 9.348h4.992v-.001M2.985 19.644v-4.992m0 0h4.992m-4.993 0 3.181 3.183a8.25 8.25 0 0 0 13.803-3.7M4.031 9.865a8.25 8.25 0 0 1 13.803-3.7l3.181 3.182" />
                        </svg>
                      </button>
                    {/if}
                  </div>

                  {#if poli.next_ticket && poli.next_ticket !== poli.current_ticket}
                    <p class="text-center text-xs text-gray-400 mt-2">
                      Berikutnya: <span class="font-mono font-semibold text-gray-600">{poli.next_ticket}</span>
                    </p>
                  {/if}
                </div>
              </div>
            {/each}
          </div>
        {/if}
      </div>
    </div>
  </div>
</div>
