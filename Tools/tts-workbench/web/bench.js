// Benchmark: fixed texts, default settings, repeated samples, summarized.

import { $, el, fmt, fmtBytes, icon, iconButton, post, store, work } from "./common.js";

export const METRICS = [
  { key: "load", label: "Load", icon: "load", text: "Loading and compiling the model. uttr pays this once per voice, not per read. Warm runs measure it once per model and text." },
  { key: "synthesis", label: "Synth", icon: "synth", text: "Generating the whole text with the model loaded. Warm runs measure exactly what a read in uttr costs; in a cold run the first inference can include one-time setup." },
  { key: "rtfx", label: "RTFx", icon: "rtfx", text: "Real-time factor: audio length ÷ synthesis time. 10× means 10 s of speech in 1 s. Below 1× can't keep up with playback." },
  { key: "audio", label: "Audio", icon: "audio", text: "Length of the generated audio." },
  { key: "wall", label: "Wall", icon: "wall", text: "Cold: the whole CLI run, including process start, load and, for Kokoro and PocketTTS, a Parakeet check. Warm: the request round trip." },
  { key: "memory", label: "Memory", icon: "memory", text: "Highest peak across samples. Cold: the CLI process's peak, including the Parakeet check for Kokoro and PocketTTS. Warm: the helper's footprint while synthesizing with the model loaded." },
  { key: "wer", label: "WER", icon: "wer", text: "Word error rate when Parakeet transcribes the output: a rough intelligibility check (cold runs of Kokoro and PocketTTS only)." },
];

const PROCEDURE_NOTES = {
  cold: "Every model runs at its default settings, one sample at a time. Each sample is a separate CLI process, so it includes starting up and loading the model.",
  warm: "Every model runs at its default settings. The helper loads each model once per text (reported as Load), then every sample reuses it, as uttr does.",
};

let MODELS = [];
let runner = store.get("bench.runner", "cold");
let helperStatus = { ready: false };
let SUITE = { id: "", texts: [] };
const selectedModels = new Set(store.get("bench.models", ["kokoro-ane", "chatterbox-nano", "pocket", "supertonic3"]));
const selectedTexts = new Set(store.get("bench.texts", ["short", "paragraph"]));
let rows = new Map();          // "model|text" -> { model, text, samples: [], failures: 0 }
let sort = store.get("bench.sort", { key: null, dir: 1 });
let running = false, cancelRequested = false;
let viewing = null;            // a saved report being shown instead of the live run
let liveEnvironment = null;

export function initBenchmark(config) {
  MODELS = config.models.filter((m) => m.benchmark);
  SUITE = config.benchmarkSuite;
  helperStatus = config.helper || { ready: false };
  setUpRunner();
  $("bench-suite").textContent = `Suite ${SUITE.id}. Texts are fixed so results stay comparable.`;
  renderTexts();
  renderModels();
  const excluded = config.models.filter((m) => !m.benchmark);
  $("bench-excluded").textContent = excluded.length
    ? `Not benchmarked here: ${excluded.map((m) => m.name).join(", ")}. Their runner can't yet produce timings comparable with uttr's.`
    : "";
  $("bench-repeats").value = store.get("bench.repeats", 3);
  $("bench-warmup").checked = store.get("bench.warmup", true);
  $("bench-repeats").addEventListener("input", () => { store.set("bench.repeats", clampRepeats()); updateCount(); });
  $("bench-warmup").addEventListener("change", () => { store.set("bench.warmup", $("bench-warmup").checked); updateCount(); });
  const legend = $("bench-legend");
  for (const m of METRICS) legend.append(icon(m.icon), el("b", { text: m.label }), el("span", { text: m.text }));
  $("bench-legend-toggle").addEventListener("click", () => {
    legend.hidden = !legend.hidden;
    $("bench-legend-toggle").setAttribute("aria-expanded", String(!legend.hidden));
  });
  $("bench-run").addEventListener("click", run);
  $("bench-cancel").addEventListener("click", () => {
    cancelRequested = true;
    $("bench-cancel").disabled = true;
    post("/api/cancel").catch(() => {});
  });
  work.onChange((owner) => { $("bench-run").disabled = owner !== null; });
  updateCount();
  fetch("/api/environment").then((r) => r.json()).then((env) => { liveEnvironment = env; renderContext(); }).catch(() => {});
  refreshReports();
}

function setUpRunner() {
  if (!helperStatus.ready && runner === "warm") runner = "cold";
  for (const radio of document.querySelectorAll('input[name="bench-runner"]')) {
    radio.checked = radio.value === runner;
    if (radio.value === "warm") radio.disabled = !helperStatus.ready;
    radio.addEventListener("change", () => {
      runner = radio.value;
      store.set("bench.runner", runner);
      renderModels();
      updateRunnerNotes();
      updateCount();
    });
  }
  updateRunnerNotes();
}

