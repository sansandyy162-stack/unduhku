'use strict';
/* UnduhKu PWA — download manager versi web.
   Batasan jujur: CORS memblokir kebanyakan situs, iOS menghentikan PWA
   di background, dan penyimpanan browser terbatas. Aplikasi native
   UnduhKu tidak punya batasan CORS/background seperti ini. */

const MAX_ACTIVE = 2;
const LS_ITEMS = 'unduhku.items.v1';
const LS_THEME = 'unduhku.theme';
const LS_INSTALL_DISMISS = 'unduhku.installDismissed';

const $ = (id) => document.getElementById(id);
const listEl = $('downloadList'), emptyEl = $('emptyMsg'), formMsg = $('formMsg');

/* ---------- util ---------- */
function fmtBytes(n) {
  if (!isFinite(n) || n == null) return '?';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return (i === 0 ? n : n.toFixed(n >= 100 ? 0 : 1)) + ' ' + u[i];
}
function fmtEta(sec) {
  if (!isFinite(sec) || sec == null) return '';
  if (sec < 60) return Math.ceil(sec) + ' dtk lagi';
  if (sec < 3600) return Math.ceil(sec / 60) + ' mnt lagi';
  return (sec / 3600).toFixed(1) + ' jam lagi';
}
function esc(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) =>
    ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}
function nameFromUrl(url) {
  try {
    const p = new URL(url).pathname.split('/').filter(Boolean).pop();
    return p ? decodeURIComponent(p) : 'unduhan';
  } catch { return 'unduhan'; }
}
function nameFromDisposition(cd) {
  if (!cd) return null;
  const star = /filename\*\s*=\s*UTF-8''([^;]+)/i.exec(cd);
  if (star) { try { return decodeURIComponent(star[1].trim()); } catch { /* abaikan */ } }
  const plain = /filename\s*=\s*"?([^";]+)"?/i.exec(cd);
  return plain ? plain[1].trim() : null;
}
function uid() { return Date.now().toString(36) + Math.random().toString(36).slice(2, 8); }

/* ---------- lapisan penyimpanan file ----------
   Urutan: OPFS -> IndexedDB -> memori. Mode yang dipakai ditampilkan di UI. */
const memStore = new Map(); // id -> Uint8Array[]
let storageMode = 'memori';
if (navigator.storage && typeof navigator.storage.getDirectory === 'function') storageMode = 'OPFS';
else if (window.indexedDB) storageMode = 'IndexedDB';

async function opfsFile(id, create) {
  const root = await navigator.storage.getDirectory();
  return root.getFileHandle('dl-' + id + '.part', { create: !!create });
}
function idbOpen() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open('unduhku', 1);
    req.onupgradeneeded = () => {
      const db = req.result;
      const store = db.createObjectStore('chunks', { autoIncrement: true });
      store.createIndex('byDl', 'dl', { unique: false });
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}
async function idbTx(mode, fn) {
  const db = await idbOpen();
  return new Promise((resolve, reject) => {
    const tx = db.transaction('chunks', mode);
    const out = fn(tx.objectStore('chunks'));
    tx.oncomplete = () => resolve(out && out.result !== undefined ? out.result : out);
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error);
  });
}
const store = {
  async append(item, chunk) {
    if (storageMode === 'OPFS') {
      const fh = await opfsFile(item.id, true);
      const w = await fh.createWritable({ keepExistingData: true });
      await w.seek(item.downloaded);
      await w.write(chunk);
      await w.close();
    } else if (storageMode === 'IndexedDB') {
      const seq = item.chunkSeq++;
      await idbTx('readwrite', (s) => s.add({ dl: item.id, seq, data: chunk.buffer.slice(0) }));
    } else {
      if (!memStore.has(item.id)) memStore.set(item.id, []);
      memStore.get(item.id).push(chunk.slice());
    }
  },
  async blob(item) {
    const type = item.mime || 'application/octet-stream';
    if (storageMode === 'OPFS') {
      const fh = await opfsFile(item.id, false);
      const f = await fh.getFile();
      return new Blob([f], { type });
    }
    if (storageMode === 'IndexedDB') {
      const rows = await idbTx('readonly', (s) => s.index('byDl').getAll(item.id));
      rows.sort((a, b) => a.seq - b.seq);
      return new Blob(rows.map((r) => r.data), { type });
    }
    return new Blob(memStore.get(item.id) || [], { type });
  },
  async remove(item) {
    try {
      if (storageMode === 'OPFS') {
        const root = await navigator.storage.getDirectory();
        await root.removeEntry('dl-' + item.id + '.part');
      } else if (storageMode === 'IndexedDB') {
        const keys = await idbTx('readonly', (s) => s.index('byDl').getAllKeys(item.id));
        await idbTx('readwrite', (s) => { keys.forEach((k) => s.delete(k)); });
      } else memStore.delete(item.id);
    } catch { /* sudah tidak ada, abaikan */ }
  }
};

