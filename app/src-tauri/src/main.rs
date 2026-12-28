// The Mac app's window. It came from ex_tauri's template; the parts this app
// doesn't use (Windows, Burrito, the tray, its notifications, desktop commands from
// the backend, the launch token) are left out.
use tauri::webview::PageLoadEvent;
use tauri::Manager;
use tauri_plugin_shell::process::{CommandChild, CommandEvent};
use tauri_plugin_shell::ShellExt;

use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::unix::process::CommandExt;
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

mod jobs;
mod mac;

const APP_NAME: &str = "Whittle Assistant";
const SIDECAR: &str = "whittle_assistant_app";

// Flipped to false when the app is quitting. The heartbeat stops with it.
static HEARTBEAT_ACTIVE: AtomicBool = AtomicBool::new(true);

// Set once the window has been pointed at a backend that answered. Before that
// a sidecar that exits is a failed start, and the startup page says so; after
// it, it is a backend that died under an open window, and it is restarted.
static BACKEND_READY: AtomicBool = AtomicBool::new(false);

// Set by the sidecar's Terminated event and cleared on every spawn, so a wait
// for the port gives up the moment the process it is waiting on is gone rather
// than at the deadline.
static SIDECAR_EXITED: AtomicBool = AtomicBool::new(false);

// One recovery at a time: the restart loop owns every respawn until it has a
// backend up again or gives up.
static RECOVERING: AtomicBool = AtomicBool::new(false);
static RESTARTS: AtomicU32 = AtomicU32::new(0);

// The quit sequence runs once, and the exit it ends with is let through.
static QUIT_STARTED: AtomicBool = AtomicBool::new(false);
static EXIT_READY: AtomicBool = AtomicBool::new(false);

// Set once the window's first page is drawn and the window shown.
static WINDOW_SHOWN: AtomicBool = AtomicBool::new(false);

static SIDECAR_PROCESS: Mutex<Option<SidecarProcess>> = Mutex::new(None);

const MAX_RESTARTS: u32 = 3;
// A backend that stayed up this long before dying gets a fresh set of restarts.
const STABLE_UPTIME: Duration = Duration::from_secs(60);
// Generous because the first launch pays for unpacking the release.
const STARTUP_DEADLINE: Duration = Duration::from_secs(120);
const QUIT_GRACE: Duration = Duration::from_secs(5);
const HEARTBEAT_INTERVAL: Duration = Duration::from_millis(100);
// How often the startup wait tries the port. The window shows the assistant this
// soon after the backend listens; a refused connect on 127.0.0.1 costs microseconds.
const STARTUP_POLL: Duration = Duration::from_millis(20);
// A heartbeat gap this much longer than the tick is reported. Half the
// ShutdownManager's 1500ms timeout, so a stall is on record before it matters.
const HEARTBEAT_LATE: Duration = Duration::from_millis(750);

// Namespaced, so no other menu item can be mistaken for it.
const QUIT_ID: &str = "ex_tauri:quit";

struct SidecarProcess {
    child: Option<CommandChild>,
    pid: u32,
    started: Instant,
}

impl Drop for SidecarProcess {
    fn drop(&mut self) {
        if let Some(child) = self.child.take() {
            let _ = child.kill();
        }
    }
}

