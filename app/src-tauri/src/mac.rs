// What makes the window a Mac's: the accent colour and the menu bar, which the
// page can't read or draw itself, and the Settings window.
use std::sync::atomic::{AtomicU16, Ordering};

use objc2::MainThreadMarker;
use objc2_app_kit::{
    NSAutoresizingMaskOptions, NSColor, NSColorSpace, NSGlassEffectView, NSGlassEffectViewStyle, NSWindow,
    NSWindowOrderingMode,
};
use objc2_foundation::{NSPoint, NSProcessInfo, NSRect, NSSize, NSString};
use tauri::menu::{AboutMetadata, Menu, MenuItem, PredefinedMenuItem, Submenu};
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindowBuilder, Wry};

use crate::{APP_NAME, QUIT_ID};

const SETTINGS_ID: &str = "settings";
const WEBSITE_ID: &str = "website";
const WEBSITE: &str = "https://filipecabaco.github.io/whittle-assistant/";

// Menu items the page does. Their ids are this and a name that kit.js's `commands` knows.
const PAGE: &str = "page:";

// The backend's port, once the window has been sent there: Settings loads from it too.
static PORT: AtomicU16 = AtomicU16::new(0);

pub fn serving_on(port: u16) {
    PORT.store(port, Ordering::SeqCst);
}

// Sends the main window to one of the assistant's pages. False before the backend answers.
pub fn open(app: &AppHandle, page: &str) -> bool {
    let port = PORT.load(Ordering::SeqCst);
    let (Some(window), Ok(url)) = (app.get_webview_window("main"), format!("http://127.0.0.1:{port}/{page}").parse()) else {
        return false;
    };
    port != 0 && window.navigate(url).is_ok()
}

// ---- The menu bar ----

pub fn menu(app: &AppHandle) -> tauri::Result<Menu<Wry>> {
    let item = |id: &str, title: &str, keys: Option<&str>| MenuItem::with_id(app, id, title, true, keys);
    let page = |name: &str, title: &str, keys: Option<&str>| item(&format!("{PAGE}{name}"), title, keys);
    let line = || PredefinedMenuItem::separator(app);

    let about = AboutMetadata {
        name: Some(APP_NAME.to_string()),
        version: Some(app.package_info().version.to_string()),
        ..Default::default()
    };

    // A *custom* Quit item, not the predefined one, which terminates natively and
    // bypasses on_menu_event: this one goes through quit(), so the backend is
    // stopped before exit.
    let app_menu = Submenu::with_items(
        app,
        APP_NAME,
        true,
        &[
            &PredefinedMenuItem::about(app, Some(&format!("About {APP_NAME}")), Some(about))?,
            &line()?,
            &item(SETTINGS_ID, "Settings…", Some("CmdOrCtrl+,"))?,
            &line()?,
            &PredefinedMenuItem::services(app, None)?,
            &line()?,
            &PredefinedMenuItem::hide(app, Some(&format!("Hide {APP_NAME}")))?,
            &PredefinedMenuItem::hide_others(app, None)?,
            &PredefinedMenuItem::show_all(app, None)?,
            &line()?,
            &item(QUIT_ID, &format!("Quit {APP_NAME}"), Some("CmdOrCtrl+Q"))?,
        ],
    )?;

    let file = Submenu::with_items(
        app,
        "File",
        true,
        &[
            &page("new-chat", "New Chat", Some("CmdOrCtrl+Alt+N"))?,
            &page("new-widget", "New Widget…", Some("CmdOrCtrl+N"))?,
            &page("new-panel", "New Panel…", Some("CmdOrCtrl+Shift+N"))?,
            &line()?,
            &PredefinedMenuItem::close_window(app, None)?,
        ],
    )?;

    let edit = Submenu::with_items(
        app,
        "Edit",
        true,
        &[
            &PredefinedMenuItem::undo(app, None)?,
            &PredefinedMenuItem::redo(app, None)?,
            &line()?,
            &PredefinedMenuItem::cut(app, None)?,
            &PredefinedMenuItem::copy(app, None)?,
            &PredefinedMenuItem::paste(app, None)?,
            &PredefinedMenuItem::select_all(app, None)?,
        ],
    )?;

    let view = Submenu::with_items(
        app,
        "View",
        true,
        &[
            &page("chat", "Chat", Some("CmdOrCtrl+K"))?,
            &page("scheduled", "Scheduled", None)?,
            &page("next", "Next Panel", Some("CmdOrCtrl+Shift+]"))?,
            &page("previous", "Previous Panel", Some("CmdOrCtrl+Shift+["))?,
            &line()?,
            &page("edit", "Edit Panel", Some("CmdOrCtrl+E"))?,
            &page("refresh", "Refresh", Some("CmdOrCtrl+R"))?,
            &line()?,
            &page("sidebar", "Show or Hide Sidebar", Some("CmdOrCtrl+Ctrl+S"))?,
            &PredefinedMenuItem::fullscreen(app, None)?,
        ],
    )?;

    let window = Submenu::with_items(
        app,
        "Window",
        true,
        &[&PredefinedMenuItem::minimize(app, None)?, &PredefinedMenuItem::maximize(app, Some("Zoom"))?],
    )?;

    let help = Submenu::with_items(
        app,
        "Help",
        true,
        &[
            &page("components", "Widget Components", None)?,
            &item(WEBSITE_ID, &format!("{APP_NAME} Website"), None)?,
        ],
    )?;

    // macOS adds the open windows to the one, and the search field to the other.
    window.set_as_windows_menu_for_nsapp()?;
    help.set_as_help_menu_for_nsapp()?;

    Menu::with_items(app, &[&app_menu, &file, &edit, &view, &window, &help])
}

