//! What DigUp is doing, in the words the tray, the window and the panel use: the index helper's events and the model's
//! download turned into one line, a progress and a caveat for results (the Mac app's AppModel and EngineStatus).

use std::collections::{BTreeMap, BTreeSet};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

#[derive(Clone, Debug, Default, PartialEq)]
pub enum Activity {
    /// The index helper hasn't reported yet.
    #[default]
    Starting,
    Idle,
    /// The chosen folders are being checked: `done` of `total` when the helper reports them.
    Scanning {
        done: u64,
        total: u64,
    },
    /// A pass over new or changed files: `done` of `total`.
    Indexing {
        done: u64,
        total: u64,
    },
    /// The rest of long PDFs and documents: `done` of the `total` pages and chunks this pass reads, `files` unfinished.
    Finishing {
        done: u64,
        total: u64,
        files: u64,
    },
    Failed(String),
}

/// One file step in the pipeline history (`IndexActivity.Entry`): what happened to it, and when it was seen.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RecentEntry {
    pub path: String,
    pub state: String,
    pub note: String,
    /// When it was received, in whole seconds since the Unix epoch.
    pub at: u64,
}

#[derive(Clone, Debug, Default)]
pub struct Status {
    pub activity: Activity,
    /// Files in the index, in any state.
    pub files: u64,
    /// Done or partly read: what search finds by what's in it.
    pub searchable: u64,
    /// Waiting to be read.
    pub pending: u64,
    /// Long files with pages or chunks still to read.
    pub unfinished: u64,
    /// Files that couldn't be read (`failed` in the counts).
    pub failed: u64,
    /// Chosen folders that aren't there now (an unplugged drive), and ones DigUp can't read: skipped, files kept.
    pub missing: Vec<String>,
    /// What the last sync left out under each chosen folder, by reason (the helper's `left_out`), for Settings.
    pub left_out: Value,
    /// The last sync's `omission_groups`, passed through as sent.
    pub omissions: Value,
    pub unreadable: Vec<String>,
    /// The code index's own counts (`code_files` and friends in the counts), kept apart from the main ones.
    pub code_files: u64,
    pub code_searchable: u64,
    pub code_pending: u64,
    pub code_failed: u64,
    /// Code files being read (`done` of `total`), or nothing reported yet.
    pub code_indexing: Option<(u64, u64)>,
    pub code_left_out: Value,
    pub code_omissions: Value,
    pub code_missing: Vec<String>,
    pub code_unreadable: Vec<String>,
    /// Files in each pipeline stage right now (`file_activity`), by stage name.
    pub stages: BTreeMap<String, BTreeSet<String>>,
    /// The newest file steps (queued, read, finished), newest first, one per path, at most 50.
    pub recent: Vec<RecentEntry>,
    /// The speed check before the first index is running.
    pub measuring: bool,
    /// Indexing is paused (Pause Indexing): nothing is read until it's resumed; search goes on.
    pub paused: bool,
    /// Outside the set hours (Settings → Folders): when they begin ("01:00").
    pub held_until: Option<String>,
}