fn main() {
    // A panic in setup or a callback otherwise ends the app with nothing in the
    // log — a packaged app has no terminal for the default hook to print to.
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        log::error!(target: "panic", "{}", info);
        default_hook(info);
    }));

    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            // Opening the app again brings the running one forward.
            show_main_window(app);
        }))
        .plugin(tauri_plugin_shell::init())
        .plugin(
            // The plugin's defaults keep one 40 KB file at TRACE level and delete
            // it when it fills, so a few minutes of webview tracing erased the
            // lines that explain why a backend stopped.
            tauri_plugin_log::Builder::new()
                .level(log::LevelFilter::Info)
                .max_file_size(5_000_000)
                .rotation_strategy(tauri_plugin_log::RotationStrategy::KeepSome(5))
                .timezone_strategy(tauri_plugin_log::TimezoneStrategy::UseLocal)
                .build(),
        )
        // Tauri v2 installs no default macOS menu, so Cmd+Q and copy and paste would be unbound.
        .menu(mac::menu)
        .plugin(tauri::plugin::Builder::<tauri::Wry>::new("mac").js_init_script(mac::init_script()).build())
        .setup(|app| {
            let port = resolve_port();
            let handle = app.handle().clone();
            mac::dress(&handle);
            jobs::start(&handle);
            // Everything after this runs on a worker thread. `setup` runs on the
            // main thread inside applicationDidFinishLaunching, so waiting for
            // the backend here froze the event loop until it bound its port — a
            // spinning cursor and a window that could not even be quit when it
            // never did.
            std::thread::spawn(move || {
                if let Err(reason) = launch_backend(&handle, port) {
                    log::error!(target: "sidecar", "did not start: {}", reason);
                    show_page(&handle, Page::StartFailed, &reason);
                    return;
                }
                BACKEND_READY.store(true, Ordering::SeqCst);
                start_heartbeat();
            });
            Ok(())
        })
        // The window stays hidden until its first page is drawn, or it shows as a bare pane.
        .on_page_load(|webview, payload| {
            if webview.label() != "main" {
                return;
            }
            match payload.event() {
                // The page being left still covers the glass, so nothing flashes.
                PageLoadEvent::Started if payload.url().scheme() == "http" => mac::show_glass(webview.app_handle()),
                PageLoadEvent::Finished if !WINDOW_SHOWN.swap(true, Ordering::SeqCst) => show_main_window(webview.app_handle()),
                _ => {}
            }
        })
        .on_menu_event(|app, event| {
            let id = event.id().as_ref();
            if id == QUIT_ID {
                quit(app);
            } else {
                mac::chosen(app, id);
            }
        })
        .on_window_event(|window, event| {
            match event {
                // Closing the main window quits the app. Settings only closes.
                tauri::WindowEvent::CloseRequested { api, .. } if window.label() == "main" => {
                    api.prevent_close();
                    quit(window.app_handle());
                }
                tauri::WindowEvent::Focused(true) => mac::refresh_accent(window),
                _ => {}
            }
        })
        .build(tauri::generate_context!())
        .expect("error while building tauri application")
        .run(|app_handle, event| match event {
            // The last window going, or an exit asked for in code: stop the
            // backend first. The exit quit() ends with is let through.
            tauri::RunEvent::ExitRequested { api, .. } => {
                if !EXIT_READY.load(Ordering::SeqCst) {
                    api.prevent_exit();
                    quit(app_handle);
                }
            }
            // Quit from the Dock, an AppleScript `quit`, logging out: macOS
            // terminates the app itself and Tauri only reports Exit, with no
            // ExitRequested to intercept. Stop the backend here, blocking —
            // the process is ending anyway — or it is left to notice the
            // heartbeat socket closing on its own.
            tauri::RunEvent::Exit => {
                if !EXIT_READY.load(Ordering::SeqCst) {
                    stop_sidecar();
                    stop_models();
                }
            }
            // Clicking the Dock icon brings the window back.
            #[cfg(target_os = "macos")]
            tauri::RunEvent::Reopen { .. } => show_main_window(app_handle),
            _ => {}
        });
}