// Does what a menu item says. False when it isn't one of these.
pub fn chosen(app: &AppHandle, id: &str) -> bool {
    match id {
        SETTINGS_ID => settings(app),
        WEBSITE_ID => {
            let _ = std::process::Command::new("/usr/bin/open").arg(WEBSITE).spawn();
        }
        _ => {
            let Some(name) = id.strip_prefix(PAGE) else { return false };
            if let Some(window) = app.get_webview_window("main") {
                // Chosen while Settings is in front, it's still the main window's to do.
                let _ = window.set_focus();
                let _ = window.eval(format!("window.WhittleMenu && WhittleMenu({name:?})"));
            }
        }
    }
    true
}

// ---- Settings, in a window of its own ----

fn settings(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("settings") {
        let _ = window.unminimize();
        let _ = window.set_focus();
        return;
    }

    // Before the backend answers there are no settings to show.
    let port = PORT.load(Ordering::SeqCst);
    if port == 0 {
        return;
    }
    let Ok(url) = format!("http://127.0.0.1:{port}/settings?window").parse() else { return };

    let built = WebviewWindowBuilder::new(app, "settings", WebviewUrl::External(url))
        .title("Settings")
        .inner_size(780.0, 600.0)
        .min_inner_size(780.0, 400.0)
        .minimizable(false)
        .maximizable(false)
        .build();

    if let Err(error) = built {
        log::error!(target: "settings", "did not open: {}", error);
    }
}

// ---- What the page is told about this Mac ----

// Runs in every page before anything on it: which macOS this is, and the accent
// colour. A colour changed since the app opened is the one kept for the session.
pub fn init_script() -> String {
    let (accent, on) = accent();
    format!(
        r#"(() => {{
  const root = document.documentElement;
  if (!root) return;
  if ({major} >= 26) root.classList.add("macos-26");
  window.WhittleAccent = (accent, on) => {{
    root.style.setProperty("--system-accent", accent);
    root.style.setProperty("--on-system-accent", on);
    try {{ sessionStorage.setItem("whittle-accent", JSON.stringify([accent, on])); }} catch {{}}
  }};
  let kept;
  try {{ kept = JSON.parse(sessionStorage.getItem("whittle-accent")); }} catch {{}}
  WhittleAccent(...(kept || ["{accent}", "{on}"]));
}})();"#,
        major = macos(),
    )
}

