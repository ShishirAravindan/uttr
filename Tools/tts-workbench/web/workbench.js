const PRESETS = {
  "Short sentence": "Honestly, I didn't expect the build to pass on the first try. Let's ship it before anything else breaks.",
  "Paragraph": "Select text in any app and press Option R to hear it. The first sentence should start quickly, and the rest should follow without gaps. Long passages are split into chunks, so synthesis stays a step ahead of playback. If you press Option R again, reading stops right away, and starting a dictation always takes priority over speech.",
  "Expressive (Nano tags)": "Well that went better than expected [chuckle], see you tomorrow. [sigh] I suppose we should fix the other bug too.",
  "Technical": "Set RETRY_COUNT to 3, open ~/Library/Application Support/uttr/config.yaml, and visit https://example.com/v2.1 at 10:45 on 12/01.",
  "Question and hedges": "Could this maybe be a race condition? I'm not sure, but it might only happen on the built-in microphone.",
  "Custom": "",
};
const store = {
  get(key, fallback) { try { const v = localStorage.getItem("ttswb." + key); return v === null ? fallback : JSON.parse(v); } catch { return fallback; } },
  set(key, value) { try { localStorage.setItem("ttswb." + key, JSON.stringify(value)); } catch {} },
};
const $ = (id) => document.getElementById(id);
const el = (tag, attrs = {}, ...children) => {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === "class") node.className = v; else if (k === "text") node.textContent = v;
    else if (k.startsWith("on")) node.addEventListener(k.slice(2), v); else node.setAttribute(k, v);
  }
  for (const c of children) if (c != null) node.append(c);
  return node;
};