function updateRunnerNotes() {
  $("bench-runner-note").textContent = helperStatus.ready ? "Warm runs Kokoro, Supertonic-3 and Chatterbox Nano." : helperStatus.problem || "";
  $("bench-procedure-note").textContent = PROCEDURE_NOTES[runner];
}

function runnable(model) { return runner === "cold" || model.warm; }

function clampRepeats() {
  const n = Math.round(Number($("bench-repeats").value) || 1);
  return Math.min(10, Math.max(1, n));
}

function renderTexts() {
  $("bench-texts").replaceChildren(...SUITE.texts.map((t) => {
    const box = el("input", { type: "checkbox", value: t.id });
    box.checked = selectedTexts.has(t.id);
    box.addEventListener("change", () => {
      box.checked ? selectedTexts.add(t.id) : selectedTexts.delete(t.id);
      store.set("bench.texts", [...selectedTexts]);
      updateCount();
    });
    return el("div", { class: "bench-text" },
      el("label", {}, box, t.label, el("span", { class: "muted", text: `${t.text.length} characters` })),
      el("details", {}, el("summary", { text: "Show text" }), el("p", { class: "quote", text: t.text })));
  }));
}

function renderModels() {
  $("bench-models").replaceChildren(...MODELS.map((m) => {
    const box = el("input", { type: "checkbox", value: m.id });
    box.checked = selectedModels.has(m.id);
    box.disabled = !runnable(m);
    box.addEventListener("change", () => {
      box.checked ? selectedModels.add(m.id) : selectedModels.delete(m.id);
      store.set("bench.models", [...selectedModels]);
      updateCount();
    });
    return el("label", { class: "bench-model" + (runnable(m) ? "" : " unavailable") }, box, m.name,
      m.badge ? el("span", { class: "badge", text: m.badge }) : null,
      runnable(m) ? null : el("span", { class: "muted", text: "cold only" }));
  }));
}

function plan() {
  const models = MODELS.filter((m) => selectedModels.has(m.id) && runnable(m));
  const texts = SUITE.texts.filter((t) => selectedTexts.has(t.id));
  const repeats = clampRepeats(), warmup = $("bench-warmup").checked;
  const steps = [];
  for (const model of models) {
    for (const text of texts) {
      // A warm run starts each model and text with a fresh load, measured once.
      if (warmup) steps.push({ model, text, warmup: true, fresh: true });
      for (let i = 1; i <= repeats; i++) steps.push({ model, text, repeat: i, repeats, fresh: !warmup && i === 1 });
    }
  }
  return steps;
}

function updateCount() {
  const n = plan().length;
  const label = $("bench-run").lastChild;
  if (label && label.nodeType === Node.TEXT_NODE) label.textContent = n ? `Run ${n}` : "Run";
}

// Defaults only: the benchmark compares models, not settings.
function defaultOptions(model) {
  const options = {};
  for (const option of model.options) options[option.flag] = option.default;
  return options;
}

async function run() {
  const steps = plan();
  if (!steps.length) return ($("bench-error").textContent = "Choose at least one text and one model.");
  if (running || !work.claim("benchmark")) return;
  running = true; cancelRequested = false;
  $("bench-error").textContent = "";
  $("bench-cancel").disabled = false;
  viewing = null;
  rows = new Map();
  const startedAt = new Date().toISOString();
  renderContext();
  for (const step of steps) {
    const key = `${step.model.id}|${step.text.id}`;
    if (!rows.has(key)) rows.set(key, { model: step.model, text: step.text, samples: [], loads: [], failures: 0, expected: 0 });
    if (!step.warmup) rows.get(key).expected += 1;
  }
  renderTable();
  for (const [i, step] of steps.entries()) {
    if (cancelRequested) break;
    $("bench-progress").textContent = `${i + 1} of ${steps.length}: ${step.model.name} · ${step.text.label} · `
      + (step.warmup ? "warm-up" : `sample ${step.repeat} of ${step.repeats}`);
    let result;
    const body = { model: step.model.id, text: step.text.text, options: defaultOptions(step.model), keepAudio: false };
    try {
      result = runner === "warm" ? await post("/api/warm", { ...body, fresh: step.fresh }) : await post("/api/synthesize", body);
    } catch (error) {
      result = { ok: false, error: String(error) };
    }
    if (cancelRequested) continue;
    const row = rows.get(`${step.model.id}|${step.text.id}`);
    // Warm loads happen once, often on the discarded warm-up, so keep them apart.
    if (runner === "warm" && result.ok && typeof result.timings?.load === "number") row.loads.push(result.timings.load);
    if (step.warmup) continue;
    if (result.ok) row.samples.push(sampleFrom(result));
    else { row.failures += 1; row.lastError = result.error || (result.log || "").trim().split("\n").pop(); }
    renderTable();
  }
  running = false;
  if (cancelRequested) {
    $("bench-progress").textContent = "Cancelled. Partial results aren't saved.";
  } else {
    $("bench-progress").textContent = `Finished ${steps.length} runs.`;
    await saveReport(startedAt);
  }
  $("bench-cancel").disabled = true;
  work.release("benchmark");
}

