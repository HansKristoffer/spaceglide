mod macos;
pub mod motion;
mod settings;

use macos::{Diagnostics, DisplaySpaces, ShortcutClash};
use settings::AppSettings;
use std::path::PathBuf;
use std::sync::Mutex;
use tauri::{
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Manager, RunEvent, State, WindowEvent,
};

struct AppState {
    settings: Mutex<AppSettings>,
    config_path: PathBuf,
}

pub(crate) fn current_desktop_only_flag(app: &AppHandle) -> bool {
    app.try_state::<AppState>()
        .and_then(|s| s.settings.lock().ok().map(|g| g.desktop_only_numbering))
        .unwrap_or(false)
}

fn show_main_window(app: &AppHandle) {
    if let Some(win) = app.get_webview_window("main") {
        let _ = win.show();
        let _ = win.unminimize();
        let _ = win.set_focus();
    }
}

#[tauri::command]
fn get_settings(state: State<'_, AppState>) -> AppSettings {
    state
        .settings
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default()
}

#[tauri::command]
fn update_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    settings: AppSettings,
) -> Result<AppSettings, String> {
    let clean = settings.sanitized();
    clean.save(&state.config_path)?;
    if let Ok(mut guard) = state.settings.lock() {
        *guard = clean.clone();
    }
    macos::apply_config(&clean);
    macos::update_tray_label(&app);
    Ok(clean)
}

#[tauri::command]
fn get_displays() -> Vec<DisplaySpaces> {
    macos::get_displays()
}

#[tauri::command]
fn get_diagnostics() -> Diagnostics {
    macos::get_diagnostics()
}

#[tauri::command]
fn get_shortcut_clashes(state: State<'_, AppState>) -> Vec<ShortcutClash> {
    let s = state
        .settings
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default();
    macos::get_shortcut_clashes(&s)
}

#[tauri::command]
fn move_space(direction: i32) -> bool {
    macos::move_direction(direction)
}

#[tauri::command]
fn go_to_space_number(number: i32) -> bool {
    macos::go_to_space_number(number)
}

#[tauri::command]
fn switch_to_space(display_id: Option<String>, space_id: u64) -> bool {
    macos::switch_to_space_id(display_id.as_deref(), space_id)
}

#[tauri::command]
fn request_accessibility() {
    macos::request_accessibility_permission();
}

#[tauri::command]
fn retry_gesture_tap(state: State<'_, AppState>) -> Diagnostics {
    if let Ok(guard) = state.settings.lock() {
        macos::apply_config(&guard);
    }
    macos::get_diagnostics()
}

#[tauri::command]
fn set_macos_switch_on_activate(enabled: bool) -> bool {
    macos::set_macos_switch_on_activate(enabled)
}

#[tauri::command]
fn open_accessibility_settings() {
    macos::open_accessibility_settings();
}

#[tauri::command]
fn open_keyboard_shortcuts_settings() {
    macos::open_keyboard_shortcuts_settings();
}

fn setup_tray(app: &AppHandle) -> tauri::Result<()> {
    let prev = MenuItem::with_id(app, "prev-space", "Previous Space", true, None::<&str>)?;
    let next = MenuItem::with_id(app, "next-space", "Next Space", true, None::<&str>)?;
    let sep1 = PredefinedMenuItem::separator(app)?;
    let open = MenuItem::with_id(app, "open-settings", "Open SpaceGlide…", true, None::<&str>)?;
    let sep2 = PredefinedMenuItem::separator(app)?;
    let quit = MenuItem::with_id(app, "quit", "Quit SpaceGlide", true, None::<&str>)?;

    let menu = Menu::with_items(app, &[&prev, &next, &sep1, &open, &sep2, &quit])?;

    let mut builder = TrayIconBuilder::with_id("main-tray")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .tooltip("SpaceGlide — Reactive Space Switching")
        .on_menu_event(|app, event| match event.id().as_ref() {
            "prev-space" => {
                macos::move_direction(-1);
            }
            "next-space" => {
                macos::move_direction(1);
            }
            "open-settings" => show_main_window(app),
            "quit" => {
                macos::shutdown();
                app.exit(0);
            }
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                show_main_window(tray.app_handle());
            }
        });

    if let Some(icon) = app.default_window_icon().cloned() {
        builder = builder.icon(icon);
    }

    builder.build(app)?;
    macos::update_tray_label(app);
    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_process::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .setup(|app| {
            let config_dir = app
                .path()
                .app_config_dir()
                .unwrap_or_else(|_| PathBuf::from("."));
            let config_path = config_dir.join("settings.json");
            let initial = AppSettings::load(&config_path);

            app.manage(AppState {
                settings: Mutex::new(initial.clone()),
                config_path,
            });

            if let Some(window) = app.get_webview_window("main") {
                if let Err(e) = taurio::apply_window_appearance(&window) {
                    log::warn!("window appearance: {e}");
                }
            }

            if let Err(e) = macos::init(app.handle()) {
                log::error!("SkyLight init failed: {e}");
            } else {
                macos::apply_config(&initial);
            }

            setup_tray(app.handle())?;
            Ok(())
        })
        .on_window_event(|window, event| {
            // Closing the window hides it to the menu bar so SpaceGlide stays active.
            if window.label() == "main" {
                if let WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    let _ = window.hide();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            get_settings,
            update_settings,
            get_displays,
            get_diagnostics,
            get_shortcut_clashes,
            move_space,
            go_to_space_number,
            switch_to_space,
            request_accessibility,
            retry_gesture_tap,
            set_macos_switch_on_activate,
            open_accessibility_settings,
            open_keyboard_shortcuts_settings,
        ])
        .build(tauri::generate_context!())
        .expect("error building SpaceGlide");

    app.run(|_app_handle, event| {
        if let RunEvent::Exit = event {
            macos::shutdown();
        }
    });
}
