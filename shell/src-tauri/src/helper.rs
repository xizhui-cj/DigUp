//! DigUp's helper processes, which do all the work: `digup search-service` answers the panel (a JSON request per line
//! in, the reply on a line out with the request's id; lines without an id are events), and `digup index-service` keeps
//! the index current (commands in, events out) and exits when it's done. Sources/digup has both protocols. Each one's
//! output is read on a thread of its own, which waits for the process when its output ends, so none is left a zombie.

use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs::OpenOptions;
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::oneshot;

type EventSink = Arc<dyn Fn(Value) + Send + Sync>;

/// How a helper is started.
#[derive(Clone)]
pub struct Launch {
    pub program: PathBuf,
    pub args: Vec<String>,
    pub env: Vec<(String, String)>,
    /// Where its standard error goes (llama.cpp and the helper write their warnings there).
    pub log: Option<PathBuf>,
    /// Work in the background (indexing, the download): below the person's own programs for the processor.
    pub background: bool,
}

impl Launch {
    fn spawn(&self) -> Result<(Child, ChildStdin, ChildStdout), String> {
        let mut command = Command::new(&self.program);
        command
            .args(&self.args)
            .envs(self.env.iter().map(|(key, value)| (key, value)))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(match self.log.as_ref().and_then(|path| OpenOptions::new().create(true).append(true).open(path).ok()) {
                Some(file) => Stdio::from(file),
                None => Stdio::null(),
            });
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            // CREATE_NO_WINDOW (no console flashes up), and BELOW_NORMAL_PRIORITY_CLASS for background work.
            command.creation_flags(0x0800_0000 | if self.background { 0x0000_4000 } else { 0 });
        }
        #[cfg(unix)]
        if self.background {
            use std::os::unix::process::CommandExt;
            // SAFETY: nice() only changes the new process's own priority, between fork and exec.
            unsafe {
                command.pre_exec(|| {
                    libc::nice(10);
                    Ok(())
                });
            }
        }
        let mut child = command.spawn().map_err(|error| format!("can't start {}: {error}", self.program.display()))?;
        #[cfg(windows)]
        job::add(&child);
        let stdin = child.stdin.take().ok_or("no stdin")?;
        let stdout = child.stdout.take().ok_or("no stdout")?;
        Ok((child, stdin, stdout))
    }
}

/// A process started apart from the helpers here (the speed check, folder estimates): on Windows it joins their job, so it
/// ends with DigUp, and with them before an update's installer runs.
pub fn adopt(child: &Child) {
    #[cfg(windows)]
    job::add(child);
    #[cfg(not(windows))]
    let _ = child;
}

/// Before an update's installer replaces the helper's files (Windows, where a running program's files can't be
/// replaced): every process in the job ends, and is gone, within five seconds.
pub fn end_all() {
    #[cfg(windows)]
    job::end_all();
}

