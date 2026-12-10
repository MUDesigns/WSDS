// Gatherable positions for the players' gatherable tracker (see WSGatherData.as in the mod), and the map layer data
// (world.txt: chests, satchels and creature spawns with what they drop, see WSWorldLayers.as).
//
// wsdsmaps.com publishes where every gatherable on the map is (from a survey of the whole map). WSDS downloads
// it at start and then every 12 hours into <ServerData>/Saved/WSDS/gatherables.txt; when it changed, the
// `gatherreload` admin command makes the running game read it again. Players' trackers then show the nearest
// gatherables of the tracked kinds anywhere on the map instead of only the ones loaded near them.
//
// It also keeps unreleased.txt: the items that are in the game files but that nothing in the released game gives
// (wsdsmaps.com works this out for its wiki). The Give items list hides them unless "Show unreleased content" is on.

use crate::{info, load_config, now_secs, powershell, ps_quote, Shared, Sink, VERSION};
use std::collections::HashSet;
use std::fs;
use std::path::Path;
use std::thread;
use std::time::Duration;

const EVERY: u64 = 12 * 3600;
const RETRY: u64 = 30 * 60;

fn url() -> String {
    std::env::var("WSDS_GATHER_URL").ok().filter(|u| !u.trim().is_empty()).unwrap_or_else(|| "https://wsdsmaps.com/data/gatherables.txt".into())
}

fn download(url: &str, dest: &Path) -> Result<(), String> {
    let script = format!(
        "$ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol='Tls12';\
         Invoke-WebRequest -UseBasicParsing -TimeoutSec 120 -UserAgent 'WSDS/{VERSION}' '{}' -OutFile '{}'",
        ps_quote(url),
        ps_quote(&dest.to_string_lossy())
    );
    let out = powershell(&script).map_err(|e| e.to_string())?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).lines().next().unwrap_or("").trim().to_string());
    }
    Ok(())
}

/// Number of gatherables in a downloaded file, 0 when it is not a positions file (an error page, say).
pub fn count_points(text: &str) -> usize {
    let mut kinds = 0;
    let mut points = 0;
    for line in text.lines() {
        if line.starts_with("K|") {
            kinds += 1;
        } else if line.starts_with("P|") && line.split('|').count() >= 6 {
            points += 1;
        } else if !line.trim().is_empty() {
            return 0;
        }
    }
    if kinds == 0 {
        0
    } else {
        points
    }
}

/// Number of map layer entries in a downloaded world.txt, 0 when it is not one.
pub fn count_world(text: &str) -> usize {
    let mut header = false;
    let mut entries = 0;
    for line in text.lines() {
        if line.starts_with("W|") {
            header = true;
        } else if ["C|", "S|", "E|", "F|"].iter().any(|p| line.starts_with(p)) && line.split('|').count() >= 8 {
            entries += 1;
        } else if !line.trim().is_empty() {
            return 0;
        }
    }
    if header {
        entries
    } else {
        0
    }
}

/// The item tags in an unreleased.txt ("U|<date>|<count>", then one tag per line); None when it is not one.
pub fn parse_unreleased(text: &str) -> Option<HashSet<String>> {
    let mut lines = text.lines();
    if !lines.next()?.starts_with("U|") {
        return None;
    }
    let mut tags = HashSet::new();
    for line in lines.map(str::trim).filter(|l| !l.is_empty()) {
        if !line.starts_with("Items.") || line.contains(char::is_whitespace) {
            return None;
        }
        tags.insert(line.to_string());
    }
    Some(tags)
}

/// Entries in a downloaded unreleased.txt plus one (so a valid but empty list still counts), 0 when it is not one.
pub fn count_unreleased(text: &str) -> usize {
    parse_unreleased(text).map(|t| t.len() + 1).unwrap_or(0)
}

/// The list WSDS was built with, for before the first download.
const UNRELEASED_BUILT_IN: &str = include_str!("../unreleased.txt");

/// Unreleased item tags: the last download in `dir` (the server's Saved/WSDS folder), else the built-in list.
pub fn unreleased(dir: &Path) -> HashSet<String> {
    fs::read_to_string(dir.join("unreleased.txt"))
        .ok()
        .and_then(|t| parse_unreleased(&t))
        .or_else(|| parse_unreleased(UNRELEASED_BUILT_IN))
        .unwrap_or_default()
}

fn unreleased_url() -> String {
    std::env::var("WSDS_UNRELEASED_URL").ok().filter(|u| !u.trim().is_empty()).unwrap_or_else(|| "https://wsdsmaps.com/data/unreleased.txt".into())
}

fn world_url() -> String {
    std::env::var("WSDS_WORLD_URL").ok().filter(|u| !u.trim().is_empty()).unwrap_or_else(|| "https://wsdsmaps.com/data/world.txt".into())
}

/// One data file from wsdsmaps.com: where it goes, how to check it, what the game is told when it changed.
struct DataFile {
    url: fn() -> String,
    file: &'static str,
    count: fn(&str) -> usize,
    reload: &'static str,
    updated: &'static str,
    missing: &'static str,
    next: u64,
    failing: bool,
}