/* ---------- state ---------- */
let items = [];
try { items = JSON.parse(localStorage.getItem(LS_ITEMS) || '[]'); } catch { items = []; }
items.forEach((it) => {
  if (it.status === 'active' || it.status === 'queued') {
    it.status = 'paused';
    it.error = 'Unduhan terhenti (aplikasi ditutup/dimuat ulang). Ketuk Lanjut untuk meneruskan.';
  }
  it.speed = 0; it.eta = null;
});
const runtime = new Map(); // id -> {controller}
function save() {
  const plain = items.map(({ speed, eta, ...rest }) => rest);
  try { localStorage.setItem(LS_ITEMS, JSON.stringify(plain)); } catch { /* penuh, abaikan */ }
}
function activeCount() { return items.filter((i) => i.status === 'active').length; }

/* ---------- render ---------- */
const STATUS_LABEL = {
  queued: 'Antre', active: 'Mengunduh', paused: 'Jeda',
  done: 'Selesai', failed: 'Gagal'
};
function itemHtml(it) {
  const pct = it.total > 0 ? Math.min(100, Math.round(it.downloaded / it.total * 100)) : null;
  let meta = fmtBytes(it.downloaded) + (it.total > 0 ? ' dari ' + fmtBytes(it.total) : '');
  if (pct != null && it.status !== 'done') meta += ' • ' + pct + '%';
  if (it.status === 'active' && it.speed > 0) {
    meta += ' • ' + fmtBytes(it.speed) + '/dtk';
    const eta = fmtEta(it.eta); if (eta) meta += ' • ' + eta;
  }
  const bar = it.status === 'done' || pct != null
    ? `<div class="bar"><i style="width:${it.status === 'done' ? 100 : pct}%"></i></div>`
    : (it.status === 'active' ? '<div class="bar indeterminate"><i></i></div>' : '');
  const btns = [];
  if (it.status === 'active') btns.push(`<button class="btn" data-act="pause" data-id="${it.id}">⏸ Jeda</button>`);
  if (it.status === 'paused' || it.status === 'failed')
    btns.push(`<button class="btn" data-act="resume" data-id="${it.id}">▶ Lanjut</button>`);
  if (it.status === 'failed' || it.status === 'paused')
    btns.push(`<button class="btn" data-act="restart" data-id="${it.id}">↻ Unduh ulang</button>`);
  if (it.status === 'done')
    btns.push(`<button class="btn primary" data-act="save" data-id="${it.id}">Simpan / Bagikan</button>`);
  if (it.status === 'active' || it.status === 'queued')
    btns.push(`<button class="btn" data-act="cancel" data-id="${it.id}">Batal</button>`);
  btns.push(`<button class="btn danger" data-act="delete" data-id="${it.id}">Hapus</button>`);
  return `<li class="dl">
    <div class="dl-head"><span class="dl-name">${esc(it.name)}</span>
      <span class="badge ${it.status}">${STATUS_LABEL[it.status] || it.status}</span></div>
    <div class="dl-url">${esc(it.url)}</div>
    ${bar}
    <div class="dl-meta">${esc(meta)}</div>
    ${it.error ? `<div class="dl-error">${esc(it.error)}</div>` : ''}
    <div class="dl-actions">${btns.join('')}</div>
  </li>`;
}
let renderQueued = false;
function render() {
  if (renderQueued) return;
  renderQueued = true;
  requestAnimationFrame(() => {
    renderQueued = false;
    listEl.innerHTML = items.map(itemHtml).join('');
    emptyEl.style.display = items.length ? 'none' : '';
  });
}

