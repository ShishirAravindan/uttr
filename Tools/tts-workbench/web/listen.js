// Listen: try any text on any voice and compare by ear.

import { openBlind } from "./blind.js";
import { openLeaderboard } from "./leaderboard.js";
import { $, el, fmt, fmtBytes, icon, iconButton, post, store, work } from "./common.js";

const PRESETS = {
  "Short sentence": "Honestly, I didn't expect the build to pass on the first try. Let's ship it before anything else breaks.",
  "Paragraph": "Select text in any app and press Option R to hear it. The first sentence should start quickly, and the rest should follow without gaps. Long passages are split into chunks, so synthesis stays a step ahead of playback. If you press Option R again, reading stops right away, and starting a dictation always takes priority over speech.",
  "Expressive (Nano tags)": "Well that went better than expected [chuckle], see you tomorrow. [sigh] I suppose we should fix the other bug too.",
  "Technical": "Set RETRY_COUNT to 3, open ~/Library/Application Support/uttr/config.yaml, and visit https://example.com/v2.1 at 10:45 on 12/01.",
  "Question and hedges": "Could this maybe be a race condition? I'm not sure, but it might only happen on the built-in microphone.",
  "Custom": "",
};
const STATES = { queued: ["Queued", ""], running: ["Running…", "run"], done: ["Done", "ok"], failed: ["Failed", "bad"], cancelled: ["Cancelled", "bad"] };

const ENGINES = {
  "fluidaudio": { label: "FluidAudio", detail: "Core ML models through fluidaudiocli" },
  "mlx-audio": { label: "mlx-audio", detail: "uttr's expressive presets through Python mlx-audio, run with uv. Same weights as uttr, different runtime." },
};

let MODELS = [];
let ENGINE_STATUS = {};
let maxText = 5000;
const selected = new Set(store.get("selected", ["kokoro-ane", "chatterbox-nano", "pocket", "supertonic3"]));
const optionValues = store.get("options", {});   // { modelId: { flag: value } }
const batches = [];
let running = false, cancelRequested = false, sequence = null;

export function initListen(config) {
  MODELS = config.models;
  ENGINE_STATUS = config.engines || {};
  maxText = config.maxText;
  setUpText();
  setUpPlayback();
  setUpActions();
  $("global-seed").value = store.get("globalSeed", "");
  $("global-seed").addEventListener("input", () => { store.set("globalSeed", $("global-seed").value); renderModels(); });
  $("voices-all").addEventListener("click", () => setVoices(true));
  $("voices-default").addEventListener("click", () => setVoices(false));
  work.onChange((owner) => { $("generate").disabled = owner !== null; });
  renderModels();
  refreshDownloads();
}

// ---------- downloaded voices ----------
async function refreshDownloads() {
  let data = { downloads: [] };
  try { data = await (await fetch("/api/storage")).json(); } catch {}
  const root = $("downloads");
  if (!data.downloads.length) return root.replaceChildren(el("p", { class: "muted", text: "No mlx-audio voices downloaded yet." }));
  const total = data.downloads.reduce((sum, d) => sum + d.bytes, 0);
  root.replaceChildren(
    ...data.downloads.map((d) => el("div", { class: "download" },
      el("span", { text: d.name }),
      el("span", { class: "muted", text: fmtBytes(d.bytes) }),
      iconButton("trash", `Delete ${d.name}'s download`, () => deleteDownload(d)))),
    el("div", { class: "muted download-total", "data-tip": data.cache, tabindex: "0", text: `${fmtBytes(total)} in the Hugging Face cache` }));
}
async function deleteDownload(download) {
  if (!confirm(`Delete ${download.name} (${fmtBytes(download.bytes)})? It downloads again the next time you use it.`)) return;
  const result = await post("/api/storage/delete", { model: download.model }).catch(() => ({ error: "Couldn't delete the download" }));
  if (result.error) $("error").textContent = result.error;
  refreshDownloads();
}

// ---------- text ----------
function setUpText() {
  const presetSelect = $("preset");
  for (const name of Object.keys(PRESETS)) presetSelect.append(el("option", { value: name, text: name }));
  $("text").value = store.get("text", PRESETS["Short sentence"]);
  presetSelect.value = Object.keys(PRESETS).find((k) => PRESETS[k] === $("text").value) || "Custom";
  presetSelect.addEventListener("change", () => {
    if (presetSelect.value !== "Custom") $("text").value = PRESETS[presetSelect.value];
    onText();
  });
  $("text").addEventListener("input", () => { presetSelect.value = "Custom"; onText(); });
  onText();
}
function onText() {
  const n = $("text").value.length;
  $("count").textContent = `${n} / ${maxText}`;
  $("count").style.color = n > maxText ? "var(--bad)" : "";
  store.set("text", $("text").value);
}

