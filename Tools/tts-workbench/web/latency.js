// Latency: how should uttr split text so the first sound comes fast and
// playback never waits? Real warm per-chunk timings from the helper, replayed
// through uttr's read-aloud pipeline.

import { openBlind } from "./blind.js";
import { $, el, fmt, icon, iconButton, post, store, work } from "./common.js";
import { openLeaderboard } from "./leaderboard.js";

export const LATENCY_METRICS = [
  { key: "ttfa", label: "First audio", text: "From starting synthesis to the first sound: the first chunk's synthesis time. uttr adds reading the selection on top." },
  { key: "stalls", label: "Stalls", text: "How often playback runs out of audio and waits for the next chunk." },
  { key: "longest", label: "Longest stall", text: "The longest single wait between chunks." },
  { key: "total", label: "Total stall", text: "All waits between chunks added up." },
];

let MODELS = [];
let SUITE = { texts: [] };
let STRATEGIES = [];
let helperReady = false;
const chosen = {
  models: new Set(store.get("latency.models", ["kokoro-ane"])),
  strategies: new Set(store.get("latency.strategies", ["uttr", "first-60", "whole"])),
  rates: new Set(store.get("latency.rates", [1, 1.5])),
};
let results = [];        // [{ model, strategy, runs: [{ chunks, audio }] }]
let running = false, cancelRequested = false;

// ---------- uttr's pipeline, replayed ----------
// SpeechPipeline synthesizes one chunk at a time and starts chunk k only when
// playback has reached chunk k - 2 (at most two ahead). A chunk plays when it
// is synthesized and the previous one has finished.
export function simulate(chunks, rate) {
  const synthStart = [], synthEnd = [], playStart = [], playEnd = [];
  chunks.forEach((chunk, k) => {
    const canStart = k >= 3 ? playEnd[k - 3] : 0;
    synthStart[k] = Math.max(k ? synthEnd[k - 1] : 0, canStart);
    synthEnd[k] = synthStart[k] + chunk.synthSeconds;
    playStart[k] = Math.max(synthEnd[k], k ? playEnd[k - 1] : 0);
    playEnd[k] = playStart[k] + chunk.audioSeconds / rate;
  });
  const gaps = chunks.slice(1).map((_, i) => playStart[i + 1] - playEnd[i]).filter((gap) => gap > 0.005);
  return {
    ttfa: playStart[0] ?? null,
    stalls: gaps.length,
    longest: gaps.length ? Math.max(...gaps) : 0,
    total: gaps.reduce((sum, gap) => sum + gap, 0),
    end: playEnd[playEnd.length - 1] ?? 0,
    synthStart, synthEnd, playStart, playEnd,
  };
}

