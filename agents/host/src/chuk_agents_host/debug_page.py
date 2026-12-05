"""The single page ``agents-host debug`` serves. Plain HTML, CSS and JS: no
build step, no CDN, no external request of any kind.

Two tabs. **Chats** (the main view): agents on the left, each with its chats;
a chat is a transcript of what the agent did — the user message, the agent's
thinking, its text, and every tool call with the exact command or code, the
result and the time. **Runs**: the trace's per-run waterfall.

URLs: ``/chat/<session key>`` opens a chat, ``/run/<run id>`` a run.
"""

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
  --ok: #2e9e5b; --err: #d64545; --run: #2f6fdf; --sel: #eef3fd; --think: #f1f0ea; --user: #eef3fd;
  --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #141413; --panel: #1c1c1a; --line: #2e2e2b; --text: #e8e8e3; --muted: #9a9a93;
    --accent: #6d9cf0; --tool: #e59a4c; --model: #6d9cf0; --phase: #77776f; --lib: #4a4a45;
    --ok: #4cc27c; --err: #f06b6b; --run: #6d9cf0; --sel: #222a38; --think: #22221f; --user: #1f2633;
  }
}
* { box-sizing: border-box; }
html, body { margin: 0; height: 100%; }
body { background: var(--bg); color: var(--text); font: 13px/1.45 system-ui, sans-serif; }
header { display: flex; align-items: center; gap: 12px; padding: 8px 16px; border-bottom: 1px solid var(--line); background: var(--panel); height: 45px; }
header h1 { font-size: 14px; margin: 0; font-weight: 600; white-space: nowrap; }
.tabs { display: flex; gap: 4px; }
.tabs button.on { background: var(--sel); border-color: var(--accent); }
header .src { color: var(--muted); font-family: var(--mono); font-size: 12px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1; }
.live { display: inline-flex; align-items: center; gap: 6px; color: var(--muted); font-size: 12px; }
.dot { width: 8px; height: 8px; border-radius: 50%; background: var(--muted); flex: none; display: inline-block; }
.dot.running { background: var(--run); animation: pulse 1.2s ease-in-out infinite; }
.dot.finished, .dot.idle { background: var(--ok); }
.dot.unfinished, .dot.error, .dot.failed { background: var(--err); }
@keyframes pulse { 50% { opacity: .35; } }
main { display: grid; grid-template-columns: minmax(280px, 380px) 1fr; height: calc(100% - 45px); }
nav { border-right: 1px solid var(--line); overflow: auto; background: var(--panel); }
nav .filter { position: sticky; top: 0; padding: 8px; background: var(--panel); border-bottom: 1px solid var(--line); z-index: 1; }
nav input[type=search] { width: 100%; padding: 6px 8px; border: 1px solid var(--line); border-radius: 6px; background: var(--bg); color: var(--text); }
.agent { display: flex; align-items: center; gap: 8px; padding: 9px 10px; border-bottom: 1px solid var(--line); cursor: pointer; font-weight: 600; }
.agent:hover { background: var(--sel); }
.agent .when { margin-left: auto; font-weight: 400; color: var(--muted); font-size: 12px; white-space: nowrap; }
.chev { width: 12px; height: 12px; flex: none; transition: transform .15s; color: var(--muted); }
.agent.open .chev { transform: rotate(90deg); }
.chat { display: grid; grid-template-columns: 8px 1fr auto; gap: 1px 8px; align-items: center; padding: 6px 10px 6px 30px; border-bottom: 1px solid var(--line); cursor: pointer; }
.chat:hover { background: var(--sel); }
.chat.sel { background: var(--sel); box-shadow: inset 3px 0 0 var(--accent); }
.chat .t { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.chat .when { color: var(--muted); font-size: 12px; white-space: nowrap; }
.chat .s { grid-column: 2 / 4; color: var(--muted); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.run { display: grid; grid-template-columns: 14px 1fr auto; gap: 2px 8px; align-items: center; padding: 8px 10px; border-bottom: 1px solid var(--line); cursor: pointer; }
.run:hover { background: var(--sel); }
.run.sel { background: var(--sel); box-shadow: inset 3px 0 0 var(--accent); }
.run .id { font-family: var(--mono); font-size: 12px; }
.run .dur { font-family: var(--mono); font-size: 12px; text-align: right; }
.run .meta { grid-column: 2 / 4; color: var(--muted); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.badge { display: inline-flex; align-items: center; padding: 0 6px; border-radius: 9px; font-size: 11px; line-height: 18px; background: var(--bg); border: 1px solid var(--line); color: var(--muted); white-space: nowrap; }
.badge.err { color: var(--err); border-color: var(--err); }
.badge.ok { color: var(--ok); border-color: var(--ok); }
.badge.slow { color: #fff; background: var(--err); border-color: var(--err); font-weight: 600; }
.badge.run { color: var(--run); border-color: var(--run); }
#pane { overflow: auto; padding: 16px 20px 60px; }
.empty { color: var(--muted); margin-top: 40px; text-align: center; }
h2 { font-size: 15px; margin: 0 0 4px; font-weight: 600; word-break: break-all; }
h3 { font-size: 12px; margin: 20px 0 8px; color: var(--muted); font-weight: 600; }
.sub { color: var(--muted); display: flex; flex-wrap: wrap; gap: 4px 14px; align-items: center; }
.toolbar { display: flex; gap: 14px; align-items: center; margin: 12px 0 8px; flex-wrap: wrap; }
.toolbar h3 { margin: 0; }
.toolbar label { color: var(--muted); font-size: 12px; display: inline-flex; gap: 4px; align-items: center; }
button { font: inherit; padding: 3px 10px; border: 1px solid var(--line); border-radius: 6px; background: var(--panel); color: var(--text); cursor: pointer; }
.mono { font-family: var(--mono); }
.note { color: var(--muted); font-size: 12px; margin-top: 8px; }
pre { margin: 0; padding: 8px 10px; background: var(--panel); border: 1px solid var(--line); border-radius: 6px; font: 12px/1.45 var(--mono); white-space: pre-wrap; word-break: break-word; max-height: 640px; overflow: auto; }
/* transcript */
.tr { max-width: 1100px; }
.div { display: flex; align-items: center; gap: 10px; color: var(--muted); font-size: 12px; margin: 18px 0 10px; }
.div::before, .div::after { content: ""; height: 1px; background: var(--line); flex: 1; }
.div b { color: var(--text); font-weight: 600; }
.msg { margin: 8px 0; padding: 8px 12px; border-radius: 8px; border: 1px solid var(--line); background: var(--panel); }
.msg.user { background: var(--user); }
.who { display: flex; align-items: center; gap: 8px; font-size: 12px; color: var(--muted); margin-bottom: 4px; flex-wrap: wrap; }
.who b { color: var(--text); }
.body { white-space: pre-wrap; word-break: break-word; }
.think { margin: 6px 0; padding: 6px 10px; background: var(--think); border-left: 3px solid var(--phase); border-radius: 4px; color: var(--muted); white-space: pre-wrap; word-break: break-word; font-size: 12.5px; }
.think.clamp { max-height: 9.5em; overflow: hidden; position: relative; }
.lbl { color: var(--muted); font-size: 11px; margin: 8px 0 3px; font-family: var(--mono); display: flex; align-items: center; gap: 8px; }
.tool { margin: 8px 0 4px; border: 1px solid var(--line); border-left: 4px solid var(--tool); border-radius: 6px; background: var(--bg); }
.tool.slow { border-left-color: var(--err); }
.tool.error { border-left-color: var(--err); }
.tool .th { display: flex; align-items: center; gap: 8px; padding: 6px 10px; flex-wrap: wrap; }
.tool .th .name { font-family: var(--mono); font-weight: 600; }
.tool .th .ms { margin-left: auto; font-family: var(--mono); font-size: 12px; }
.tool .th .ms.slow { color: var(--err); font-weight: 700; }
.tool .tb { padding: 0 10px 8px; }
.kv { display: grid; grid-template-columns: max-content 1fr; gap: 2px 12px; font-size: 12px; }
.kv b { color: var(--muted); font-weight: 500; font-family: var(--mono); }
.kv span { font-family: var(--mono); word-break: break-all; white-space: pre-wrap; }
.slim { margin: 4px 0; color: var(--muted); font-size: 12px; cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.slim.open { white-space: pre-wrap; word-break: break-word; }
.slim b { font-family: var(--mono); font-weight: 500; }
.chip { font-family: var(--mono); font-size: 11px; color: var(--muted); }
.link { color: var(--accent); cursor: pointer; }
/* runs tab */
.cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 12px; }
.card { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 10px 12px; }
.bucket { display: grid; grid-template-columns: 110px 1fr 86px 48px; gap: 8px; align-items: center; font-size: 12px; padding: 2px 0; }
.bucket .bar { height: 8px; background: var(--bg); border-radius: 4px; overflow: hidden; }
.bucket .bar i { display: block; height: 100%; background: var(--accent); }
.num { font-family: var(--mono); text-align: right; white-space: nowrap; }
table { border-collapse: collapse; width: 100%; font-size: 12px; }
td, th { padding: 3px 6px; text-align: left; border-bottom: 1px solid var(--line); }
th { color: var(--muted); font-weight: 500; }
.tl { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; overflow: hidden; }
.row { display: grid; grid-template-columns: 78px 30px minmax(140px, 240px) 1fr 86px; gap: 8px; align-items: center; padding: 3px 10px; border-bottom: 1px solid var(--line); cursor: pointer; }
.row:hover, .row.open { background: var(--sel); }
.row .off, .row .rnd { font-family: var(--mono); font-size: 11px; color: var(--muted); }
.row .name { display: flex; align-items: center; gap: 6px; min-width: 0; }
.row .name span.n { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.kind { width: 6px; height: 14px; border-radius: 2px; flex: none; }
.k-tool { background: var(--tool); } .k-model { background: var(--model); } .k-phase { background: var(--phase); } .k-lib { background: var(--lib); }
.track { position: relative; height: 14px; }
.track i { position: absolute; top: 3px; height: 8px; min-width: 2px; border-radius: 2px; }
.track i.tool { background: var(--tool); } .track i.model { background: var(--model); } .track i.phase { background: var(--phase); } .track i.lib { background: var(--lib); }
.track i.error, .track i.retry { background: var(--err); }
.track i.running { background: repeating-linear-gradient(45deg, var(--run), var(--run) 4px, transparent 4px, transparent 8px); }
.st-error, .st-lost { color: var(--err); } .st-running { color: var(--run); }
.axis { display: grid; grid-template-columns: 78px 30px minmax(140px, 240px) 1fr 86px; gap: 8px; padding: 4px 10px; border-bottom: 1px solid var(--line); color: var(--muted); font-size: 11px; font-family: var(--mono); }
.axis .ticks { position: relative; height: 14px; }
.axis .ticks span { position: absolute; transform: translateX(-50%); white-space: nowrap; }
.axis .ticks span:first-child { transform: none; }
.axis .ticks span:last-child { transform: translateX(-100%); }
.more { padding: 10px 14px 14px 126px; border-bottom: 1px solid var(--line); background: var(--bg); cursor: auto; }
@media (max-width: 800px) {
  main { grid-template-columns: 1fr; height: auto; }
  nav { max-height: 40vh; border-right: 0; border-bottom: 1px solid var(--line); }
  #pane { padding: 12px 16px 40px; }
  .row, .axis { grid-template-columns: 64px 0 minmax(90px, 140px) 1fr 70px; }
  .more { padding-left: 14px; }
}
</style>
</head>
<body>
<header>
  <h1>Agents trace</h1>
  <div class="tabs"><button id="tab-chats" class="on">Chats</button><button id="tab-runs">Runs</button></div>
  <div class="src" id="src"></div>
  <div class="live"><span class="dot running" id="livedot"></span><span id="livetxt">live</span></div>
</header>
<main>
  <nav><div class="filter"><input type="search" id="q" placeholder="Filter"></div><div id="list"></div></nav>
  <section id="pane"><div class="empty">Select a chat.</div></section>
</main>
<script>
"use strict";
const CHEV = '<svg class="chev" viewBox="0 0 12 12" aria-hidden="true"><path d="M4 2l4 4-4 4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>';
const S = {
  tab: "chats", agents: [], openAgents: new Set(), chat: null, tr: null, trVersion: "", trLimit: 600,
  showNotes: false, showSystem: false, expanded: new Set(),
  runs: [], sel: null, detail: null, open: new Set(), showMinor: false, showLib: false, lastKey: "",
};
const $ = (id) => document.getElementById(id);
const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
function ms(v) {
  if (v === null || v === undefined || v === "") return "";
  v = Number(v);
  if (v < 1000) return v.toFixed(1) + " ms";
  if (v < 60000) return (v / 1000).toFixed(3) + " s";
  const m = Math.floor(v / 60000);
  return m + "m " + ((v % 60000) / 1000).toFixed(1) + "s";
}
const p2 = (n, w) => String(n).padStart(w || 2, "0");
function clock(sec) {
  if (!sec) return "?";
  const d = new Date(sec * 1000);
  return d.getFullYear() + "-" + p2(d.getMonth() + 1) + "-" + p2(d.getDate()) + " " + p2(d.getHours()) + ":" + p2(d.getMinutes()) + ":" + p2(d.getSeconds()) + "." + p2(d.getMilliseconds(), 3);
}
function hms(sec) { if (!sec) return ""; const d = new Date(sec * 1000); return p2(d.getHours()) + ":" + p2(d.getMinutes()) + ":" + p2(d.getSeconds()); }
function ago(sec) {
  if (!sec) return "";
  const s = Date.now() / 1000 - sec;
  if (s < 60) return "now";
  if (s < 3600) return Math.floor(s / 60) + " min ago";
  if (s < 86400) return Math.floor(s / 3600) + " h ago";
  return new Date(sec * 1000).toISOString().slice(0, 10);
}
async function getJSON(url) {
  const r = await fetch(url, { cache: "no-store" });
  if (!r.ok) throw new Error(url + " " + r.status);
  return r.json();
}
function setLive(ok) { $("livedot").className = "dot " + (ok ? "running" : "error"); $("livetxt").textContent = ok ? "live" : "offline"; }

// ---------------------------------------------------------------- routing
function route() {
  const path = decodeURIComponent(location.pathname);
  const hash = location.hash.match(/run=([\w-]+)/);
  if (path.startsWith("/run/") || hash) { S.tab = "runs"; S.sel = hash ? hash[1] : path.slice(5); }
  else if (path.startsWith("/chat/")) { S.tab = "chats"; S.chat = path.slice(6); }
}
function go(url) { history.pushState(null, "", url); }
window.addEventListener("popstate", () => { route(); S.tr = null; S.detail = null; render(); refresh(); });
$("tab-chats").onclick = () => { S.tab = "chats"; go(S.chat ? "/chat/" + encodeURIComponent(S.chat) : "/"); render(); refresh(); };
$("tab-runs").onclick = () => { S.tab = "runs"; go(S.sel ? "/run/" + S.sel : "/run/"); render(); refresh(); };
$("q").addEventListener("input", () => renderList());

function render() {
  $("tab-chats").className = S.tab === "chats" ? "on" : "";
  $("tab-runs").className = S.tab === "runs" ? "on" : "";
  $("q").placeholder = S.tab === "chats" ? "Filter: agent, chat, session key" : "Filter: run id, session, status, origin";
  renderList();
  if (S.tab === "chats") renderTranscript(); else renderDetail();
}
function renderList() { if (S.tab === "chats") renderAgents(); else renderRuns(); }

// ---------------------------------------------------------------- polling
let busy = false;
async function refresh() {
  if (busy) return;
  busy = true;
  try {
    if (S.tab === "chats") await pollChats(); else await pollRuns();
    setLive(true);
  } catch (e) { setLive(false); }
  busy = false;
}
let tick = 0;
setInterval(() => {
  if (document.hidden) return;
  tick++;
  const running = S.tab === "chats" ? (S.tr && S.tr.running) : (S.detail && S.detail.status === "running");
  if (running || tick % 3 === 0) refresh();
}, 1500);

// ---------------------------------------------------------------- chats
async function pollChats() {
  const data = await getJSON("/api/agents");
  $("src").textContent = data.store || "no executor state store";
  S.agents = data.agents;
  if (!S.openAgents.size && S.agents.length) {
    const owner = S.chat ? S.agents.find((a) => a.chats.some((c) => c.session_key === S.chat)) : S.agents[0];
    if (owner) S.openAgents.add(owner.agent_key);
  }
  renderAgents();
  if (S.chat) await loadTranscript(false);
}
function renderAgents() {
  const q = $("q").value.trim().toLowerCase();
  const out = [];
  for (const a of S.agents) {
    const chats = a.chats.filter((c) => !q || (a.name + " " + c.title + " " + c.session_key + " " + c.subtitle).toLowerCase().includes(q));
    if (q && !chats.length) continue;
    const open = S.openAgents.has(a.agent_key) || !!q;
    out.push('<div class="agent' + (open ? " open" : "") + '" data-agent="' + esc(a.agent_key) + '">' + CHEV +
      '<span class="dot ' + (a.running ? "running" : "idle") + '"></span><span>' + esc(a.name) + '</span><span class="when">' + esc(ago(a.last_activity)) + "</span></div>");
    if (!open) continue;
    for (const c of chats) {
      out.push('<div class="chat' + (c.session_key === S.chat ? " sel" : "") + '" data-chat="' + esc(c.session_key) + '">' +
        '<span class="dot ' + (c.running ? "running" : "idle") + '"></span><span class="t">' + esc(c.title) + '</span><span class="when">' + esc(ago(c.last_activity)) + "</span>" +
        '<span class="s">' + esc(c.session_key) + " · " + c.messages + " rows · " + c.runs + " runs" + (c.subtitle ? " · " + esc(c.subtitle) : "") + "</span></div>");
    }
  }
  $("list").innerHTML = out.join("") || '<div class="note" style="padding:12px">No agents in the state store.</div>';
}
$("list").addEventListener("click", (ev) => {
  const agent = ev.target.closest("[data-agent]");
  if (agent) { const k = agent.dataset.agent; if (S.openAgents.has(k)) S.openAgents.delete(k); else S.openAgents.add(k); renderAgents(); return; }
  const chat = ev.target.closest("[data-chat]");
  if (chat) { openChat(chat.dataset.chat); return; }
  const run = ev.target.closest(".run");
  if (run) selectRun(run.dataset.id);
});
function openChat(key) {
  S.tab = "chats"; S.chat = key; S.tr = null; S.trVersion = ""; S.trLimit = 600; S.expanded.clear();
  go("/chat/" + encodeURIComponent(key));
  render(); loadTranscript(true);
}
async function loadTranscript(force) {
  if (!S.chat) return;
  const key = S.chat;
  const data = await getJSON("/api/chats/" + encodeURIComponent(key) + "/transcript?limit=" + S.trLimit);
  if (key !== S.chat) return;
  if (!force && S.tr && data.version === S.trVersion && !data.running) return;
  const first = !S.tr;
  S.tr = data; S.trVersion = data.version;
  renderTranscript(first);
}
function clipText(text, id) {
  text = String(text);
  const lines = text.split("\n");
  if (S.expanded.has(id) || (lines.length <= 60 && text.length <= 8000)) return { text, cut: false };
  if (lines.length > 60) return { text: lines.slice(0, 25).join("\n") + "\n\n... " + (lines.length - 50) + " lines hidden ...\n\n" + lines.slice(-25).join("\n"), cut: true };
  return { text: text.slice(0, 3000) + "\n\n... " + (text.length - 6000) + " chars hidden ...\n\n" + text.slice(-3000), cut: true };
}
function pre(label, text, id, extra) {
  if (text === null || text === undefined || text === "") return "";
  const c = clipText(typeof text === "string" ? text : JSON.stringify(text, null, 2), id);
  return '<div class="lbl">' + esc(label) + (extra || "") + (c.cut ? ' <span class="link" data-expand="' + esc(id) + '">show all</span>' : (S.expanded.has(id) ? ' <span class="link" data-collapse="' + esc(id) + '">clip</span>' : "")) + "</div><pre>" + esc(c.text) + "</pre>";
}
function kvBlock(obj, skip) {
  const keys = Object.keys(obj || {}).filter((k) => !skip.includes(k) && obj[k] !== null && obj[k] !== undefined && obj[k] !== "");
  if (!keys.length) return "";
  return '<div class="kv" style="margin-top:6px">' + keys.map((k) => {
    let v = obj[k]; if (typeof v === "object") v = JSON.stringify(v);
    return "<b>" + esc(k) + "</b><span>" + esc(v) + "</span>";
  }).join("") + "</div>";
}
function toolCard(c, eid) {
  const id = eid + ":" + c.id;
  const r = c.result;
  const status = c.running ? '<span class="badge run">running</span>' : (r === undefined ? '<span class="badge">no result</span>' :
    (c.status === "ok" ? '<span class="badge ok">ok' + (c.exit_code !== null && c.exit_code !== undefined ? " · exit " + c.exit_code : "") + "</span>" :
     '<span class="badge err">' + esc(c.status) + (c.exit_code !== null && c.exit_code !== undefined ? " · exit " + c.exit_code : "") + "</span>"));
  const slow = c.slow ? ' <span class="badge slow">slow</span>' : "";
  const time = c.ms !== undefined && c.ms !== null ? '<span class="ms' + (c.slow ? " slow" : "") + '" title="' + (c.time_source === "trace" ? "from the run trace" : "measured by the tool (duration_s)") + '">' + ms(c.ms) + "</span>" : '<span class="ms"></span>';
  let h = '<div class="tool' + (c.slow ? " slow" : "") + (c.status && c.status !== "ok" ? " error" : "") + '" id="t-' + esc(c.id) + '"><div class="th"><span class="name">' + esc(c.name) + "</span>" + status + slow + time + "</div><div class=\"tb\">";
  if (c.command) h += pre("command", c.command, id + ":cmd");
  if (c.code) h += pre("python", c.code, id + ":code");
  if (c.args && typeof c.args === "object") h += kvBlock(c.args, ["command", "code"]);
  else if (c.args) h += pre("args", c.args, id + ":args");
  if (r !== undefined && r !== null) {
    if (typeof r === "object") {
      h += pre("stdout", r.stdout, id + ":out") + pre("stderr", r.stderr, id + ":err") + pre("error", r.error, id + ":error");
      if (r.output) h += pre("output", r.output, id + ":output");
      if (r.content && typeof r.content === "string") h += pre("content", r.content, id + ":content");
      const rest = {};
      for (const k of Object.keys(r)) if (!["stdout", "stderr", "error", "output", "content", "exit_code"].includes(k)) rest[k] = r[k];
      if (Object.keys(rest).length) h += pre("result", JSON.stringify(rest, null, 2), id + ":res");
    } else h += pre("result", r, id + ":res");
  }
  h += '<div class="chip" style="margin-top:4px">' + esc(c.id) + "</div></div></div>";
  return h;
}
function modelChip(m) {
  if (!m) return "";
  const parts = ["model " + ms(m.ms)];
  if (m.first_token_ms) parts.push("first token " + ms(m.first_token_ms));
  if (m.completion_tokens) parts.push(m.prompt_tokens + " in / " + m.completion_tokens + " out tok");
  return '<span class="chip">' + esc(parts.join(" · ")) + "</span>";
}
function renderTranscript(first) {
  if (S.tab !== "chats") return;
  const pane = $("pane");
  if (!S.chat) { pane.innerHTML = '<div class="empty">Select an agent and a chat on the left.</div>'; return; }
  const t = S.tr;
  if (!t) { pane.innerHTML = '<div class="empty">Loading ' + esc(S.chat) + " ...</div>"; return; }
  const atBottom = pane.scrollTop + pane.clientHeight >= pane.scrollHeight - 40;
  const keep = pane.scrollTop;
  let agentName = "", title = S.chat;
  for (const a of S.agents) for (const c of a.chats) if (c.session_key === S.chat) { agentName = a.name; title = c.title; }
  let h = '<div class="tr"><h2>' + esc(agentName ? agentName + " / " : "") + esc(title) + "</h2>";
  h += '<div class="sub"><span class="dot ' + (t.running ? "running" : "idle") + '"></span><span>' + (t.running ? "working now" : "idle") + '</span><span class="mono">' + esc(S.chat) + "</span><span>" + t.runs.length + " runs</span>" +
    (t.copied_rows_skipped ? "<span>" + t.copied_rows_skipped + " rows copied from the main chat hidden</span>" : "") + "</div>";
  h += '<div class="toolbar"><label><input type="checkbox" id="notes"' + (S.showNotes ? " checked" : "") + "> runtime notes (clock, memory, skills)</label>" +
    '<label><input type="checkbox" id="system"' + (S.showSystem ? " checked" : "") + "> system prompt</label>" +
    (t.has_more ? '<button id="older">load older</button>' : "") + '<button id="bottom">latest</button></div>';
  for (const e of t.entries) {
    const eid = String(e.id || e.run_id || "");
    if (e.kind === "run_start") {
      h += '<div class="div"><span><b>Run ' + esc((e.run_id || "").slice(0, 12)) + "</b> · started " + esc(hms(e.started_at)) + (e.origin ? " · " + esc(e.origin) : "") + (e.model ? " · " + esc(e.model) : "") + "</span></div>";
    } else if (e.kind === "run_end") {
      h += '<div class="div"><span><b>' + esc(e.state || "") + (e.reason && e.reason !== e.state ? " (" + esc(e.reason) + ")" : "") + "</b> · " + ms(e.total_ms) + " total · " + (e.model_calls || 0) + " model calls · model wait " + ms(e.model_wait_ms) + " · tools " + ms(e.tool_ms) + " · " + (e.tokens || 0) + " tokens</span></div>";
    } else if (e.kind === "side_run") {
      h += '<div class="msg"><div class="who"><b>Side run</b><span>' + esc(hms(e.started_at)) + "</span><span>" + esc(e.state || "") + (e.total_ms ? " · " + ms(e.total_ms) : "") + '</span><span class="link" data-open="' + esc(e.session_key) + '">open its chat</span></div><div class="body">' + esc(e.prompt) + "</div></div>";
    } else if (e.kind === "user") {
      h += '<div class="msg user"><div class="who"><b>User</b><span>' + esc(hms(e.at)) + "</span>" + (e.steered ? '<span class="badge run">steered</span>' : "") + (e.source ? '<span class="badge">' + esc(e.source) + "</span>" : "") + '</div><div class="body">' + esc(e.text) + "</div></div>";
    } else if (e.kind === "assistant") {
      h += '<div class="msg"><div class="who"><b>Agent</b><span>' + esc(hms(e.at)) + "</span>" + modelChip(e.model) + "</div>";
      if (e.reasoning) {
        const tid = eid + ":think";
        const long = e.reasoning.split("\n").length > 7 || e.reasoning.length > 900;
        h += '<div class="lbl">thinking' + (long ? ' <span class="link" data-' + (S.expanded.has(tid) ? "collapse" : "expand") + '="' + esc(tid) + '">' + (S.expanded.has(tid) ? "less" : "show all") + "</span>" : "") + '</div><div class="think' + (long && !S.expanded.has(tid) ? " clamp" : "") + '">' + esc(e.reasoning) + "</div>";
      }
      if (e.text) h += '<div class="body">' + esc(e.text) + "</div>";
      for (const c of e.tool_calls) h += toolCard(c, eid);
      h += "</div>";
    } else if (e.kind === "tool_result") {
      h += toolCard(e.call, eid);
    } else if (e.kind === "event") {
      h += '<div class="slim open"><b>sent to user</b> ' + esc(hms(e.at)) + " · " + esc(e.text || e.type || "") + "</div>";
    } else if (e.kind === "system") {
      if (S.showSystem) h += pre("system prompt", e.text, eid + ":sys");
    } else if (e.kind === "note") {
      if (S.showNotes || e.role === "context") {
        const nid = eid + ":note";
        h += '<div class="slim' + (S.expanded.has(nid) ? " open" : "") + '" data-toggle="' + esc(nid) + '"><b>' + esc(e.role) + "</b> " + esc(e.text) + "</div>";
      }
    }
  }
  h += "</div>";
  pane.innerHTML = h;
  if (first || atBottom) pane.scrollTop = pane.scrollHeight; else pane.scrollTop = keep;
}
$("pane").addEventListener("click", (ev) => {
  const ex = ev.target.closest("[data-expand]");
  if (ex) { S.expanded.add(ex.dataset.expand); rerender(); return; }
  const co = ev.target.closest("[data-collapse]");
  if (co) { S.expanded.delete(co.dataset.collapse); rerender(); return; }
  const tg = ev.target.closest("[data-toggle]");
  if (tg) { const k = tg.dataset.toggle; if (S.expanded.has(k)) S.expanded.delete(k); else S.expanded.add(k); rerender(); return; }
  const op = ev.target.closest("[data-open]");
  if (op) { openChat(op.dataset.open); return; }
  if (ev.target.id === "older") { S.trLimit += 600; loadTranscript(true); return; }
  if (ev.target.id === "bottom") { $("pane").scrollTop = $("pane").scrollHeight; return; }
  if (S.tab === "runs") runsClick(ev);
});
$("pane").addEventListener("change", (ev) => {
  if (ev.target.id === "notes") S.showNotes = ev.target.checked;
  if (ev.target.id === "system") S.showSystem = ev.target.checked;
  if (ev.target.id === "minor") S.showMinor = ev.target.checked;
  if (ev.target.id === "lib") S.showLib = ev.target.checked;
  rerender();
});
function rerender() { if (S.tab === "chats") renderTranscript(false); else renderDetail(); }

// ---------------------------------------------------------------- runs
async function pollRuns() {
  const data = await getJSON("/api/runs?limit=300");
  $("src").textContent = data.trace;
  S.runs = data.runs;
  renderRuns();
  if (S.sel) {
    const row = S.runs.find((r) => r.run_id === S.sel);
    const key = row ? row.status + ":" + row.last_activity + ":" + row.lines : "";
    if (!S.detail || key !== S.lastKey || (row && row.status === "running")) { S.lastKey = key; await loadDetail(); }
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
  $("list").innerHTML = out.join("") || '<div class="note" style="padding:12px">No runs.</div>';
}
function selectRun(id) {
  S.sel = id; S.detail = null; S.open.clear(); S.lastKey = "";
  go("/run/" + id);
  renderRuns(); loadDetail();
}
async function loadDetail() {
  if (!S.sel) return;
  try { S.detail = await getJSON("/api/runs/" + encodeURIComponent(S.sel)); renderDetail(); }
  catch (e) { $("pane").innerHTML = '<div class="empty">Could not load ' + esc(S.sel) + ".</div>"; }
}
function kv(obj) {
  const keys = Object.keys(obj || {});
  if (!keys.length) return "";
  return '<div class="kv">' + keys.map((k) => { let v = obj[k]; if (typeof v === "object") v = JSON.stringify(v); return "<b>" + esc(k) + "</b><span>" + esc(v) + "</span>"; }).join("") + "</div>";
}
function block(label, value) {
  if (value === null || value === undefined || value === "") return "";
  if (typeof value === "object" && !Array.isArray(value)) return Object.keys(value).map((k) => block(label + "." + k, value[k])).join("");
  const text = typeof value === "string" ? value : JSON.stringify(value, null, 2);
  return '<div class="lbl">' + esc(label) + "</div><pre>" + esc(text) + "</pre>";
}
function renderDetail() {
  if (S.tab !== "runs") return;
  const d = S.detail;
  if (!d) { $("pane").innerHTML = '<div class="empty">' + (S.sel ? "Loading ..." : "Select a run.") + "</div>"; return; }
  const scrollY = $("pane").scrollTop;
  const total = Math.max(1, d.duration_ms || d.attribution.total_ms || 1);
  const a = d.attribution;
  const order = Object.keys(d.bucket_help).sort((x, y) => (a[y] || 0) - (a[x] || 0));
  const peak = Math.max(1, ...order.map((k) => a[k] || 0));
  let h = '<h2 class="mono">' + esc(d.run_id) + "</h2>";
  h += '<div class="sub"><span class="dot ' + esc(d.status) + '"></span><span>' + esc(d.status) + (d.reason ? " (" + esc(d.reason) + ")" : "") + "</span>" +
    '<span>session <span class="link" data-open="' + esc(d.session_key) + '">' + esc(d.session_key) + "</span></span><span>origin " + esc(d.origin || "-") + "</span>" +
    "<span>started " + esc(clock(d.started)) + "</span><span>duration " + ms(d.duration_ms) + "</span>" +
    "<span>" + d.model_calls + " model calls · " + d.tool_calls + " tool calls · " + d.tokens + " tokens</span></div>";
  if (!d.content_traced) h += '<div class="note">No content in this run trace. The Chats tab shows its commands and results from the state store.</div>';
  h += '<div class="cards" style="margin-top:12px"><div class="card"><h3 style="margin-top:0">Where the time went</h3>';
  for (const k of order) {
    const v = a[k] || 0;
    h += '<div class="bucket" title="' + esc(d.bucket_help[k]) + '"><span>' + esc(k) + '</span><span class="bar"><i style="width:' + (v / peak * 100).toFixed(2) + '%"></i></span><span class="num">' + ms(v) + '</span><span class="num">' + (v / total * 100).toFixed(1) + "%</span></div>";
  }
  h += '</div><div class="card"><h3 style="margin-top:0">Tools</h3><table><tr><th>tool</th><th class="num">calls</th><th class="num">total</th><th class="num">max</th><th class="num">failed</th></tr>';
  for (const t of d.by_tool) h += "<tr><td>" + esc(t.tool) + '</td><td class="num">' + t.calls + '</td><td class="num">' + ms(t.ms) + '</td><td class="num">' + ms(t.max_ms) + '</td><td class="num' + (t.errors ? " st-error" : "") + '">' + t.errors + "</td></tr>";
  h += "</table><h3>Slowest</h3><table>";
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
    const st = it.status && it.status !== "ok" ? ' <span class="st-' + esc(it.status) + '">' + esc(it.status) + "</span>" : "";
    h += '<div class="row' + (S.open.has(it.id) ? " open" : "") + '" data-item="' + esc(it.id) + '">' +
      '<span class="off">+' + ms(it.start_ms) + '</span><span class="rnd">' + (it.round === null || it.round === undefined ? "" : it.round) + "</span>" +
      '<span class="name"><i class="kind k-' + esc(it.kind) + '"></i><span class="n" title="' + esc(it.name) + '">' + esc(it.name) + st + "</span></span>" +
      '<span class="track"><i class="' + esc(cls) + '" style="left:' + left.toFixed(3) + "%;width:" + width.toFixed(3) + '%"></i></span>' +
      '<span class="num">' + (it.dur_ms === null ? (it.running_ms !== null ? ms(it.running_ms) + " ..." : "no end") : (it.dur_ms ? ms(it.dur_ms) : "")) + "</span></div>";
    if (S.open.has(it.id)) {
      h += '<div class="more">' + kv(Object.assign({ kind: it.kind, start: "+" + ms(it.start_ms), duration: it.dur_ms === null ? "running" : ms(it.dur_ms) }, it.fields));
      const c = it.content || {};
      if (Object.keys(c).length) h += '<div style="margin-top:10px">' + block("args", c.args) + block("result", c.result) + block("reasoning", c.reasoning) + block("text", c.text) + block("prompt", c.prompt) + "</div>";
      h += "</div>";
    }
  }
  h += "</div>";
  $("pane").innerHTML = h;
  $("pane").scrollTop = scrollY;
}
function runsClick(ev) {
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
}

route();
render();
refresh();
</script>
</body>
</html>
"""
