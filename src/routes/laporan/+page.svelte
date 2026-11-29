<script>
  import { onMount } from 'svelte';
  import { supabase } from '$lib/supabase.js';
  import { getCurrentUser } from '$lib/auth.js';
  import { getClinicMap } from '$lib/utils/clinics.js';
  import { formatCurrency, formatDate, formatDateTime } from '$lib/utils/helpers.js';

  let loading = $state(true);
  let activeTab = $state('kunjungan');
  let currentUser = $state(null);

  const now = new Date();
  const firstOfMonth = new Date(now.getFullYear(), now.getMonth(), 1).toISOString().split('T')[0];
  const todayStr = now.toISOString().split('T')[0];

  let dateFrom = $state(firstOfMonth);
  let dateTo = $state(todayStr);

  // KPI Cards
  let kpiTotalVisits = $state(0);
  let kpiNewPatients = $state(0);
  let kpiTotalPrescriptions = $state(0);
  let kpiTotalRevenue = $state(0);

  // Tab datasets
  let visitsList = $state([]);
  let visitsByClinic = $state([]);
  let topDiseases = $state([]);
  let pharmacyUsage = $state([]);
  let revenueItems = $state([]);
  let revenueByCategory = $state([]);

  const maxClinicCount = $derived(Math.max(1, ...visitsByClinic.map(c => c.count)));
  const maxDiseaseCount = $derived(Math.max(1, ...topDiseases.map(d => d.count)));
  const maxDrugQty = $derived(Math.max(1, ...pharmacyUsage.map(d => d.qty)));
  const maxRevCat = $derived(Math.max(1, ...revenueByCategory.map(r => r.total)));

  const tabs = [
    { id: 'kunjungan', label: 'Kunjungan' },
    { id: 'penyakit', label: '10 Besar Penyakit' },
    { id: 'farmasi', label: 'Farmasi / Obat' },
    { id: 'pendapatan', label: 'Tindakan & Pendapatan' }
  ];

  async function loadReports() {
    loading = true;
    try {
      const startIso = new Date(`${dateFrom}T00:00:00`).toISOString();
      const endIso = new Date(`${dateTo}T23:59:59.999`).toISOString();
      const clinicMap = await getClinicMap();

      const [
        visitsRes,
        newPatRes,
        rxRes,
        invRes,
        diagRes,
        rxItemsRes,
        billsRes
      ] = await Promise.all([
        supabase
          .from('patient_visitations')
          .select('visit_id, visit_date, visit_type, clinic_id, status_periksa, status_pembayaran, patients:patient_id(full_name, nik)')
          .gte('visit_date', startIso)
          .lte('visit_date', endIso)
          .order('visit_date', { ascending: false }),
        supabase
          .from('patients')
          .select('patient_id', { count: 'exact', head: true })
          .gte('created_at', startIso)
          .lte('created_at', endIso),
        supabase
          .from('prescriptions')
          .select('id, visit_id, status, created_at')
          .gte('created_at', startIso)
          .lte('created_at', endIso),
        supabase
          .from('billing_invoices')
          .select('invoice_id, visit_id, total_amount, discount, net_amount, payment_method, status, paid_at, created_at')
          .eq('status', 'paid')
          .gte('created_at', startIso)
          .lte('created_at', endIso)
          .order('created_at', { ascending: false }),
        supabase
          .from('patient_diagnoses')
          .select('diagnosis_id, created_at, diagnoses:diagnosis_id(code, name)')
          .gte('created_at', startIso)
          .lte('created_at', endIso),
        supabase
          .from('prescription_items')
          .select('drug_id, quantity, total_price, drugs:drug_id(name, unit, category), prescriptions:prescription_id(created_at)')
          .limit(1000),
        supabase
          .from('treatment_bills')
          .select('id, visit_id, tariff_type, description, quantity, amount, created_at')
          .gte('created_at', startIso)
          .lte('created_at', endIso)
          .order('created_at', { ascending: false })
      ]);

      // 1. Kunjungan
      const rawVisits = visitsRes.data || [];
      visitsList = rawVisits.map(v => ({
        ...v,
        patient_name: v.patients?.full_name || '-',
        patient_nik: v.patients?.nik || '-',
        clinic_name: clinicMap[v.clinic_id] || v.clinic_id || '-'
      }));
      kpiTotalVisits = visitsList.length;
      kpiNewPatients = newPatRes.count || 0;

      const cMap = {};
      for (const v of visitsList) {
        cMap[v.clinic_name] = (cMap[v.clinic_name] || 0) + 1;
      }
      visitsByClinic = Object.entries(cMap)
        .map(([name, count]) => ({ name, count }))
        .sort((a, b) => b.count - a.count)
        .slice(0, 10);

      // 2. 10 Besar Penyakit
      const dMap = {};
      for (const row of diagRes.data || []) {
        const code = row.diagnoses?.code || row.diagnosis_id;
        const name = row.diagnoses?.name || '-';
        if (!dMap[code]) dMap[code] = { code, name, count: 0 };
        dMap[code].count += 1;
      }
      const totalDiag = Object.values(dMap).reduce((s, d) => s + d.count, 0) || 1;
      topDiseases = Object.values(dMap)
        .sort((a, b) => b.count - a.count)
        .slice(0, 10)
        .map(d => ({ ...d, pct: ((d.count / totalDiag) * 100).toFixed(1) }));

      // 3. Farmasi / Obat
      kpiTotalPrescriptions = (rxRes.data || []).length;
      const drugMap = {};
      for (const item of rxItemsRes.data || []) {
        const dt = item.prescriptions?.created_at;
        if (dt && (dt < startIso || dt > endIso)) continue;
        const key = item.drug_id;
        if (!drugMap[key]) {
          drugMap[key] = {
            drug_id: key,
            name: item.drugs?.name || key,
            unit: item.drugs?.unit || 'pcs',
            category: item.drugs?.category || '-',
            qty: 0,
            total: 0
          };
        }
        drugMap[key].qty += Number(item.quantity || 0);
        drugMap[key].total += Number(item.total_price || 0);
      }
      pharmacyUsage = Object.values(drugMap)
        .sort((a, b) => b.qty - a.qty)
        .slice(0, 20);

      // 4. Tindakan & Pendapatan
      const paidInvoices = invRes.data || [];
      kpiTotalRevenue = paidInvoices.reduce((sum, inv) => sum + Number(inv.net_amount || 0), 0);

      revenueItems = billsRes.data || [];
      const catMap = {};
      for (const b of revenueItems) {
        const cat = b.tariff_type || 'Lainnya';
        catMap[cat] = (catMap[cat] || 0) + Number(b.amount || 0);
      }
      revenueByCategory = Object.entries(catMap)
        .map(([category, total]) => ({ category, total }))
        .sort((a, b) => b.total - a.total);
    } catch (err) {
      console.error('Load reports error:', err);
    } finally {
      loading = false;
    }
  }

  function exportCsv() {
    let headers = [];
    let rows = [];
    let filename = `laporan_${activeTab}_${dateFrom}_${dateTo}.csv`;

    if (activeTab === 'kunjungan') {
      headers = ['No', 'ID Kunjungan', 'Tanggal', 'Pasien', 'NIK', 'Poli/Unit', 'Jenis'];
      rows = visitsList.map((v, i) => [i + 1, v.visit_id, formatDateTime(v.visit_date), v.patient_name, `'${v.patient_nik}`, v.clinic_name, v.visit_type]);
    } else if (activeTab === 'penyakit') {
      headers = ['Peringkat', 'Kode ICD-10', 'Nama Penyakit', 'Jumlah Kasus', 'Persentase (%)'];
      rows = topDiseases.map((d, i) => [i + 1, d.code, d.name, d.count, d.pct]);
    } else if (activeTab === 'farmasi') {
      headers = ['No', 'Kode Obat', 'Nama Obat', 'Kategori', 'Jumlah Keluar', 'Satuan', 'Total Nilai'];
      rows = pharmacyUsage.map((d, i) => [i + 1, d.drug_id, d.name, d.category, d.qty, d.unit, d.total]);
    } else {
      headers = ['No', 'Tanggal', 'ID Kunjungan', 'Kategori', 'Tindakan / Layanan', 'Qty', 'Total Biaya'];
      rows = revenueItems.map((r, i) => [i + 1, formatDateTime(r.created_at), r.visit_id, r.tariff_type || '-', r.description || '-', r.quantity || 1, r.amount || 0]);
    }

    const csv = [headers, ...rows]
      .map(r => r.map(v => `"${String(v ?? '').replace(/"/g, '""')}"`).join(','))
      .join('\n');

    const blob = new Blob(['\uFEFF' + csv], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = filename;
    a.click();
    URL.revokeObjectURL(url);
  }

  function printReport() {
    window.print();
  }

  onMount(async () => {
    currentUser = await getCurrentUser();
    await loadReports();
  });
</script>

<svelte:head>
  <title>Laporan & Analitik - SIMRS</title>
</svelte:head>

<div class="space-y-6">
  <!-- Print Header (Kop RS Otomatis saat Cetak/PDF) -->
  <div class="hidden print:block border-b-2 border-gray-800 pb-4 mb-4 text-center">
    <h1 class="text-xl font-bold uppercase tracking-wide">RUMAH SAKIT UMUM DAERAH (SIM-RS)</h1>
    <p class="text-xs text-gray-600">Sistem Informasi Manajemen Rumah Sakit Terpadu</p>
    <p class="text-sm font-semibold mt-2">
      LAPORAN {tabs.find(t => t.id === activeTab)?.label.toUpperCase()}
    </p>
    <p class="text-xs text-gray-600">
      Periode: {formatDate(dateFrom)} s/d {formatDate(dateTo)} | Dicetak: {formatDateTime(new Date())}
    </p>
  </div>

  <!-- Header & Filter Bar -->
  <div class="flex flex-col lg:flex-row lg:items-center lg:justify-between gap-4 print:hidden">
    <div>
      <h1 class="text-2xl font-bold text-gray-900">Laporan & Analitik</h1>
      <p class="text-sm text-gray-500 mt-1">Ringkasan kinerja kunjungan, 10 besar penyakit, farmasi, dan pendapatan</p>
    </div>
    <div class="flex flex-wrap items-center gap-2">
      <input type="date" class="input-field w-auto text-sm" bind:value={dateFrom} />
      <span class="text-gray-400 text-sm">s/d</span>
      <input type="date" class="input-field w-auto text-sm" bind:value={dateTo} />
      <button
        class="btn-icon-primary"
        onclick={loadReports}
        disabled={loading}
        title="Terapkan Filter"
        aria-label="Terapkan Filter"
      >
        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M12 3c2.755 0 5.455.232 8.083.678.533.09.917.556.917 1.096v1.044a2.25 2.25 0 0 1-.659 1.591l-5.432 5.432a2.25 2.25 0 0 0-.659 1.591v2.927a2.25 2.25 0 0 1-1.244 2.013L9.75 21v-6.568a2.25 2.25 0 0 0-.659-1.591L3.659 7.409A2.25 2.25 0 0 1 3 5.818V4.774c0-.54.384-1.006.917-1.096A48.32 48.32 0 0 1 12 3Z" />
        </svg>
      </button>
      <button
        class="btn-icon-success"
        onclick={exportCsv}
        title="Export Excel (CSV)"
        aria-label="Export Excel (CSV)"
      >
        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M3 16.5v2.25A2.25 2.25 0 0 0 5.25 21h13.5A2.25 2.25 0 0 0 21 18.75V16.5M16.5 12 12 16.5m0 0L7.5 12m4.5 4.5V3" />
        </svg>
      </button>
      <button
        class="btn-icon-secondary"
        onclick={printReport}
        title="Cetak / PDF"
        aria-label="Cetak / PDF"
      >
        <svg class="w-4 h-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M6.72 13.829c-.24.03-.48.062-.72.096m.72-.096a42.415 42.415 0 0 1 10.56 0m-10.56 0L6.34 18m10.94-4.171c.24.03.48.062.72.096m-.72-.096L17.66 18m0 0 .229 2.523a1.125 1.125 0 0 1-1.12 1.227H7.231c-.662 0-1.18-.568-1.12-1.227L6.34 18m11.318 0h1.091A2.25 2.25 0 0 0 21 15.75V9.456c0-1.081-.768-2.015-1.837-2.175a48.055 48.055 0 0 0-1.913-.247M6.34 18H5.25A2.25 2.25 0 0 1 3 15.75V9.456c0-1.081.768-2.015 1.837-2.175a48.041 48.041 0 0 1 1.913-.247m10.5 0a48.536 48.536 0 0 0-10.5 0m10.5 0V3.375c0-.621-.504-1.125-1.125-1.125h-8.25c-.621 0-1.125.504-1.125 1.125v3.659" />
        </svg>
      </button>
    </div>
  </div>

  <!-- 4 KPI Cards di Bagian Atas -->
  <div class="grid grid-cols-2 lg:grid-cols-4 gap-4">
    <div class="card p-4">
      <p class="text-xs font-medium text-gray-500 uppercase tracking-wide">Total Kunjungan</p>
      <p class="text-2xl md:text-3xl font-bold text-gray-900 mt-1">{kpiTotalVisits.toLocaleString('id-ID')}</p>
      <p class="text-xs text-gray-400 mt-1">Sesuai filter periode</p>
    </div>
    <div class="card p-4">
      <p class="text-xs font-medium text-blue-600 uppercase tracking-wide">Pasien Baru</p>
      <p class="text-2xl md:text-3xl font-bold text-blue-700 mt-1">{kpiNewPatients.toLocaleString('id-ID')}</p>
      <p class="text-xs text-gray-400 mt-1">Terdaftar pada periode ini</p>
    </div>
    <div class="card p-4">
      <p class="text-xs font-medium text-amber-600 uppercase tracking-wide">Total Resep Keluar</p>
      <p class="text-2xl md:text-3xl font-bold text-amber-700 mt-1">{kpiTotalPrescriptions.toLocaleString('id-ID')}</p>
      <p class="text-xs text-gray-400 mt-1">Resep Rajal, IGD & Ranap</p>
    </div>
    <div class="card p-4">
      <p class="text-xs font-medium text-emerald-600 uppercase tracking-wide">Total Pendapatan</p>
      <p class="text-xl md:text-2xl font-bold text-emerald-700 mt-1 truncate">{formatCurrency(kpiTotalRevenue)}</p>
      <p class="text-xs text-gray-400 mt-1">Invoice status lunas</p>
    </div>
  </div>

  <!-- Tab Navigasi per Jenis Laporan -->
  <div class="card p-0 overflow-hidden">
    <div class="flex overflow-x-auto border-b border-gray-200 print:hidden">
      {#each tabs as tab}
        <button
          class="px-5 py-3 text-sm font-medium whitespace-nowrap border-b-2 transition-colors
            {activeTab === tab.id
              ? 'border-primary-600 text-primary-700 bg-primary-50'
              : 'border-transparent text-gray-500 hover:text-gray-700 hover:bg-gray-50'}"
          onclick={() => activeTab = tab.id}
        >
          {tab.label}
        </button>
      {/each}
    </div>

    <div class="p-6 space-y-6">
      {#if loading}
        <div class="flex items-center justify-center py-16">
          <div class="w-10 h-10 border-4 border-primary-200 border-t-primary-600 rounded-full animate-spin"></div>
        </div>

      {:else if activeTab === 'kunjungan'}
        <!-- Grafik Batang Kunjungan per Poli -->
        <div>
          <h3 class="text-base font-semibold text-gray-900 mb-3">Distribusi Kunjungan per Poli / Unit</h3>
          {#if visitsByClinic.length === 0}
            <p class="text-sm text-gray-400 py-6 text-center">Belum ada kunjungan pada periode ini</p>
          {:else}
            <div class="space-y-2.5">
              {#each visitsByClinic as item}
                <div class="flex items-center gap-3">
                  <span class="w-40 text-xs font-medium text-gray-700 truncate">{item.name}</span>
                  <div class="flex-1 bg-gray-100 rounded-full h-5 overflow-hidden">
                    <div
                      class="bg-primary-600 h-full rounded-full transition-all"
                      style="width: {Math.max(4, (item.count / maxClinicCount) * 100)}%"
                    ></div>
                  </div>
                  <span class="w-12 text-right text-xs font-semibold text-gray-900">{item.count}</span>
                </div>
              {/each}
            </div>
          {/if}
        </div>

        <!-- Tabel Detail Kunjungan -->
        <div class="overflow-x-auto">
          <table class="w-full">
            <thead>
              <tr class="table-header">
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase w-10">#</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">ID Kunjungan</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Tanggal</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Pasien</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase hidden md:table-cell">NIK</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Poli / Unit</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Jenis</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
              {#each visitsList as v, i}
                <tr class="hover:bg-gray-50">
                  <td class="table-cell text-xs text-gray-400">{i + 1}</td>
                  <td class="table-cell font-mono text-xs font-semibold text-primary-700">{v.visit_id}</td>
                  <td class="table-cell text-xs text-gray-500">{formatDateTime(v.visit_date)}</td>
                  <td class="table-cell font-medium text-gray-900">{v.patient_name}</td>
                  <td class="table-cell font-mono text-xs text-gray-500 hidden md:table-cell">{v.patient_nik}</td>
                  <td class="table-cell text-gray-700">{v.clinic_name}</td>
                  <td class="table-cell"><span class="badge badge-info">{v.visit_type}</span></td>
                </tr>
              {:else}
                <tr><td colspan="7" class="text-center py-8 text-sm text-gray-400">Tidak ada data kunjungan</td></tr>
              {/each}
            </tbody>
          </table>
        </div>

      {:else if activeTab === 'penyakit'}
        <div>
          <h3 class="text-base font-semibold text-gray-900 mb-3">Grafik 10 Besar Penyakit (ICD-10)</h3>
          {#if topDiseases.length === 0}
            <p class="text-sm text-gray-400 py-6 text-center">Belum ada data diagnosis pada periode ini</p>
          {:else}
            <div class="space-y-2.5">
              {#each topDiseases as d, i}
                <div class="flex items-center gap-3">
                  <span class="w-56 text-xs font-medium text-gray-700 truncate">{i + 1}. {d.code} — {d.name}</span>
                  <div class="flex-1 bg-gray-100 rounded-full h-5 overflow-hidden">
                    <div
                      class="bg-rose-500 h-full rounded-full"
                      style="width: {Math.max(5, (d.count / maxDiseaseCount) * 100)}%"
                    ></div>
                  </div>
                  <span class="w-20 text-right text-xs font-semibold text-gray-900">{d.count} ({d.pct}%)</span>
                </div>
              {/each}
            </div>
          {/if}
        </div>

        <div class="overflow-x-auto">
          <table class="w-full">
            <thead>
              <tr class="table-header">
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase w-16">Peringkat</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Kode ICD-10</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Nama Penyakit</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase text-right">Jumlah Kasus</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase text-right">Persentase</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
              {#each topDiseases as d, i}
                <tr class="hover:bg-gray-50">
                  <td class="table-cell font-semibold text-gray-500">#{i + 1}</td>
                  <td class="table-cell font-mono text-sm font-semibold text-primary-700">{d.code}</td>
                  <td class="table-cell font-medium text-gray-900">{d.name}</td>
                  <td class="table-cell text-right font-semibold">{d.count}</td>
                  <td class="table-cell text-right text-gray-600">{d.pct}%</td>
                </tr>
              {:else}
                <tr><td colspan="5" class="text-center py-8 text-sm text-gray-400">Belum ada data diagnosis</td></tr>
              {/each}
            </tbody>
          </table>
        </div>

      {:else if activeTab === 'farmasi'}
        <div>
          <h3 class="text-base font-semibold text-gray-900 mb-3">Grafik Pemakaian Obat Terbanyak</h3>
          {#if pharmacyUsage.length === 0}
            <p class="text-sm text-gray-400 py-6 text-center">Belum ada pemakaian obat pada periode ini</p>
          {:else}
            <div class="space-y-2.5">
              {#each pharmacyUsage.slice(0, 10) as d}
                <div class="flex items-center gap-3">
                  <span class="w-56 text-xs font-medium text-gray-700 truncate">{d.name}</span>
                  <div class="flex-1 bg-gray-100 rounded-full h-5 overflow-hidden">
                    <div
                      class="bg-amber-500 h-full rounded-full"
                      style="width: {Math.max(5, (d.qty / maxDrugQty) * 100)}%"
                    ></div>
                  </div>
                  <span class="w-24 text-right text-xs font-semibold text-gray-900">{d.qty} {d.unit}</span>
                </div>
              {/each}
            </div>
          {/if}
        </div>

        <div class="overflow-x-auto">
          <table class="w-full">
            <thead>
              <tr class="table-header">
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase w-10">#</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Kode</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Nama Obat</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Kategori</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase text-right">Qty Keluar</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase text-right">Total Nilai</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
              {#each pharmacyUsage as d, i}
                <tr class="hover:bg-gray-50">
                  <td class="table-cell text-xs text-gray-400">{i + 1}</td>
                  <td class="table-cell font-mono text-xs text-gray-600">{d.drug_id}</td>
                  <td class="table-cell font-medium text-gray-900">{d.name}</td>
                  <td class="table-cell"><span class="badge badge-gray">{d.category}</span></td>
                  <td class="table-cell text-right font-semibold">{d.qty} {d.unit}</td>
                  <td class="table-cell text-right font-semibold text-gray-900">{formatCurrency(d.total)}</td>
                </tr>
              {:else}
                <tr><td colspan="6" class="text-center py-8 text-sm text-gray-400">Belum ada data pemakaian obat</td></tr>
              {/each}
            </tbody>
          </table>
        </div>

      {:else if activeTab === 'pendapatan'}
        <div>
          <h3 class="text-base font-semibold text-gray-900 mb-3">Grafik Tagihan per Kategori Layanan</h3>
          {#if revenueByCategory.length === 0}
            <p class="text-sm text-gray-400 py-6 text-center">Belum ada transaksi tindakan/pendapatan pada periode ini</p>
          {:else}
            <div class="space-y-2.5">
              {#each revenueByCategory as r}
                <div class="flex items-center gap-3">
                  <span class="w-40 text-xs font-medium text-gray-700 truncate">{r.category}</span>
                  <div class="flex-1 bg-gray-100 rounded-full h-5 overflow-hidden">
                    <div
                      class="bg-emerald-500 h-full rounded-full"
                      style="width: {Math.max(5, (r.total / maxRevCat) * 100)}%"
                    ></div>
                  </div>
                  <span class="w-32 text-right text-xs font-semibold text-gray-900">{formatCurrency(r.total)}</span>
                </div>
              {/each}
            </div>
          {/if}
        </div>

        <div class="overflow-x-auto">
          <table class="w-full">
            <thead>
              <tr class="table-header">
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase w-10">#</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Tanggal</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">ID Kunjungan</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Kategori</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase">Tindakan / Layanan</th>
                <th class="px-4 py-3 text-xs font-semibold text-gray-500 uppercase text-right">Biaya</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
              {#each revenueItems as item, i}
                <tr class="hover:bg-gray-50">
                  <td class="table-cell text-xs text-gray-400">{i + 1}</td>
                  <td class="table-cell text-xs text-gray-500">{formatDateTime(item.created_at)}</td>
                  <td class="table-cell font-mono text-xs text-primary-700">{item.visit_id}</td>
                  <td class="table-cell"><span class="badge badge-info">{item.tariff_type || 'Tindakan'}</span></td>
                  <td class="table-cell font-medium text-gray-900">{item.description || '-'}</td>
                  <td class="table-cell text-right font-semibold text-gray-900">{formatCurrency(item.amount || 0)}</td>
                </tr>
              {:else}
                <tr><td colspan="6" class="text-center py-8 text-sm text-gray-400">Belum ada data tindakan / pendapatan</td></tr>
              {/each}
            </tbody>
          </table>
        </div>
      {/if}
    </div>
  </div>

  <!-- Blok Tanda Tangan Otomatis pada Hasil Cetak (PDF / Print) -->
  <div class="hidden print:grid grid-cols-2 gap-12 pt-10 text-center text-sm">
    <div>
      <p>Mengetahui,</p>
      <p class="font-semibold">Direktur / Kepala Rumah Sakit</p>
      <div class="h-20"></div>
      <p class="font-semibold underline">( ........................................ )</p>
      <p class="text-xs text-gray-600">NIP. ..................................</p>
    </div>
    <div>
      <p>{formatDate(new Date())}</p>
      <p class="font-semibold">Petugas Pelapor</p>
      <div class="h-20"></div>
      <p class="font-semibold underline">{currentUser?.profile?.full_name || 'Administrator SIM-RS'}</p>
      <p class="text-xs text-gray-600">Role: {currentUser?.profile?.role || 'admin'}</p>
    </div>
  </div>
</div>
