// DriveWare local dashboard front-end. Vanilla JS, no build step.
const $ = (s) => document.querySelector(s);
const $$ = (s) => Array.from(document.querySelectorAll(s));
const TOKEN = new URLSearchParams(location.search).get("t") || "";
const Q = TOKEN ? `?t=${encodeURIComponent(TOKEN)}` : "";

async function api(path) {
  const r = await fetch(path + Q, { cache: "no-store" });
  if (!r.ok) throw new Error(r.status + " " + r.statusText);
  return r.json();
}

function bytes(n) {
  if (!n || n < 0) return "0 B";
  const u = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return `${n.toFixed(i ? 1 : 0)} ${u[i]}`;
}

function fmt_ts(s) {
  if (!s) return "—";
  try { return new Date(s).toLocaleString(); } catch { return s; }
}

function tab(name) {
  $$(".tab").forEach((t) => t.classList.toggle("active", t.dataset.tab === name));
  $$(".panel").forEach((p) => p.classList.add("hidden"));
  $(`#tab-${name}`).classList.remove("hidden");
}

$$(".tab").forEach((t) => t.addEventListener("click", () => tab(t.dataset.tab)));

// -------- Overview --------
async function loadStatus() {
  const s = await api("/api/status");
  $("#bucket-line").textContent = s.bucket.configured ? `bucket: ${s.bucket.bucket}` : "no bucket — run setup.sh";
  const pill = $("#status-pill");
  if (s.mount.mounted) { pill.textContent = "mounted"; pill.className = "pill pill-good"; }
  else { pill.textContent = "unmounted"; pill.className = "pill pill-bad"; }
  $("#mount-status").textContent = s.mount.mounted ? "mounted" : "unmounted";
  $("#mount-point").textContent = s.mount.mount_point || "—";
  $("#ts").textContent = new Date().toLocaleTimeString();

  // Telemetry tab data
  $("#tlm-state").textContent = s.telemetry.enabled ? "ENABLED" : "disabled (default)";
  $("#tlm-id").textContent = s.telemetry.anon_id || "—";
  $("#tlm-posthog").textContent = s.telemetry.posthog_key_set ? "DW_POSTHOG_KEY is set" : "no key (set DW_POSTHOG_KEY env var)";
}

async function loadStats() {
  const s = await api("/api/stats");
  const archive = (s.counters || []).find((c) => c.event === "archive");
  $("#archive-count").textContent = archive ? archive.count : "0";
  const bytes_total = s.totals && s.totals["archive.bytes"] ? s.totals["archive.bytes"].sum : 0;
  $("#archive-bytes").textContent = `${bytes(bytes_total)} archived all-time`;
}

async function loadStorage() {
  const s = await api("/api/storage");
  $("#storage-used").textContent = bytes(s.bytes);
  $("#storage-objects").textContent = s.note ? s.note : `${s.count} objects`;
  const bk = await api("/api/status");
  $("#storage-remote").textContent = bk.bucket.remote || "—";
}

async function loadArchives() {
  const a = await api("/api/archives");
  const tbody = $("#archives-table tbody");
  if (!a.items.length) { tbody.innerHTML = `<tr><td class="muted">no archives yet</td></tr>`; return; }
  tbody.innerHTML = a.items.map((x) => `<tr><td class="mono">${escape_html(x.name)}</td></tr>`).join("");
}

async function loadNetwork() {
  const n = await api("/api/network");
  const cfg = Object.entries(n.config).map(([k, v]) => `${k}=${v}`).join("\n") || "policy=none";
  $("#net-config").textContent = cfg;
  $("#net-policy").textContent = (n.config.policy || "none");
  $("#net-check").textContent = n.check;
  $("#net-live").textContent = n.check;
  $("#net-live").style.color = n.pass ? "var(--good)" : "var(--bad)";
}

function render_audit(into, entries) {
  if (!entries.length) { into.innerHTML = '<div class="row-item"><span class="muted">no audit entries</span></div>'; return; }
  into.innerHTML = entries.map((e) => `
    <div class="row-item">
      <span class="ts">${escape_html(e.ts)}</span>
      <span class="action">${escape_html(e.action)}</span>
      <span class="subject">${escape_html(e.subject || "—")}</span>
      <span class="details">${escape_html(e.details || "")}</span>
    </div>`).join("");
}

async function loadAudit() {
  const a = await api("/api/audit?limit=200");
  render_audit($("#audit-full"), a.entries);
}

async function loadRecent() {
  const a = await api("/api/audit?limit=15");
  render_audit($("#recent-activity"), a.entries);
}

$("#verify-btn").addEventListener("click", async () => {
  $("#verify-result").textContent = "verifying…";
  const v = await api("/api/audit/verify");
  $("#verify-result").textContent = v.result + (v.ok ? " ✓" : " ✗");
  $("#verify-result").style.color = v.ok ? "var(--good)" : "var(--bad)";
});

function escape_html(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

async function refresh_all() {
  try {
    await Promise.allSettled([loadStatus(), loadStats(), loadStorage(), loadArchives(), loadNetwork(), loadAudit(), loadRecent()]);
  } catch (e) { console.error(e); }
}

refresh_all();
setInterval(refresh_all, 5000);
