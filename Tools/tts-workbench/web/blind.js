// Blind head-to-head: rank a run's results by ear, one pair at a time,
// with every contender hidden behind a made-up stage name.

import { el, icon, post, store } from "./common.js";

// ---------- stage names ----------
const PREFIXES = ["MC", "DJ", "Lil'", "Big", "Young", "Sir", "Lady", "Doctor", "Captain", "Grand", "Baby", "King", "Queen", "Uncle"];
const ADJECTIVES = ["Velvet", "Raspy", "Breathy", "Staccato", "Falsetto", "Lo-Fi", "Analog", "Crispy", "Gravelly", "Honeyed",
  "Whispery", "Booming", "Nasal", "Silky", "Glitchy", "Fuzzy", "Mellow", "Plosive", "Reverby", "Muffled", "Crackly",
  "Squeaky", "Throaty", "Hushed", "Sibilant", "Bassy", "Tinny", "Phasey", "Overdubbed", "Mono", "Stereo", "Detuned"];
const NOUNS = ["Larynx", "Vocoder", "Kazoo", "Theremin", "Megaphone", "Woofer", "Tweeter", "Phoneme", "Syllable", "Diphthong",
  "Glottis", "Formant", "Yodel", "Beatbox", "Echo", "Cassette", "Autotune", "Waveform", "Decibel", "Hiccup", "Murmur",
  "Gargle", "Chorus", "Subwoofer", "Pop Filter", "Vinyl", "Feedback", "Mixtape", "Soundcheck", "Lisp", "Hum", "Reverb"];
const SUFFIXES = ["the Third", "Supreme", "XL", "9000", "Unplugged", "(Remix)", "Jr.", "Deluxe", "Live", "B-Side", "Prime"];
const pick = (list) => list[Math.floor(Math.random() * list.length)];

export function stageNames(count) {
  const names = new Set();
  while (names.size < count) {
    const roll = Math.random();
    names.add(roll < 0.5 ? `${pick(PREFIXES)} ${pick(ADJECTIVES)} ${pick(NOUNS)}`
      : roll < 0.8 ? `${pick(ADJECTIVES)} ${pick(NOUNS)} ${pick(SUFFIXES)}`
      : `${pick(PREFIXES)} ${pick(NOUNS)}`);
  }
  return [...names];
}

function avatar(name, hue) {
  const initials = name.replace(/[^A-Za-z ]/g, "").split(" ").filter(Boolean).map((w) => w[0]).join("").slice(0, 2);
  return el("span", { class: "avatar", style: `--hue:${hue}`, "aria-hidden": "true", text: initials });
}

// ---------- pairwise sort ----------
// Bottom-up merge sort driven by answers: every comparison is a head-to-head,
// and n results take at most about n·log2(n) of them. The state is plain data,
// so undo just restores the previous snapshot.
function initialState(count) {
  const order = [...Array(count).keys()].sort(() => Math.random() - 0.5);
  return advance({ queue: order.map((i) => [i]), next: [], merging: null, flip: false, done: false });
}

function advance(state) {
  while (!state.merging && !state.done) {
    if (state.queue.length >= 2) {
      state.merging = { left: state.queue.shift(), right: state.queue.shift(), out: [] };
    } else {
      if (state.queue.length === 1) state.next.push(state.queue.shift());
      if (state.next.length <= 1) { state.done = true; state.ranking = state.next[0] || []; break; }
      state.queue = state.next;
      state.next = [];
    }
  }
  state.flip = Math.random() < 0.5;   // which side each contender appears on, against position bias
  return state;
}

function answer(state, choice) {      // choice: "left" | "right" | "tie", in merge terms
  const m = state.merging;
  m.out.push(choice === "right" ? m.right.shift() : m.left.shift());
  if (!m.left.length || !m.right.length) {
    state.next.push([...m.out, ...m.left, ...m.right]);
    state.merging = null;
  }
  return advance(state);
}