// Lucide-style 24×24 stroke icons.
const ICONS = {
  generate: '<path d="M2 10v4M6 6v12M10 3v18M14 8v8M18 5v14M22 10v4"/>',
  cancel: '<circle cx="12" cy="12" r="9"/><path d="M15 9l-6 6M9 9l6 6"/>',
  sequence: '<path d="M3 6h11M3 12h8M3 18h8"/><path d="M15 13l6 3.5-6 3.5z"/>',
  stop: '<rect x="6" y="6" width="12" height="12" rx="1.5"/>',
  trash: '<path d="M3 6h18M8 6V4h8v2M19 6l-1 14H6L5 6M10 11v6M14 11v6"/>',
  reset: '<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/>',
  rerun: '<path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/>',
  download: '<path d="M12 3v12M7 10l5 5 5-5M5 21h14"/>',
  voices: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 20a6.5 6.5 0 0 0-3-5.5"/>',
  voice: '<circle cx="12" cy="8" r="4"/><path d="M5 21a7 7 0 0 1 14 0"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 16v-5M12 8h.01"/>',
  log: '<path d="M4 17l6-6-6-6M12 19h8"/>',
  load: '<path d="M21 8l-9-5-9 5v8l9 5 9-5z"/><path d="M3 8l9 5 9-5M12 13v8"/>',
  synth: '<rect x="5" y="5" width="14" height="14" rx="2"/><rect x="9" y="9" width="6" height="6"/><path d="M9 2v3M15 2v3M9 19v3M15 19v3M2 9h3M2 15h3M19 9h3M19 15h3"/>',
  audio: '<path d="M2 12h3l2-6 3 12 3-9 2 6 2-3h5"/>',
  rtfx: '<path d="M12 14l4-4"/><path d="M3.3 19a10 10 0 1 1 17.4 0"/>',
  wall: '<circle cx="12" cy="14" r="8"/><path d="M12 10v4l2 2M10 2h4"/>',
  memory: '<rect x="3" y="7" width="18" height="10" rx="1.5"/><path d="M7 7V4M12 7V4M17 7V4M7 17v3M12 17v3M17 17v3"/>',
  cards: '<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
  table: '<rect x="3" y="4" width="18" height="16" rx="1.5"/><path d="M3 10h18M3 15h18M9 4v16"/>',
  pause: '<path d="M8 5v14M16 5v14"/>',
  play: '<path d="M7 4l13 8-13 8z"/>',
  wer: '<path d="M4 7V4h16v3M9 20h6M12 4v16"/>',
};
function icon(name) {
  const span = document.createElement("span");
  span.style.display = "inline-flex";
  span.setAttribute("aria-hidden", "true");
  span.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${ICONS[name]}</svg>`;
  return span;
}
function iconButton(name, label, onclick, extra = {}) {
  return el("button", { class: "link icon-btn", "data-tip": label, "aria-label": label, onclick, ...extra }, icon(name));
}
document.querySelectorAll("[data-icon]").forEach((node) => node.prepend(icon(node.dataset.icon)));

const METRICS = [
  { key: "load", label: "Load", text: "Loading and compiling the model inside this CLI run. uttr pays this once per voice, not per read." },
  { key: "synthesis", label: "Synth", text: "Generating the whole text with the model loaded. Closest to what a warm read costs in uttr." },
  { key: "audio", label: "Audio", text: "Length of the generated audio." },
  { key: "rtfx", label: "RTFx", text: "Real-time factor: audio length ÷ synthesis time. 10× means 10 s of speech in 1 s." },
  { key: "wall", label: "Wall", text: "The whole CLI run: process start, load, synthesis, and for Kokoro and PocketTTS an ASR check." },
  { key: "memory", label: "Memory", text: "Peak memory of the CLI process. For Kokoro and PocketTTS it includes the Parakeet ASR check, and Neural Engine buffers may not be fully counted." },
  { key: "wer", label: "WER", text: "Word error rate from transcribing the output with Parakeet (Kokoro and PocketTTS only)." },
];
const METRIC_ICON = { load: "load", synthesis: "synth", audio: "audio", rtfx: "rtfx", wall: "wall", memory: "memory", wer: "wer" };
const legend = $("legend");
for (const m of METRICS) legend.append(icon(METRIC_ICON[m.key]), el("b", { text: m.label }), el("span", { text: m.text }));
$("legend-toggle").addEventListener("click", () => {
  legend.hidden = !legend.hidden;
  $("legend-toggle").setAttribute("aria-expanded", String(!legend.hidden));
});

let MODELS = [];
let maxText = 5000;
const selected = new Set(store.get("selected", ["kokoro-ane", "chatterbox-nano", "pocket", "supertonic3"]));
const optionValues = store.get("options", {});   // { modelId: { flag: value } }
const batches = [];
let running = false, cancelRequested = false, sequence = null;

// ---------- text ----------
const presetSelect = $("preset");
for (const name of Object.keys(PRESETS)) presetSelect.append(el("option", { value: name, text: name }));
$("text").value = store.get("text", PRESETS["Short sentence"]);
presetSelect.value = Object.keys(PRESETS).find((k) => PRESETS[k] === $("text").value) || "Custom";
presetSelect.addEventListener("change", () => {
  if (presetSelect.value !== "Custom") $("text").value = PRESETS[presetSelect.value];
  onText();
});
function onText() {
  const n = $("text").value.length;
  $("count").textContent = `${n} / ${maxText}`;
  $("count").style.color = n > maxText ? "var(--bad)" : "";
  store.set("text", $("text").value);
}
$("text").addEventListener("input", () => { presetSelect.value = "Custom"; onText(); });

// ---------- global playback ----------
function audios() { return [...document.querySelectorAll("#results audio")]; }
function applyPlayback(audio) {
  audio.playbackRate = Number($("rate").value);
  audio.preservesPitch = $("pitch").checked;
  audio.volume = Number($("volume").value);
}
function syncPlayback() {
  $("rate-value").textContent = Number($("rate").value).toFixed(2) + "×";
  audios().forEach(applyPlayback);
  store.set("playback", { rate: $("rate").value, pitch: $("pitch").checked, volume: $("volume").value });
}
const savedPlayback = store.get("playback", null);
if (savedPlayback) { $("rate").value = savedPlayback.rate; $("pitch").checked = savedPlayback.pitch; $("volume").value = savedPlayback.volume; }
["rate", "volume"].forEach((id) => $(id).addEventListener("input", syncPlayback));
$("pitch").addEventListener("change", syncPlayback);
$("rate-reset").addEventListener("click", () => { $("rate").value = 1; syncPlayback(); });
for (const id of ["autoplay"]) {
  $(id).checked = store.get(id, false);
  $(id).addEventListener("change", () => store.set(id, $(id).checked));
}
$("global-seed").value = store.get("globalSeed", "");
$("global-seed").addEventListener("input", () => { store.set("globalSeed", $("global-seed").value); renderModels(); });

// Pause every other player when one starts, so comparisons don't overlap.
document.addEventListener("play", (event) => {
  if (!(event.target instanceof HTMLAudioElement)) return;
  applyPlayback(event.target);
  audios().forEach((a) => { if (a !== event.target) a.pause(); });
  document.querySelectorAll(".card.playing").forEach((c) => c.classList.remove("playing"));
  event.target.closest(".card")?.classList.add("playing");
}, true);
document.addEventListener("pause", (event) => {
  if (event.target instanceof HTMLAudioElement) event.target.closest(".card")?.classList.remove("playing");
}, true);

// ---------- models ----------
function seedOption(model) { return model.options.find((o) => o.flag === "--seed"); }
function valueFor(model, option) {
  const saved = optionValues[model.id]?.[option.flag];
  const value = saved === undefined ? option.default : saved;
  if (option.sweep && option.type === "choice") {
    const list = (Array.isArray(value) ? value : [value]).filter((v) => option.choices.includes(v));
    return list.length ? list : [option.default];
  }
  return value;
}
// Every value a sweep option should run with; a single-value list otherwise.
function sweepValues(option, value) {
  if (option.type === "choice") return value;
  const list = String(value ?? "").split(",").map((v) => v.trim()).filter(Boolean);
  return list.length ? list : [""];
}
function setValue(model, option, value) {
  (optionValues[model.id] ||= {})[option.flag] = value;
  store.set("options", optionValues);
  updateCount();
}
function optionInput(model, option) {
  const value = valueFor(model, option);
  let input;
  if (option.type === "choice" && option.sweep) {
    const chosen = new Set(value);
    const summary = el("summary", {});
    const boxes = option.choices.map((c) => {
      const box = el("input", { type: "checkbox", value: c });
      box.checked = chosen.has(c);
      return box;
    });
    const sync = () => {
      const list = boxes.filter((b) => b.checked).map((b) => b.value);
      summary.textContent = list.length === 1 ? list[0] : `${list.length || 1} of ${option.choices.length}`;
      setValue(model, option, list);
    };
    boxes.forEach((b) => b.addEventListener("change", sync));
    input = el("details", { class: "sweep" }, summary,
      el("div", { class: "sweep-grid" }, ...option.choices.map((c, i) => el("label", { class: "chip" }, boxes[i], c))));
    summary.textContent = value.length === 1 ? value[0] : `${value.length} of ${option.choices.length}`;
  } else if (option.type === "choice") {
    input = el("select");
    for (const c of option.choices) input.append(el("option", { value: c, text: c }));
    input.value = value;
    input.addEventListener("change", () => setValue(model, option, input.value));
  } else if (option.type === "flag") {
    input = el("input", { type: "checkbox" });
    input.checked = !!value;
    input.addEventListener("change", () => setValue(model, option, input.checked));
  } else if (option.type === "text") {
    input = el("input", { type: "text", value: value ?? "", placeholder: option.hint || "" });
    input.addEventListener("input", () => setValue(model, option, input.value));
  } else {
    input = el("input", { type: "number", min: option.min, max: option.max, step: option.step || 1,
      value: value ?? "", placeholder: option.hint || "" });
    input.addEventListener("input", () => setValue(model, option, input.value === "" ? null : input.value));
    if (option.flag === "--seed" && $("global-seed").value !== "") input.disabled = true;
  }
  return input;
}
function renderModels() {
  const root = $("models");
  root.replaceChildren();
  for (const model of MODELS) {
    const on = selected.has(model.id);
    const checkbox = el("input", { type: "checkbox", id: "m-" + model.id });
    checkbox.checked = on;
    checkbox.addEventListener("change", () => {
      checkbox.checked ? selected.add(model.id) : selected.delete(model.id);
      store.set("selected", [...selected]);
      card.classList.toggle("on", checkbox.checked);
      updateCount();
    });
    const options = el("div", { class: "options" });
    for (const option of model.options) {
      const input = optionInput(model, option);
      if (option.type === "flag") {
        options.append(el("span"), el("label", {}, input, option.label));
      } else {
        options.append(el("span", { class: "muted", text: option.label }), input);
        if (option.flag === "--seed" && $("global-seed").value !== "") {
          options.append(el("span", { class: "override hint", text: `Using global seed ${$("global-seed").value}` }));
        } else if (option.hint && option.type !== "text" && option.type !== "int" && option.type !== "float") {
          options.append(el("span", { class: "muted hint", text: option.hint }));
        }
      }
    }
    if (!model.options.length) options.append(el("span", { class: "muted", text: "No settings" }));
    const card = el("div", { class: "model" + (on ? " on" : "") },
      el("label", { class: "model-head", for: "m-" + model.id }, checkbox,
        el("div", {},
          el("span", { class: "model-name", text: model.name }),
          model.badge ? el("span", { class: "badge", text: model.badge }) : null,
          el("div", { class: "muted", text: model.note }))),
      options);
    root.append(card);
  }
  updateCount();
}
$("view-cards").addEventListener("click", () => setView("cards"));
$("view-table").addEventListener("click", () => setView("table"));
document.addEventListener("play", () => view === "table" && renderTable(), true);
document.addEventListener("pause", () => view === "table" && renderTable(), true);
$("voices-all").addEventListener("click", () => setVoices(true));
$("voices-default").addEventListener("click", () => setVoices(false));

function optionsFor(model) {
  const options = {};
  for (const option of model.options) options[option.flag] = valueFor(model, option);
  const globalSeed = $("global-seed").value;
  if (globalSeed !== "" && seedOption(model)) options["--seed"] = globalSeed;
  return options;
}
// One job per combination of the model's sweep values (voices, NeuTTS emotions).
function expand(model) {
  let combos = [{ options: optionsFor(model), label: [] }];
  for (const option of model.options.filter((o) => o.sweep)) {
    const values = sweepValues(option, combos[0].options[option.flag]);
    combos = combos.flatMap((c) => values.map((v) => ({
      options: { ...c.options, [option.flag]: v },
      label: values.length > 1 || c.label.length ? [...c.label, v || "default"] : c.label,
    })));
  }
  return combos.map((c) => ({ model: model.id, options: c.options, label: c.label.join(" · ") }));
}
function plannedJobs() { return MODELS.filter((m) => selected.has(m.id)).flatMap(expand); }
function updateCount() {
  const n = MODELS.length ? plannedJobs().length : 0;
  const label = $("generate").lastChild;
  if (label && label.nodeType === Node.TEXT_NODE) label.textContent = n > 1 ? `Generate ${n}` : "Generate";
}
function setVoices(all) {
  for (const model of MODELS.filter((m) => selected.has(m.id))) {
    for (const option of model.options.filter((o) => o.sweep && o.flag === "--voice" && o.type === "choice")) {
      (optionValues[model.id] ||= {})[option.flag] = all ? [...option.choices] : [option.default];
    }
  }
  store.set("options", optionValues);
  renderModels();
}
function describe(model, options) {
  return model.options
    .filter((o) => options[o.flag] !== null && options[o.flag] !== "" && options[o.flag] !== undefined && options[o.flag] !== false)
    .map((o) => o.type === "flag" ? o.label.split(" (")[0] : `${o.label.toLowerCase()} ${options[o.flag]}`)
    .join(" · ");
}

// ---------- runs ----------
function fmtBytes(bytes) { return bytes >= 1e9 ? `${(bytes / 1e9).toFixed(2)} GB` : `${Math.round(bytes / 1e6)} MB`; }
function fmt(seconds) { return seconds == null ? "–" : seconds < 1 ? `${Math.round(seconds * 1000)} ms` : `${seconds.toFixed(2)} s`; }
function renderResult(job) {
  const card = job.card;
  const model = MODELS.find((m) => m.id === job.model);
  const state = { queued: ["Queued", ""], running: ["Running…", "run"], done: ["Done", "ok"], failed: ["Failed", "bad"], cancelled: ["Cancelled", "bad"] }[job.state];
  const children = [
    el("div", { class: "card-head" },
      el("span", { class: "model-name" }, model.name, job.label ? el("span", { class: "job-label", text: " · " + job.label }) : null),
      el("span", { class: "state " + state[1], text: job.state === "running" ? `Running… ${Math.round((Date.now() - job.started) / 1000)} s` : state[0] })),
    el("div", { class: "opts", text: describe(model, job.options) || "defaults" }),
  ];
  const r = job.result;
  if (r?.audio) {
    const audio = el("audio", { controls: "", preload: "auto", src: r.audio });
    applyPlayback(audio);
    job.audio = audio;
    children.push(audio);
  }
  if (r) {
    const t = r.timings || {};
    const values = { load: fmt(t.load), synthesis: fmt(t.synthesis), audio: fmt(t.audio),
      rtfx: t.rtfx != null ? t.rtfx.toFixed(1) + "×" : "–", wall: fmt(r.wall), memory: r.peakMemory ? fmtBytes(r.peakMemory) : null,
      wer: t.wer != null ? (t.wer * 100).toFixed(1) + "%" : null };
    children.push(el("div", { class: "stats" }, ...METRICS.filter((m) => values[m.key] != null).map((m) =>
      el("span", { class: "stat", tabindex: "0", "data-tip": `${m.label}: ${m.text}`, "aria-label": `${m.label} ${values[m.key]}` },
        icon(METRIC_ICON[m.key]), el("b", { text: values[m.key] })))));
    if (r.ok && t.load == null) children.push(el("div", { class: "muted", text: "This backend doesn't report load and synthesis timings." }));
    if (r.error) children.push(el("div", { class: "error", text: r.error }));
    const details = el("details", {}, el("summary", {}, icon("log"), "Command and log"),
      r.command ? el("pre", { text: "fluidaudiocli " + r.command }) : null,
      r.log ? el("pre", { text: r.log }) : null,
      r.metrics ? el("pre", { text: JSON.stringify(r.metrics, null, 2) }) : null);
    if (!r.ok) details.open = true;
    children.push(details);
  }
  if (job.state === "done" || job.state === "failed" || job.state === "cancelled") {
    children.push(el("div", { class: "actions" },
      iconButton("rerun", "Run again with the same settings", () => runJobs([{ model: job.model, options: job.options, label: job.label, text: job.text }], job.batch)),
      r?.audio ? el("a", { class: "icon-btn link", href: r.audio, download: `${job.model}-${r.run}.wav`, "data-tip": "Download the WAV", "aria-label": "Download the WAV" }, icon("download")) : null,
      iconButton("trash", "Remove this result and delete its audio", () => removeJob(job))));
  }
  card.replaceChildren(...children);
  if (view === "table") renderTable();
}
function newBatch(text) {
  const batch = { text, time: new Date(), cards: el("div", { class: "cards" }), jobs: [] };
  const head = el("div", { class: "batch-head" },
    el("span", { class: "batch-text", text: `${batch.time.toLocaleTimeString()} — “${text.slice(0, 140)}${text.length > 140 ? "…" : ""}”` }),
    iconButton("trash", "Remove this run and delete its audio", () => removeBatch(batch)));
  batch.node = el("div", { class: "batch" }, head, batch.cards);
  const results = $("results");
  if (!batches.length) results.replaceChildren();
  results.prepend(batch.node);
  batches.unshift(batch);
  return batch;
}
function isBusy(job) { return job.state === "queued" || job.state === "running"; }
function showEmptyIfNeeded() {
  if (!batches.length) $("results").replaceChildren(el("div", { class: "empty", text: "Pick models, then Generate." }));
  if (view === "table") renderTable();
}

// ---------- table view ----------
let view = store.get("view", "cards");
let sort = store.get("sort", { key: null, dir: 1 });
const COLUMNS = [
  { key: "play", label: "", sortable: false },
  { key: "model", label: "Model", get: (j) => MODELS.find((m) => m.id === j.model)?.name },
  { key: "voice", label: "Voice", get: (j) => j.label || describe(MODELS.find((m) => m.id === j.model), j.options) },
  { key: "run", label: "Run", get: (j) => j.batch.time.getTime(), show: (j) => j.batch.time.toLocaleTimeString() },
  { key: "load", label: "Load", num: true, get: (j) => j.result?.timings?.load, show: (j) => fmt(j.result?.timings?.load) },
  { key: "synthesis", label: "Synth", num: true, get: (j) => j.result?.timings?.synthesis, show: (j) => fmt(j.result?.timings?.synthesis) },
  { key: "audio", label: "Audio", num: true, get: (j) => j.result?.timings?.audio, show: (j) => fmt(j.result?.timings?.audio) },
  { key: "rtfx", label: "RTFx", num: true, get: (j) => j.result?.timings?.rtfx, show: (j) => j.result?.timings?.rtfx != null ? j.result.timings.rtfx.toFixed(1) + "×" : "–" },
  { key: "wall", label: "Wall", num: true, get: (j) => j.result?.wall, show: (j) => fmt(j.result?.wall) },
  { key: "memory", label: "Memory", num: true, get: (j) => j.result?.peakMemory, show: (j) => j.result?.peakMemory ? fmtBytes(j.result.peakMemory) : "–" },
  { key: "wer", label: "WER", num: true, get: (j) => j.result?.timings?.wer, show: (j) => j.result?.timings?.wer != null ? (j.result.timings.wer * 100).toFixed(1) + "%" : "–" },
  { key: "state", label: "State", get: (j) => j.state },
];
function renderTable() {
  const root = $("table-view");
  const jobs = batches.flatMap((b) => b.jobs);
  if (!jobs.length) return root.replaceChildren(el("div", { class: "empty", text: "Pick models, then Generate." }));
  const column = COLUMNS.find((c) => c.key === sort.key);
  if (column) {
    jobs.sort((a, b) => {
      const x = column.get(a), y = column.get(b);
      if (x == null && y == null) return 0;
      if (x == null) return 1;  // missing values last in either direction
      if (y == null) return -1;
      return (column.num ? x - y : String(x).localeCompare(String(y))) * sort.dir;
    });
  }
  const head = el("tr", {}, ...COLUMNS.map((c) => {
    const th = el("th", { scope: "col", class: c.num ? "num" : "" });
    if (c.sortable === false) return th;
    const active = sort.key === c.key;
    th.setAttribute("aria-sort", active ? (sort.dir > 0 ? "ascending" : "descending") : "none");
    const metric = METRICS.find((m) => m.key === c.key);
    th.append(el("button", { class: "sort", "data-tip": metric ? `${metric.label}: ${metric.text}` : `Sort by ${c.label.toLowerCase()}`,
      onclick: () => { sort = { key: c.key, dir: active ? -sort.dir : 1 }; store.set("sort", sort); renderTable(); } },
      c.label, active ? (sort.dir > 0 ? " ▲" : " ▼") : ""));
    return th;
  }));
  const rows = jobs.map((job) => el("tr", { class: job.audio && !job.audio.paused ? "playing" : "" }, ...COLUMNS.map((c) => {
    if (c.key === "play") {
      if (!job.audio) return el("td");
      const playing = !job.audio.paused;
      return el("td", {}, iconButton(playing ? "pause" : "play", playing ? "Pause" : "Play", () => {
        job.audio.paused ? job.audio.play() : job.audio.pause();
      }));
    }
    const text = c.show ? c.show(job) : (c.get(job) ?? "–");
    return el("td", { class: (c.num ? "num " : "") + (c.key === "state" ? "state " + ({ done: "ok", failed: "bad", cancelled: "bad", running: "run" }[job.state] || "") : ""), text });
  })));
  root.replaceChildren(el("div", { class: "table-wrap" }, el("table", {}, el("thead", {}, head), el("tbody", {}, ...rows))));
}
function setView(next) {
  view = next;
  store.set("view", view);
  $("results").hidden = view !== "cards";
  $("table-view").hidden = view !== "table";
  $("view-cards").setAttribute("aria-pressed", String(view === "cards"));
  $("view-table").setAttribute("aria-pressed", String(view === "table"));
  if (view === "table") renderTable();
}
function deleteRuns(runs) {
  runs = runs.filter(Boolean);
  if (!runs.length) return;
  fetch("/api/delete", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ runs }) }).catch(() => {});
}
function removeBatch(batch) {
  if (batch.jobs.some(isBusy)) return ($("error").textContent = "Cancel or wait for this run to finish before removing it.");
  deleteRuns(batch.jobs.map((job) => job.result?.run));
  batch.jobs.forEach((job) => job.audio?.pause());
  batch.node.remove();
  batches.splice(batches.indexOf(batch), 1);
  showEmptyIfNeeded();
}
function removeJob(job) {
  const batch = job.batch;
  job.audio?.pause();
  job.card.remove();
  deleteRuns([job.result?.run]);
  batch.jobs.splice(batch.jobs.indexOf(job), 1);
  if (!batch.jobs.length) removeBatch(batch);
  else if (view === "table") renderTable();
}
async function runJobs(specs, batch) {
  if (running) return;
  running = true; cancelRequested = false;
  $("generate").disabled = true; $("cancel").disabled = false; $("error").textContent = "";
  const jobs = specs.map((spec) => {
    const job = { ...spec, batch, state: "queued", card: el("div", { class: "card" }) };
    batch.cards.append(job.card);
    batch.jobs.push(job);
    renderResult(job);
    return job;
  });
  for (const job of jobs) {
    if (cancelRequested) { job.state = "cancelled"; renderResult(job); continue; }
    job.state = "running"; job.started = Date.now(); renderResult(job);
    const ticker = setInterval(() => job.state === "running" && renderResult(job), 1000);
    try {
      const response = await fetch("/api/synthesize", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ model: job.model, text: job.text, options: job.options }) });
      job.result = await response.json();
      job.state = job.result.ok ? "done" : (cancelRequested ? "cancelled" : "failed");
    } catch (error) {
      job.result = { ok: false, error: String(error) };
      job.state = "failed";
    }
    clearInterval(ticker);
    renderResult(job);
    if (job.audio && $("autoplay").checked && !cancelRequested) {
      await new Promise((resolve) => { job.audio.addEventListener("ended", resolve, { once: true }); job.audio.addEventListener("pause", resolve, { once: true }); job.audio.play().catch(resolve); });
    }
  }
  running = false;
  $("generate").disabled = false; $("cancel").disabled = true;
}
$("generate").addEventListener("click", () => {
  const text = $("text").value;
  if (!text.trim()) return ($("error").textContent = "Enter some text.");
  if (text.length > maxText) return ($("error").textContent = `Text is limited to ${maxText} characters.`);
  const jobs = plannedJobs();
  if (!jobs.length) return ($("error").textContent = "Select at least one model.");
  if (jobs.length > 30 && !confirm(`This runs ${jobs.length} generations one after another. Continue?`)) return;
  runJobs(jobs.map((job) => ({ ...job, text })), newBatch(text));
});
$("cancel").addEventListener("click", async () => {
  cancelRequested = true;
  $("cancel").disabled = true;
  try { await fetch("/api/cancel", { method: "POST", body: "{}" }); } catch {}
});
$("stop").addEventListener("click", () => { sequence = null; audios().forEach((a) => a.pause()); });
$("play-all").addEventListener("click", async () => {
  const batch = batches[0];
  if (!batch) return;
  const token = sequence = {};
  for (const job of batch.jobs) {
    if (sequence !== token) return;
    if (!job.audio) continue;
    job.audio.currentTime = 0;
    await new Promise((resolve) => {
      job.audio.addEventListener("ended", resolve, { once: true });
      job.audio.addEventListener("pause", resolve, { once: true });
      job.audio.play().catch(resolve);
    });
  }
});
$("clear").addEventListener("click", () => {
  if (running) return ($("error").textContent = "Cancel or wait for the current run before clearing.");
  if (!confirm("Clear all results and delete every saved audio file in runs/, including earlier sessions?")) return;
  fetch("/api/clear", { method: "POST", body: "{}" }).catch(() => {});
  audios().forEach((a) => a.pause());
  batches.length = 0;
  showEmptyIfNeeded();
});

// ---------- boot ----------
fetch("/api/config").then((r) => r.json()).then((config) => {
  MODELS = config.models;
  maxText = config.maxText;
  const status = $("cli-status");
  status.textContent = config.status.ready ? `fluidaudiocli: ${config.status.cli}` : `fluidaudiocli not found at ${config.status.cli} — run setup.sh`;
  status.classList.toggle("bad", !config.status.ready);
  renderModels(); onText(); syncPlayback(); setView(view);
}).catch(() => { $("cli-status").textContent = "Server not reachable"; $("cli-status").classList.add("bad"); });