// The accent colour is changed in System Settings, so a window that comes back to
// the front is when it may be another one.
pub fn refresh_accent(window: &tauri::Window) {
    let (accent, on) = accent();
    if let Some(webview) = window.app_handle().get_webview_window(window.label()) {
        let _ = webview.eval(format!("window.WhittleAccent && WhittleAccent({accent:?}, {on:?})"));
    }
}

// The accent colour, and the colour of text on it: white, as on the Mac's own
// buttons, unless the colour is as light as yellow.
fn accent() -> (String, &'static str) {
    let color = NSColor::controlAccentColor();
    let Some(color) = color.colorUsingColorSpace(&NSColorSpace::sRGBColorSpace()) else {
        return ("#007AFF".to_string(), "#FFFFFF");
    };
    let (r, g, b) = (color.redComponent(), color.greenComponent(), color.blueComponent());
    let byte = |c: f64| (c.clamp(0.0, 1.0) * 255.0).round() as u8;
    let light = 0.299 * r + 0.587 * g + 0.114 * b > 0.7;
    (
        format!("#{:02X}{:02X}{:02X}", byte(r), byte(g), byte(b)),
        if light { "#1D1D1F" } else { "#FFFFFF" },
    )
}

fn macos() -> isize {
    NSProcessInfo::processInfo().operatingSystemVersion().majorVersion
}

// ---- The window itself ----

// The sidebar's pane, as mac.css places it (.macos-26 .a-rail): its margin, width and corners.
const PANE_MARGIN: f64 = 8.0;
const PANE_WIDTH: f64 = 220.0;
const PANE_CORNERS: f64 = 18.0;

// Puts the sidebar's glass behind the page, and the window where it was last.
pub fn dress(app: &AppHandle) {
    let Some(window) = app.get_webview_window("main") else { return };
    let Ok(ns_window) = window.ns_window() else { return };
    if ns_window.is_null() {
        return;
    }
    // SAFETY: Tauri gives the window's own NSWindow, which lives as long as
    // `window`; this is called from setup, on the main thread.
    let ns_window = unsafe { &*(ns_window as *const NSWindow) };
    // macOS keeps the window's size and place under this name, and puts it back there.
    ns_window.setFrameAutosaveName(&NSString::from_str("main"));

    // Liquid Glass came with macOS 26. Before it, the window keeps the sidebar material
    // tauri.conf.json gives it.
    let (Some(main_thread), Some(content)) = (MainThreadMarker::new(), ns_window.contentView()) else { return };
    if macos() < 26 {
        return;
    }
    let _ = window.set_effects(None);
    let height = content.bounds().size.height - 2.0 * PANE_MARGIN;
    let pane = NSRect::new(NSPoint::new(PANE_MARGIN, PANE_MARGIN), NSSize::new(PANE_WIDTH, height));
    let glass = NSGlassEffectView::initWithFrame(main_thread.alloc(), pane);
    glass.setStyle(NSGlassEffectViewStyle::Regular);
    glass.setCornerRadius(PANE_CORNERS);
    // As tall as the window, however tall that gets. Its width stays the sidebar's.
    glass.setAutoresizingMask(NSAutoresizingMaskOptions::ViewHeightSizable);
    // Hidden until the page with the sidebar comes: the start page has none.
    glass.setHidden(true);
    content.addSubview_positioned_relativeTo(&glass, NSWindowOrderingMode::Below, None);
}

// Shows the glass dress() put behind the page.
pub fn show_glass(app: &AppHandle) {
    if macos() < 26 {
        return;
    }
    let Some(window) = app.get_webview_window("main") else { return };
    let Ok(ns_window) = window.ns_window() else { return };
    if ns_window.is_null() {
        return;
    }
    // SAFETY: as in dress(); Tauri reports page loads on the main thread.
    let ns_window = unsafe { &*(ns_window as *const NSWindow) };
    let Some(content) = ns_window.contentView() else { return };
    for view in content.subviews().iter() {
        if let Some(glass) = view.downcast_ref::<NSGlassEffectView>() {
            glass.setHidden(false);
        }
    }
}
