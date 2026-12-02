// Boots the workbench: loads the catalog, then wires the two views and tabs.

import { $, el, hydrateIcons, store } from "./common.js";
import { initBenchmark } from "./bench.js";
import { initLatency } from "./latency.js";
import { initListen } from "./listen.js";

const TABS = ["listen", "benchmark", "latency"];

function showTab(name, { focus = false } = {}) {
  if (!TABS.includes(name)) name = "listen";
  for (const tab of TABS) {
    const selected = tab === name;
    const button = $("tab-" + tab);
    button.setAttribute("aria-selected", String(selected));
    button.tabIndex = selected ? 0 : -1;
    $(tab).hidden = !selected;
    if (selected && focus) button.focus();
  }
  store.set("tab", name);
  if (location.hash !== "#" + name) history.replaceState(null, "", "#" + name);
}

function setUpTabs() {
  for (const tab of TABS) $("tab-" + tab).addEventListener("click", () => showTab(tab));
  // Arrow keys move between tabs, as in a native tab bar.
  document.querySelector(".tabs").addEventListener("keydown", (event) => {
    if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
    const current = TABS.findIndex((t) => $("tab-" + t).getAttribute("aria-selected") === "true");
    const next = (current + (event.key === "ArrowRight" ? 1 : TABS.length - 1)) % TABS.length;
    showTab(TABS[next], { focus: true });
  });
  window.addEventListener("hashchange", () => showTab(location.hash.slice(1)));
  showTab(location.hash.slice(1) || store.get("tab", "listen"));
}

hydrateIcons();
setUpTabs();
fetch("/api/config").then((r) => r.json()).then((config) => {
  // One chip per engine; hover shows where it runs from or what's missing.
  const status = $("cli-status");
  status.replaceChildren(...Object.entries(config.engines).map(([name, engine]) =>
    el("span", { class: "engine-chip " + (engine.ready ? "ok" : "bad"), tabindex: "0",
      "data-tip": engine.ready ? (engine.cli || engine.uv || "Ready") : engine.problem },
      (engine.ready ? "● " : "○ ") + name)));
  initListen(config);
  initBenchmark(config);
  initLatency(config);
}).catch(() => { $("cli-status").textContent = "Server not reachable"; $("cli-status").classList.add("bad"); });