impl Status {
    /// An index-service event (`Sources/digup/IndexService.swift`); events about the code index (`"code": true`)
    /// land in the `code_*` fields and never move the main counts or activity.
    pub fn apply(&mut self, event: &Value) {
        let count = |key: &str| event[key].as_u64().unwrap_or(0);
        let is_code = event["code"] == true;
        let name = event["event"].as_str().unwrap_or_default();
        // `emitCounts` (sync/idle/waiting): the main counts unprefixed, the code index's under `code_`
        // (`IndexService.emitCounts`, `Engine.applyCounts`). Scoped to those events: a `rest` event's
        // `files` is the long files it is finishing, not the index's file count.
        if matches!(name, "sync" | "idle" | "waiting" | "counts") {
            if event["files"].is_u64() {
                self.files = count("files");
                self.searchable = count("searchable");
                self.pending = count("pending");
                self.unfinished = count("unfinished");
                self.failed = count("failed");
            }
            if event["code_files"].is_u64() {
                self.code_files = count("code_files");
                self.code_searchable = count("code_searchable");
                self.code_pending = count("code_pending");
                self.code_failed = count("code_failed");
            }
        }
        match name {
            "sync" => {
                // `new`, `left_out` and `omission_groups` arrive together and all belong to the part the
                // `code` flag names; none of them may crowd out the others (`Engine.handle`/`handleCode`).
                if is_code {
                    if event["left_out"].is_object() {
                        self.code_left_out = event["left_out"].clone();
                    }
                    if event["omission_groups"].is_object() {
                        self.code_omissions = event["omission_groups"].clone();
                    }
                    // New code is read right away only when the main index has nothing waiting.
                    if count("new") > 0 && self.pending == 0 {
                        self.code_indexing = Some((0, count("new")));
                    }
                } else {
                    if event["left_out"].is_object() {
                        self.left_out = event["left_out"].clone();
                    }
                    if event["omission_groups"].is_object() {
                        self.omissions = event["omission_groups"].clone();
                    }
                    if count("new") > 0 {
                        self.activity = Activity::Indexing {
                            done: 0,
                            total: count("new"),
                        };
                    } else if matches!(
                        self.activity,
                        Activity::Failed(_) | Activity::Scanning { .. }
                    ) {
                        // A sync after a failure, or the end of a folder check: the helper is back.
                        self.activity = Activity::Idle;
                    }
                }
            }
            "index_progress" => {
                if is_code {
                    self.code_indexing = Some((count("done"), count("total")));
                } else {
                    self.activity = Activity::Indexing {
                        done: count("done"),
                        total: count("total"),
                    };
                }
            }
            "scanning" if !is_code => {
                // The producer sends the checked count as both `checked` and its `done` alias; `checked` wins.
                let done = if event["checked"].is_u64() {
                    count("checked")
                } else {
                    count("done")
                };
                self.activity = Activity::Scanning {
                    done,
                    total: count("total"),
                };
            }
            "file_activity" => {
                if let (Some(path), Some(stage)) = (event["path"].as_str(), event["stage"].as_str())
                {
                    match event["active"].as_bool() {
                        Some(true) => {
                            self.stages
                                .entry(stage.to_string())
                                .or_default()
                                .insert(path.to_string());
                        }
                        Some(false) => {
                            let mut empty = false;
                            if let Some(paths) = self.stages.get_mut(stage) {
                                paths.remove(path);
                                empty = paths.is_empty();
                            }
                            if empty {
                                self.stages.remove(stage);
                            }
                        }
                        None => {}
                    }
                }
            }
            "queued" => {
                if let Some(paths) = event["paths"].as_array() {
                    for path in paths.iter().filter_map(Value::as_str) {
                        self.complete(path, "queued", "");
                    }
                }
            }
            "file" => {
                if let Some(path) = event["path"].as_str() {
                    self.complete(
                        path,
                        event["state"].as_str().unwrap_or_default(),
                        event["note"].as_str().unwrap_or_default(),
                    );
                }
                if is_code {
                    self.code_indexing = Some((count("done"), count("total")));
                    self.code_pending = self.code_pending.saturating_sub(1);
                    if matches!(event["state"].as_str(), Some("done" | "partial")) {
                        self.code_searchable += 1;
                    }
                    if event["state"] == "failed" {
                        self.code_failed += 1;
                    }
                } else {
                    self.activity = Activity::Indexing {
                        done: count("done"),
                        total: count("total"),
                    };
                    // The counts come with a sync; each file read since leaves "waiting".
                    self.pending = self.pending.saturating_sub(1);
                    if matches!(event["state"].as_str(), Some("done" | "partial")) {
                        self.searchable += 1;
                    }
                    if event["state"] == "failed" {
                        self.failed += 1;
                    }
                }
            }
            "rest" => {
                self.activity = Activity::Finishing {
                    done: count("done"),
                    total: count("total"),
                    files: count("files"),
                };
                if let Some(path) = event["path"].as_str() {
                    self.complete(
                        path,
                        event["state"].as_str().unwrap_or_default(),
                        event["note"].as_str().unwrap_or_default(),
                    );
                }
            }
            "idle" | "waiting" => self.activity = Activity::Idle,
            "missing" => {
                let paths = |key: &str| -> Vec<String> {
                    event[key]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(Value::as_str)
                        .map(String::from)
                        .collect()
                };
                if is_code {
                    self.code_missing = paths("folders");
                    self.code_unreadable = paths("unreadable");
                } else {
                    self.missing = paths("folders");
                    self.unreadable = paths("unreadable");
                }
            }
            "summary" if is_code => self.code_indexing = None,
            "error" if event["fatal"] == true => {
                self.activity = Activity::Failed("Indexing stopped".into())
            }
            // The helper is gone: whatever it was doing is over, and no file is in a stage any more.
            "exit" | "ended" => {
                self.stages.clear();
                self.code_indexing = None;
                if matches!(
                    self.activity,
                    Activity::Starting
                        | Activity::Scanning { .. }
                        | Activity::Indexing { .. }
                        | Activity::Finishing { .. }
                ) {
                    self.activity = Activity::Idle;
                }
            }
            _ => {}
        }
    }

