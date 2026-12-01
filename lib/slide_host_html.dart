// Halaman penampil presentasi untuk HOST (mode host): pilih berkas, unggah, pindah halaman, hentikan.
// Dimuat dari sini (bukan dari server) dengan baseUrl server, sehingga api.php & pustaka pdf/mammoth/xlsx/pptx
// tetap diambil dari server Sony Meet yang sama. '__QS__' diganti Dart dengan room/pid/token/host=1.
const String kSlideHostHtml = r'''<!doctype html>
<html lang="id"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Presentasi Sony Meet</title>
<style>
*{box-sizing:border-box}
html,body{margin:0;height:100%;background:#0b0b0d;color:#fff;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;overflow:hidden}
#top{position:absolute;left:0;right:0;top:0;height:36px;display:flex;align-items:center;gap:6px;padding:0 8px;background:#17171a;font-size:13px}
#nm{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:700}
#top .ho{display:none}
#top.host .ho{display:inline-block}
#top button{background:#2a2a30;color:#fff;border:0;border-radius:6px;min-width:34px;padding:4px 8px;font-size:15px}
#body{position:absolute;left:0;right:0;top:36px;bottom:0;overflow:auto;-webkit-overflow-scrolling:touch}
#wrap{min-width:100%;min-height:100%;display:flex;align-items:center;justify-content:center}
.m-doc #wrap{display:block}
#cv{background:#fff;display:block;flex:none}
#ppt{position:relative;flex:none;background:#fff}
#msg{position:absolute;left:0;right:0;top:50%;transform:translateY(-50%);text-align:center;color:#bbb;font-size:15px;padding:0 16px}
#doc{background:#e9e9ee;color:#111;padding:8px}
.sv-doc{background:#fff;color:#111;max-width:860px;margin:0 auto;padding:18px 20px;font:16px/1.55 Calibri,Arial,sans-serif;border-radius:4px;word-wrap:break-word}
.sv-doc h1,.sv-doc h2,.sv-doc h3{line-height:1.25;margin:1em 0 .4em}
.sv-doc table{border-collapse:collapse;margin:.6em 0}
.sv-doc td,.sv-doc th{border:1px solid #b9b9c2;padding:4px 9px;vertical-align:top}
.sv-doc img{max-width:100%;height:auto}
.sv-sheet{max-width:none;font-size:14px;display:inline-block;min-width:100%}
.sv-sheet h4{margin:0 0 8px;font-size:15px;color:#555}
</style></head><body class="m-pdf">
<div id="top"><span id="nm">Presentasi</span><span id="pg"></span><button id="up" class="ho" type="button" title="Pilih berkas">&#128194;</button><button id="pv" class="ho" type="button">&#9664;</button><button id="nx" class="ho" type="button">&#9654;</button><button id="so" class="ho" type="button" title="Hentikan">&#9209;</button><button id="zo" type="button">&minus;</button><button id="zf" type="button">&#9635;</button><button id="zi" type="button">+</button></div>
<div id="body"><div id="wrap"><canvas id="cv" hidden></canvas><div id="doc" hidden></div><div id="ppt" hidden></div></div></div>
<input id="fi" type="file" hidden accept=".pdf,.docx,.xlsx,.pptx,application/pdf">
<div id="msg">Menyiapkan presentasi…</div>
<script>
(function () {
var Q = new URLSearchParams('__QS__');
var A = { room: Q.get('room') || '', pid: Q.get('pid') || '', token: Q.get('token') || '' };
var HOST = Q.get('host') === '1';
var $ = function (i) { return document.getElementById(i); };
var ST = { id: '', name: '', kind: '', doc: null, pages: 0, page: 1, z: 1, shown: '', scv: null, rt: 0, task: null, scr: {} };
function msg(t) { var m = $('msg'); m.textContent = t || ''; m.style.display = t ? 'block' : 'none'; }
function kindOf(n) {
var m = /\.([a-z0-9]+)$/i.exec(n || ''); var x = m ? m[1].toLowerCase() : '';
return x === 'pdf' ? 'pdf' : x === 'docx' ? 'docx' : (x === 'xlsx' || x === 'xlsm') ? 'xlsx' : x === 'pptx' ? 'pptx' : '';
}
function lib(src, test) {
if (test()) return Promise.resolve();
if (ST.scr[src]) return ST.scr[src];
ST.scr[src] = new Promise(function (res, rej) {
var s = document.createElement('script'); s.src = src; s.onload = function () { res(); };
s.onerror = function () { ST.scr[src] = null; rej(new Error('pustaka gagal dimuat')); };
document.head.appendChild(s);
});
return ST.scr[src];
}
async function openDoc(kind, buf) {
if (kind === 'pdf') {
await lib('assets/pdf.min.js?v=3.11.174', function () { return window.pdfjsLib; });
window.pdfjsLib.GlobalWorkerOptions.workerSrc = 'assets/pdf.worker.min.js?v=3.11.174';
var doc = await window.pdfjsLib.getDocument({ data: buf.slice(0) }).promise; return { doc: doc, pages: doc.numPages };
}
if (kind === 'docx') {
await lib('assets/mammoth.min.js?v=1.8.0', function () { return window.mammoth; });
var r = await window.mammoth.convertToHtml({ arrayBuffer: buf.slice(0) }); return { doc: { html: r.value }, pages: 1 };
}
if (kind === 'xlsx') {
await lib('assets/xlsx.min.js?v=0.18.5', function () { return window.XLSX; });
var wb = window.XLSX.read(buf.slice(0), { type: 'array' });
if (!wb.SheetNames.length) throw new Error('lembar kosong');
return { doc: { wb: wb }, pages: wb.SheetNames.length };
}
if (kind === 'pptx') {
await lib('assets/pptx-preview.min.js?v=1.0.7', function () { return window.pptxPreview; });
var host = document.createElement('div');
host.style.cssText = 'position:fixed;left:-99999px;top:0;width:960px;height:540px;';
document.body.appendChild(host);
try { var pv = window.pptxPreview.init(host, { width: 960, height: 540 }); await pv.preview(buf.slice(0)); } catch (e) { host.remove(); throw e; }
var n = host.querySelectorAll('.pptx-preview-slide-wrapper').length;
if (!n) { host.remove(); throw new Error('slide kosong'); }
return { doc: { host: host }, pages: n };
}
throw new Error('format tidak didukung');
}
function applySc() {
var b = $('body'); if (ST.scv == null || (ST.kind !== 'docx' && ST.kind !== 'xlsx')) return;
var max = b.scrollHeight - b.clientHeight; if (max > 0) b.scrollTop = ST.scv * max;
}
async function render() {
if (!ST.doc) return;
var cv = $('cv'), dc = $('doc'), pp = $('ppt'), body = $('body');
document.body.className = 'm-' + (ST.kind === 'pdf' ? 'pdf' : ST.kind === 'pptx' ? 'ppt' : 'doc');
cv.hidden = ST.kind !== 'pdf'; dc.hidden = !(ST.kind === 'docx' || ST.kind === 'xlsx'); pp.hidden = ST.kind !== 'pptx';
var n = Math.max(1, Math.min(ST.pages || 1, ST.page));
$('pg').textContent = ST.kind === 'docx' ? '' : n + ' / ' + (ST.pages || '?');
try {
if (ST.kind === 'pdf') {
var tk = ++ST.rt; var page = await ST.doc.getPage(n); if (tk !== ST.rt) return;
var base = page.getViewport({ scale: 1 });
var fit = Math.max(0.1, Math.min((body.clientWidth - 8) / base.width, (body.clientHeight - 8) / base.height)) * ST.z;
var dpr = Math.max(2, Math.ceil(Math.min(window.devicePixelRatio || 1, 3)));
var vp = page.getViewport({ scale: fit * dpr });
if (vp.width * vp.height > 14e6) vp = page.getViewport({ scale: fit * dpr * Math.sqrt(14e6 / (vp.width * vp.height)) });
if (ST.task) { try { ST.task.cancel(); } catch (e) {} }
cv.width = Math.floor(vp.width); cv.height = Math.floor(vp.height);
cv.style.width = Math.floor(base.width * fit) + 'px'; cv.style.height = Math.floor(base.height * fit) + 'px';
ST.task = page.render({ canvasContext: cv.getContext('2d'), viewport: vp });
await ST.task.promise; return;
}
if (ST.kind === 'docx') {
if (ST.shown !== ST.id) { dc.innerHTML = ''; var d = document.createElement('div'); d.className = 'sv-doc'; d.innerHTML = ST.doc.html; dc.appendChild(d); ST.shown = ST.id; }
dc.firstChild.style.zoom = ST.z; applySc(); return;
}
if (ST.kind === 'xlsx') {
var key = ST.id + ':' + n;
if (ST.shown !== key) {
var X = window.XLSX, wb = ST.doc.wb, nm = wb.SheetNames[n - 1], ws = wb.Sheets[nm], ref = ws && ws['!ref'];
if (ref) { var rg = X.utils.decode_range(ref); rg.e.r = Math.min(rg.e.r, 999); rg.e.c = Math.min(rg.e.c, 39); ws = Object.assign({}, ws, { '!ref': X.utils.encode_range(rg) }); }
dc.innerHTML = '';
var dd = document.createElement('div'); dd.className = 'sv-doc sv-sheet';
var t = document.createElement('h4'); t.textContent = nm; dd.appendChild(t);
var w = document.createElement('div'); w.innerHTML = ref ? X.utils.sheet_to_html(ws, { header: '', footer: '' }) : '<p>(lembar kosong)</p>'; dd.appendChild(w);
dc.appendChild(dd); ST.shown = key; body.scrollTop = 0;
}
dc.firstChild.style.zoom = ST.z; applySc(); return;
}
if (ST.kind === 'pptx') {
var host = ST.doc.host;
if (host.parentNode !== pp) { pp.innerHTML = ''; pp.appendChild(host); }
var slides = host.querySelectorAll('.pptx-preview-slide-wrapper');
slides.forEach(function (s, i) { s.style.display = i === n - 1 ? '' : 'none'; s.style.margin = '0'; });
var W = 960, H = parseFloat(slides[n - 1].style.height) || 540;
var wr = host.querySelector('.pptx-preview-wrapper');
if (wr) { wr.style.height = H + 'px'; wr.style.overflow = 'hidden'; wr.style.background = '#fff'; }
var sc = Math.max(0.1, Math.min((body.clientWidth - 8) / W, (body.clientHeight - 8) / H)) * ST.z;
pp.style.width = Math.floor(W * sc) + 'px'; pp.style.height = Math.floor(H * sc) + 'px';
host.style.cssText = 'position:absolute;left:0;top:0;width:' + W + 'px;height:' + H + 'px;transform-origin:0 0;transform:scale(' + sc + ');';
}
} catch (e) { if (!(e && e.name === 'RenderingCancelledException')) msg('Gagal menampilkan: ' + ((e && e.message) || e)); }
}
function adopt(kind, r) {
if (ST.kind === 'pptx' && ST.doc && ST.doc.host) { try { ST.doc.host.remove(); } catch (e) {} }
ST.kind = kind; ST.doc = r.doc; ST.pages = r.pages; ST.shown = ''; ST.scv = null; $('doc').innerHTML = ''; $('ppt').innerHTML = '';
}
async function loadFile(sl) {
var kind = kindOf(sl.name) || 'pdf';
for (var i = 0; i < 4; i++) {
try {
var r = await fetch('api.php?a=slidefile', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ room: A.room, pid: A.pid, token: A.token, id: sl.id }) });
if (!r.ok) throw new Error('http ' + r.status);
var buf = await r.arrayBuffer(); if (ST.id !== sl.id) return;
var o = await openDoc(kind, buf); if (ST.id !== sl.id) { if (kind === 'pptx') o.doc.host.remove(); return; }
adopt(kind, o); msg(''); render(); return;
} catch (e) { await new Promise(function (z) { setTimeout(z, 1500 + Math.floor(Math.random() * 2500)); }); if (ST.id !== sl.id) return; }
}
msg('Gagal membuka presentasi. Tutup lalu buka lagi.');
}
window.smSync = function (sl) {
if (!sl || !sl.id || Date.now() < (ST.offUntil || 0)) return;
if (sl.id !== ST.id) {
ST.id = sl.id; ST.name = sl.name || ''; ST.page = sl.page || 1; ST.pages = sl.pages || 0; ST.doc = null; ST.kind = ''; ST.z = 1;
$('nm').textContent = ST.name || 'Presentasi'; msg('Mengunduh presentasi…'); loadFile(sl); return;
}
if (!HOST && sl.page && sl.page !== ST.page) { ST.page = sl.page; if (ST.doc) render(); }
};
window.smData = function (raw) {
var d; try { d = JSON.parse(raw); } catch (e) { return; }
if (HOST || !d || d.id !== ST.id) return;
if (d.page && d.page !== ST.page) { ST.page = d.page; if (ST.doc) render(); }
if (typeof d.sc === 'number') { ST.scv = d.sc; applySc(); }
};
window.smOpenBuf = async function (kind, buf, name, page) {
ST.id = 'test'; ST.name = name || ''; ST.page = page || 1; ST.z = 1; $('nm').textContent = name || 'Presentasi';
var o = await openDoc(kind, buf); adopt(kind, o); msg(''); await render(); return { pages: o.pages };
};
function zoom(d) { ST.z = Math.max(1, Math.min(4, d === 0 ? 1 : ST.z + d)); if (ST.doc) render(); }
$('zi').onclick = function () { zoom(0.5); }; $('zo').onclick = function () { zoom(-0.5); }; $('zf').onclick = function () { zoom(0); };
function post(o) { try { window.SmHost.postMessage(JSON.stringify(o)); } catch (e) {} }
function flash(t) { msg(t); setTimeout(function () { msg(ST.doc ? '' : 'Ketuk tombol map untuk memilih berkas (PDF, Word, Excel, PowerPoint).'); }, 4000); }
function apiPost(a, o) { return fetch('api.php?a=' + a, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(Object.assign({ room: A.room, pid: A.pid, token: A.token }, o)) }); }
function send(sc) {
if (!HOST || !ST.id) return;
var d = { id: ST.id, page: ST.page }; if (typeof sc === 'number') d.sc = sc;
post({ t: 'pg', d: d });
clearTimeout(ST.pt); ST.pt = setTimeout(function () { apiPost('slidepage', { page: ST.page }).catch(function () {}); }, 250);
}
function go(n) {
if (!ST.doc || ST.kind === 'docx') return;
n = Math.max(1, Math.min(ST.pages || 1, n)); if (n === ST.page) return;
ST.page = n; ST.scv = null; render(); send();
}
if (HOST) {
$('top').className = 'host'; msg('Ketuk tombol map untuk memilih berkas (PDF, Word, Excel, PowerPoint).');
$('pv').onclick = function () { go(ST.page - 1); }; $('nx').onclick = function () { go(ST.page + 1); };
$('up').onclick = function () { $('fi').click(); };
$('body').addEventListener('scroll', function () {
if (!ST.doc || (ST.kind !== 'docx' && ST.kind !== 'xlsx')) return;
clearTimeout(ST.st); ST.st = setTimeout(function () { var b = $('body'), max = b.scrollHeight - b.clientHeight; send(max > 0 ? b.scrollTop / max : 0); }, 150);
});
$('fi').onchange = async function () {
var f = this.files && this.files[0]; this.value = ''; if (!f) return;
var kind = kindOf(f.name);
if (!kind) { flash('Format belum didukung. Pakai PDF, .docx, .xlsx atau .pptx.'); return; }
if (f.size > 30 * 1024 * 1024) { flash('File terlalu besar (maks. 30 MB). Perkecil file-nya.'); return; }
msg('Menyiapkan presentasi…');
try {
var buf = await f.arrayBuffer(), o = await openDoc(kind, buf);
var fd = new FormData(); fd.append('room', A.room); fd.append('pid', A.pid); fd.append('token', A.token);
fd.append('pages', String(o.pages)); fd.append('name', f.name);
fd.append('f', new Blob([buf], { type: 'application/octet-stream' }), 'slide.bin');
var r = await fetch('api.php?a=slideup', { method: 'POST', body: fd }), j = await r.json();
if (!j.ok) { if (kind === 'pptx') o.doc.host.remove(); flash('Gagal mengunggah: ' + (j.error || 'galat')); return; }
ST.id = j.id; ST.name = f.name; ST.page = 1; ST.z = 1; $('nm').textContent = f.name;
adopt(kind, o); msg(''); render(); send();
} catch (e) { flash('Gagal membaca file. Pakai PDF, .docx, .xlsx atau .pptx (bukan format lama .doc/.xls/.ppt).'); }
};
$('so').onclick = function () {
if (!ST.id) return;
apiPost('slideoff', {}).catch(function () {});
ST.id = ''; ST.doc = null; ST.kind = ''; $('doc').innerHTML = ''; $('ppt').innerHTML = ''; $('cv').hidden = true; $('nm').textContent = 'Presentasi'; $('pg').textContent = '';
ST.offUntil = Date.now() + 6000; post({ t: 'off' }); flash('Presentasi dihentikan.');
};
}
window.addEventListener('resize', function () { if (ST.doc) render(); });
})();
</script></body></html>''';
