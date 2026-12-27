// Notifications for Whittle's scheduled jobs, which open what the job said.
//
// Whittle does the jobs and shows a notification itself, unless something listens to
// `whittle jobs watch`. So the app listens only while it can show them: once there's a
// job, and once the person has let it send notifications. Before that, when they've
// said no, and when the app isn't open, they still come from Whittle.
use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use std::sync::atomic::Ordering;
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::Duration;

use block2::{DynBlock, RcBlock};
use objc2::rc::Retained;
use objc2::runtime::{Bool, NSObject, NSObjectProtocol, ProtocolObject};
use objc2::{define_class, msg_send, AnyThread};
use objc2_foundation::{NSError, NSString};
use objc2_user_notifications::{
    UNAuthorizationOptions, UNMutableNotificationContent, UNNotification, UNNotificationPresentationOptions,
    UNNotificationRequest, UNNotificationResponse, UNNotificationSound, UNUserNotificationCenter,
    UNUserNotificationCenterDelegate,
};
use tauri::AppHandle;

use crate::HEARTBEAT_ACTIVE;

// How often it looks whether there's a job yet, which is only reading a small file.
const LOOK: Duration = Duration::from_secs(5);
// How long before trying again what didn't work, such as a Whittle from before jobs.
const LATER: Duration = Duration::from_secs(60);

static APP: OnceLock<AppHandle> = OnceLock::new();

// The run whose notification was clicked, while there's no backend to show it yet.
static WAITING: Mutex<Option<String>> = Mutex::new(None);

// Called from setup, before the app has finished launching: a click that opened the app
// is only told to a delegate that's there by then.
pub fn start(app: &AppHandle) {
    // Outside an app bundle, as under `cargo run`, macOS has no notifications to give and stops the program for asking.
    let bundled = std::env::current_exe().is_ok_and(|exe| exe.to_string_lossy().contains(".app/Contents/MacOS/"));
    if !bundled || APP.set(app.clone()).is_err() {
        return;
    }

    let clicks: Retained<Clicks> = unsafe { msg_send![Clicks::alloc(), init] };
    UNUserNotificationCenter::currentNotificationCenter().setDelegate(Some(ProtocolObject::from_ref(&*clicks)));
    // The centre doesn't keep it, and it's needed as long as the app runs.
    std::mem::forget(clicks);

    std::thread::spawn(|| {
        while HEARTBEAT_ACTIVE.load(Ordering::SeqCst) {
            if !any_yet() {
                std::thread::sleep(LOOK);
                continue;
            }
            if understood() && allowed() {
                listen();
            }
            std::thread::sleep(LATER);
        }
    });
}

// Where the page goes once the backend answers.
pub fn opening() -> String {
    WAITING.lock().ok().and_then(|mut id| id.take()).map(|id| format!("scheduled/{id}")).unwrap_or_default()
}

// In Whittle's own folder, not where the app was opened from: in Documents, macOS would
// hold it until the person let the app in there, which it has no need of.
fn whittle() -> Command {
    let mut command = Command::new("whittle");
    command.args(["jobs"]).env("PATH", crate::search_path()).env_remove("PWD").stderr(Stdio::null());
    if let Some(home) = home() {
        command.current_dir(&home).env("PWD", &home);
    }
    command
}

fn home() -> Option<String> {
    std::env::var("WHITTLE_HOME").ok().or_else(|| std::env::var("HOME").ok().map(|home| format!("{home}/.whittle")))
}

fn any_yet() -> bool {
    home().and_then(|home| std::fs::read(format!("{home}/jobs.json")).ok())
        .and_then(|jobs| serde_json::from_slice::<Vec<serde_json::Value>>(&jobs).ok())
        .is_some_and(|jobs| !jobs.is_empty())
}

// Whether this Whittle can say what its jobs did, before asking the person for anything.
fn understood() -> bool {
    whittle().arg("--json").stdin(Stdio::null()).stdout(Stdio::null()).status().is_ok_and(|status| status.success())
}

// Whether the person lets the app send notifications. macOS asks them the first time, and
// from then on this only says what they chose.
fn allowed() -> bool {
    let (tell, told) = mpsc::channel();
    let answer = RcBlock::new(move |yes: Bool, error: *mut NSError| {
        // SAFETY: macOS gives nil, or an error that lives as long as this call.
        if let Some(error) = unsafe { error.as_ref() } {
            log::warn!(target: "jobs", "macOS doesn't let the app send notifications: {}", error.localizedDescription());
        }
        let _ = tell.send(yes.as_bool());
    });
    UNUserNotificationCenter::currentNotificationCenter()
        .requestAuthorizationWithOptions_completionHandler(UNAuthorizationOptions::Alert | UNAuthorizationOptions::Sound, &answer);
    told.recv().unwrap_or(false)
}