function worstCaseMatches(count) {
  let runs = Array(count).fill(1), total = 0;
  while (runs.length > 1) {
    const next = [];
    for (let i = 0; i + 1 < runs.length; i += 2) { total += runs[i] + runs[i + 1] - 1; next.push(runs[i] + runs[i + 1]); }
    if (runs.length % 2) next.push(runs[runs.length - 1]);
    runs = next;
  }
  return total;
}

// ---------- dialog ----------
// kind: "voices" (Listen runs) or "chunking" (Latency strategies); each kind
// has its own leaderboard.
export function openBlind({ contenders, text, applyPlayback, openLeaderboard, kind = "voices" }) {
  const names = stageNames(contenders.length);
  const hues = names.map((_, i) => Math.round((360 / contenders.length) * i + Math.random() * 20));
  const players = contenders.map((c) => { const a = new Audio(c.audio); a.preload = "auto"; return a; });
  const maxMatches = worstCaseMatches(contenders.length);
  let state = initialState(contenders.length);
  const history = [];
  const matches = [];
  let autoplay = store.get("blind.autoplay", true);
  let saved = false;
  let playToken = null;

  const dialog = el("dialog", { class: "blind", "aria-labelledby": "blind-title" });
  document.body.append(dialog);
  dialog.addEventListener("close", () => { stopAll(); dialog.remove(); });
  dialog.addEventListener("cancel", (event) => {
    if (!state.done && matches.length && !confirm("Leave this head-to-head? Your picks so far won't be saved.")) event.preventDefault();
  });

  function stopAudio() { players.forEach((p) => { p.pause(); p.currentTime = 0; }); }
  function stopAll() { playToken = null; stopAudio(); }
  function play(index) {
    return new Promise((resolve) => {
      stopAudio();
      const audio = players[index];
      applyPlayback(audio);
      audio.addEventListener("ended", resolve, { once: true });
      audio.addEventListener("pause", resolve, { once: true });
      audio.play().catch(resolve);
      render();
    });
  }
  async function playBoth() {
    const [l, r] = sides();
    const token = playToken = {};
    await play(l);
    if (playToken === token) await play(r);
    if (playToken === token) playToken = null;
    render();
  }
  function sides() {
    const a = state.merging.left[0], b = state.merging.right[0];
    return state.flip ? [b, a] : [a, b];
  }
  function choose(side) {             // side: "left" | "right" | "tie", as shown on screen
    if (state.done) return;
    const [l, r] = sides();
    const shownWinner = side === "tie" ? null : side === "left" ? l : r;
    const mergeChoice = side === "tie" ? "tie" : (shownWinner === state.merging.left[0] ? "left" : "right");
    history.push(JSON.parse(JSON.stringify(state)));
    matches.push({ left: l, right: r, winner: shownWinner });
    stopAll();
    state = answer(state, mergeChoice);
    if (state.done) finish(); else { render(); if (autoplay) playBoth(); }
  }
  function undo() {
    if (!history.length || saved) return;
    stopAll();
    state = history.pop();
    matches.pop();
    render();
  }

  async function finish() {
    render();
    const session = {
      kind,
      text,
      contenders: contenders.map((c, i) => ({ alias: names[i], identity: c.identity, model: c.model, modelName: c.modelName,
        label: c.label, describe: c.describe, options: c.options, run: c.run })),
      matches: matches.map((m) => ({ left: m.left, right: m.right, winner: m.winner })),
      ranking: state.ranking,
    };
    try {
      const result = await post("/api/listening", { session });
      saved = !!result.id;
    } catch { saved = false; }
    render();
  }

  function contenderCard(index, side, key, pickKey) {
    const playing = !players[index].paused;
    return el("div", { class: "contender" + (playing ? " playing" : "") },
      avatar(names[index], hues[index]),
      el("div", { class: "alias", text: names[index] }),
      el("button", { class: "icon-btn big-play", "aria-label": `${playing ? "Stop" : "Play"} ${names[index]} (${key})`,
        onclick: () => { if (playing) { stopAll(); render(); } else { playToken = null; play(index).then(render); } } },
        icon(playing ? "stop" : "play"), playing ? "Stop" : "Play", el("kbd", { text: key })),
      el("button", { class: "primary pick", "aria-label": `${names[index]} wins (${pickKey})`, onclick: () => choose(side) },
        "This one", el("kbd", { text: pickKey })));
  }

  function render() {
    if (state.done) return renderReveal();
    const [l, r] = sides();
    dialog.replaceChildren(
      el("div", { class: "blind-head" },
        el("h2", { id: "blind-title", text: "Blind head-to-head" }),
        el("span", { class: "muted", text: `Match ${matches.length + 1} of at most ${maxMatches} · ${contenders.length} contenders` }),
        el("button", { class: "link icon-btn", "aria-label": "Close", "data-tip": "Close (Esc)", onclick: () => {
          if (!matches.length || confirm("Leave this head-to-head? Your picks so far won't be saved.")) dialog.close();
        } }, icon("cancel"))),
      el("div", { class: "versus" },
        contenderCard(l, "left", "A", "←"),
        el("div", { class: "vs", "aria-hidden": "true", text: "VS" }),
        contenderCard(r, "right", "L", "→")),
      el("div", { class: "blind-actions" },
        el("button", { onclick: () => choose("tie") }, "Too close to call", el("kbd", { text: "↓" })),
        el("button", { onclick: playBoth }, icon("sequence"), "Play both", el("kbd", { text: "Space" })),
        el("button", { onclick: undo, disabled: history.length ? null : "" }, icon("back"), "Undo", el("kbd", { text: "U" })),
        el("label", {}, Object.assign(el("input", { type: "checkbox" }), { checked: autoplay,
          onchange: (e) => { autoplay = e.target.checked; store.set("blind.autoplay", autoplay); } }), "Play each pair automatically")),
      el("p", { class: "muted", text: "Names are random and change every session. Real models are revealed at the end." }));
  }

  function renderReveal() {
    const ties = matches.filter((m) => m.winner === null).length;
    dialog.replaceChildren(
      el("div", { class: "blind-head" },
        el("h2", { id: "blind-title", text: "And the ranking is…" }),
        el("span", { class: "muted", text: `${matches.length} matches${ties ? `, ${ties} too close to call` : ""}` })),
      el("ol", { class: "reveal" }, ...state.ranking.map((i, place) => el("li", {},
        el("span", { class: "place", text: place === 0 ? "🏆" : `#${place + 1}` }),
        avatar(names[i], hues[i]),
        el("div", {}, el("div", { class: "alias", text: names[i] }),
          el("div", { class: "identity", text: [contenders[i].modelName, contenders[i].label || contenders[i].describe].filter(Boolean).join(" · ") }))))),
      el("div", { class: "blind-actions" },
        el("span", { class: "muted", text: saved ? "Saved to the leaderboard." : "Saving…" }),
        saved ? el("button", { onclick: () => { dialog.close(); openLeaderboard(kind); } }, icon("trophy"), "Leaderboard") : null,
        el("button", { class: "primary", onclick: () => dialog.close() }, "Done")));
  }

  dialog.addEventListener("keydown", (event) => {
    if (event.target instanceof HTMLInputElement || event.metaKey || event.ctrlKey || event.altKey) return;
    if (state.done) return;
    const [l, r] = sides();
    const actions = {
      ArrowLeft: () => choose("left"), ArrowRight: () => choose("right"), ArrowDown: () => choose("tie"),
      a: () => { playToken = null; play(l).then(render); }, l: () => { playToken = null; play(r).then(render); },
      " ": playBoth, u: undo, Backspace: undo,
    };
    const action = actions[event.key] || actions[event.key.toLowerCase()];
    if (action) { event.preventDefault(); action(); }
  });

  dialog.showModal();
  render();
  if (autoplay) playBoth();
}