    /// One finished step in the pipeline history: newest first, one entry per path, at most 50
    /// (`IndexActivity.complete`).
    fn complete(&mut self, path: &str, state: &str, note: &str) {
        self.recent.retain(|entry| entry.path != path);
        self.recent.insert(
            0,
            RecentEntry {
                path: path.into(),
                state: state.into(),
                note: note.into(),
                at: now_secs(),
            },
        );
        self.recent.truncate(50);
    }

    /// One line for the tray and the window: "Indexing 42% · 120 of 306", "306 files indexed".
    pub fn line(&self, has_folders: bool, model: &Value) -> String {
        if !has_folders {
            return "No folders chosen yet".into();
        }
        if let Activity::Failed(problem) = &self.activity {
            return format!("⚠︎ {problem}");
        }
        // Nothing is read before the model is in (file names are searchable once indexing starts).
        if let Some(line) = download_line(model) {
            return line;
        }
        if self.measuring {
            return "Checking this computer's speed…".into();
        }
        match self.activity {
            // Held or paused, no index helper runs to say it has started: what's indexed stands.
            Activity::Starting if !self.paused && self.held_until.is_none() => "Starting…".into(),
            Activity::Scanning { .. } => "Checking folders…".into(),
            Activity::Indexing { done, total } => format!(
                "Indexing {}% · {} of {}",
                percent(done, total),
                number(done),
                number(total)
            ),
            Activity::Finishing { done, total, files } => {
                let which = if files > 0 {
                    format!("{} long {}", number(files), plural(files, "file", "files"))
                } else {
                    "long files".into()
                };
                format!("Reading the rest of {which} · {}%", percent(done, total))
            }
            _ if self.pending > 0 => {
                let waiting = format!(
                    "{} {} waiting",
                    number(self.pending),
                    plural(self.pending, "file", "files")
                );
                match &self.held_until {
                    _ if self.paused => format!("Paused · {waiting}"),
                    Some(start) => format!("{waiting} · indexing from {start}"),
                    None => format!("{waiting} to be indexed"),
                }
            }
            _ => {
                let indexed = format!(
                    "{} {} indexed",
                    number(self.searchable),
                    plural(self.searchable, "file", "files")
                );
                match &self.held_until {
                    _ if self.paused => format!("{indexed} · paused"),
                    Some(start) => format!("{indexed} · indexing from {start}"),
                    None => indexed,
                }
            }
        }
    }