function sampleFrom(result) {
  const t = result.timings || {};
  return { load: t.load, synthesis: t.synthesis, rtfx: t.rtfx, audio: t.audio, wer: t.wer, wall: result.wall, memory: result.peakMemory };
}

// ---------- summary ----------
function values(row, key) { return row.samples.map((s) => s[key]).filter((v) => typeof v === "number"); }
function median(list) {
  if (!list.length) return null;
  const s = [...list].sort((a, b) => a - b), mid = s.length >> 1;
  return s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}
function summary(row, key) {
  const list = key === "load" && row.loads?.length ? row.loads : values(row, key);
  if (!list.length) return null;
  return { median: key === "memory" ? Math.max(...list) : median(list), min: Math.min(...list), max: Math.max(...list), n: list.length };
}
const SHOW = {
  load: fmt, synthesis: fmt, audio: fmt, wall: fmt, memory: fmtBytes,
  rtfx: (v) => v == null ? "–" : `${v.toFixed(1)}×`,
  wer: (v) => v == null ? "–" : `${(v * 100).toFixed(1)}%`,
};

const COLUMNS = [
  { key: "model", label: "Model", get: (r) => r.model.name },
  { key: "text", label: "Text", get: (r) => SUITE.texts.findIndex((t) => t.id === r.text.id), show: (r) => r.text.label },
  { key: "n", label: "Samples", num: true, get: (r) => r.samples.length, show: (r) => `${r.samples.length}/${r.expected}`,
    tip: "Successful samples out of those planned. Warm-up runs aren't counted." },
  ...METRICS.map((m) => ({ key: m.key, label: m.label, num: true, metric: m, get: (r) => summary(r, m.key)?.median })),
];

function cell(row, column) {
  if (!column.metric) return el("td", { class: column.num ? "num" : "", text: column.show ? column.show(row) : column.get(row) });
  const s = summary(row, column.key);
  const show = SHOW[column.key];
  if (!s) return el("td", { class: "num", text: "–" });
  const spread = s.n > 1 && column.key !== "memory" && s.max > s.min ? el("div", { class: "range", text: `${show(s.min)} – ${show(s.max)}` }) : null;
  return el("td", { class: "num" }, show(s.median), spread);
}

function renderTable() {
  const root = $("bench-results");
  const list = viewing ? viewing.rows : [...rows.values()];
  if (!list.length) return root.replaceChildren(el("div", { class: "empty", text: "Choose texts and models, then Run." }));
  const column = COLUMNS.find((c) => c.key === sort.key);
  if (column) {
    list.sort((a, b) => {
      const x = column.get(a), y = column.get(b);
      if (x == null && y == null) return 0;
      if (x == null) return 1;  // missing values last in either direction
      if (y == null) return -1;
      return (column.num || typeof x === "number" ? x - y : String(x).localeCompare(String(y))) * sort.dir;
    });
  }
  const head = el("tr", {}, ...COLUMNS.map((c) => {
    const active = sort.key === c.key;
    const tip = c.metric ? `${c.metric.label}: ${c.metric.text}${c.key === "memory" ? "" : " Median, with the range below."}` : (c.tip || `Sort by ${c.label.toLowerCase()}`);
    return el("th", { scope: "col", class: c.num ? "num" : "", "aria-sort": active ? (sort.dir > 0 ? "ascending" : "descending") : "none" },
      el("button", { class: "sort", "data-tip": tip,
        onclick: () => { sort = { key: c.key, dir: active ? -sort.dir : 1 }; store.set("bench.sort", sort); renderTable(); } },
        c.label, active ? (sort.dir > 0 ? " ▲" : " ▼") : ""));
  }));
  const body = list.map((row) => el("tr", { class: row.failures ? "has-failures" : "", title: row.failures ? `${row.failures} failed: ${row.lastError || "see the server log"}` : "" },
    ...COLUMNS.map((c) => cell(row, c))));
  root.replaceChildren(el("div", { class: "table-wrap" }, el("table", {}, el("thead", {}, head), el("tbody", {}, ...body))));
}