/// Asks the process to stop (`farewell` on stdin, then stdin closed), and ends it if it hasn't within two seconds.
fn stop(mut child: Child, mut stdin: ChildStdin, farewell: &str) {
    let _ = writeln!(stdin, "{farewell}").and_then(|_| stdin.flush());
    drop(stdin);
    for _ in 0..40 {
        if matches!(child.try_wait(), Ok(Some(_))) {
            return;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    let _ = child.kill();
    let _ = child.wait();
}

/// Each helper started gets a number, so the thread reading it knows whether its slot still holds it or a newer one.
static STARTED: AtomicU64 = AtomicU64::new(1);

/// A helper whose output ended is on its way out: waits for it (up to five seconds) and gives its exit code.
fn reap(child: &mut Child) -> Option<i32> {
    for _ in 0..100 {
        match child.try_wait() {
            Ok(Some(status)) => return status.code(),
            Ok(None) => std::thread::sleep(Duration::from_millis(50)),
            Err(_) => return None,
        }
    }
    None
}

/// `digup search-service`: started on the first request, and again after it died.
pub struct SearchService {
    launch: Launch,
    running: Arc<Mutex<Option<Searching>>>,
    next_id: AtomicU64,
    on_event: EventSink,
}

struct Searching {
    child: Child,
    stdin: ChildStdin,
    number: u64,
    /// Replies still to come, by request id. Each process has its own, so one that dies fails only its own requests.
    pending: Arc<Mutex<HashMap<u64, oneshot::Sender<Value>>>>,
}

impl SearchService {
    pub fn new(launch: Launch, on_event: impl Fn(Value) + Send + Sync + 'static) -> SearchService {
        SearchService {
            launch,
            running: Arc::default(),
            next_id: AtomicU64::new(1),
            on_event: Arc::new(on_event),
        }
    }

    /// Sends a request and waits for its reply.
    pub async fn ask(&self, mut request: Value) -> Result<Value, String> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        request["id"] = json!(id);
        let reply = self.send(id, &request)?;
        let reply = reply.await.map_err(|_| "DigUp's helper stopped".to_string())?;
        match reply.get("ok") {
            Some(Value::Bool(false)) => Err(reply["error"].as_str().unwrap_or("the helper failed").to_string()),
            _ => Ok(reply),
        }
    }

    fn send(&self, id: u64, request: &Value) -> Result<oneshot::Receiver<Value>, String> {
        let mut running = self.running.lock().unwrap();
        if let Some(searching) = running.as_mut() {
            if !matches!(searching.child.try_wait(), Ok(None)) {
                *running = None;
            }
        }
        if running.is_none() {
            *running = Some(self.start()?);
        }
        let searching = running.as_mut().unwrap();
        let (sender, receiver) = oneshot::channel();
        searching.pending.lock().unwrap().insert(id, sender);
        if let Err(error) = writeln!(searching.stdin, "{request}").and_then(|_| searching.stdin.flush()) {
            searching.pending.lock().unwrap().remove(&id);
            *running = None;
            return Err(format!("DigUp's helper isn't answering: {error}"));
        }
        Ok(receiver)
    }

    fn start(&self) -> Result<Searching, String> {
        let (child, stdin, stdout) = self.launch.spawn()?;
        let number = STARTED.fetch_add(1, Ordering::Relaxed);
        let pending: Arc<Mutex<HashMap<u64, oneshot::Sender<Value>>>> = Arc::default();
        let (replies, on_event, slot) = (pending.clone(), self.on_event.clone(), self.running.clone());
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                let Ok(message) = serde_json::from_str::<Value>(&line) else { continue };
                match message.get("id").and_then(Value::as_u64) {
                    Some(id) => {
                        if let Some(sender) = replies.lock().unwrap().remove(&id) {
                            let _ = sender.send(message);
                        }
                    }
                    None => on_event(message),
                }
            }
            // Gone: its waiting requests fail (their senders drop here), and the next request starts another.
            replies.lock().unwrap().clear();
            let mut slot = slot.lock().unwrap();
            if slot.as_ref().is_some_and(|searching| searching.number == number) {
                if let Some(mut searching) = slot.take() {
                    reap(&mut searching.child);
                }
            }
            drop(slot);
            on_event(json!({"event": "exit"}));
        });
        Ok(Searching { child, stdin, number, pending })
    }

    pub fn stop(&self) {
        if let Some(searching) = self.running.lock().unwrap().take() {
            stop(searching.child, searching.stdin, &json!({"op": "quit"}).to_string());
        }
    }
}

/// `digup index-service`: syncs the index with the folders, indexes what's new, and exits once it's done (after a
/// minute with nothing to do). `run` starts it, asks the running one to sync again, or, when the folders changed (another
/// launch), starts it over with them. When it ends by itself, `on_event` gets {"event": "ended", "status": its exit
/// code, "owed": whether a sync asked of it never started}; one stopped here doesn't report.
pub struct IndexService {
    running: Arc<Mutex<Option<Indexing>>>,
    on_event: EventSink,
}

struct Indexing {
    child: Child,
    stdin: ChildStdin,
    args: Vec<String>,
    number: u64,
    /// Asked to sync, and it hasn't started that sync yet: owed if it exits first (it was leaving as it was asked).
    owed: bool,
}