// ---------- playback ----------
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
function setUpPlayback() {
  const saved = store.get("playback", null);
  if (saved) { $("rate").value = saved.rate; $("pitch").checked = saved.pitch; $("volume").value = saved.volume; }
  ["rate", "volume"].forEach((id) => $(id).addEventListener("input", syncPlayback));
  $("pitch").addEventListener("change", syncPlayback);
  $("rate-reset").addEventListener("click", () => { $("rate").value = 1; syncPlayback(); });
  $("autoplay").checked = store.get("autoplay", false);
  $("autoplay").addEventListener("change", () => store.set("autoplay", $("autoplay").checked));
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
  syncPlayback();
}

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
  } else if (option.type === "prose") {
    input = el("textarea", { rows: "2", class: "prose", placeholder: option.hint || "" });
    input.value = value ?? "";
    input.addEventListener("input", () => setValue(model, option, input.value));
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
  let engine = null;
  for (const model of MODELS) {
    const status = ENGINE_STATUS[model.engine] || { ready: true };
    if (model.engine !== engine) {
      engine = model.engine;
      const info = ENGINES[engine] || { label: engine, detail: "" };
      root.append(el("div", { class: "engine-head" },
        el("span", { class: "engine-name", text: info.label }),
        el("span", { class: "muted", text: info.detail }),
        status.ready ? null : el("div", { class: "error", text: status.problem })));
    }
    const on = selected.has(model.id) && status.ready;
    const checkbox = el("input", { type: "checkbox", id: "m-" + model.id });
    checkbox.checked = on;
    checkbox.disabled = !status.ready;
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
function usable(model) { return (ENGINE_STATUS[model.engine] || { ready: true }).ready; }
function plannedJobs() { return MODELS.filter((m) => selected.has(m.id) && usable(m)).flatMap(expand); }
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
    .map((o) => o.type === "flag" ? o.label.split(" (")[0]
      : o.type === "prose" ? `${o.label.toLowerCase()} “${truncate(options[o.flag], 48)}”`
      : `${o.label.toLowerCase()} ${options[o.flag]}`)
    .join(" · ");
}

function truncate(text, n) { return text.length > n ? text.slice(0, n - 1) + "…" : text; }

// ---------- results ----------
function renderResult(job) {
  const model = MODELS.find((m) => m.id === job.model);
  const state = STATES[job.state];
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
  if (r?.ok) {
    // One rough number: enough to notice a slow model, not a measurement.
    children.push(el("div", { class: "took", tabindex: "0",
      "data-tip": "The whole run, including starting up and loading the model. Use Benchmark to compare speed." },
      `Generated in ${fmt(r.wall)}`, r.timings?.audio != null ? ` · ${fmt(r.timings.audio)} of audio` : ""));
  }
  if (r) {
    if (r.error) children.push(el("div", { class: "error", text: r.error }));
    const details = el("details", {}, el("summary", {}, icon("log"), "Command and log"),
      r.command ? el("pre", { text: r.command }) : null,
      r.log ? el("pre", { text: r.log }) : null);
    if (!r.ok) details.open = true;
    children.push(details);
  }
  if (job.state === "done" || job.state === "failed" || job.state === "cancelled") {
    children.push(el("div", { class: "actions" },
      iconButton("rerun", "Run again with the same settings", () => runJobs([{ model: job.model, options: job.options, label: job.label, text: job.text }], job.batch)),
      r?.audio ? el("a", { class: "icon-btn link", href: r.audio, download: `${job.model}-${r.run}.wav`, "data-tip": "Download the WAV", "aria-label": "Download the WAV" }, icon("download")) : null,
      iconButton("trash", "Remove this result and delete its audio", () => removeJob(job))));
  }
  job.card.replaceChildren(...children);
  updateCompare(job.batch);
}
function newBatch(text) {
  const batch = { text, time: new Date(), cards: el("div", { class: "cards" }), jobs: [] };
  batch.compare = iconButton("versus", "Blind head-to-head: rank this run by ear without seeing names", () => startBlind(batch));
  batch.compare.disabled = true;
  const head = el("div", { class: "batch-head" },
    el("span", { class: "batch-text", text: `${batch.time.toLocaleTimeString()} — “${text.slice(0, 140)}${text.length > 140 ? "…" : ""}”` }),
    el("span", { class: "batch-actions" }, batch.compare,
      iconButton("trash", "Remove this run and delete its audio", () => removeBatch(batch))));
  batch.node = el("div", { class: "batch" }, head, batch.cards);
  const results = $("results");
  if (!batches.length) results.replaceChildren();
  results.prepend(batch.node);
  batches.unshift(batch);
  return batch;
}
// Settings that change the sound identify a contender across sessions.
export function identity(modelId, options) {
  const kept = Object.keys(options).sort().filter((k) => options[k] !== null && options[k] !== "" && options[k] !== false)
    .map((k) => `${k}=${options[k]}`);
  return [modelId, ...kept].join(" ");
}
function comparable(batch) { return batch.jobs.filter((job) => job.state === "done" && job.result?.audio); }
function updateCompare(batch) {
  const ready = comparable(batch).length >= 2 && !batch.jobs.some(isBusy);
  batch.compare.disabled = !ready;
}
function startBlind(batch) {
  const jobs = comparable(batch);
  if (jobs.length < 2) return ($("error").textContent = "A head-to-head needs at least two finished results.");
  audios().forEach((a) => a.pause());
  openBlind({
    text: batch.text,
    applyPlayback,
    contenders: jobs.map((job) => {
      const model = MODELS.find((m) => m.id === job.model);
      return { audio: job.result.audio, run: job.result.run, model: job.model, modelName: model.name, label: job.label,
        describe: describe(model, job.options), options: job.options, identity: identity(job.model, job.options) };
    }),
    openLeaderboard,
  });
}
function isBusy(job) { return job.state === "queued" || job.state === "running"; }
function showEmptyIfNeeded() {
  if (!batches.length) $("results").replaceChildren(el("div", { class: "empty", text: "Pick models, then Generate." }));
}
function deleteRuns(runs) {
  runs = runs.filter(Boolean);
  if (runs.length) post("/api/delete", { runs }).catch(() => {});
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
  else updateCompare(batch);
}
async function runJobs(specs, batch) {
  if (running || !work.claim("listen")) return;
  running = true; cancelRequested = false;
  $("cancel").disabled = false; $("error").textContent = "";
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
      job.result = await post("/api/synthesize", { model: job.model, text: job.text, options: job.options });
      job.state = job.result.ok ? "done" : (cancelRequested ? "cancelled" : "failed");
    } catch (error) {
      job.result = { ok: false, error: String(error) };
      job.state = "failed";
    }
    clearInterval(ticker);
    renderResult(job);
    if (job.audio && $("autoplay").checked && !cancelRequested) await playThrough(job.audio);
  }
  running = false;
  $("cancel").disabled = true;
  work.release("listen");
  if (jobs.some((job) => MODELS.find((m) => m.id === job.model)?.engine === "mlx-audio")) refreshDownloads();
}
function playThrough(audio) {
  return new Promise((resolve) => {
    audio.addEventListener("ended", resolve, { once: true });
    audio.addEventListener("pause", resolve, { once: true });
    audio.play().catch(resolve);
  });
}
function setUpActions() {
  $("generate").addEventListener("click", () => {
    const text = $("text").value;
    if (!text.trim()) return ($("error").textContent = "Enter some text.");
    if (text.length > maxText) return ($("error").textContent = `Text is limited to ${maxText} characters.`);
    const jobs = plannedJobs();
    if (!jobs.length) return ($("error").textContent = "Select at least one model.");
    if (jobs.length > 30 && !confirm(`This runs ${jobs.length} generations one after another. Continue?`)) return;
    runJobs(jobs.map((job) => ({ ...job, text })), newBatch(text));
  });
  $("cancel").addEventListener("click", () => {
    cancelRequested = true;
    $("cancel").disabled = true;
    post("/api/cancel").catch(() => {});
  });
  $("leaderboard").addEventListener("click", () => openLeaderboard("voices"));
  $("stop").addEventListener("click", () => { sequence = null; audios().forEach((a) => a.pause()); });
  $("play-all").addEventListener("click", async () => {
    const batch = batches[0];
    if (!batch) return;
    const token = sequence = {};
    for (const job of batch.jobs) {
      if (sequence !== token) return;
      if (!job.audio) continue;
      job.audio.currentTime = 0;
      await playThrough(job.audio);
    }
  });
  $("clear").addEventListener("click", () => {
    if (running) return ($("error").textContent = "Cancel or wait for the current run before clearing.");
    if (!confirm("Clear all results and delete every saved audio file in runs/, including earlier sessions?")) return;
    post("/api/clear").catch(() => {});
    audios().forEach((a) => a.pause());
    batches.length = 0;
    showEmptyIfNeeded();
  });
}