fn show_main_window(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

// The one way out — the Quit item, closing the window and ExitRequested all
// come here. Off the main thread: stopping the backend means waiting for it,
// and doing that on the UI thread froze the window on every quit.
fn quit(app: &tauri::AppHandle) {
    if QUIT_STARTED.swap(true, Ordering::SeqCst) {
        return;
    }

    for window in app.webview_windows().values() {
        let _ = window.hide();
    }

    let app = app.clone();
    std::thread::spawn(move || {
        stop_sidecar();
        stop_models();
        EXIT_READY.store(true, Ordering::SeqCst);
        // exit() rather than process::exit: it runs RunEvent::Exit, so plugins
        // clean up after themselves and the webview flushes its storage.
        app.exit(0);
    });
}

// Uses EX_TAURI_PORT when set (mix ex_tauri.dev pins it to the configured dev
// port); otherwise asks the OS for a free ephemeral port so installed apps
// never collide with other services. The sidecar receives the choice via the
// PORT env var and the window navigates to it once the server is up.
fn resolve_port() -> u16 {
    if let Some(port) = std::env::var("EX_TAURI_PORT").ok().and_then(|value| value.parse().ok()) {
        return port;
    }

    std::net::TcpListener::bind(("127.0.0.1", 0))
        .and_then(|listener| listener.local_addr())
        .map(|addr| addr.port())
        .unwrap_or(4750)
}

// Where this launch's heartbeat socket lives. Per launch, and handed to the
// sidecar in the environment: a path named only for the app let a new window
// attach to an abandoned backend still listening on it. Short, because a Unix
// socket path must fit in 104 bytes and macOS's temp dir already takes ~50.
fn heartbeat_socket() -> std::path::PathBuf {
    std::env::temp_dir().join(format!("tauri_heartbeat_{}.sock", std::process::id()))
}

// Starts the backend and waits until it answers on `port`, then shows it.
fn launch_backend(app: &tauri::AppHandle, port: u16) -> Result<(), String> {
    spawn_sidecar(app, port)?;
    wait_for_backend(port)?;
    navigate_main_window(app, port);
    Ok(())
}

// An app opened from the Finder gets only the system's PATH. This adds where
// whittle is installed (~/.local/bin) and Homebrew's folders.
fn search_path() -> String {
    let path = std::env::var("PATH").unwrap_or_else(|_| "/usr/bin:/bin:/usr/sbin:/sbin".to_string());
    let mut dirs: Vec<String> = path.split(':').map(String::from).collect();
    let home = std::env::var("HOME").ok().map(|home| format!("{home}/.local/bin"));
    for dir in home.into_iter().chain(["/opt/homebrew/bin".to_string(), "/usr/local/bin".to_string()]) {
        if !dirs.contains(&dir) {
            dirs.push(dir);
        }
    }
    dirs.join(":")
}

fn spawn_sidecar(app: &tauri::AppHandle, port: u16) -> Result<(), String> {
    if !HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
        return Err("the app is quitting".to_string());
    }

    // Who the window is, and where its heartbeat goes. The sidecar's orphan and
    // live-shell checks ask about this pid rather than their parent.
    let mut env: HashMap<String, String> = HashMap::from([
        ("PORT".to_string(), port.to_string()),
        ("EX_TAURI_SHELL_PID".to_string(), std::process::id().to_string()),
        ("EX_TAURI_HEARTBEAT_SOCKET".to_string(), heartbeat_socket().to_string_lossy().into_owned()),
    ]);

    // Ampoule looks up the programs the backend may run (`whittle`, see ampoule.toml) on it.
    env.insert("PATH".to_string(), search_path());

    // The BEAM writes erl_crash.dump to its working directory, and an app
    // launched from Finder runs in `/`, which it cannot write: a backend that
    // crashed left no dump anywhere. Put it beside the app's log instead.
    if let Ok(dir) = app.path().app_log_dir() {
        let _ = std::fs::create_dir_all(&dir);
        env.insert("ERL_CRASH_DUMP".to_string(), dir.join("erl_crash.dump").to_string_lossy().into_owned());
    }

    // A packed sidecar takes a command and a view of the host (see
    // ampoule_args). The dev shim ignores `--no-halt`, as a release script would.
    let args = if sidecar_is_ampoule() { ampoule_args(&mut env) } else { vec!["--no-halt".to_string()] };

    // Its own process group, so the final kill takes everything with it: the
    // BEAM spawns ports, and the dev shim runs it under mix.
    let command = app
        .shell()
        .sidecar(SIDECAR)
        .map_err(|error| format!("the `{}` sidecar is missing from the app bundle ({})", SIDECAR, error))?
        .args(args)
        .envs(env)
        .set_process_group(true);

    SIDECAR_EXITED.store(false, Ordering::SeqCst);

    let (rx, child) = command
        .spawn()
        .map_err(|error| format!("the backend could not be started ({})", error))?;

    let pid = child.pid();
    log::info!(target: "sidecar", "started (pid {}, port {})", pid, port);

    if let Ok(mut guard) = SIDECAR_PROCESS.lock() {
        *guard = Some(SidecarProcess { child: Some(child), pid, started: Instant::now() });
    }

    tauri::async_runtime::spawn(watch_sidecar(app.clone(), rx, pid, port));
    Ok(())
}