/// The command line for `readCommands` (Sources/digup/IndexService.swift:352-365): bare `sync` / `sync code` is a
/// full sync, `sync {json}` / `sync code {json}` a scoped one. Paths go out with `/` only: the engine's crawl
/// spelling joins with `/` and checks `isInside` against `folder + "/"` (FolderSelection.swift:95-97,176-183),
/// while notify hands us `\`. An empty slice is a full sync here, never `sync []` (which the engine would read as
/// "sync nothing": Indexer.swift:92). Empty entries are dropped, and if nothing is left the bare sync goes out
/// (never `sync [""]`); duplicates are dropped (first spelling wins); the watcher's debounce already dedupes, this
/// keeps the contract when called with paths from anywhere else.
fn sync_line(paths: Option<&[PathBuf]>, code: bool) -> String {
    match paths {
        Some(paths) if !paths.is_empty() => {
            let mut seen: HashSet<String> = HashSet::new();
            let mut strings: Vec<String> = Vec::new();
            for path in paths {
                let string = path.display().to_string().replace('\\', "/");
                if !string.is_empty() && seen.insert(string.clone()) {
                    strings.push(string);
                }
            }
            if strings.is_empty() {
                if code { "sync code".to_string() } else { "sync".to_string() }
            } else {
                let encoded = json!(strings).to_string();
                if code { format!("sync code {encoded}") } else { format!("sync {encoded}") }
            }
        }
        _ if code => "sync code".to_string(),
        _ => "sync".to_string(),
    }
}

impl IndexService {
    pub fn new(on_event: impl Fn(Value) + Send + Sync + 'static) -> IndexService {
        IndexService { running: Arc::default(), on_event: Arc::new(on_event) }
    }

    pub fn run(&self, launch: &Launch) -> Result<(), String> {
        self.run_with_paths(launch, None)
    }