async function showStorageInfo() {
  let txt = 'Penyimpanan file: ' + storageMode + '.';
  if (storageMode === 'memori')
    txt += ' Browser ini tidak mendukung OPFS/IndexedDB — file hanya di memori dan hilang bila aplikasi ditutup.';
  try {
    if (navigator.storage && navigator.storage.estimate) {
      const est = await navigator.storage.estimate();
      if (est.quota) txt += ` Kuota browser ±${fmtBytes(est.quota)}, terpakai ${fmtBytes(est.usage || 0)}.`;
    }
  } catch { /* abaikan */ }
  $('storageInfo').textContent = txt;
}

/* ---------- wake lock (usahakan layar tetap menyala saat mengunduh) ---------- */
let wakeLock = null;
async function syncWakeLock() {
  try {
    if (activeCount() > 0 && navigator.wakeLock && !wakeLock)
      wakeLock = await navigator.wakeLock.request('screen');
    else if (activeCount() === 0 && wakeLock) { await wakeLock.release(); wakeLock = null; }
  } catch { wakeLock = null; }
}

/* ---------- mesin unduh ---------- */
function pump() {
  for (const it of items) {
    if (activeCount() >= MAX_ACTIVE) break;
    if (it.status === 'queued') run(it);
  }
  render(); syncWakeLock();
}

