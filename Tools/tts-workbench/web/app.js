// Boots the workbench: loads the catalog, then wires the two views and tabs.

import { $, hydrateIcons, store } from "./common.js";
import { initBenchmark } from "./bench.js";
import { initListen } from "./listen.js";

const TABS = ["listen", "benchmark"];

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
  const status = $("cli-status");
  status.textContent = config.status.ready ? `fluidaudiocli: ${config.status.cli}` : `fluidaudiocli not found at ${config.status.cli} — run setup.sh`;
  status.classList.toggle("bad", !config.status.ready);
  initListen(config);
  initBenchmark(config);
}).catch(() => { $("cli-status").textContent = "Server not reachable"; $("cli-status").classList.add("bad"); });