// Everything the sidecar says, and its exit, goes to the app's log. Printing it
// went nowhere for an app launched from Finder, and an exit nobody recorded is
// how a backend once stopped under an open window with no trace of why.
async fn watch_sidecar(
    app: tauri::AppHandle,
    mut rx: tauri::async_runtime::Receiver<CommandEvent>,
    pid: u32,
    port: u16,
) {
    while let Some(event) = rx.recv().await {
        match event {
            CommandEvent::Stdout(bytes) => log_sidecar_line(&bytes, false),
            CommandEvent::Stderr(bytes) => log_sidecar_line(&bytes, true),
            CommandEvent::Error(error) => log::error!(target: "sidecar", "{}", error),
            CommandEvent::Terminated(exit) => {
                SIDECAR_EXITED.store(true, Ordering::SeqCst);
                let exit = describe_exit(exit.code, exit.signal);

                if !HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
                    log::info!(target: "sidecar", "{} (pid {})", exit, pid);
                    continue;
                }

                log::error!(target: "sidecar", "{} while the window is open (pid {})", exit, pid);

                if BACKEND_READY.load(Ordering::SeqCst) && !RECOVERING.swap(true, Ordering::SeqCst) {
                    let uptime = sidecar_uptime(pid);
                    let app = app.clone();
                    std::thread::spawn(move || recover_backend(&app, port, exit, uptime));
                }
            }
            _ => {}
        }
    }
}

// Whether the sidecar was packed by Ampoule; the dev shim was not. On arm64
// macOS from Ampoule 0.1.15 the payload is in a Mach-O section, `__SUI,__ampoule`,
// so the binary can be signed; before that, it followed the executable and the
// file ends with `AMPOULE1`. Reading only the trailer takes a 0.1.15 sidecar for
// the shim: it is started with `--no-halt` instead of its command, and exits.
fn sidecar_is_ampoule() -> bool {
    let Ok(exe) = std::env::current_exe() else { return false };
    let Ok(mut file) = std::fs::File::open(exe.with_file_name(SIDECAR)) else {
        return false;
    };
    ends_with_trailer(&mut file) || has_payload_section(&mut file)
}

fn ends_with_trailer(file: &mut std::fs::File) -> bool {
    let mut trailer = [0u8; 8];
    file.seek(SeekFrom::End(-8)).is_ok() && file.read_exact(&mut trailer).is_ok() && &trailer == b"AMPOULE1"
}

// A 64-bit Mach-O whose load commands declare section `__ampoule` in segment
// `__SUI`. Only the header and load commands are read, never the payload.
fn has_payload_section(file: &mut std::fs::File) -> bool {
    const MH_MAGIC_64: u32 = 0xfeed_facf;
    const LC_SEGMENT_64: u32 = 0x19;
    let u32_at = |b: &[u8], at: usize| -> Option<u32> { Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?)) };
    let named = |field: &[u8], name: &[u8]| -> bool {
        let end = field.iter().position(|&c| c == 0).unwrap_or(field.len());
        &field[..end] == name
    };

    let mut header = [0u8; 32];
    if file.seek(SeekFrom::Start(0)).is_err() || file.read_exact(&mut header).is_err() {
        return false;
    }
    let (Some(magic), Some(ncmds), Some(size)) = (u32_at(&header, 0), u32_at(&header, 16), u32_at(&header, 20)) else {
        return false;
    };
    // A real binary's load commands are a few KB; anything far larger is not one.
    if magic != MH_MAGIC_64 || size as usize > 1 << 20 {
        return false;
    }
    let mut cmds = vec![0u8; size as usize];
    if file.read_exact(&mut cmds).is_err() {
        return false;
    }

    let mut at = 0usize;
    for _ in 0..ncmds {
        let (Some(cmd), Some(len)) = (u32_at(&cmds, at), u32_at(&cmds, at + 4)) else {
            return false;
        };
        if cmd == LC_SEGMENT_64 {
            let nsects = u32_at(&cmds, at + 64).unwrap_or(0) as usize;
            for i in 0..nsects {
                let s = at + 72 + i * 80;
                if let Some(sect) = cmds.get(s..s + 32) {
                    if named(&sect[..16], b"__ampoule") && named(&sect[16..32], b"__SUI") {
                        return true;
                    }
                }
            }
        }
        if len < 8 {
            return false;
        }
        at += len as usize;
    }
    false
}

