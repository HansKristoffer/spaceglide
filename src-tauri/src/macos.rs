use crate::settings::AppSettings;
use serde::{Deserialize, Serialize};
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};
use std::sync::OnceLock;
use tauri::{AppHandle, Emitter};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SpaceEntry {
    pub id: u64,
    #[serde(rename = "type")]
    pub space_type: i32,
    pub is_fullscreen: bool,
    pub uuid: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DisplaySpaces {
    pub identifier: String,
    pub is_active: bool,
    pub current_space_id: u64,
    pub width: f64,
    pub height: f64,
    pub spaces: Vec<SpaceEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Diagnostics {
    pub skylight_loaded: bool,
    pub load_error: Option<String>,
    pub macos_version: String,
    pub has_accessibility: bool,
    pub gesture_tap_running: bool,
    pub reduce_motion: bool,
    pub macos_switch_on_activate: bool,
    pub hotkeys_registered: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShortcutClash {
    pub binding: String,
    pub system_shortcut_id: i32,
    pub system_shortcut_name: String,
}

#[repr(C)]
struct SGConfig {
    style: u32,
    easing: u32,
    duration_ms: u32,
    zoom_depth: f64,
    gap_px: f64,
    depth_fade: f64,
    wrap_around: bool,
    crossfade_on_reduce_motion: bool,
    enable_arrow_hotkeys: bool,
    enable_number_hotkeys: bool,
    modifier_mask: u32,
    enable_trackpad_swipes: bool,
    follow_app_activation: bool,
    desktop_only_numbering: bool,
}

impl From<&AppSettings> for SGConfig {
    fn from(s: &AppSettings) -> Self {
        Self {
            style: s.style.as_u32(),
            easing: s.easing.as_u32(),
            duration_ms: s.duration_ms,
            zoom_depth: s.zoom_percent / 100.0,
            gap_px: s.gap_px,
            depth_fade: s.depth_fade_percent / 100.0,
            wrap_around: s.wrap_around,
            crossfade_on_reduce_motion: s.crossfade_on_reduce_motion,
            enable_arrow_hotkeys: s.enable_arrow_hotkeys,
            enable_number_hotkeys: s.enable_number_hotkeys,
            modifier_mask: s.modifier_preset.carbon_mask(),
            enable_trackpad_swipes: s.enable_trackpad_swipes,
            follow_app_activation: s.follow_app_activation,
            desktop_only_numbering: s.desktop_only_numbering,
        }
    }
}

type SpaceChangedCb = extern "C" fn();
type TapStatusCb = extern "C" fn(running: bool, has_accessibility: bool);

#[cfg(target_os = "macos")]
extern "C" {
    fn sg_init(error_buf: *mut c_char, error_buf_len: c_int) -> bool;
    fn sg_set_callbacks(on_space_changed: SpaceChangedCb, on_tap_status: TapStatusCb);
    fn sg_apply_config(config: *const SGConfig);
    fn sg_shutdown();
    fn sg_copy_displays_json() -> *mut c_char;
    fn sg_copy_diagnostics_json() -> *mut c_char;
    fn sg_copy_shortcut_clashes_json(
        modifier_mask: u32,
        arrows: bool,
        numbers: bool,
    ) -> *mut c_char;
    fn sg_free_string(ptr: *mut c_char);
    fn sg_move_direction(direction: i32) -> bool;
    fn sg_go_to_space_number(number: i32) -> bool;
    fn sg_switch_to_space_id(display_id: *const c_char, space_id: u64) -> bool;
    fn sg_request_accessibility_permission();
    fn sg_set_macos_switch_on_activate(enabled: bool) -> bool;
    fn sg_open_accessibility_settings();
    fn sg_open_keyboard_shortcuts_settings();
}

static APP_HANDLE: OnceLock<AppHandle> = OnceLock::new();

#[cfg(target_os = "macos")]
extern "C" fn on_space_changed_cb() {
    if let Some(app) = APP_HANDLE.get() {
        update_tray_label(app);
        let _ = app.emit("space-changed", ());
    }
}

#[cfg(target_os = "macos")]
extern "C" fn on_tap_status_cb(_running: bool, _has_accessibility: bool) {
    if let Some(app) = APP_HANDLE.get() {
        let _ = app.emit("diagnostics-changed", ());
    }
}

pub fn active_space_badge(displays: &[DisplaySpaces], desktop_only: bool) -> String {
    let Some(active) = displays.iter().find(|d| d.is_active).or_else(|| displays.first()) else {
        return "—".to_string();
    };
    if desktop_only {
        let mut desktop_idx = 0usize;
        for sp in &active.spaces {
            if !sp.is_fullscreen {
                desktop_idx += 1;
            }
            if sp.id == active.current_space_id {
                return if sp.is_fullscreen {
                    "F".to_string()
                } else {
                    desktop_idx.to_string()
                };
            }
        }
    } else if let Some(pos) = active
        .spaces
        .iter()
        .position(|s| s.id == active.current_space_id)
    {
        return (pos + 1).to_string();
    }
    "—".to_string()
}

pub fn update_tray_label(app: &AppHandle) {
    if let Some(tray) = app.tray_by_id("main-tray") {
        let displays = get_displays();
        let desktop_only = crate::current_desktop_only_flag(app);
        let badge = active_space_badge(&displays, desktop_only);
        let _ = tray.set_title(Some(&format!(" {badge}")));
    }
}

#[cfg(target_os = "macos")]
fn take_json_string(ptr: *mut c_char) -> String {
    if ptr.is_null() {
        return "null".to_string();
    }
    // SAFETY: `ptr` is a heap-allocated NUL-terminated UTF-8 string from `skylight_bridge.m`.
    let out = unsafe { CStr::from_ptr(ptr).to_string_lossy().into_owned() };
    unsafe { sg_free_string(ptr) };
    out
}

pub fn init(app: &AppHandle) -> Result<(), String> {
    let _ = APP_HANDLE.set(app.clone());
    #[cfg(target_os = "macos")]
    {
        let mut buf = vec![0u8; 512];
        let ok = unsafe { sg_init(buf.as_mut_ptr().cast::<c_char>(), buf.len() as c_int) };
        if !ok {
            let msg = unsafe { CStr::from_ptr(buf.as_ptr().cast::<c_char>()) }
                .to_string_lossy()
                .into_owned();
            return Err(msg);
        }
        unsafe { sg_set_callbacks(on_space_changed_cb, on_tap_status_cb) };
        Ok(())
    }
    #[cfg(not(target_os = "macos"))]
    {
        Err("SpaceGlide only runs on macOS".to_string())
    }
}

pub fn apply_config(settings: &AppSettings) {
    #[cfg(target_os = "macos")]
    {
        let cfg = SGConfig::from(settings);
        unsafe { sg_apply_config(&cfg) };
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = settings;
    }
}

pub fn shutdown() {
    #[cfg(target_os = "macos")]
    unsafe {
        sg_shutdown();
    }
}

pub fn get_displays() -> Vec<DisplaySpaces> {
    #[cfg(target_os = "macos")]
    {
        let raw = take_json_string(unsafe { sg_copy_displays_json() });
        serde_json::from_str(&raw).unwrap_or_else(|e| {
            log::error!("Failed to decode displays: {e} ({raw})");
            Vec::new()
        })
    }
    #[cfg(not(target_os = "macos"))]
    {
        Vec::new()
    }
}

pub fn get_diagnostics() -> Diagnostics {
    #[cfg(target_os = "macos")]
    {
        let raw = take_json_string(unsafe { sg_copy_diagnostics_json() });
        serde_json::from_str(&raw).unwrap_or_else(|e| Diagnostics {
            skylight_loaded: false,
            load_error: Some(format!("Failed to decode diagnostics: {e} ({raw})")),
            macos_version: "unknown".to_string(),
            has_accessibility: false,
            gesture_tap_running: false,
            reduce_motion: false,
            macos_switch_on_activate: true,
            hotkeys_registered: 0,
        })
    }
    #[cfg(not(target_os = "macos"))]
    {
        Diagnostics {
            skylight_loaded: false,
            load_error: Some("macOS only".to_string()),
            macos_version: "non-macos".to_string(),
            has_accessibility: false,
            gesture_tap_running: false,
            reduce_motion: false,
            macos_switch_on_activate: true,
            hotkeys_registered: 0,
        }
    }
}

pub fn get_shortcut_clashes(settings: &AppSettings) -> Vec<ShortcutClash> {
    #[cfg(target_os = "macos")]
    {
        let raw = take_json_string(unsafe {
            sg_copy_shortcut_clashes_json(
                settings.modifier_preset.carbon_mask(),
                settings.enable_arrow_hotkeys,
                settings.enable_number_hotkeys,
            )
        });
        serde_json::from_str(&raw).unwrap_or_default()
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = settings;
        Vec::new()
    }
}

pub fn move_direction(direction: i32) -> bool {
    #[cfg(target_os = "macos")]
    {
        unsafe { sg_move_direction(direction) }
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = direction;
        false
    }
}

pub fn go_to_space_number(number: i32) -> bool {
    #[cfg(target_os = "macos")]
    {
        unsafe { sg_go_to_space_number(number) }
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = number;
        false
    }
}

pub fn switch_to_space_id(display_id: Option<&str>, space_id: u64) -> bool {
    #[cfg(target_os = "macos")]
    {
        let c_disp = display_id.and_then(|s| CString::new(s).ok());
        let ptr = c_disp.as_ref().map_or(std::ptr::null(), |s| s.as_ptr());
        unsafe { sg_switch_to_space_id(ptr, space_id) }
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (display_id, space_id);
        false
    }
}

pub fn request_accessibility_permission() {
    #[cfg(target_os = "macos")]
    unsafe {
        sg_request_accessibility_permission();
    }
}

pub fn set_macos_switch_on_activate(enabled: bool) -> bool {
    #[cfg(target_os = "macos")]
    {
        unsafe { sg_set_macos_switch_on_activate(enabled) }
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = enabled;
        false
    }
}

pub fn open_accessibility_settings() {
    #[cfg(target_os = "macos")]
    unsafe {
        sg_open_accessibility_settings();
    }
}

pub fn open_keyboard_shortcuts_settings() {
    #[cfg(target_os = "macos")]
    unsafe {
        sg_open_keyboard_shortcuts_settings();
    }
}
