"""The single page ``agents-host debug`` serves. Plain HTML, CSS and JS: no
build step, no CDN, no external request of any kind."""

PAGE = r"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Agents trace</title>
<link rel="icon" href="data:,">
<style>
:root {
  --bg: #f6f6f4; --panel: #ffffff; --line: #e2e2de; --text: #1d1d1b; --muted: #6b6b66;
  --accent: #2f6fdf; --tool: #d9822b; --model: #2f6fdf; --phase: #8a8a84; --lib: #b5b5ae;
  --ok: #2e9e5b; --err: #d64545; --run: #2f6fdf; --sel: #eef3fd;
  --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #141413; --panel: #1c1c1a; --line: #2e2e2b; --text: #e8e8e3; --muted: #9a9a93;
    --accent: #6d9cf0; --tool: #e59a4c; --model: #6d9cf0; --phase: #77776f; --lib: #4a4a45;
    --ok: #4cc27c; --err: #f06b6b; --run: #6d9cf0; --sel: #222a38;
  }
}
* { box-sizing: border-box; }
html, body { margin: 0; height: 100%; }
body { background: var(--bg); color: var(--text); font: 13px/1.45 system-ui, sans-serif; }
header { display: flex; align-items: center; gap: 12px; padding: 10px 16px; border-bottom: 1px solid var(--line); background: var(--panel); }
header h1 { font-size: 14px; margin: 0; font-weight: 600; }
header .src { color: var(--muted); font-family: var(--mono); font-size: 12px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1; }
.live { display: inline-flex; align-items: center; gap: 6px; color: var(--muted); font-size: 12px; }
.dot { width: 8px; height: 8px; border-radius: 50%; background: var(--muted); flex: none; }
.dot.running { background: var(--run); animation: pulse 1.2s ease-in-out infinite; }
.dot.finished { background: var(--ok); }
.dot.unfinished, .dot.error { background: var(--err); }
@keyframes pulse { 50% { opacity: .35; } }
main { display: grid; grid-template-columns: minmax(300px, 420px) 1fr; height: calc(100% - 45px); }
#runs { border-right: 1px solid var(--line); overflow: auto; background: var(--panel); }
#runs .filter { position: sticky; top: 0; padding: 8px; background: var(--panel); border-bottom: 1px solid var(--line); }
#runs input[type=search] { width: 100%; padding: 6px 8px; border: 1px solid var(--line); border-radius: 6px; background: var(--bg); color: var(--text); }
.run { display: grid; grid-template-columns: 14px 1fr auto; gap: 2px 8px; align-items: center; padding: 8px 10px; border-bottom: 1px solid var(--line); cursor: pointer; }
.run:hover { background: var(--sel); }
.run.sel { background: var(--sel); box-shadow: inset 3px 0 0 var(--accent); }
.run .id { font-family: var(--mono); font-size: 12px; }
.run .dur { font-family: var(--mono); font-size: 12px; text-align: right; }
.run .meta { grid-column: 2 / 4; color: var(--muted); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.badge { display: inline-flex; align-items: center; padding: 0 6px; border-radius: 9px; font-size: 11px; line-height: 18px; background: var(--bg); border: 1px solid var(--line); color: var(--muted); }
.badge.err { color: var(--err); border-color: var(--err); }
#detail { overflow: auto; padding: 16px 20px 40px; }
#detail .empty { color: var(--muted); margin-top: 40px; text-align: center; }
h2 { font-size: 15px; margin: 0 0 4px; font-family: var(--mono); font-weight: 600; word-break: break-all; }
h3 { font-size: 12px; margin: 20px 0 8px; color: var(--muted); font-weight: 600; letter-spacing: .02em; }
.sub { color: var(--muted); display: flex; flex-wrap: wrap; gap: 4px 14px; align-items: center; }
.prompt { margin-top: 8px; padding: 8px 10px; background: var(--panel); border: 1px solid var(--line); border-radius: 6px; white-space: pre-wrap; }
.cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 12px; }
.card { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 10px 12px; }
.bucket { display: grid; grid-template-columns: 110px 1fr 86px 48px; gap: 8px; align-items: center; font-size: 12px; padding: 2px 0; }
.bucket .bar { height: 8px; background: var(--bg); border-radius: 4px; overflow: hidden; }
.bucket .bar i { display: block; height: 100%; background: var(--accent); }
.num { font-family: var(--mono); text-align: right; white-space: nowrap; }
table { border-collapse: collapse; width: 100%; font-size: 12px; }
td, th { padding: 3px 6px; text-align: left; border-bottom: 1px solid var(--line); }
th { color: var(--muted); font-weight: 500; }
.link { color: var(--accent); cursor: pointer; }
.toolbar { display: flex; gap: 14px; align-items: center; margin: 20px 0 8px; }
.toolbar h3 { margin: 0; }
.toolbar label { color: var(--muted); font-size: 12px; display: inline-flex; gap: 4px; align-items: center; }
.tl { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; overflow: hidden; }
.row { display: grid; grid-template-columns: 78px 30px minmax(140px, 240px) 1fr 86px; gap: 8px; align-items: center; padding: 3px 10px; border-bottom: 1px solid var(--line); cursor: pointer; }
.row:hover { background: var(--sel); }
.row.open { background: var(--sel); }
.row .off, .row .rnd { font-family: var(--mono); font-size: 11px; color: var(--muted); }
.row .name { display: flex; align-items: center; gap: 6px; min-width: 0; }
.row .name span.n { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.kind { width: 6px; height: 14px; border-radius: 2px; flex: none; }
.k-tool { background: var(--tool); } .k-model { background: var(--model); } .k-phase { background: var(--phase); } .k-lib { background: var(--lib); }
.track { position: relative; height: 14px; }
.track i { position: absolute; top: 3px; height: 8px; min-width: 2px; border-radius: 2px; }
.track i.tool { background: var(--tool); } .track i.model { background: var(--model); } .track i.phase { background: var(--phase); } .track i.lib { background: var(--lib); }
.track i.error { background: var(--err); } .track i.retry { background: var(--err); }
.track i.running { background: repeating-linear-gradient(45deg, var(--run), var(--run) 4px, transparent 4px, transparent 8px); }
.st-error { color: var(--err); } .st-running { color: var(--run); } .st-lost { color: var(--err); }
.axis { display: grid; grid-template-columns: 78px 30px minmax(140px, 240px) 1fr 86px; gap: 8px; padding: 4px 10px; border-bottom: 1px solid var(--line); color: var(--muted); font-size: 11px; font-family: var(--mono); }
.axis .ticks { position: relative; height: 14px; }
.axis .ticks span { position: absolute; transform: translateX(-50%); white-space: nowrap; }
.axis .ticks span:first-child { transform: none; }
.axis .ticks span:last-child { transform: translateX(-100%); }
.more { padding: 10px 14px 14px 126px; border-bottom: 1px solid var(--line); background: var(--bg); cursor: auto; }
.kv { display: grid; grid-template-columns: max-content 1fr; gap: 2px 12px; font-size: 12px; }
.kv b { color: var(--muted); font-weight: 500; font-family: var(--mono); }
.kv span { font-family: var(--mono); word-break: break-all; }
.content { margin-top: 10px; }
.content .lbl { color: var(--muted); font-size: 11px; margin: 8px 0 3px; font-family: var(--mono); }
pre { margin: 0; padding: 8px 10px; background: var(--panel); border: 1px solid var(--line); border-radius: 6px; font: 12px/1.45 var(--mono); white-space: pre-wrap; word-break: break-word; max-height: 480px; overflow: auto; }
.note { color: var(--muted); font-size: 12px; margin-top: 8px; }
button { font: inherit; padding: 3px 10px; border: 1px solid var(--line); border-radius: 6px; background: var(--panel); color: var(--text); cursor: pointer; }
@media (max-width: 800px) {
  main { grid-template-columns: 1fr; height: auto; }
  #runs { max-height: 40vh; border-right: 0; border-bottom: 1px solid var(--line); }
  .row, .axis { grid-template-columns: 64px 0 minmax(90px, 140px) 1fr 70px; }
  .more { padding-left: 14px; }
}
</style>
</head>
<body>
<header>
  <h1>Agents trace</h1>
  <div class="src" id="src"></div>
  <div class="live"><span class="dot running" id="livedot"></span><span id="livetxt">live</span></div>
</header>
<main>
  <section id="runs"><div class="filter"><input type="search" id="q" placeholder="Filter: run id, session, status, origin"></div><div id="runlist"></div></section>
  <section id="detail"><div class="empty">Select a run.</div></section>
</main>
<script>
"use strict";
const S = { runs: [], sel: null, detail: null, open: new Set(), showMinor: false, showLib: false, lastKey: "" };
const $ = (id) => document.getElementById(id);
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
function ms(v) {
  if (v === null || v === undefined) return "";
  v = Number(v);
  if (v < 1000) return v.toFixed(1) + " ms";
  if (v < 60000) return (v / 1000).toFixed(3) + " s";
  const m = Math.floor(v / 60000);
  return m + "m " + ((v % 60000) / 1000).toFixed(1) + "s";
}
function clock(sec) {
  if (!sec) return "?";
  const d = new Date(sec * 1000);
  const p = (n, w) => String(n).padStart(w || 2, "0");
  return d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate()) + " " + p(d.getHours()) + ":" + p(d.getMinutes()) + ":" + p(d.getSeconds()) + "." + p(d.getMilliseconds(), 3);
}
async function getJSON(url) {
  const r = await fetch(url, { cache: "no-store" });
  if (!r.ok) throw new Error(url + " " + r.status);
  return r.json();
}
async function pollRuns() {
  try {
    const data = await getJSON("/api/runs?limit=300");
    $("src").textContent = data.trace;
    S.runs = data.runs;
    renderRuns();
    $("livedot").className = "dot running"; $("livetxt").textContent = "live";
    if (S.sel) {
      const row = S.runs.find((r) => r.run_id === S.sel);
      const key = row ? row.status + ":" + row.last_activity + ":" + row.lines : "";
      if (!S.detail || key !== S.lastKey || (row && row.status === "running")) { S.lastKey = key; await loadDetail(); }
    }
  } catch (e) {
    $("livedot").className = "dot error"; $("livetxt").textContent = "offline";
  }
}
function renderRuns() {
  const q = $("q").value.trim().toLowerCase();
  const out = [];
  for (const r of S.runs) {
    const hay = (r.run_id + " " + r.session_key + " " + r.status + " " + r.origin + " " + r.reason).toLowerCase();
    if (q && !hay.includes(q)) continue;
    const errs = r.tool_errors ? '<span class="badge err">' + r.tool_errors + " failed</span>" : "";
    const steer = r.steers ? '<span class="badge">' + r.steers + " steer</span>" : "";
    out.push('<div class="run' + (r.run_id === S.sel ? " sel" : "") + '" data-id="' + esc(r.run_id) + '">' +
      '<span class="dot ' + esc(r.status) + '"></span>' +
      '<span class="id">' + esc(r.run_id.slice(0, 12)) + " " + (r.status !== "finished" ? '<span class="badge">' + esc(r.status) + "</span>" : "") + "</span>" +
      '<span class="dur">' + ms(r.duration_ms) + "</span>" +
      '<span class="meta">' + esc(clock(r.started).slice(5, 19)) + " · " + esc(r.origin || "-") + " · " + esc(r.session_key) +
      " · " + r.model_calls + " model · " + r.tool_calls + " tools " + errs + steer + "</span></div>");
  }
  $("runlist").innerHTML = out.join("") || '<div class="note" style="padding:12px">No runs.</div>';
}
$("runlist").addEventListener("click", (ev) => {
  const el = ev.target.closest(".run");
  if (!el) return;
  select(el.dataset.id);
});
$("q").addEventListener("input", renderRuns);
function select(id) {
  S.sel = id; S.detail = null; S.open.clear(); S.lastKey = "";
  history.replaceState(null, "", "#run=" + id);
  renderRuns(); loadDetail();
}
async function loadDetail() {
  if (!S.sel) return;
  try { S.detail = await getJSON("/api/runs/" + encodeURIComponent(S.sel)); renderDetail(); }
  catch (e) { $("detail").innerHTML = '<div class="empty">Could not load ' + esc(S.sel) + ".</div>"; }
}
function kv(obj) {
  const keys = Object.keys(obj || {});
  if (!keys.length) return "";
  return '<div class="kv">' + keys.map((k) => {
    let v = obj[k];
    if (typeof v === "object") v = JSON.stringify(v);
    return "<b>" + esc(k) + "</b><span>" + esc(v) + "</span>";
  }).join("") + "</div>";
}
function block(label, value) {
  if (value === null || value === undefined || value === "") return "";
  if (typeof value === "object" && !Array.isArray(value)) {
    // A dict: every string field on its own (command, code, stdout, stderr).
    return Object.keys(value).map((k) => block(label + "." + k, value[k])).join("");
  }
  const text = typeof value === "string" ? value : JSON.stringify(value, null, 2);
  return '<div class="lbl">' + esc(label) + "</div><pre>" + esc(text) + "</pre>";
}
function renderDetail() {
  const d = S.detail;
  if (!d) return;
  const scrollY = $("detail").scrollTop;
  const total = Math.max(1, d.duration_ms || d.attribution.total_ms || 1);
  const a = d.attribution;
  const order = Object.keys(d.bucket_help).sort((x, y) => (a[y] || 0) - (a[x] || 0));
  const peak = Math.max(1, ...order.map((k) => a[k] || 0));
  let h = "<h2>" + esc(d.run_id) + "</h2>";
  h += '<div class="sub"><span class="dot ' + esc(d.status) + '"></span><span>' + esc(d.status) + (d.reason ? " (" + esc(d.reason) + ")" : "") + "</span>" +
    "<span>session " + esc(d.session_key) + "</span><span>origin " + esc(d.origin || "-") + "</span>" +
    "<span>started " + esc(clock(d.started)) + "</span><span>duration " + ms(d.duration_ms) + "</span>" +
    "<span>" + d.model_calls + " model calls · " + d.tool_calls + " tool calls · " + d.tokens + " tokens</span></div>";
  if (d.prompt) h += '<div class="prompt">' + esc(d.prompt) + "</div>";
  if (!d.content_traced) h += '<div class="note">No content in this run: start the host with AGENTS_TRACE_CONTENT=1 to see arguments, results and model text.</div>';
  h += '<div class="cards"><div class="card"><h3 style="margin-top:0">Where the time went</h3>';
  for (const k of order) {
    const v = a[k] || 0;
    h += '<div class="bucket" title="' + esc(d.bucket_help[k]) + '"><span>' + esc(k) + '</span><span class="bar"><i style="width:' + (v / peak * 100).toFixed(2) + '%"></i></span><span class="num">' + ms(v) + '</span><span class="num">' + (v / total * 100).toFixed(1) + "%</span></div>";
  }
  h += '</div><div class="card"><h3 style="margin-top:0">Tools</h3><table><tr><th>tool</th><th class="num">calls</th><th class="num">total</th><th class="num">max</th><th class="num">failed</th></tr>';
  for (const t of d.by_tool) h += "<tr><td>" + esc(t.tool) + '</td><td class="num">' + t.calls + '</td><td class="num">' + ms(t.ms) + '</td><td class="num">' + ms(t.max_ms) + '</td><td class="num' + (t.errors ? " st-error" : "") + '">' + t.errors + "</td></tr>";
  h += '</table><h3>Slowest</h3><table>';
  for (const s of d.slowest) h += '<tr><td><span class="link" data-jump="' + esc(s.id) + '">' + esc(s.kind + " " + s.name) + '</span></td><td class="num">+' + ms(s.start_ms) + '</td><td class="num">' + ms(s.dur_ms) + "</td></tr>";
  h += "</table></div></div>";
  h += '<div class="toolbar"><h3>Timeline</h3><label><input type="checkbox" id="minor"' + (S.showMinor ? " checked" : "") + "> all phases</label>" +
    '<label><input type="checkbox" id="lib"' + (S.showLib ? " checked" : "") + "> library spans</label>" +
    '<button id="expand">expand tools</button><button id="collapse">collapse</button></div>';
  h += '<div class="tl"><div class="axis"><span>offset</span><span>rnd</span><span>step</span><span class="ticks">';
  for (let i = 0; i <= 4; i++) h += '<span style="left:' + (i * 25) + '%">' + ms(total * i / 4) + "</span>";
  h += "</span><span>duration</span></div>";
  for (const it of d.items) {
    if (it.kind === "lib" && !S.showLib) continue;
    if (it.minor && !S.showMinor && !S.open.has(it.id)) continue;
    const dur = it.dur_ms === null ? (it.running_ms || 0) : it.dur_ms;
    const left = Math.min(100, it.start_ms / total * 100);
    const width = Math.max(0, Math.min(100 - left, dur / total * 100));
    const cls = it.dur_ms === null ? "running" : (it.status === "error" || it.status === "retry" ? it.status : it.kind);
    const label = it.kind === "tool" && it.content && it.content.args ? summary(it) : "";
    const st = it.status && it.status !== "ok" ? ' <span class="st-' + esc(it.status) + '">' + esc(it.status) + "</span>" : "";
    h += '<div class="row' + (S.open.has(it.id) ? " open" : "") + '" data-item="' + esc(it.id) + '">' +
      '<span class="off">+' + ms(it.start_ms) + '</span><span class="rnd">' + (it.round === null || it.round === undefined ? "" : it.round) + "</span>" +
      '<span class="name"><i class="kind k-' + esc(it.kind) + '"></i><span class="n" title="' + esc(it.name) + '">' + esc(it.name) + esc(label) + st + "</span></span>" +
      '<span class="track"><i class="' + esc(cls) + '" style="left:' + left.toFixed(3) + "%;width:" + width.toFixed(3) + '%"></i></span>' +
      '<span class="num">' + (it.dur_ms === null ? (it.running_ms !== null ? ms(it.running_ms) + " ..." : "no end") : (it.dur_ms ? ms(it.dur_ms) : "")) + "</span></div>";
    if (S.open.has(it.id)) {
      h += '<div class="more">' + kv(Object.assign({ kind: it.kind, start: "+" + ms(it.start_ms), duration: it.dur_ms === null ? "running" : ms(it.dur_ms) }, it.fields));
      const c = it.content || {};
      if (Object.keys(c).length) {
        h += '<div class="content">' + block("args", c.args) + block("result", c.result) + block("reasoning", c.reasoning) + block("text", c.text) + block("prompt", c.prompt) + "</div>";
      } else if (it.kind === "tool" || it.kind === "model") {
        h += '<div class="note">No content traced for this step.</div>';
      }
      h += "</div>";
    }
  }
  h += "</div>";
  $("detail").innerHTML = h;
  $("detail").scrollTop = scrollY;
}
function summary(it) {
  const a = it.content.args;
  if (typeof a !== "object" || a === null) return "";
  const v = a.command || a.cmd || a.code || a.path || a.query || a.url || "";
  if (!v || typeof v !== "string") return "";
  return "  " + v.replace(/\s+/g, " ").slice(0, 80);
}
$("detail").addEventListener("click", (ev) => {
  const jump = ev.target.closest("[data-jump]");
  if (jump) {
    S.open.add(jump.dataset.jump); renderDetail();
    const el = document.querySelector('[data-item="' + CSS.escape(jump.dataset.jump) + '"]');
    if (el) el.scrollIntoView({ block: "center" });
    return;
  }
  if (ev.target.id === "expand") { for (const it of S.detail.items) if (it.kind === "tool") S.open.add(it.id); renderDetail(); return; }
  if (ev.target.id === "collapse") { S.open.clear(); renderDetail(); return; }
  if (ev.target.closest(".more")) return;
  const row = ev.target.closest(".row");
  if (!row) return;
  const id = row.dataset.item;
  if (S.open.has(id)) S.open.delete(id); else S.open.add(id);
  renderDetail();
});
$("detail").addEventListener("change", (ev) => {
  if (ev.target.id === "minor") S.showMinor = ev.target.checked;
  if (ev.target.id === "lib") S.showLib = ev.target.checked;
  renderDetail();
});
const m = location.hash.match(/run=([\w-]+)/);
if (m) S.sel = m[1];
pollRuns();
setInterval(() => { if (!document.hidden) pollRuns(); }, 2000);
</script>
</body>
</html>
"""