// An ampoule sidecar sees only its release, a private /tmp deleted when it
// exits, and what is mounted in. So: the heartbeat socket's directory is
// mounted at /run/ex_tauri and the sidecar is told the path inside it; the real
// home is mounted and named in EX_TAURI_HOME, since its own HOME is that /tmp;
// and EX_TAURI_HOST_OS names the OS, since it reports Linux on every host.
// ExTauri.ShutdownManager and ExTauri.Paths read all three.
fn ampoule_args(env: &mut HashMap<String, String>) -> Vec<String> {
    let mut mounts = Vec::new();

    let socket = heartbeat_socket();
    if let (Some(dir), Some(name)) = (socket.parent(), socket.file_name()) {
        mounts.push(format!("{}:/run/ex_tauri", dir.display()));
        env.insert("EX_TAURI_HEARTBEAT_SOCKET".to_string(), format!("/run/ex_tauri/{}", name.to_string_lossy()));
    }

    if let Ok(home) = std::env::var("HOME") {
        mounts.push(format!("{home}:{home}"));
        env.insert("EX_TAURI_HOME".to_string(), home);
    }

    env.insert("EX_TAURI_HOST_OS".to_string(), std::env::consts::OS.to_string());

    // ampoule writes its compiled engine to a cache on the first launch and
    // maps it from there afterwards, but never from a directory the app can
    // write: its default, under the home mounted above, is turned down and the
    // engine loaded in memory. CACHE_DIRECTORY is the first place its default
    // (`auto`) looks, so pointing it outside the home moves only the default:
    // `native_cache` in ampoule.toml, or AMPOULE_NATIVE_CACHE where the app is
    // launched, still wins.
    if std::env::var_os("CACHE_DIRECTORY").is_none() {
        if let Some(dir) = engine_cache_root() {
            env.insert("CACHE_DIRECTORY".to_string(), dir);
        }
    }

    vec!["--mount".to_string(), mounts.join(","), "start".to_string()]
}

// The per-user cache directory macOS keeps outside the home
// (/var/folders/…/C), beside the temp dir rather than inside it: the heartbeat
// socket's directory, mounted above, is the temp dir.
fn engine_cache_root() -> Option<String> {
    let out = std::process::Command::new("/usr/bin/getconf")
        .arg("DARWIN_USER_CACHE_DIR")
        .output()
        .ok()
        .filter(|out| out.status.success())?;
    let dir = String::from_utf8(out.stdout).ok()?;
    let dir = dir.trim().trim_end_matches('/');
    dir.starts_with('/').then(|| dir.to_string())
}

fn describe_exit(code: Option<i32>, signal: Option<i32>) -> String {
    match (code, signal) {
        (Some(code), _) => format!("the backend exited with code {}", code),
        (None, Some(signal)) => format!("the backend was killed by signal {}", signal),
        (None, None) => "the backend exited".to_string(),
    }
}

fn sidecar_uptime(pid: u32) -> Duration {
    SIDECAR_PROCESS
        .lock()
        .ok()
        .and_then(|guard| guard.as_ref().filter(|process| process.pid == pid).map(|process| process.started.elapsed()))
        .unwrap_or_default()
}