    /// A few words beside the panel's field while results may be incomplete: "Indexing 42%", "Downloading model · 42%".
    pub fn badge(&self, model: &Value) -> Option<String> {
        if model["state"] == "downloading" {
            return Some(format!(
                "Downloading model · {}%",
                (fraction(model) * 100.0) as u64
            ));
        }
        if self.paused && self.pending > 0 {
            return Some("Indexing paused".into());
        }
        match self.activity {
            Activity::Indexing { done, total } if total > 0 => {
                Some(format!("Indexing {}%", percent(done, total)))
            }
            _ => None,
        }
    }

    /// Something is under way or can't start: Index Now has nothing to add.
    pub fn busy(&self, model: &Value) -> bool {
        model["state"] != "ready"
            || self.measuring
            || self.paused
            || self.held_until.is_some()
            || matches!(
                self.activity,
                Activity::Scanning { .. } | Activity::Indexing { .. } | Activity::Finishing { .. }
            )
    }

    /// 0…1 while something is under way (the download, then an indexing pass or the rest of long files).
    pub fn progress(&self, model: &Value) -> Option<f64> {
        if model["state"] == "downloading" {
            return Some(fraction(model));
        }
        match self.activity {
            Activity::Indexing { done, total }
            | Activity::Finishing { done, total, .. }
            | Activity::Scanning { done, total }
                if total > 0 =>
            {
                Some(done as f64 / total as f64)
            }
            _ => None,
        }
    }

    /// Why results may be incomplete right now: the model isn't in yet, or files aren't read yet.
    pub fn caveat(&self, model: &Value) -> Option<String> {
        match model["state"].as_str() {
            Some("downloading") => {
                return Some(format!(
                    "Matching words only until the model has downloaded ({}%)",
                    (fraction(model) * 100.0) as u64
                ))
            }
            Some("waiting" | "failed") => {
                return Some("Matching words only: the model isn't downloaded".into())
            }
            _ => {}
        }
        if let Activity::Indexing { done, total } = self.activity {
            if total > 0 {
                return Some(format!(
                    "Still indexing ({}%): some files aren't in yet",
                    percent(done, total)
                ));
            }
        }
        (self.pending > 0).then(|| {
            format!(
                "{} {} indexed yet",
                number(self.pending),
                plural(self.pending, "file isn't", "files aren't")
            )
        })
    }

    /// What the pages show: the line, the progress, the caveat, and the counts.
    pub fn snapshot(&self, has_folders: bool, model: &Value) -> Value {
        let indexing = match self.activity {
            Activity::Indexing { done, total } => json!({"done": done, "total": total}),
            _ => Value::Null,
        };
        let code_indexing = match self.code_indexing {
            Some((done, total)) => json!({"done": done, "total": total}),
            None => Value::Null,
        };
        json!({
            "line": self.line(has_folders, model),
            "progress": self.progress(model),
            "caveat": self.caveat(model),
            "indexing": indexing,
            "files": self.files,
            "searchable": self.searchable,
            "pending": self.pending,
            "unfinished": self.unfinished,
            "failed": self.failed,
            "measuring": self.measuring,
            "paused": self.paused,
            "heldUntil": self.held_until,
            "leftOut": self.left_out,
            "omissions": self.omissions,
            "code": {
                "indexing": code_indexing,
                "files": self.code_files,
                "searchable": self.code_searchable,
                "pending": self.code_pending,
                "failed": self.code_failed,
                "leftOut": self.code_left_out,
                "omissions": self.code_omissions,
            },
            "pipeline": {
                "stages": self.stages.iter().map(|(stage, paths)| json!({"stage": stage, "paths": paths})).collect::<Vec<_>>(),
                "recent": self.recent.iter().map(|entry| json!({"path": entry.path, "state": entry.state, "note": entry.note, "at": entry.at})).collect::<Vec<_>>(),
            },
            "badge": self.badge(model),
            "busy": self.busy(model),
            "activity": match self.activity {
                Activity::Starting => "starting",
                Activity::Idle => "idle",
                Activity::Scanning { .. } => "scanning",
                Activity::Indexing { .. } => "indexing",
                Activity::Finishing { .. } => "finishing",
                Activity::Failed(_) => "failed",
            },
            "model": model,
        })
    }
}