function median(list) {
  if (!list.length) return null;
  const s = [...list].sort((a, b) => a - b), mid = s.length >> 1;
  return s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

export function initLatency(config) {
  MODELS = config.models.filter((m) => m.warm);
  SUITE = config.benchmarkSuite;
  STRATEGIES = config.chunking || [];
  helperReady = !!config.helper?.ready;
  $("latency-helper").textContent = helperReady ? "" : (config.helper?.problem || "The warm helper isn't available.");
  renderTexts();
  renderChoices("latency-models", MODELS.map((m) => ({ id: m.id, label: m.name })), chosen.models, "latency.models");
  renderChoices("latency-strategies", STRATEGIES.map((s) => ({ id: s.id, label: s.label, detail: s.detail })), chosen.strategies, "latency.strategies");
  renderChoices("latency-rates", [{ id: 1, label: "1×" }, { id: 1.5, label: "1.5×" }], chosen.rates, "latency.rates", () => renderResults());
  $("latency-repeats").value = store.get("latency.repeats", 3);
  $("latency-repeats").addEventListener("input", () => { store.set("latency.repeats", repeats()); updateCount(); });
  const legend = $("latency-legend");
  for (const m of LATENCY_METRICS) legend.append(el("span"), el("b", { text: m.label }), el("span", { text: m.text }));
  $("latency-legend-toggle").addEventListener("click", () => {
    legend.hidden = !legend.hidden;
    $("latency-legend-toggle").setAttribute("aria-expanded", String(!legend.hidden));
  });
  $("latency-run").addEventListener("click", run);
  $("latency-leaderboard").addEventListener("click", () => openLeaderboard("chunking"));
  $("latency-cancel").addEventListener("click", () => {
    cancelRequested = true;
    $("latency-cancel").disabled = true;
    post("/api/cancel").catch(() => {});
  });
  work.onChange((owner) => { $("latency-run").disabled = owner !== null || !helperReady; });
  $("latency-run").disabled = !helperReady;
  updateCount();
}

function repeats() { return Math.min(10, Math.max(1, Math.round(Number($("latency-repeats").value) || 1))); }

function renderTexts() {
  const saved = store.get("latency.text", { id: "paragraph", custom: "" });
  const options = [...SUITE.texts.map((t) => ({ id: t.id, label: `${t.label} (${t.text.length} characters)` })), { id: "custom", label: "Custom" }];
  const custom = el("textarea", { id: "latency-custom", rows: "4", placeholder: "Paste the kind of text you'd select and read aloud" });
  custom.value = saved.custom || "";
  custom.hidden = saved.id !== "custom";
  const save = () => {
    const id = document.querySelector('input[name="latency-text"]:checked')?.value || "paragraph";
    custom.hidden = id !== "custom";
    store.set("latency.text", { id, custom: custom.value });
  };
  custom.addEventListener("input", save);
  $("latency-texts").replaceChildren(...options.map((o) => {
    const radio = el("input", { type: "radio", name: "latency-text", value: o.id });
    radio.checked = o.id === saved.id;
    radio.addEventListener("change", save);
    return el("label", { class: "choice" }, radio, o.label);
  }), custom);
}

function currentText() {
  const id = document.querySelector('input[name="latency-text"]:checked')?.value || "paragraph";
  if (id === "custom") return { id, label: "Custom text", text: $("latency-custom").value.trim() };
  return SUITE.texts.find((t) => t.id === id);
}

function renderChoices(rootId, items, set, key, onChange) {
  $(rootId).replaceChildren(...items.map((item) => {
    const box = el("input", { type: "checkbox" });
    box.checked = set.has(item.id);
    box.addEventListener("change", () => {
      box.checked ? set.add(item.id) : set.delete(item.id);
      store.set(key, [...set]);
      updateCount();
      onChange?.();
    });
    return el("label", { class: "choice" }, box, el("span", {}, item.label, item.detail ? el("span", { class: "muted detail", text: item.detail }) : null));
  }));
}

function plan() {
  const models = MODELS.filter((m) => chosen.models.has(m.id));
  const strategies = STRATEGIES.filter((s) => chosen.strategies.has(s.id));
  return { models, strategies, count: models.length * (1 + strategies.length * repeats()) };
}

function updateCount() {
  const { count } = plan();
  const label = $("latency-run").lastChild;
  if (label && label.nodeType === Node.TEXT_NODE) label.textContent = count ? `Run ${count}` : "Run";
}

async function run() {
  const text = currentText();
  const { models, strategies, count } = plan();
  if (!text?.text) return ($("latency-error").textContent = "Enter some text.");
  if (!models.length || !strategies.length) return ($("latency-error").textContent = "Choose at least one model and one strategy.");
  if (running || !work.claim("latency")) return;
  running = true; cancelRequested = false;
  $("latency-error").textContent = "";
  $("latency-cancel").disabled = false;
  results = models.flatMap((model) => strategies.map((strategy) => ({ model, strategy, text, runs: [], failures: 0 })));
  renderResults();
  let done = 0;
  const n = repeats();
  for (const model of models) {
    if (cancelRequested) break;
    // A fresh load, then a discarded warm-up, so every measured run is warm.
    $("latency-progress").textContent = `${++done} of ${count}: ${model.name} · loading and warming up`;
    const warm = await post("/api/warm", { model: model.id, text: text.text, chunking: "uttr", keepAudio: false, fresh: true }).catch((e) => ({ ok: false, error: String(e) }));
    if (!warm.ok) { $("latency-error").textContent = `${model.name}: ${warm.error}`; continue; }
    for (let i = 1; i <= n; i++) {
      for (const strategy of strategies) {
        if (cancelRequested) break;
        $("latency-progress").textContent = `${++done} of ${count}: ${model.name} · ${strategy.label} · run ${i} of ${n}`;
        const result = await post("/api/warm", { model: model.id, text: text.text, chunking: strategy.id, keepAudio: i === n })
          .catch((e) => ({ ok: false, error: String(e) }));
        const row = results.find((r) => r.model.id === model.id && r.strategy.id === strategy.id);
        if (result.ok) row.runs.push({ chunks: result.chunks, audio: result.audio, run: result.run });
        else { row.failures += 1; row.error = result.error; }
        renderResults();
      }
    }
  }
  $("latency-progress").textContent = cancelRequested ? "Cancelled." : "Finished.";
  running = false;
  renderResults();   // enables the head-to-head buttons
  $("latency-cancel").disabled = true;
  work.release("latency");
}

// ---------- results ----------
function metricsFor(row, rate) {
  const sims = row.runs.map((r) => simulate(r.chunks, rate));
  const pick = (key) => median(sims.map((s) => s[key]));
  return { ttfa: pick("ttfa"), stalls: pick("stalls"), longest: pick("longest"), total: pick("total"),
    ttfaRange: sims.length > 1 ? [Math.min(...sims.map((s) => s.ttfa)), Math.max(...sims.map((s) => s.ttfa))] : null };
}

// The run whose first audio is the median, so the timeline shows a typical run.
function typicalRun(row, rate) {
  const ranked = [...row.runs].sort((a, b) => simulate(a.chunks, rate).ttfa - simulate(b.chunks, rate).ttfa);
  return ranked[ranked.length >> 1];
}

function renderResults() {
  const root = $("latency-results");
  if (!results.length) return root.replaceChildren(el("div", { class: "empty", text: "Choose a text, models and strategies, then Run." }));
  const picked = [1, 1.5].filter((r) => chosen.rates.has(r));
  const rates = picked.length ? picked : [1];
  const columns = 4 + rates.length * 3;   // strategy, chunks, first audio, 3 per rate, play
  const byModel = new Map();
  for (const row of results) (byModel.get(row.model.id) || byModel.set(row.model.id, []).get(row.model.id)).push(row);
  root.replaceChildren(...[...byModel.values()].map((rows) => {
    const model = rows[0].model;
    const best = Math.min(...rows.filter((r) => r.runs.length).map((r) => metricsFor(r, 1).ttfa));
    // Two header rows: speed groups over short column names.
    const short = { stalls: "Stalls", longest: "Longest", total: "Total" };
    const groups = el("tr", {},
      el("th", { colspan: "3" }), ...rates.map((rate) => el("th", { colspan: "3", class: "group", scope: "colgroup", text: `At ${rate}×` })), el("th"));
    const ttfa = LATENCY_METRICS[0];
    const head = el("tr", {},
      el("th", { scope: "col", text: "Strategy" }), el("th", { scope: "col", class: "num", text: "Chunks" }),
      el("th", { scope: "col", class: "num" }, el("span", { "data-tip": `${ttfa.label}: ${ttfa.text}`, tabindex: "0", text: ttfa.label })),
      ...rates.flatMap((rate) => LATENCY_METRICS.slice(1).map((m) => el("th", { scope: "col", class: "num" },
        el("span", { "data-tip": `${m.label} at ${rate}×: ${m.text}`, tabindex: "0", text: short[m.key] })))),
      el("th", { scope: "col", text: "" }));
    const body = rows.map((row) => {
      if (!row.runs.length) {
        return el("tr", {}, el("td", { text: row.strategy.label }),
          el("td", { colspan: String(columns - 1), class: row.failures ? "error" : "muted", text: row.failures ? row.error : "Waiting…" }));
      }
      const cells = [];
      rates.forEach((rate, ri) => {
        const m = metricsFor(row, rate);
        if (ri === 0) cells.push(el("td", { class: "num" + (m.ttfa === best ? " best" : "") }, fmt(m.ttfa),
          m.ttfaRange ? el("div", { class: "range", text: `${fmt(m.ttfaRange[0])} – ${fmt(m.ttfaRange[1])}` }) : null));
        cells.push(el("td", { class: "num" + (m.stalls ? " warn" : ""), text: String(m.stalls) }),
          el("td", { class: "num", text: m.stalls ? fmt(m.longest) : "–" }),
          el("td", { class: "num", text: m.stalls ? fmt(m.total) : "–" }));
      });
      const last = row.runs[row.runs.length - 1];
      const typical = typicalRun(row, rates[0]);
      return [
        el("tr", {},
          el("td", {}, el("div", { text: row.strategy.label }), el("div", { class: "identity", text: row.strategy.detail })),
          el("td", { class: "num", text: String(typical.chunks.length) }), ...cells,
          el("td", {}, last.audio ? playButton(last.audio, `${row.strategy.label}, stitched`) : null)),
        el("tr", { class: "timeline-row" }, el("td", { colspan: String(columns) },
          el("details", {}, el("summary", { text: "Timeline and chunks" }), timeline(typical.chunks, rates[0]), chunkList(typical.chunks)))),
      ];
    }).flat();
    const audible = rows.filter((r) => r.runs.length && r.runs[r.runs.length - 1].audio);
    const compare = iconButton("versus", "Blind head-to-head: rank these strategies by how their stitched audio sounds", () => compareStrategies(audible));
    compare.disabled = running || audible.length < 2;
    return el("section", { class: "latency-group" },
      el("div", { class: "batch-head" }, el("span", { class: "model-name", text: model.name }),
        el("span", { class: "muted", text: `“${rows[0].text.text.slice(0, 80)}${rows[0].text.text.length > 80 ? "…" : ""}”` }),
        el("span", { class: "batch-actions" }, compare)),
      el("div", { class: "table-wrap" }, el("table", { class: "latency" }, el("thead", {}, groups, head), el("tbody", {}, ...body))));
  }));
}

function compareStrategies(rows) {
  currentAudio?.pause();
  openBlind({
    kind: "chunking",
    text: rows[0].text.text,
    applyPlayback: (audio) => { audio.playbackRate = 1; },
    openLeaderboard,
    contenders: rows.map((row) => {
      const last = row.runs[row.runs.length - 1];
      return { audio: last.audio, run: last.run, model: row.model.id, modelName: row.strategy.label, label: row.model.name,
        describe: row.strategy.detail, options: { chunking: row.strategy.id }, identity: `chunking ${row.model.id} ${row.strategy.id}` };
    }),
  });
}

let currentAudio = null;
function playButton(src, label) {
  const button = iconButton("play", `Play ${label}`, () => {
    if (currentAudio && !currentAudio.paused) { currentAudio.pause(); if (currentAudio.src.endsWith(src)) return; }
    currentAudio = new Audio(src);
    currentAudio.play().catch(() => {});
  });
  return button;
}

// Two lanes on one time axis: when each chunk is synthesized, and when it plays.
// Gaps in the playback lane are stalls.
function timeline(chunks, rate) {
  const sim = simulate(chunks, rate);
  const total = Math.max(sim.end, sim.synthEnd[sim.synthEnd.length - 1] || 0) || 1;
  const width = 640, lane = 18, x = (t) => 70 + (t / total) * (width - 80);
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", `0 0 ${width} ${lane * 2 + 44}`);
  svg.setAttribute("class", "timeline");
  svg.setAttribute("role", "img");
  svg.setAttribute("aria-label", `First audio after ${fmt(sim.ttfa)}, ${sim.stalls} stalls at ${rate}×`);
  const add = (tag, attrs, text) => {
    const node = document.createElementNS(ns, tag);
    for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
    if (text) node.textContent = text;
    svg.append(node);
    return node;
  };
  add("text", { x: 0, y: 14, class: "lane-label" }, "Synthesis");
  add("text", { x: 0, y: 14 + lane + 8, class: "lane-label" }, `Playback ${rate}×`);
  chunks.forEach((_, k) => {
    add("rect", { x: x(sim.synthStart[k]), y: 2, width: Math.max(1, x(sim.synthEnd[k]) - x(sim.synthStart[k]) - 1), height: lane - 4, rx: 2, class: "synth-bar" })
      .append(Object.assign(document.createElementNS(ns, "title"), { textContent: `Chunk ${k + 1}: ${fmt(chunks[k].synthSeconds)} to synthesize` }));
    add("rect", { x: x(sim.playStart[k]), y: lane + 10, width: Math.max(1, x(sim.playEnd[k]) - x(sim.playStart[k]) - 1), height: lane - 4, rx: 2, class: "play-bar" })
      .append(Object.assign(document.createElementNS(ns, "title"), { textContent: `Chunk ${k + 1}: ${fmt(chunks[k].audioSeconds / rate)} of audio` }));
    if (k && sim.playStart[k] - sim.playEnd[k - 1] > 0.005) {
      add("rect", { x: x(sim.playEnd[k - 1]), y: lane + 10, width: Math.max(2, x(sim.playStart[k]) - x(sim.playEnd[k - 1])), height: lane - 4, class: "stall-bar" })
        .append(Object.assign(document.createElementNS(ns, "title"), { textContent: `Stall: ${fmt(sim.playStart[k] - sim.playEnd[k - 1])}` }));
    }
  });
  add("line", { x1: x(sim.ttfa), x2: x(sim.ttfa), y1: 0, y2: lane * 2 + 14, class: "ttfa-line" });
  add("text", { x: x(sim.ttfa) + 4, y: lane * 2 + 30, class: "axis" }, `first audio ${fmt(sim.ttfa)}`);
  add("text", { x: width - 4, y: lane * 2 + 30, class: "axis", "text-anchor": "end" }, fmt(total));
  return svg;
}

function chunkList(chunks) {
  return el("ol", { class: "chunk-list" }, ...chunks.map((c) => el("li", {},
    el("span", { class: "muted", text: `${c.chars} chars · ${fmt(c.synthSeconds)} → ${fmt(c.audioSeconds)} · ` }), c.text)));
}