// Restarts a backend that died under an open window, on the same port so the
// window's URL stays good: up to MAX_RESTARTS times with backoff, then a page
// that says what happened instead of a window polling a dead port.
fn recover_backend(app: &tauri::AppHandle, port: u16, exit: String, uptime: Duration) {
    if uptime >= STABLE_UPTIME {
        RESTARTS.store(0, Ordering::SeqCst);
    }

    let mut last = exit;

    while HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
        let attempt = RESTARTS.fetch_add(1, Ordering::SeqCst) + 1;

        if attempt > MAX_RESTARTS {
            log::error!(target: "sidecar", "giving up after {} restarts", MAX_RESTARTS);
            show_page(
                app,
                Page::Stopped,
                &format!("{}, and it stopped again after each of {} restarts.", last, MAX_RESTARTS),
            );
            break;
        }

        show_page(app, Page::Restarting, &format!("{}. Restart {} of {}.", last, attempt, MAX_RESTARTS));
        std::thread::sleep(Duration::from_secs(1 << (attempt - 1)));

        // Whatever the dead backend left in its process group goes first.
        if let Ok(mut guard) = SIDECAR_PROCESS.lock() {
            guard.take();
        }

        match launch_backend(app, port) {
            Ok(()) => {
                log::info!(target: "sidecar", "restarted (attempt {})", attempt);
                break;
            }
            Err(reason) => {
                log::error!(target: "sidecar", "restart {} failed: {}", attempt, reason);
                last = reason;
            }
        }
    }

    RECOVERING.store(false, Ordering::SeqCst);
}

// Elixir's console logger writes the level in brackets; carrying it over makes
// an [error] from the backend an ERROR in the app's log too. Colour codes are
// stripped — they are noise in a file.
fn log_sidecar_line(bytes: &[u8], stderr: bool) {
    let line = strip_ansi(&String::from_utf8_lossy(bytes));
    let line = line.trim_end();
    if line.is_empty() {
        return;
    }

    let level = if ["[error]", "[critical]", "[alert]", "[emergency]"].iter().any(|tag| line.contains(tag)) {
        log::Level::Error
    } else if line.contains("[warning]") || line.contains("[warn]") || stderr {
        log::Level::Warn
    } else if line.contains("[debug]") {
        log::Level::Debug
    } else {
        log::Level::Info
    };

    log::log!(target: "sidecar", level, "{}", line);
}

fn strip_ansi(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars();
    while let Some(c) = chars.next() {
        if c == '\u{1b}' {
            // CSI: ESC [ parameters... final byte in @..~
            if chars.next() == Some('[') {
                for c in chars.by_ref() {
                    if ('@'..='~').contains(&c) {
                        break;
                    }
                }
            }
        } else {
            out.push(c);
        }
    }
    out
}

// Gives up the moment the sidecar exits instead of at the deadline, and does
// not mistake a server that is already on the port for ours when ours is gone.
fn wait_for_backend(port: u16) -> Result<(), String> {
    let addr = format!("127.0.0.1:{}", port);
    let deadline = Instant::now() + STARTUP_DEADLINE;
    log::info!(target: "sidecar", "waiting for the backend on {}", addr);

    while Instant::now() < deadline {
        if SIDECAR_EXITED.load(Ordering::SeqCst) {
            return Err("the backend exited while starting".to_string());
        }
        if answers_health(&addr) {
            return Ok(());
        }
        std::thread::sleep(STARTUP_POLL);
    }

    Err(format!(
        "the backend never listened on {} within {} seconds",
        addr,
        STARTUP_DEADLINE.as_secs()
    ))
}

// Whether the assistant answers /health there. Not just a port that takes a
// connection: the backend opens and closes the port once while it checks it is
// free, before it serves, and a window sent there then would load nothing.
fn answers_health(addr: &str) -> bool {
    let Ok(mut stream) = std::net::TcpStream::connect(addr) else {
        return false;
    };
    let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
    let request = format!("GET /health HTTP/1.1\r\nHost: {}\r\nConnection: close\r\n\r\n", addr);
    if stream.write_all(request.as_bytes()).is_err() {
        return false;
    }
    let mut reply = String::new();
    let _ = stream.read_to_string(&mut reply);
    reply.starts_with("HTTP/1.1 200") && reply.contains("whittle-assistant")
}

// Points the window at the port actually in use. When the OS assigned a free
// port (production), the compile-time URL in tauri.conf.json is wrong — and
// even in dev this reload recovers the webview if it raced the server boot.
fn navigate_main_window(app: &tauri::AppHandle, port: u16) {
    mac::serving_on(port);
    mac::open(app, &jobs::opening());
}