pub fn run(sink: Sink, s: Shared) {
    thread::sleep(Duration::from_secs(20));
    let mut files = [
        DataFile {
            url,
            file: "gatherables.txt",
            count: count_points,
            reload: "gatherreload",
            updated: "Gatherable positions updated from wsdsmaps.com ({n} gatherables): players' gatherable trackers point at them anywhere on the map.",
            missing: "gatherable positions|players' gatherable trackers show only gatherables loaded near them",
            next: 0,
            failing: false,
        },
        DataFile {
            url: world_url,
            file: "world.txt",
            count: count_world,
            reload: "worldreload",
            updated: "Map layer data updated from wsdsmaps.com ({n} chests, satchels and creature spawns): players' world maps can show them with their loot.",
            missing: "map layer data|players' world maps show only the dungeons",
            next: 0,
            failing: false,
        },
        DataFile {
            url: unreleased_url,
            file: "unreleased.txt",
            count: count_unreleased,
            reload: "",
            updated: "List of unreleased items updated from wsdsmaps.com: Give items hides them unless Settings > Advanced > Show unreleased content is on.",
            missing: "the list of unreleased items|Give items uses the list WSDS came with",
            next: 0,
            failing: false,
        },
    ];
    loop {
        let now = now_secs();
        for f in files.iter_mut() {
            if now < f.next {
                continue;
            }
            let cfg = load_config(&s.paths);
            let dir = s.paths.control_dir(&cfg);
            let _ = fs::create_dir_all(&dir);
            let dest = dir.join(f.file);
            let tmp = dir.join(format!("{}.download", f.file));
            let (what, without) = f.missing.split_once('|').unwrap_or((f.missing, ""));
            match download(&(f.url)(), &tmp) {
                Ok(()) => {
                    let new = fs::read_to_string(&tmp).unwrap_or_default();
                    let _ = fs::remove_file(&tmp);
                    let n = (f.count)(&new);
                    if n == 0 {
                        info(&sink, &s, &format!("wsdsmaps.com sent no usable {what}. WSDS tries again in 30 minutes."));
                        f.next = now + RETRY;
                    } else {
                        if fs::read_to_string(&dest).unwrap_or_default() != new && fs::write(&dest, &new).is_ok() {
                            info(&sink, &s, &f.updated.replace("{n}", &n.to_string()));
                            if !f.reload.is_empty() {
                                s.inner.lock().unwrap().queue.push_back(f.reload.into());
                            }
                        }
                        f.failing = false;
                        f.next = now + EVERY;
                    }
                }
                Err(e) => {
                    let _ = fs::remove_file(&tmp);
                    if !f.failing {
                        let have = if dest.exists() { format!("The last downloaded {what} stay in use") } else { format!("Until then {without}") };
                        info(&sink, &s, &format!("Could not download {what} from wsdsmaps.com ({e}). {have}; WSDS tries again in 30 minutes."));
                    }
                    f.failing = true;
                    f.next = now + RETRY;
                }
            }
        }
        thread::sleep(Duration::from_secs(60));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_positions_files_only() {
        assert_eq!(count_points("K|pick:Items.Stone\nK|kind:Pine Tree\nP|0|1|2|3|BP_A\nP|1|4|5|6|BP_B\n"), 2);
        assert_eq!(count_points("K|pick:Items.Stone\r\nP|0|1|2|3|BP_A\r\n"), 1);
        assert_eq!(count_points("<html>Not found</html>"), 0);
        assert_eq!(count_points("P|0|1|2|3|BP_A\n"), 0);
        assert_eq!(count_points(""), 0);
    }

    #[test]
    fn reads_unreleased_lists_only() {
        let ok = "U|2026-12-10|2
Items.FamiliarAstriel
Items.Staff_Expert
";
        assert_eq!(count_unreleased(ok), 3);
        assert!(parse_unreleased(ok).unwrap().contains("Items.Staff_Expert"));
        assert_eq!(count_unreleased("U|2026-12-10|0
"), 1);
        assert_eq!(count_unreleased("<html>Not found</html>"), 0);
        assert_eq!(count_unreleased("U|x|1
<html>
"), 0);
        assert_eq!(count_unreleased(""), 0);
        assert!(parse_unreleased(UNRELEASED_BUILT_IN).is_some());
    }

    #[test]
    fn counts_world_files_only() {
        let ok = "W|1|2026-12-02
C|BP_A|1|2|3|Chest|t~/Game/X.X~0~100|
E|BP_S|1|2|3|500|60|/Game/F.F_C,1,2,3,|
";
        assert_eq!(count_world(ok), 2);
        assert_eq!(count_world("C|BP_A|1|2|3|Chest|loot|
"), 0);
        assert_eq!(count_world("<html>Not found</html>"), 0);
        assert_eq!(count_world(""), 0);
    }
}