async function run(it) {
  it.status = 'active'; it.error = ''; it.speed = 0; it.eta = null;
  const controller = new AbortController();
  runtime.set(it.id, { controller });
  save(); render(); syncWakeLock();

  if (it.downloaded > 0 && it.encoded) {
    // Respons sebelumnya terkompresi (gzip dsb): offset byte hasil dekompresi
    // tidak cocok dengan Range di server, jadi mulai ulang agar tidak rusak.
    await store.remove(it);
    it.downloaded = 0; it.chunkSeq = 0; it.total = 0;
  }
  const headers = {};
  if (it.downloaded > 0) headers['Range'] = 'bytes=' + it.downloaded + '-';

  let res;
  try {
    res = await fetch(it.url, { headers, signal: controller.signal, redirect: 'follow' });
  } catch (err) {
    runtime.delete(it.id);
    if (err.name === 'AbortError') { it.status = 'paused'; }
    else {
      it.status = 'failed';
      it.error = 'Gagal terhubung. Kemungkinan besar situs tujuan memblokir unduhan lewat ' +
        'browser (CORS) atau jaringan bermasalah. Versi web tidak bisa melewati blokir ini — ' +
        'pakai aplikasi native UnduhKu untuk situs seperti itu.';
    }
    save(); pump(); return;
  }

  if (res.status === 416 && it.total > 0 && it.downloaded >= it.total) {
    it.status = 'done'; runtime.delete(it.id); save(); pump(); return;
  }
  if (!res.ok && res.status !== 206) {
    it.status = 'failed';
    it.error = 'Server menjawab HTTP ' + res.status + ' ' + res.statusText +
      '. Periksa lagi alamat file-nya.';
    runtime.delete(it.id); save(); pump(); return;
  }
  if (it.downloaded > 0 && res.status === 200) {
    // Server mengabaikan Range: mulai dari awal supaya file tidak rusak.
    await store.remove(it);
    it.downloaded = 0; it.chunkSeq = 0;
  }
  const cdName = nameFromDisposition(res.headers.get('content-disposition'));
  if (cdName) it.name = cdName;
  it.mime = res.headers.get('content-type') || it.mime || '';
  const enc = (res.headers.get('content-encoding') || '').toLowerCase();
  it.encoded = !!enc && enc !== 'identity';
  const cr = /bytes\s+\d+-\d+\/(\d+)/i.exec(res.headers.get('content-range') || '');
  const cl = parseInt(res.headers.get('content-length') || '', 10);
  if (it.encoded) it.total = 0; // ukuran terkompresi != byte yang diterima
  else if (cr) it.total = parseInt(cr[1], 10);
  else if (isFinite(cl)) it.total = it.downloaded + cl;
  save(); render();

  if (!res.body || !res.body.getReader) {
    it.status = 'failed';
    it.error = 'Browser ini tidak mendukung unduhan streaming. Coba browser yang lebih baru.';
    runtime.delete(it.id); save(); pump(); return;
  }

  const reader = res.body.getReader();
  let lastT = performance.now(), lastBytes = it.downloaded;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value && value.length) {
        await store.append(it, value);
        it.downloaded += value.length;
        const now = performance.now();
        if (now - lastT >= 500) {
          const inst = (it.downloaded - lastBytes) / ((now - lastT) / 1000);
          it.speed = it.speed ? it.speed * 0.6 + inst * 0.4 : inst;
          it.eta = it.total > it.downloaded && it.speed > 0
            ? (it.total - it.downloaded) / it.speed : null;
          lastT = now; lastBytes = it.downloaded;
          save(); render();
        }
      }
    }
    it.status = 'done'; it.speed = 0; it.eta = null;
    if (!it.total) it.total = it.downloaded;
    notifyDone(it);
  } catch (err) {
    if (err.name === 'AbortError') {
      it.status = 'paused';
    } else if (err.name === 'QuotaExceededError') {
      it.status = 'failed';
      it.error = 'Penyimpanan browser penuh. Hapus unduhan lama, atau pakai aplikasi native ' +
        'UnduhKu untuk file sebesar ini.';
    } else {
      it.status = 'failed';
      it.error = 'Unduhan terputus di tengah jalan (' + (err.message || err.name) +
        '). Ketuk Lanjut untuk meneruskan dari posisi terakhir bila server mengizinkan.';
    }
    it.speed = 0; it.eta = null;
  }
  runtime.delete(it.id);
  save(); pump();
}

function notifyDone(it) {
  try {
    if (window.Notification && Notification.permission === 'granted')
      new Notification('Unduhan selesai', { body: it.name });
  } catch { /* abaikan */ }
}

/* ---------- aksi ---------- */
function addDownload(rawUrl) {
  let url;
  try { url = new URL(rawUrl.trim()); } catch { return 'Alamat tidak valid. Contoh: https://contoh.com/file.zip'; }
  if (url.protocol !== 'http:' && url.protocol !== 'https:')
    return 'Hanya alamat http:// atau https:// yang bisa diunduh.';
  const it = {
    id: uid(), url: url.href, name: nameFromUrl(url.href), status: 'queued',
    downloaded: 0, total: 0, mime: '', error: '', chunkSeq: 0,
    createdAt: Date.now(), speed: 0, eta: null
  };
  items.unshift(it);
  save(); pump();
  if (window.Notification && Notification.permission === 'default')
    Notification.requestPermission().catch(() => {});
  return '';
}

async function saveOrShare(it) {
  try {
    const blob = await store.blob(it);
    const file = new File([blob], it.name, { type: blob.type });
    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      await navigator.share({ files: [file], title: it.name });
      return;
    }
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = it.name;
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 30000);
  } catch (err) {
    if (err.name !== 'AbortError')
      alert('Gagal menyimpan file: ' + (err.message || err.name));
  }
}