// Stops the backend: SIGTERM to the BEAM itself so it shuts down cleanly, then
// the whole process group.
fn stop_sidecar() {
    HEARTBEAT_ACTIVE.store(false, Ordering::SeqCst);

    let process = SIDECAR_PROCESS.lock().ok().and_then(|mut guard| guard.take());

    if let Some(mut process) = process {
        // The pid we spawned may be a launcher, such as the dev shim's mix,
        // that doesn't pass SIGTERM on: signal the BEAM, and the launcher follows it.
        let beam = beam_pid(process.pid).unwrap_or(process.pid);
        log::info!(target: "sidecar", "stopping (pid {})", beam);
        let _ = std::process::Command::new("kill").args(["-TERM", &beam.to_string()]).output();

        if !wait_until(QUIT_GRACE, || SIDECAR_EXITED.load(Ordering::SeqCst) || !pid_alive(beam)) {
            log::warn!(target: "sidecar", "did not stop within {}s, killing it", QUIT_GRACE.as_secs());
        }

        // The whole group, always: whatever the backend leaves behind — a
        // launcher still waiting, port programs — goes with it.
        if let Some(child) = process.child.take() {
            let _ = child.kill();
        }
    }

    // The sidecar removes it on a clean stop; a crash would leave it behind.
    let _ = std::fs::remove_file(heartbeat_socket());
}

// Unloads every model, as `whittle stop` does, once nothing here can ask for one again.
// Not waited for: it's in a process group of its own, so it ends after the app has.
fn stop_models() {
    match jobs::whittle().arg("stop").stdin(Stdio::null()).stdout(Stdio::null()).process_group(0).spawn() {
        Ok(child) => log::info!(target: "models", "stopping them (pid {})", child.id()),
        Err(error) => log::warn!(target: "models", "couldn't run whittle to stop them: {}", error),
    }
}

fn wait_until(timeout: Duration, done: impl Fn() -> bool) -> bool {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        if done() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    done()
}

fn pid_alive(pid: u32) -> bool {
    std::process::Command::new("kill")
        .args(["-0", &pid.to_string()])
        .output()
        .map(|output| output.status.success())
        .unwrap_or(false)
}

// The BEAM under the process we spawned: that process itself when it execs the
// VM, or a descendant when something stands between them.
fn beam_pid(root: u32) -> Option<u32> {
    let output = std::process::Command::new("ps").args(["-A", "-o", "pid=,ppid=,comm="]).output().ok()?;

    let table: Vec<(u32, u32, String)> = String::from_utf8_lossy(&output.stdout)
        .lines()
        .filter_map(|line| {
            let mut fields = line.split_whitespace();
            let pid = fields.next()?.parse().ok()?;
            let ppid = fields.next()?.parse().ok()?;
            Some((pid, ppid, fields.collect::<Vec<_>>().join(" ")))
        })
        .collect();

    let mut generation = vec![root];
    for _ in 0..4 {
        if let Some((pid, _, _)) = table
            .iter()
            .find(|(pid, _, comm)| generation.contains(pid) && comm.ends_with("beam.smp"))
        {
            return Some(*pid);
        }
        generation = table
            .iter()
            .filter(|(_, ppid, _)| generation.contains(ppid))
            .map(|(pid, _, _)| *pid)
            .collect();
        if generation.is_empty() {
            break;
        }
    }
    None
}

enum Page {
    StartFailed,
    Restarting,
    Stopped,
}

