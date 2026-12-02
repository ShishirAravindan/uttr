// Leaderboard: every blind head-to-head ever saved, replayed into Elo ratings.

import { el, icon, iconButton, post } from "./common.js";

const START = 1500, K = 32, PROVISIONAL = 5;

// Ratings replay in the order matches happened, so the same sessions always
// give the same board.
export function standings(sessions) {
  const board = new Map();
  const entry = (c) => {
    if (!board.has(c.identity)) {
      board.set(c.identity, { identity: c.identity, name: c.modelName, detail: c.label || c.describe || "",
        rating: START, wins: 0, losses: 0, ties: 0, sessions: new Set() });
    }
    return board.get(c.identity);
  };
  for (const session of sessions) {
    const contenders = session.contenders || [];
    for (const m of session.matches || []) {
      const a = contenders[m.left], b = contenders[m.right];
      if (!a || !b || a.identity === b.identity) continue;
      const ea = entry(a), eb = entry(b);
      ea.sessions.add(session.id); eb.sessions.add(session.id);
      const expected = 1 / (1 + 10 ** ((eb.rating - ea.rating) / 400));
      const score = m.winner === null ? 0.5 : m.winner === m.left ? 1 : 0;
      ea.rating += K * (score - expected);
      eb.rating += K * ((1 - score) - (1 - expected));
      if (score === 1) { ea.wins++; eb.losses++; } else if (score === 0) { eb.wins++; ea.losses++; } else { ea.ties++; eb.ties++; }
    }
  }
  return [...board.values()].map((e) => ({ ...e, matches: e.wins + e.losses + e.ties, sessions: e.sessions.size }))
    .sort((x, y) => y.rating - x.rating);
}

const KINDS = { voices: "Voices", chunking: "Chunking" };

export async function openLeaderboard(initialKind = "voices") {
  let kind = KINDS[initialKind] ? initialKind : "voices";
  const dialog = el("dialog", { class: "blind leaderboard", "aria-labelledby": "board-title" });
  document.body.append(dialog);
  dialog.addEventListener("close", () => dialog.remove());
  let sessionsOpen = false;   // keep the session list open across re-renders

  let all = [];
  async function load() {
    try { all = await (await fetch("/api/listening")).json(); } catch { all = []; }
    render(all.filter((s) => (s.kind || "voices") === kind));
  }

  async function removeKind() {
    const sessions = all.filter((s) => (s.kind || "voices") === kind);
    if (!confirm(`Delete all ${sessions.length} ${KINDS[kind].toLowerCase()} sessions and reset this leaderboard?`)) return;
    for (const s of sessions) { try { await post("/api/listening/delete", { id: s.id }); } catch {} }
    load();
  }

  async function remove(body, question) {
    if (!confirm(question)) return;
    try { await post("/api/listening/delete", body); } catch {}
    load();
  }

  function render(sessions) {
    const rows = standings(sessions);
    const head = el("div", { class: "blind-head" },
      el("h2", { id: "board-title" }, icon("trophy"), " Leaderboard"),
      el("span", { class: "muted", text: `${sessions.length} session${sessions.length === 1 ? "" : "s"} · ${rows.reduce((n, r) => n + r.matches, 0) / 2} matches` }),
      iconButton("cancel", "Close (Esc)", () => dialog.close()));
    const switcher = el("div", { class: "tabs board-kinds", role: "tablist", "aria-label": "Leaderboard" },
      ...Object.entries(KINDS).map(([id, label]) => el("button", { role: "tab", "aria-selected": String(id === kind),
        onclick: () => { kind = id; render(all.filter((s) => (s.kind || "voices") === kind)); } }, label)));
    head.insertBefore(switcher, head.lastChild);
    if (!rows.length) {
      return dialog.replaceChildren(head, el("div", { class: "empty", text: kind === "chunking"
        ? "No chunking head-to-heads yet. Run strategies in Latency, then use the crossed-swords icon on a model."
        : "No head-to-heads yet. Run a few voices in Listen, then use the crossed-swords icon on the run." }));
    }
    const table = el("table", { class: "board" },
      el("thead", {}, el("tr", {},
        el("th", { class: "num", text: "#" }), el("th", { text: kind === "chunking" ? "Strategy" : "Voice" }),
        el("th", { class: "num" }, el("span", { "data-tip": `Elo rating, starting at ${START}. Beating a higher-rated voice gains more.`, tabindex: "0", text: "Rating" })),
        el("th", { class: "num", text: "W–L–T" }), el("th", { class: "num", text: "Win %" }),
        el("th", { class: "num", text: "Sessions" }))),
      el("tbody", {}, ...rows.map((r, i) => el("tr", {},
        el("td", { class: "num", text: i === 0 ? "🏆" : String(i + 1) }),
        el("td", {}, el("div", { class: "model-name", text: r.name }), r.detail ? el("div", { class: "identity", text: r.detail }) : null),
        el("td", { class: "num" }, String(Math.round(r.rating)),
          r.matches < PROVISIONAL ? el("span", { class: "provisional", "data-tip": `Fewer than ${PROVISIONAL} matches, so the rating can still move a lot.`, tabindex: "0", text: "?" }) : null),
        el("td", { class: "num", text: `${r.wins}–${r.losses}–${r.ties}` }),
        el("td", { class: "num", text: r.matches ? `${Math.round(((r.wins + r.ties / 2) / r.matches) * 100)}%` : "–" }),
        el("td", { class: "num", text: String(r.sessions) })))));
    const list = el("details", { class: "sessions", ontoggle: (e) => { sessionsOpen = e.target.open; } },
      el("summary", { text: `Sessions (${sessions.length})` }),
      ...[...sessions].reverse().map((s) => el("div", { class: "report" },
        el("div", {}, el("div", { text: s.savedAt ? new Date(s.savedAt).toLocaleString() : s.id }),
          el("div", { class: "muted", text: `${(s.contenders || []).length} voices · “${(s.text || "").slice(0, 60)}${(s.text || "").length > 60 ? "…" : ""}”` })),
        iconButton("trash", "Delete this session from the leaderboard", () => remove({ id: s.id }, "Delete this session? Its matches leave the leaderboard.")))),
      el("div", { class: "row" }, el("button", { onclick: () => removeKind() },
        icon("trash"), "Reset leaderboard")));
    list.open = sessionsOpen;
    dialog.replaceChildren(head,
      el("p", { class: "muted", text: kind === "chunking"
        ? "Each entry is a chunking strategy on one model, judged by how its stitched audio sounds. Ratings come from every blind match, across all texts."
        : "Voices are the same model with the same sound-changing settings. Ratings come from every blind match, across all texts." }),
      el("div", { class: "table-wrap" }, table), list);
  }

  dialog.showModal();
  dialog.replaceChildren(el("p", { class: "muted", text: "Loading…" }));
  load();
}
