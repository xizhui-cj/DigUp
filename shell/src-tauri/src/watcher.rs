//! Watching the chosen folders: a change where indexing reads asks the index helper to sync, two seconds after the last
//! one (a camera import or an unzip is a burst of events); in code search's folders a minute after the code goes quiet
//! (ten at most), as on the Mac, so the code index doesn't follow every save. `notify` uses ReadDirectoryChangesW on Windows, inotify on
//! Linux, FSEvents on a Mac. Changes where the crawl never goes are passed over (the engine's `Rules.isWalked`): hidden
//! folders (a leading dot, or Windows' hidden flag, which AppData has), developer folders, `.noindex` folders, skipped
//! folders, and DigUp's own index. With a home folder chosen, other apps' caches would ask for a sync every few seconds.

use notify::{RecursiveMode, Watcher};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::time::Duration;

/// Folders the crawl never walks into, by name: the engine's `Rules.skippedFolderNames`.
const DEVELOPER_FOLDERS: [&str; 8] =
    ["node_modules", "bower_components", "venv", "site-packages", "__pycache__", "DerivedData", "Pods", "Carthage"];

pub struct FolderWatcher {
    _watcher: Option<notify::RecommendedWatcher>,
}

impl FolderWatcher {
    /// Watches `folders` (less `skipped` inside them); `changed` runs on the watcher's own thread after each burst of
    /// changes: once nothing has changed for `quiet`, or `longest` after the burst began. It gets the deduped paths
    /// that passed the walked check in that burst, and `full` when the system dropped events (an overflow, so
    /// `event.paths` is empty, or a notify error), meaning anything may have changed and the paths are not the
    /// whole story. With `expand_git_markers` (the code watcher only), a `.gitignore` expands to its folder and
    /// `.git/index` / `.git/info/exclude` to the repo root before the walked check, as the Mac watcher does
    /// (FolderWatcher.swift received): git's hidden rules affect their visible siblings. Dropping it stops.
    pub fn start(folders: &[PathBuf], skipped: Vec<PathBuf>, ignore: Option<PathBuf>, quiet: Duration, longest: Duration,
                 expand_git_markers: bool,
                 changed: impl Fn(Vec<PathBuf>, bool) + Send + 'static) -> FolderWatcher {
        let (sender, receiver) = mpsc::channel::<(Vec<PathBuf>, bool)>();
        let roots = folders.to_vec();
        let watcher = notify::recommended_watcher(move |result: notify::Result<notify::Event>| {
            let event = match result {
                Ok(event) => event,
                // A watch error drops events we never see: anything may have changed.
                Err(_) => {
                    let _ = sender.send((Vec::new(), true));
                    return;
                }
            };
            if event.kind.is_access() {
                return;
            }
            // No paths: the system dropped events (an overflow), so anything may have changed.
            if event.paths.is_empty() {
                let _ = sender.send((Vec::new(), true));
                return;
            }
            let ours = |path: &PathBuf| ignore.as_ref().is_some_and(|folder| path.starts_with(folder));
            let paths: Vec<PathBuf> = event.paths.iter().filter_map(|path| {
                let path = if expand_git_markers { expand_git_marker(path) } else { path.clone() };
                (!ours(&path) && walked(&path, &roots, &skipped)).then_some(path)
            }).collect();
            if !paths.is_empty() {
                let _ = sender.send((paths, false));
            }
        });
        let mut watcher = match watcher {
            Ok(watcher) => watcher,
            Err(error) => {
                eprintln!("digup-shell: can't watch folders: {error}");
                return FolderWatcher { _watcher: None };
            }
        };
        for folder in folders {
            if let Err(error) = watcher.watch(folder, RecursiveMode::Recursive) {
                eprintln!("digup-shell: can't watch {}: {error}", folder.display());
            }
        }
        std::thread::spawn(move || {
            while let Ok((first, first_full)) = receiver.recv() {
                let mut paths: HashSet<PathBuf> = first.into_iter().collect();
                let mut full = first_full;
                let began = std::time::Instant::now();
                while began.elapsed() < longest {
                    match receiver.recv_timeout(quiet) {
                        Ok((batch, batch_full)) => {
                            full |= batch_full;
                            paths.extend(batch);
                        }
                        Err(_) => break,
                    }
                }
                // A dropped event anywhere in the burst makes the accumulated paths incomplete: report a full sync.
                changed(if full { Vec::new() } else { paths.into_iter().collect() }, full);
            }
        });
        FolderWatcher { _watcher: Some(watcher) }
    }
}