    /// Like `run`, but a running helper with the same args gets a scoped sync of `paths` (`sync {json}`, the
    /// protocol in Sources/digup/IndexService.swift readCommands); `None` (a full sync) or an empty slice gets the
    /// bare `sync`, exactly as `run` sends. A helper that isn't running, or runs with other args, is (re)started
    /// below and its first sync is a full one, so no path command is sent to it then.
    pub fn run_with_paths(&self, launch: &Launch, paths: Option<&[PathBuf]>) -> Result<(), String> {
        let mut running = self.running.lock().unwrap();
        if let Some(indexing) = running.as_mut() {
            if matches!(indexing.child.try_wait(), Ok(None)) && indexing.args == launch.args {
                indexing.owed = true;
                let line = sync_line(paths, false);
                return writeln!(indexing.stdin, "{line}").and_then(|_| indexing.stdin.flush()).map_err(|e| e.to_string());
            }
        }
        // Gone, or other folders: (stop it and) start anew.
        if let Some(Indexing { child, stdin, .. }) = running.take() {
            stop(child, stdin, "stop");
        }
        let (child, stdin, stdout) = launch.spawn()?;
        let number = STARTED.fetch_add(1, Ordering::Relaxed);
        let (on_event, slot) = (self.on_event.clone(), self.running.clone());
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
                if event["event"] == "sync" {
                    if let Some(indexing) = slot.lock().unwrap().as_mut().filter(|indexing| indexing.number == number) {
                        indexing.owed = false;
                    }
                }
                on_event(event);
            }
            let mut slot = slot.lock().unwrap();
            if slot.as_ref().is_some_and(|indexing| indexing.number == number) {
                if let Some(mut indexing) = slot.take() {
                    drop(slot);
                    let status = reap(&mut indexing.child);
                    on_event(json!({"event": "ended", "status": status, "owed": indexing.owed}));
                }
            }
        });
        *running = Some(Indexing { child, stdin, args: launch.args.clone(), number, owed: false });
        Ok(())
    }

    /// Code search's folders changed: the running helper syncs the code index (`run` would sync the main one), or one
    /// starts (it syncs both).
    pub fn sync_code(&self, launch: &Launch) -> Result<(), String> {
        self.sync_code_with_paths(launch, None)
    }

    /// Like `sync_code`, but a running helper with the same args gets `sync code {json}` for `paths`; `None` or an
    /// empty slice gets the bare `sync code`. Not running (or other args): falls back to `run`, whose new process
    /// syncs both indexes in full.
    pub fn sync_code_with_paths(&self, launch: &Launch, paths: Option<&[PathBuf]>) -> Result<(), String> {
        {
            let mut running = self.running.lock().unwrap();
            if let Some(indexing) = running.as_mut() {
                if matches!(indexing.child.try_wait(), Ok(None)) && indexing.args == launch.args {
                    indexing.owed = true;
                    let line = sync_line(paths, true);
                    return writeln!(indexing.stdin, "{line}").and_then(|_| indexing.stdin.flush()).map_err(|e| e.to_string());
                }
            }
        }
        self.run(launch)
    }

    pub fn stop(&self) {
        if let Some(indexing) = self.running.lock().unwrap().take() {
            stop(indexing.child, indexing.stdin, "stop");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::sync_line;
    use std::path::PathBuf;

    #[test]
    fn sync_line_bare_for_none_and_empty() {
        assert_eq!(sync_line(None, false), "sync");
        assert_eq!(sync_line(Some(&[]), false), "sync");
        assert_eq!(sync_line(None, true), "sync code");
        assert_eq!(sync_line(Some(&[]), true), "sync code");
        // Empty entries are dropped; nothing left is a bare sync, never sync [""].
        assert_eq!(sync_line(Some(&[PathBuf::from("")]), false), "sync");
        assert_eq!(sync_line(Some(&[PathBuf::from("")]), true), "sync code");
    }

    #[test]
    fn sync_line_scoped_with_forward_slashes() {
        let paths = vec![
            PathBuf::from(r"C:\Users\me\Documents\notes.md"),
            PathBuf::from(r"C:\Users\me\code\app\src\main.rs"),
        ];
        assert_eq!(
            sync_line(Some(&paths), false),
            r#"sync ["C:/Users/me/Documents/notes.md","C:/Users/me/code/app/src/main.rs"]"#
        );
        assert_eq!(
            sync_line(Some(&paths), true),
            r#"sync code ["C:/Users/me/Documents/notes.md","C:/Users/me/code/app/src/main.rs"]"#
        );
        // Duplicates (after slash normalization) are sent once.
        let duplicated = vec![paths[0].clone(), paths[1].clone(), paths[0].clone()];
        assert_eq!(
            sync_line(Some(&duplicated), false),
            r#"sync ["C:/Users/me/Documents/notes.md","C:/Users/me/code/app/src/main.rs"]"#
        );
        // An empty entry among real paths is dropped, the rest still go scoped.
        let with_empty = vec![PathBuf::from(""), paths[0].clone()];
        assert_eq!(sync_line(Some(&with_empty), true), r#"sync code ["C:/Users/me/Documents/notes.md"]"#);
    }

    #[test]
    fn sync_code_with_paths_marks_owed_on_running_helper() {
        use super::{IndexService, Indexing, Launch};
        // A stand-in child that stays alive long enough to be asked, then is killed here.
        #[cfg(windows)]
        let launch = Launch { program: PathBuf::from("ping"), args: vec!["-n".into(), "31".into(), "127.0.0.1".into()],
                              env: Vec::new(), log: None, background: false };
        #[cfg(not(windows))]
        let launch = Launch { program: PathBuf::from("sleep"), args: vec!["30".into()], env: Vec::new(), log: None,
                              background: false };
        let service = IndexService::new(|_| {});
        let (child, stdin, _stdout) = launch.spawn().expect("stand-in child starts");
        *service.running.lock().unwrap() = Some(Indexing { child, stdin, args: launch.args.clone(), number: 0, owed: false });
        service.sync_code_with_paths(&launch, None).expect("sync code to the running helper");
        let owed = service.running.lock().unwrap().as_ref().is_some_and(|indexing| indexing.owed);
        if let Some(super::Indexing { mut child, stdin, .. }) = service.running.lock().unwrap().take() {
            drop(stdin);
            let _ = child.kill();
            let _ = child.wait();
        }
        assert!(owed, "sync_code_with_paths sets owed like run_with_paths");
    }
}

/// `digup download-model`: the model files, from the Hugging Face cache or downloaded with resume, each checked. One at
/// a time; `run` again while it runs does nothing. Its events ("progress", "done", "error"…) go to `on_event`.
pub struct ModelDownload {
    running: Arc<Mutex<Option<(Child, u64)>>>,
    on_event: EventSink,
}

impl ModelDownload {
    pub fn new(on_event: impl Fn(Value) + Send + Sync + 'static) -> ModelDownload {
        ModelDownload { running: Arc::default(), on_event: Arc::new(on_event) }
    }

    pub fn run(&self, launch: &Launch) -> Result<(), String> {
        let mut running = self.running.lock().unwrap();
        if let Some((child, _)) = running.as_mut() {
            if matches!(child.try_wait(), Ok(None)) {
                return Ok(());
            }
        }
        let (child, stdin, stdout) = launch.spawn()?;
        drop(stdin);
        let number = STARTED.fetch_add(1, Ordering::Relaxed);
        let (on_event, slot) = (self.on_event.clone(), self.running.clone());
        std::thread::spawn(move || {
            let mut ended = false;
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                if let Ok(event) = serde_json::from_str::<Value>(&line) {
                    ended |= event["event"] == "done" || event["event"] == "error";
                    on_event(event);
                }
            }
            let mut slot = slot.lock().unwrap();
            if slot.as_ref().is_some_and(|(_, started)| *started == number) {
                if let Some((mut child, _)) = slot.take() {
                    reap(&mut child);
                }
            }
            drop(slot);
            if !ended {
                // No final word: the helper died (after a finished file, on some Linux systems). What to make of it is
                // the app's call: the files may all be there.
                on_event(json!({"event": "stopped"}));
            }
        });
        *running = Some((child, number));
        Ok(())
    }

    pub fn stop(&self) {
        if let Some((mut child, _)) = self.running.lock().unwrap().take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

/// On Windows the helpers go into a job that closes with this process, so they end even if the shell crashes (on Linux
/// and macOS the helpers watch their parent themselves: `ParentWatch` in Sources/digup). Their own children follow
/// them into it.
#[cfg(windows)]
mod job {
    use std::os::windows::io::AsRawHandle;
    use std::sync::OnceLock;
    use windows_sys::Win32::Foundation::HANDLE;
    use windows_sys::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JobObjectBasicAccountingInformation, JobObjectExtendedLimitInformation,
        QueryInformationJobObject, SetInformationJobObject, TerminateJobObject, JOBOBJECT_BASIC_ACCOUNTING_INFORMATION,
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
    };

    struct Job(HANDLE);
    // SAFETY: a job's handle may be used from any thread; it's never closed (the system closes it with this process).
    unsafe impl Send for Job {}
    unsafe impl Sync for Job {}

    fn job() -> Option<&'static Job> {
        static JOB: OnceLock<Option<Job>> = OnceLock::new();
        JOB.get_or_init(|| unsafe {
            let handle = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if handle.is_null() {
                return None;
            }
            let mut limits: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = std::mem::zeroed();
            limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            let set = SetInformationJobObject(handle, JobObjectExtendedLimitInformation,
                                              &limits as *const _ as *const _, std::mem::size_of_val(&limits) as u32);
            (set != 0).then_some(Job(handle))
        })
        .as_ref()
    }

    pub fn add(child: &std::process::Child) {
        if let Some(job) = job() {
            // SAFETY: both handles are valid: the job's for this process's life, the child's while `child` lives.
            unsafe { AssignProcessToJobObject(job.0, child.as_raw_handle() as HANDLE) };
        }
    }

    pub fn end_all() {
        let Some(job) = job() else { return };
        // SAFETY: the job's handle is valid for this process's life; `info` is the size the query is told.
        unsafe {
            TerminateJobObject(job.0, 1);
            for _ in 0..100 {
                let mut info: JOBOBJECT_BASIC_ACCOUNTING_INFORMATION = std::mem::zeroed();
                let asked = QueryInformationJobObject(job.0, JobObjectBasicAccountingInformation,
                                                      &mut info as *mut _ as *mut _, std::mem::size_of_val(&info) as u32,
                                                      std::ptr::null_mut());
                if asked == 0 || info.ActiveProcesses == 0 {
                    return;
                }
                std::thread::sleep(std::time::Duration::from_millis(50));
            }
        }
    }
}