// Shows each job whose time came, until Whittle stops. It stops by itself when the pipe
// it reads from closes, which macOS does when this app ends, however it ends.
fn listen() {
    let child = whittle().arg("watch").stdin(Stdio::piped()).stdout(Stdio::piped()).spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(error) => return log::warn!(target: "jobs", "couldn't listen: {}", error),
    };
    let _held = child.stdin.take();
    log::info!(target: "jobs", "listening (pid {})", child.id());

    if let Some(out) = child.stdout.take() {
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            if let Some((id, title, text)) = timed(&line) {
                show(&id, &title, &text);
            }
        }
    }
    let _ = child.wait();
    log::info!(target: "jobs", "stopped listening");
}

// What to show for a run. One done by hand needs no notification.
fn timed(line: &str) -> Option<(String, String, String)> {
    let run: serde_json::Value = serde_json::from_str(line).ok()?;
    let word = |value: &serde_json::Value| value.as_str().map(String::from);
    if run["timed"] != true {
        return None;
    }
    Some((word(&run["id"])?, word(&run["notice"]["title"])?, word(&run["notice"]["text"])?))
}

fn show(id: &str, title: &str, text: &str) {
    let content = UNMutableNotificationContent::new();
    content.setTitle(&NSString::from_str(title));
    content.setBody(&NSString::from_str(text));
    content.setSound(Some(&UNNotificationSound::defaultSound()));
    // The run's id is the notification's, so a click says which it was.
    let request = UNNotificationRequest::requestWithIdentifier_content_trigger(&NSString::from_str(id), &content, None);
    let done = RcBlock::new(|error: *mut NSError| {
        // SAFETY: as in allowed().
        if let Some(error) = unsafe { error.as_ref() } {
            log::warn!(target: "jobs", "a notification wasn't shown: {}", error.localizedDescription());
        }
    });
    UNUserNotificationCenter::currentNotificationCenter().addNotificationRequest_withCompletionHandler(&request, Some(&done));
}

// Only what Whittle's ids are made of goes into an address.
fn is_run(id: &str) -> bool {
    !id.is_empty() && id.bytes().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'-')
}

fn clicked(id: String) {
    let Some(app) = APP.get() else { return };
    if !is_run(&id) {
        return;
    }
    let handle = app.clone();
    let _ = app.run_on_main_thread(move || {
        crate::show_main_window(&handle);
        if !crate::mac::open(&handle, &format!("scheduled/{id}")) {
            if let Ok(mut waiting) = WAITING.lock() {
                *waiting = Some(id);
            }
        }
    });
}

define_class!(
    // SAFETY: NSObject asks nothing of what's made from it, and this has no Drop.
    #[unsafe(super(NSObject))]
    #[name = "WhittleAssistantClicks"]
    struct Clicks;

    unsafe impl NSObjectProtocol for Clicks {}

    unsafe impl UNUserNotificationCenterDelegate for Clicks {
        // With the app in front, macOS shows nothing unless it's told to.
        #[unsafe(method(userNotificationCenter:willPresentNotification:withCompletionHandler:))]
        fn present(
            &self,
            _center: &UNUserNotificationCenter,
            _notification: &UNNotification,
            how: &DynBlock<dyn Fn(UNNotificationPresentationOptions)>,
        ) {
            how.call((UNNotificationPresentationOptions::Banner
                | UNNotificationPresentationOptions::List
                | UNNotificationPresentationOptions::Sound,));
        }

        #[unsafe(method(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:))]
        fn receive(&self, _center: &UNUserNotificationCenter, response: &UNNotificationResponse, done: &DynBlock<dyn Fn()>) {
            clicked(response.notification().request().identifier().to_string());
            done.call(());
        }
    }
);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_job_whose_time_came_is_shown() {
        let line = |timed| format!(r#"{{"id":"4a3e-01","timed":{timed},"notice":{{"title":"Reminder","text":"stretch"}}}}"#);
        assert_eq!(timed(&line(true)), Some(("4a3e-01".into(), "Reminder".into(), "stretch".into())));
        assert_eq!(timed(&line(false)), None);
        assert_eq!(timed(""), None);
        assert_eq!(timed(r#"{"id":"4a3e-01","timed":true}"#), None);
    }

    #[test]
    fn only_an_id_goes_into_an_address() {
        assert!(is_run("4a3edb39-01798389647288"));
        for id in ["", "../settings", "a?b", "a/b", "A"] {
            assert!(!is_run(id), "{id}");
        }
    }
}