// ---------- reports ----------
async function saveReport(startedAt) {
  const report = {
    suite: { id: SUITE.id },
    procedure: { runner, repeats: clampRepeats(), warmup: $("bench-warmup").checked, settings: "defaults" },
    startedAt, finishedAt: new Date().toISOString(),
    rows: [...rows.values()].map((r) => ({
      model: { id: r.model.id, name: r.model.name }, text: { id: r.text.id, label: r.text.label },
      expected: r.expected, failures: r.failures, lastError: r.lastError, samples: r.samples, loads: r.loads,
    })),
  };
  try {
    const saved = await post("/api/reports", { report });
    if (saved.id) $("bench-progress").textContent += " Saved as a report.";
  } catch {
    $("bench-error").textContent = "Couldn't save the report.";
  }
  refreshReports();
}

async function refreshReports() {
  let list = [];
  try { list = await (await fetch("/api/reports")).json(); } catch {}
  const root = $("bench-reports");
  if (!list.length) return root.replaceChildren(el("p", { class: "muted", text: "Finished runs are saved here." }));
  root.replaceChildren(...list.map((r) => {
    const when = r.savedAt ? new Date(r.savedAt).toLocaleString() : r.id;
    const models = r.models.length > 2 ? `${r.models.slice(0, 2).join(", ")} +${r.models.length - 2}` : r.models.join(", ");
    return el("div", { class: "report" + (viewing?.id === r.id ? " current" : "") },
      el("div", {}, el("div", { text: when }),
        el("div", { class: "muted", text: `${models} · ${r.texts} text${r.texts === 1 ? "" : "s"} · ×${r.repeats ?? "?"} · ${r.runner}` })),
      el("div", { class: "actions" },
        iconButton("open", "Show this report", () => openReport(r.id)),
        el("a", { class: "icon-btn link", href: `/api/reports/${r.id}?download=1`, "data-tip": "Download as JSON", "aria-label": "Download as JSON" }, icon("download")),
        iconButton("trash", "Delete this report", () => deleteReport(r.id))));
  }));
}

async function openReport(id) {
  try {
    const report = await (await fetch(`/api/reports/${id}`)).json();
    if (!report.rows) throw new Error(report.error || "Unreadable report");
    viewing = report;
  } catch (error) {
    $("bench-error").textContent = `Couldn't open the report: ${error.message}`;
    return;
  }
  renderContext();
  renderTable();
  refreshReports();
}

async function deleteReport(id) {
  if (!confirm("Delete this report?")) return;
  try { await post("/api/reports/delete", { id }); } catch {}
  if (viewing?.id === id) { viewing = null; renderContext(); renderTable(); }
  refreshReports();
}

const ENGINE_NAMES = { "fluidaudio": "FluidAudio" };

// "MacBook Air (Mac14,2) · Apple M2 · 16 GB · macOS 27.2.1 · FluidAudio v0.18.5"
function describeEnvironment(env) {
  if (!env) return "";
  const machine = env.machineName ? `${env.machineName} (${env.machine})` : env.machine;
  const os = (env.os || "").replace(/ \(.*\)$/, "");   // the build number goes in the tooltip
  const memory = env.memoryBytes ? `${Math.round(env.memoryBytes / 2 ** 30)} GB` : null;
  // Only engines the benchmark measures; others don't affect its numbers.
  const engines = Object.entries(env.engines || {}).filter(([name]) => ENGINE_NAMES[name])
    .map(([name, version]) => `${ENGINE_NAMES[name]} ${version || "(version unknown)"}`);
  return [machine, env.chip, memory, os, ...engines].filter(Boolean).join(" · ");
}

function environmentLine(prefix, env) {
  return el("div", { class: "muted env", tabindex: "0",
    "data-tip": `${env.os || ""}. Saved with every report, so results from different Macs or versions aren't mistaken for each other.` },
    el("span", { class: "env-label", text: prefix }), describeEnvironment(env));
}

function renderContext() {
  const root = $("bench-context");
  if (viewing) {
    const when = viewing.savedAt ? new Date(viewing.savedAt).toLocaleString() : viewing.id;
    const p = viewing.procedure || {};
    root.replaceChildren(
      el("div", { class: "row spread", style: "margin-top:0" },
        el("strong", { text: `Report from ${when}` }),
        el("button", { class: "link icon-btn", onclick: () => { viewing = null; renderContext(); renderTable(); refreshReports(); } }, icon("back"), "Live results")),
      el("div", { class: "muted", text: `Suite ${viewing.suite?.id || "?"} · ${p.runner === "warm" ? "warm helper" : "cold CLI"} · ${p.repeats ?? "?"} repeats${p.warmup ? " after a warm-up" : ""} · default settings` }),
      viewing.environment ? environmentLine("Measured on ", viewing.environment) : null);
  } else {
    root.replaceChildren(liveEnvironment ? environmentLine("Measuring on ", liveEnvironment) : "");
  }
}
