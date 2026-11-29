// Gatherable positions for the players' gatherable tracker (see WSGatherData.as in the mod).
//
// wsdsmaps.com publishes where every gatherable on the map is (from a survey of the whole map). WSDS downloads
// it at start and then every 12 hours into <ServerData>/Saved/WSDS/gatherables.txt; when it changed, the
// `gatherreload` admin command makes the running game read it again. Players' trackers then show the nearest
// gatherables of the tracked kinds anywhere on the map instead of only the ones loaded near them.

use crate::{info, load_config, now_secs, powershell, ps_quote, Shared, Sink, VERSION};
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

pub fn run(sink: Sink, s: Shared) {
    thread::sleep(Duration::from_secs(20));
    let mut next = 0u64;
    let mut failing = false;
    loop {
        let now = now_secs();
        if now >= next {
            let cfg = load_config(&s.paths);
            let dir = s.paths.control_dir(&cfg);
            let _ = fs::create_dir_all(&dir);
            let dest = dir.join("gatherables.txt");
            let tmp = dir.join("gatherables.download");
            match download(&url(), &tmp) {
                Ok(()) => {
                    let new = fs::read_to_string(&tmp).unwrap_or_default();
                    let _ = fs::remove_file(&tmp);
                    let n = count_points(&new);
                    if n == 0 {
                        info(&sink, &s, "wsdsmaps.com sent no usable gatherable positions. WSDS tries again in 30 minutes.");
                        next = now + RETRY;
                    } else {
                        if fs::read_to_string(&dest).unwrap_or_default() != new && fs::write(&dest, &new).is_ok() {
                            info(&sink, &s, &format!("Gatherable positions updated from wsdsmaps.com ({n} gatherables): players' gatherable trackers point at them anywhere on the map."));
                            s.inner.lock().unwrap().queue.push_back("gatherreload".into());
                        }
                        failing = false;
                        next = now + EVERY;
                    }
                }
                Err(e) => {
                    let _ = fs::remove_file(&tmp);
                    if !failing {
                        let have = if dest.exists() { "The last downloaded positions stay in use" } else { "Until then players' gatherable trackers show only gatherables loaded near them" };
                        info(&sink, &s, &format!("Could not download gatherable positions from wsdsmaps.com ({e}). {have}; WSDS tries again in 30 minutes."));
                    }
                    failing = true;
                    next = now + RETRY;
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
}