/// Whole seconds since the Unix epoch, for the pipeline history's timestamps.
fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// While the model isn't there, how its download goes.
fn download_line(model: &Value) -> Option<String> {
    match model["state"].as_str()? {
        "downloading" => Some(format!(
            "Downloading the model · {}%",
            (fraction(model) * 100.0) as u64
        )),
        "checking" => Some("Checking the model download…".into()),
        "waiting" => Some("Model download: waiting for the network".into()),
        "failed" => Some("⚠︎ The model download stopped".into()),
        _ => None,
    }
}

fn fraction(model: &Value) -> f64 {
    let (bytes, total) = (
        model["bytes"].as_f64().unwrap_or(0.0),
        model["total"].as_f64().unwrap_or(0.0),
    );
    if total > 0.0 {
        (bytes / total).clamp(0.0, 1.0)
    } else {
        0.0
    }
}

/// Rounded down, so 100% means done.
fn percent(done: u64, total: u64) -> u64 {
    if total == 0 {
        0
    } else {
        done * 100 / total
    }
}

fn plural(count: u64, one: &'static str, many: &'static str) -> &'static str {
    if count == 1 {
        one
    } else {
        many
    }
}

/// "1,204"
pub fn number(value: u64) -> String {
    let digits = value.to_string();
    let mut out = String::new();
    for (index, digit) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index) % 3 == 0 {
            out.push(',');
        }
        out.push(digit);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lines() {
        let ready = json!({"state": "ready"});
        let mut status = Status::default();
        assert_eq!(status.line(false, &ready), "No folders chosen yet");
        assert_eq!(status.line(true, &ready), "Starting…");
        assert_eq!(
            status.line(
                true,
                &json!({"state": "downloading", "bytes": 432.0, "total": 865.0})
            ),
            "Downloading the model · 49%"
        );
        status.apply(
            &json!({"event": "sync", "new": 306, "files": 306, "searchable": 0, "pending": 306}),
        );
        assert_eq!(status.line(true, &ready), "Indexing 0% · 0 of 306");
        status.apply(&json!({"event": "file", "done": 129, "total": 306}));
        assert_eq!(status.line(true, &ready), "Indexing 42% · 129 of 306");
        assert_eq!(status.progress(&ready), Some(129.0 / 306.0));
        assert_eq!(
            status.caveat(&ready).as_deref(),
            Some("Still indexing (42%): some files aren't in yet")
        );
        status.apply(&json!({"event": "file", "done": 1, "total": 1, "code": true}));
        assert_eq!(status.line(true, &ready), "Indexing 42% · 129 of 306");
        status.apply(&json!({"event": "rest", "done": 40, "total": 100, "files": 3}));
        assert_eq!(
            status.line(true, &ready),
            "Reading the rest of 3 long files · 40%"
        );
        status.apply(&json!({"event": "idle", "files": 1306, "searchable": 1306, "pending": 0, "unfinished": 0}));
        assert_eq!(status.line(true, &ready), "1,306 files indexed");
        assert_eq!(status.progress(&ready), None);
        assert_eq!(status.caveat(&ready), None);
        status.apply(&json!({"event": "error", "message": "worker died", "fatal": true}));
        assert_eq!(status.line(true, &ready), "⚠︎ Indexing stopped");

        let mut held = Status {
            held_until: Some("01:00".into()),
            ..Status::default()
        };
        held.apply(&json!({"event": "counts", "files": 70, "searchable": 66, "pending": 4, "unfinished": 0}));
        assert_eq!(
            held.line(true, &ready),
            "4 files waiting · indexing from 01:00"
        );
        assert!(held.busy(&ready));
        held.held_until = None;
        held.paused = true;
        assert_eq!(held.line(true, &ready), "Paused · 4 files waiting");
    }

    #[test]
    fn sync_keeps_new_left_out_omissions_and_failed() {
        let ready = json!({"state": "ready"});
        let mut status = Status::default();
        status.apply(&json!({
            "event": "sync", "code": false, "new": 5,
            "files": 10, "searchable": 3, "pending": 5, "unfinished": 1, "failed": 2,
            "left_out": {"C:/docs": {"code project": 4}},
            "omission_groups": {"C:/docs": {"code project": {".rs": {"count": 4, "paths": ["C:/docs/a.rs"], "folders": false}}}}
        }));
        assert_eq!(status.activity, Activity::Indexing { done: 0, total: 5 });
        assert_eq!(status.left_out, json!({"C:/docs": {"code project": 4}}));
        assert_eq!(
            status.omissions,
            json!({"C:/docs": {"code project": {".rs": {"count": 4, "paths": ["C:/docs/a.rs"], "folders": false}}}})
        );
        assert_eq!(status.failed, 2);
        let snap = status.snapshot(true, &ready);
        assert_eq!(snap["failed"], 2);
        assert_eq!(snap["leftOut"], json!({"C:/docs": {"code project": 4}}));
        assert_eq!(
            snap["omissions"],
            json!({"C:/docs": {"code project": {".rs": {"count": 4, "paths": ["C:/docs/a.rs"], "folders": false}}}})
        );
    }

    #[test]
    fn code_events_stay_out_of_the_main_counts() {
        let ready = json!({"state": "ready"});
        let mut status = Status::default();
        status.apply(&json!({"event": "sync", "new": 3, "files": 10, "searchable": 7, "pending": 3, "unfinished": 0, "failed": 1}));
        status.apply(&json!({
            "event": "sync", "code": true, "new": 4,
            "code_files": 20, "code_searchable": 12, "code_pending": 4, "code_failed": 6,
            "left_out": {"C:/src": {"other": 2}},
            "omission_groups": {"C:/src": {"other": {".txt": {"count": 2, "paths": ["C:/src/b.txt"], "folders": false}}}}
        }));
        // The main index still has files waiting, so the code sync alone does not start code indexing.
        assert_eq!(status.code_indexing, None);
        status.apply(&json!({"event": "index_progress", "code": true, "done": 2, "total": 9}));
        status.apply(&json!({"event": "file", "code": true, "done": 3, "total": 9, "path": "C:/src/a.rs", "state": "done", "note": ""}));
        assert_eq!(status.files, 10);
        assert_eq!(status.searchable, 7);
        assert_eq!(status.pending, 3);
        assert_eq!(status.failed, 1);
        assert_eq!(status.activity, Activity::Indexing { done: 0, total: 3 });
        assert_eq!(status.code_files, 20);
        assert_eq!(status.code_searchable, 13);
        assert_eq!(status.code_pending, 3);
        assert_eq!(status.code_failed, 6);
        assert_eq!(status.code_indexing, Some((3, 9)));
        let snap = status.snapshot(true, &ready);
        assert_eq!(snap["code"]["files"], 20);
        assert_eq!(snap["code"]["indexing"], json!({"done": 3, "total": 9}));
        assert_eq!(snap["code"]["leftOut"], json!({"C:/src": {"other": 2}}));
        assert_eq!(
            snap["code"]["omissions"],
            json!({"C:/src": {"other": {".txt": {"count": 2, "paths": ["C:/src/b.txt"], "folders": false}}}})
        );
        assert_eq!(snap["leftOut"], Value::Null);
    }

    #[test]
    fn file_activity_stages_and_exit() {
        let ready = json!({"state": "ready"});
        let mut status = Status::default();
        status.apply(&json!({"event": "file_activity", "path": "b.pdf", "stage": "reading", "active": true, "code": false}));
        status.apply(
            &json!({"event": "file_activity", "path": "a.txt", "stage": "reading", "active": true}),
        );
        status.apply(&json!({"event": "file_activity", "path": "a.txt", "stage": "embedding", "active": true, "code": true}));
        assert_eq!(
            status.snapshot(true, &ready)["pipeline"]["stages"],
            json!([
                {"stage": "embedding", "paths": ["a.txt"]},
                {"stage": "reading", "paths": ["a.txt", "b.pdf"]},
            ])
        );
        status.apply(&json!({"event": "file_activity", "path": "a.txt", "stage": "reading", "active": false}));
        status.apply(&json!({"event": "file_activity", "path": "b.pdf", "stage": "reading", "active": false}));
        assert_eq!(
            status.snapshot(true, &ready)["pipeline"]["stages"],
            json!([{"stage": "embedding", "paths": ["a.txt"]}])
        );
        status.apply(&json!({"event": "exit"}));
        assert_eq!(
            status.snapshot(true, &ready)["pipeline"]["stages"],
            json!([])
        );
    }

    #[test]
    fn recent_keeps_newest_first_by_path_up_to_50() {
        let mut status = Status::default();
        status.apply(&json!({"event": "queued", "paths": ["a.txt", "b.txt"]}));
        status.apply(&json!({"event": "file", "path": "a.txt", "state": "done", "note": "read", "done": 1, "total": 2}));
        assert_eq!(status.recent.len(), 2);
        assert_eq!(status.recent[0].path, "a.txt");
        assert_eq!(status.recent[0].state, "done");
        assert_eq!(status.recent[0].note, "read");
        assert_eq!(status.recent[1].path, "b.txt");
        assert_eq!(status.recent[1].state, "queued");
        status.apply(&json!({"event": "rest", "path": "long.pdf", "state": "partial", "note": "page 3", "done": 1, "total": 2, "files": 1}));
        assert_eq!(status.recent[0].path, "long.pdf");
        assert_eq!(status.recent[0].state, "partial");
        for i in 0..60 {
            status.apply(&json!({"event": "file", "path": format!("/f{i}.txt"), "state": "done", "note": "", "done": i, "total": 60}));
        }
        assert_eq!(status.recent.len(), 50);
        assert_eq!(status.recent[0].path, "/f59.txt");
        status.apply(&json!({"event": "file", "path": "/f59.txt", "state": "partial", "note": "", "done": 1, "total": 1}));
        assert_eq!(status.recent.len(), 50);
        assert_eq!(status.recent[0].state, "partial");
        assert!(status.recent[0].at > 0);
    }

    #[test]
    fn scanning_line() {
        let ready = json!({"state": "ready"});
        let mut status = Status::default();
        status.apply(&json!({"event": "scanning", "done": 1, "total": 4}));
        assert_eq!(status.line(true, &ready), "Checking folders…");
        assert_eq!(status.progress(&ready), Some(0.25));
        assert_eq!(status.snapshot(true, &ready)["activity"], "scanning");
        assert!(status.busy(&ready));
    }

    #[test]
    fn scanning_checked_only_then_sync_back_to_idle() {
        let ready = json!({"state": "ready"});
        let mut status = Status::default();
        // The producer's shape: `checked` (and its `done` alias) with no `total`.
        status
            .apply(&json!({"event": "scanning", "checked": 12, "root": "C:/docs", "code": false}));
        assert_eq!(status.activity, Activity::Scanning { done: 12, total: 0 });
        assert_eq!(status.line(true, &ready), "Checking folders…");
        status.apply(&json!({"event": "scanning", "checked": 3, "done": 99, "code": false}));
        assert_eq!(status.activity, Activity::Scanning { done: 3, total: 0 });
        status.apply(&json!({"event": "sync", "new": 0, "files": 1, "searchable": 1, "pending": 0, "unfinished": 0}));
        assert_eq!(status.activity, Activity::Idle);
    }

    #[test]
    fn numbers() {
        assert_eq!(number(0), "0");
        assert_eq!(number(999), "999");
        assert_eq!(number(1000), "1,000");
        assert_eq!(number(1234567), "1,234,567");
    }
}