/// The folder a git marker affects, for the code watcher only (FolderWatcher.swift received, lines 51-54): a
/// `.gitignore` or `.git` changes how its siblings are read, so its parent; `.git/info/exclude` and `.git/index`
/// live inside `.git`, so the repo root (`.git`'s parent). Anything else is itself. Expansion is component-based,
/// never string-based, so separators are not guessed.
fn expand_git_marker(path: &Path) -> PathBuf {
    let name = path.file_name().and_then(|name| name.to_str());
    if matches!(name, Some(".gitignore" | ".git")) {
        return path.parent().filter(|parent| !parent.as_os_str().is_empty()).map(Path::to_path_buf)
            .unwrap_or_else(|| path.to_path_buf());
    }
    let parts: Vec<&str> = path.components().map(|part| part.as_os_str().to_str().unwrap_or("")).collect();
    let strip = if parts.ends_with(&[".git", "info", "exclude"]) {
        Some(3)
    } else if parts.ends_with(&[".git", "index"]) {
        Some(2)
    } else {
        None
    };
    match strip {
        Some(strip) => {
            let mut expanded = path.to_path_buf();
            for _ in 0..strip {
                if !expanded.pop() {
                    break;
                }
            }
            expanded
        }
        None => path.to_path_buf(),
    }
}

/// The crawl reads `path`: it's inside a chosen folder, and nothing on the way to it from there is skipped. A skipped
/// folder counts only inside the chosen folders that contain it (one chosen inside it is read whole).
fn walked(path: &Path, roots: &[PathBuf], skipped: &[PathBuf]) -> bool {
    roots.iter().any(|root| {
        let Ok(below) = path.strip_prefix(root) else { return false };
        let mut folder = root.clone();
        below.components().all(|part| {
            folder.push(part);
            let name = part.as_os_str().to_string_lossy();
            !(name.starts_with('.')
                || DEVELOPER_FOLDERS.contains(&name.as_ref())
                || name.ends_with(".noindex")
                || skipped.contains(&folder)
                || hidden(&folder))
        })
    })
}

/// Windows' hidden flag; elsewhere a leading dot is the rule, checked above.
#[cfg(windows)]
fn hidden(path: &Path) -> bool {
    use std::os::windows::fs::MetadataExt;
    const FILE_ATTRIBUTE_HIDDEN: u32 = 0x2;
    std::fs::symlink_metadata(path).is_ok_and(|metadata| metadata.file_attributes() & FILE_ATTRIBUTE_HIDDEN != 0)
}

#[cfg(not(windows))]
fn hidden(_: &Path) -> bool {
    false
}

#[cfg(test)]
mod tests {
    use super::{expand_git_marker, walked};
    use std::path::PathBuf;

    #[test]
    fn walks_where_the_crawl_goes() {
        let home = PathBuf::from("/home/me");
        let roots = vec![home.clone(), home.join("Pictures/.private/shared")];
        let skipped = vec![home.join("Music"), home.join("Music/Mixes")];
        let read = |path: &str| walked(&home.join(path), &roots, &skipped);
        assert!(read("Documents/notes.md"));
        assert!(!read(".cache/thumbnails/x.png"));
        assert!(!read("code/app/node_modules/pkg/index.js"));
        assert!(!read("Archive.noindex/old.pdf"));
        assert!(!read("Music/song.mp3"));
        assert!(!read("Music/Mixes/one.mp3"));
        // A folder chosen inside a hidden or skipped one is read whole.
        assert!(read("Pictures/.private/shared/photo.jpg"));
        assert!(!walked(&PathBuf::from("/elsewhere/file.txt"), &roots, &skipped));
    }

    #[test]
    fn gitignore_and_dot_git_expand_to_parent() {
        let home = PathBuf::from("/home/me");
        assert_eq!(expand_git_marker(&home.join("code/app/.gitignore")), home.join("code/app"));
        assert_eq!(expand_git_marker(&home.join("code/app/.git")), home.join("code/app"));
    }

    #[test]
    fn git_index_and_exclude_expand_to_repo_root() {
        let home = PathBuf::from("/home/me");
        assert_eq!(expand_git_marker(&home.join("code/app/.git/index")), home.join("code/app"));
        assert_eq!(expand_git_marker(&home.join("code/app/.git/info/exclude")), home.join("code/app"));
    }

    #[test]
    fn expanded_marker_still_filtered_under_hidden_folder() {
        let home = PathBuf::from("/home/me");
        let roots = vec![home.clone()];
        let skipped: Vec<PathBuf> = Vec::new();
        // Expansion happens before walked(): a repo under a hidden folder stays hidden.
        assert!(!walked(&expand_git_marker(&home.join(".cache/repo/.gitignore")), &roots, &skipped));
        assert!(!walked(&expand_git_marker(&home.join(".cache/repo/.git/index")), &roots, &skipped));
        // The visible pair: the markers themselves are dotfiles the crawl never walks to, their folders are read.
        assert!(!walked(&home.join("code/app/.gitignore"), &roots, &skipped));
        assert!(walked(&expand_git_marker(&home.join("code/app/.gitignore")), &roots, &skipped));
        assert!(walked(&expand_git_marker(&home.join("code/app/.git/index")), &roots, &skipped));
    }

    #[test]
    fn non_marker_path_is_unchanged_and_walked() {
        // package.json reports as itself; the engine widens a project marker's scope, watcher does not pre-judge it.
        let home = PathBuf::from("/home/me");
        let path = home.join("code/app/package.json");
        assert_eq!(expand_git_marker(&path), path);
        assert!(walked(&path, &[home], &[]));
    }
}