// Replaces the window's content when there is no backend to show: a data: page,
// because the backend is the thing missing and there is no other local asset to
// point at. It says what happened and where the log is.
fn show_page(app: &tauri::AppHandle, page: Page, detail: &str) {
    // Quitting stops the backend, which fails any wait still in progress; that
    // is not something to put back on screen.
    if !HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
        return;
    }

    let (title, lead) = match page {
        Page::StartFailed => (
            format!("{} could not start", APP_NAME),
            "The backend never came up, so there is nothing to show. Quit and open the app again; if it keeps happening, the log below says why.",
        ),
        Page::Restarting => (
            "Restarting".to_string(),
            "The backend stopped unexpectedly and is being restarted. This page will be replaced as soon as it is back.",
        ),
        Page::Stopped => (
            format!("{} stopped", APP_NAME),
            "The backend stopped unexpectedly and could not be restarted. Quit and open the app again.",
        ),
    };

    let logs = app
        .path()
        .app_log_dir()
        .map(|dir| dir.display().to_string())
        .unwrap_or_default();

    let html = format!(
        concat!(
            "<!doctype html><meta charset=\"utf-8\"><title>{title}</title>",
            "<style>",
            ":root {{ color-scheme: light dark; }}",
            "html, body {{ margin: 0; height: 100%; }}",
            "body {{ display: flex; align-items: center; justify-content: center; ",
            "font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif; ",
            "background: Canvas; color: CanvasText; }}",
            ".box {{ max-width: 34rem; padding: 2rem; line-height: 1.5; }}",
            "h1 {{ font-size: 1.1rem; margin: 0 0 1rem; }}",
            "p {{ margin: 0 0 0.75rem; opacity: 0.85; }}",
            "code {{ font-family: ui-monospace, Menlo, monospace; font-size: 0.85em; ",
            "-webkit-user-select: text; user-select: text; }}",
            "</style>",
            "<div class=\"box\" data-tauri-drag-region>",
            "<h1>{title}</h1><p>{lead}</p><p>{detail}</p>",
            "<p>Logs: <code>{logs}</code></p></div>"
        ),
        title = html_escape(&title),
        lead = html_escape(lead),
        detail = html_escape(detail),
        logs = html_escape(&logs),
    );

    if let Some(window) = app.get_webview_window("main") {
        if let Ok(url) = data_url(&html).parse() {
            let _ = window.navigate(url);
        }
        // Somebody should see this, even with the window hidden or minimised.
        let _ = window.show();
    }
}

fn html_escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

fn data_url(html: &str) -> String {
    let mut url = String::from("data:text/html;charset=utf-8,");
    for byte in html.bytes() {
        if byte.is_ascii_alphanumeric() || b"-_.~".contains(&byte) {
            url.push(byte as char);
        } else {
            url.push_str(&format!("%{:02X}", byte));
        }
    }
    url
}

// Heartbeats to ExTauri.ShutdownManager over its Unix socket, one JSON line every
// 100ms; the backend stops itself when they stop. A dropped connection reconnects
// rather than ending the heartbeat, or the backend would shut itself down.
//
// macOS App Nap throttles this thread's timer once the window has been hidden for
// a while; that is how a heartbeat gap once stopped a backend six agents were
// using. A sleep that overran is logged, once per stall. `Instant` does not
// advance during system sleep, so a closed lid is not reported as one.
fn start_heartbeat() {
    log::info!(target: "channel", "connecting to the backend");

    std::thread::spawn(|| {
        let mut stalled = false;

        while let Some(mut stream) = connect_heartbeat() {
            log::info!(target: "channel", "connected");
            // A backend that stopped reading without closing would otherwise block this forever.
            let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));

            while HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
                if let Err(error) = stream.write_all(b"{\"type\":\"heartbeat\"}\n") {
                    if HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
                        log::warn!(target: "channel", "write failed, reconnecting: {}", error);
                    }
                    break;
                }

                let slept = Instant::now();
                std::thread::sleep(HEARTBEAT_INTERVAL);
                let late = slept.elapsed().saturating_sub(HEARTBEAT_INTERVAL);

                if late > HEARTBEAT_LATE && !stalled {
                    stalled = true;
                    log::warn!(
                        target: "heartbeat",
                        "ran {}ms late: the app is being throttled (App Nap?) or the machine is very busy",
                        late.as_millis()
                    );
                } else if late <= HEARTBEAT_LATE && stalled {
                    stalled = false;
                    log::info!(target: "heartbeat", "back on schedule");
                }
            }
        }
    });
}

// Connects to the ShutdownManager's socket, retrying until the sidecar is up.
// Returns None only when the app is quitting.
fn connect_heartbeat() -> Option<std::os::unix::net::UnixStream> {
    let socket = heartbeat_socket();

    while HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
        if let Ok(stream) = std::os::unix::net::UnixStream::connect(&socket) {
            return Some(stream);
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    None
}