listEl.addEventListener('click', async (e) => {
  const btn = e.target.closest('button[data-act]');
  if (!btn) return;
  const it = items.find((i) => i.id === btn.dataset.id);
  if (!it) return;
  const act = btn.dataset.act;
  if (act === 'pause' || act === 'cancel') {
    const rt = runtime.get(it.id);
    if (rt) rt.controller.abort();
    it.status = 'paused'; save(); render();
  } else if (act === 'resume') {
    it.status = 'queued'; it.error = ''; save(); pump();
  } else if (act === 'restart') {
    await store.remove(it);
    it.downloaded = 0; it.total = 0; it.chunkSeq = 0; it.error = ''; it.encoded = false;
    it.status = 'queued'; save(); pump();
  } else if (act === 'save') {
    btn.disabled = true;
    await saveOrShare(it);
    btn.disabled = false;
  } else if (act === 'delete') {
    const rt = runtime.get(it.id);
    if (rt) rt.controller.abort();
    await store.remove(it);
    items = items.filter((i) => i.id !== it.id);
    save(); pump();
  }
});

$('clearDoneBtn').addEventListener('click', async () => {
  for (const it of items.filter((i) => i.status === 'done')) await store.remove(it);
  items = items.filter((i) => i.status !== 'done');
  save(); render(); showStorageInfo();
});

function setFormMsg(text, kind) {
  formMsg.textContent = text;
  formMsg.className = 'msg' + (kind ? ' ' + kind : '');
}
$('addBtn').addEventListener('click', () => {
  const err = addDownload($('urlInput').value);
  if (err) setFormMsg(err, 'error');
  else { $('urlInput').value = ''; setFormMsg('Unduhan ditambahkan.', 'ok'); }
});
$('urlInput').addEventListener('keydown', (e) => { if (e.key === 'Enter') $('addBtn').click(); });
$('pasteBtn').addEventListener('click', async () => {
  try {
    const text = await navigator.clipboard.readText();
    if (text) { $('urlInput').value = text.trim(); setFormMsg('Alamat ditempel dari clipboard.', 'ok'); }
    else setFormMsg('Clipboard kosong.', 'error');
  } catch {
    setFormMsg('Browser menolak akses clipboard. Tempel manual: tekan lama kolom alamat, lalu pilih Tempel.', 'error');
    $('urlInput').focus();
  }
});

/* ---------- tema ---------- */
function applyTheme(t) {
  if (t === 'light' || t === 'dark') document.documentElement.dataset.theme = t;
  else delete document.documentElement.dataset.theme;
}
applyTheme(localStorage.getItem(LS_THEME) || 'system');
$('themeBtn').addEventListener('click', () => {
  const cur = localStorage.getItem(LS_THEME) || 'system';
  const next = cur === 'system' ? 'dark' : cur === 'dark' ? 'light' : 'system';
  localStorage.setItem(LS_THEME, next);
  applyTheme(next);
});

/* ---------- petunjuk pasang ---------- */
(function installHints() {
  const standalone = window.matchMedia('(display-mode: standalone)').matches ||
    window.navigator.standalone === true;
  if (standalone || localStorage.getItem(LS_INSTALL_DISMISS)) return;
  const ua = navigator.userAgent;
  const isIos = /iPhone|iPad|iPod/.test(ua) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  let deferred = null;
  window.addEventListener('beforeinstallprompt', (e) => {
    e.preventDefault(); deferred = e;
    $('installCard').hidden = false; $('installAndroid').hidden = false;
  });
  $('installBtn').addEventListener('click', async () => {
    if (!deferred) return;
    deferred.prompt();
    await deferred.userChoice.catch(() => {});
    deferred = null; $('installCard').hidden = true;
  });
  if (isIos) { $('installCard').hidden = false; $('installIos').hidden = false; }
  $('installDismiss').addEventListener('click', () => {
    localStorage.setItem(LS_INSTALL_DISMISS, '1');
    $('installCard').hidden = true;
  });
})();

/* ---------- mulai ---------- */
if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('sw.js').catch(() => { /* offline shell opsional */ });
  });
}
document.addEventListener('visibilitychange', () => { if (!document.hidden) syncWakeLock(); });
render();
showStorageInfo();
