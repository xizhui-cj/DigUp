// DigUp's Index Activity window, after the Mac app's (Sources/DigUpApp/ActivityWindow.swift): how indexing goes
// right now — the stage line, the progress, why it waits, the four counts, what's being read and embedded, and
// the files seen lately in this session. The snapshot is the shell's (status.rs, through "app_state" and the
// "state" events); fields the shell doesn't send yet (the code counts, the pipeline) are left off rather than
// invented, so the page reads as the main library only until they land.
"use strict";

const tauri = typeof window !== "undefined" ? window.__TAURI__ : null;
const invoke = (command, args) => (tauri ? tauri.core.invoke(command, args) : Promise.reject(new Error("no shell")));
const $ = (id) => document.getElementById(id);

let snapshot = {};

function nameOf(path) {
  return String(path || "").split(/[\\/]/).filter(Boolean).pop() || String(path || "");
}

function count(value) {
  return typeof value === "number" && Number.isFinite(value) ? value : 0;
}

/// "3m ago" / "2h ago" / "1d ago" — what the Mac time style says, relative. Unparseable times say nothing.
function relativeTime(value) {
  if (value == null || value === "") return "";
  let ms = null;
  if (typeof value === "number") ms = value < 1e12 ? value * 1000 : value;   // epoch seconds or milliseconds
  else {
    const parsed = Date.parse(String(value));
    if (!Number.isNaN(parsed)) ms = parsed;
  }
  if (ms == null) return "";
  const seconds = Math.max(0, Math.round((Date.now() - ms) / 1000));
  if (seconds < 45) return "just now";
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  return `${Math.round(hours / 24)}d ago`;
}

/// snapshot.pipeline.stages: [{stage, paths}] (the shell's planned shape); the Mac dictionary form is read too.
function normalizeStages(stages) {
  const rows = [];
  const add = (stage, paths) => {
    if (!Array.isArray(paths)) return;
    const label = stage === "reading" ? "Reading" : "Embedding";
    for (const path of [...paths].sort()) rows.push({ label, file: nameOf(path), path: String(path) });
  };
  if (Array.isArray(stages)) for (const group of stages) if (group) add(group.stage, group.paths);
  else if (stages && typeof stages === "object") for (const stage of Object.keys(stages).sort()) add(stage, stages[stage]);
  return rows;
}

/// Everything the page shows, from one snapshot alone — pure, so it can be checked without a window. codeMissing
/// is true while the snapshot carries no code counts at all (code absent or an empty object): the four counts then
/// read as the main library only and the page says so, instead of quietly showing 0 for the code library.
function viewModel(state) {
  const s = state && typeof state === "object" ? state : {};
  const code = s.code && typeof s.code === "object" ? s.code : null;
  const codeMissing = !code || !["pending", "searchable", "failed"].some((key) => key in code);
  const partial = count(s.unfinished);
  const waits = [];
  if (s.paused) waits.push("Paused by you");
  if (s.heldUntil) waits.push(`Outside indexing hours · resumes ${s.heldUntil}`);
  const indexing = s.indexing && typeof s.indexing === "object" ? s.indexing : null;
  const pipeline = s.pipeline && typeof s.pipeline === "object" ? s.pipeline : {};
  const recent = Array.isArray(pipeline.recent) ? pipeline.recent.slice(0, 50) : [];
  return {
    line: typeof s.line === "string" ? s.line : "",
    paused: Boolean(s.paused),
    progress: typeof s.progress === "number" && Number.isFinite(s.progress) ? Math.min(1, Math.max(0, s.progress)) : null,
    caption: indexing && count(indexing.total) > 0
      ? `${count(indexing.done).toLocaleString()} of ${count(indexing.total).toLocaleString()} files this pass` : "",
    waits,
    counts: {
      waiting: count(s.pending) + (code ? count(code.pending) : 0),
      partial,
      completed: Math.max(0, count(s.searchable) - partial) + (code ? count(code.searchable) : 0),
      failed: count(s.failed) + (code ? count(code.failed) : 0),
    },
    codeMissing,
    stages: normalizeStages(pipeline.stages),
    recent: recent.map((entry) => {
      const e = entry && typeof entry === "object" ? entry : {};
      return {
        file: nameOf(e.path),
        state: e.state != null ? String(e.state) : "",
        note: e.note != null ? String(e.note) : e.detail != null ? String(e.detail) : "",
        when: relativeTime(e.at ?? e.date ?? e.time ?? e.timestamp),
        path: e.path != null ? String(e.path) : "",
      };
    }),
  };
}

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

function render(state) {
  snapshot = state && typeof state === "object" ? state : {};
  const view = viewModel(snapshot);
  $("pause").textContent = view.paused ? "Resume" : "Pause";
  $("stage-line").textContent = view.line;
  $("progress-bar").hidden = view.progress == null;
  $("progress-fill").style.width = `${Math.round(100 * (view.progress || 0))}%`;
  $("progress-caption").hidden = !view.caption;
  $("progress-caption").textContent = view.caption;
  const waits = $("wait-reasons");
  waits.replaceChildren(...view.waits.map((text) => element("div", "wait", text)));
  $("m-waiting").textContent = view.counts.waiting.toLocaleString();
  $("m-partial").textContent = view.counts.partial.toLocaleString();
  $("m-completed").textContent = view.counts.completed.toLocaleString();
  $("m-failed").textContent = view.counts.failed.toLocaleString();
  $("code-note").hidden = !view.codeMissing;
  const stages = $("stages");
  if (view.stages.length) {
    stages.replaceChildren(...view.stages.map(({ label, file, path }) => {
      const row = element("div", "stage-row", `${label} · ${file}`);
      row.title = path;
      return row;
    }));
  } else {
    stages.replaceChildren(element("div", "empty", "No file is being processed"));
  }
  const recent = $("recent");
  if (view.recent.length) {
    recent.replaceChildren(...view.recent.map((entry) => {
      const row = element("div", "recent-row");
      row.title = entry.path;
      const main = element("div", "recent-main");
      main.append(element("div", "recent-name", entry.file));
      if (entry.note) main.append(element("div", "recent-note", entry.note));
      const side = element("div", "recent-side");
      side.append(element("span", "recent-state", entry.state));
      if (entry.when) side.append(element("span", "recent-when", entry.when));
      row.append(main, side);
      return row;
    }));
  } else {
    recent.replaceChildren(element("div", "empty", "No files processed in this session"));
  }
}

/// Pause or Resume, as Settings does; the next "state" event settles the button's words.
function wirePause() {
  $("pause").onclick = () => invoke("pause_indexing", { paused: !snapshot.paused }).catch(() => {});
}

async function start() {
  wirePause();
  try {
    render(await invoke("app_state"));
  } catch {
    render(null);
  }
  if (tauri?.event) tauri.event.listen("state", ({ payload }) => render(payload));
}

if (typeof document !== "undefined") start();
if (typeof module !== "undefined" && module.exports) module.exports = { viewModel, normalizeStages, relativeTime, nameOf };
