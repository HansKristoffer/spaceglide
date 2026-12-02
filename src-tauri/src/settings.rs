use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum TransitionStyle {
    ZoomSlide,
    DepthDeck,
    Slide,
    CrossFade,
    Instant,
}

impl TransitionStyle {
    pub fn as_u32(self) -> u32 {
        match self {
            Self::ZoomSlide => 0,
            Self::DepthDeck => 1,
            Self::Slide => 2,
            Self::CrossFade => 3,
            Self::Instant => 4,
        }
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum EasingCurve {
    Snappy,
    Smooth,
    Spring,
}

impl EasingCurve {
    pub fn as_u32(self) -> u32 {
        match self {
            Self::Snappy => 0,
            Self::Smooth => 1,
            Self::Spring => 2,
        }
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "kebab-case")]
pub enum ModifierPreset {
    Control,
    ControlOption,
    ControlCommand,
    OptionCommand,
    ControlOptionCommand,
}

impl ModifierPreset {
    /// Carbon modifier flags (`controlKey = 1<<12`, `optionKey = 1<<11`, `cmdKey = 1<<8`).
    pub fn carbon_mask(self) -> u32 {
        const CMD_KEY: u32 = 1 << 8;
        const OPTION_KEY: u32 = 1 << 11;
        const CONTROL_KEY: u32 = 1 << 12;
        match self {
            Self::Control => CONTROL_KEY,
            Self::ControlOption => CONTROL_KEY | OPTION_KEY,
            Self::ControlCommand => CONTROL_KEY | CMD_KEY,
            Self::OptionCommand => OPTION_KEY | CMD_KEY,
            Self::ControlOptionCommand => CONTROL_KEY | OPTION_KEY | CMD_KEY,
        }
    }
}

fn default_depth_fade() -> f64 {
    40.0
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppSettings {
    pub style: TransitionStyle,
    pub easing: EasingCurve,
    /// Animation duration in milliseconds (0..=500).
    pub duration_ms: u32,
    /// Zoom-out percentage (0..=20, where 10 means scale down to 90%).
    pub zoom_percent: f64,
    /// Visual gap between desktops at peak zoom (0..=80 points).
    pub gap_px: f64,
    /// Depth alpha fade percentage (0..=80) applied during zoom/deck transitions.
    #[serde(default = "default_depth_fade")]
    pub depth_fade_percent: f64,
    pub wrap_around: bool,
    pub crossfade_on_reduce_motion: bool,
    pub enable_arrow_hotkeys: bool,
    pub enable_number_hotkeys: bool,
    pub modifier_preset: ModifierPreset,
    pub enable_trackpad_swipes: bool,
    pub follow_app_activation: bool,
    pub desktop_only_numbering: bool,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            style: TransitionStyle::ZoomSlide,
            easing: EasingCurve::Snappy,
            duration_ms: 210,
            zoom_percent: 10.0,
            gap_px: 36.0,
            depth_fade_percent: 40.0,
            wrap_around: false,
            crossfade_on_reduce_motion: false,
            enable_arrow_hotkeys: true,
            enable_number_hotkeys: true,
            modifier_preset: ModifierPreset::Control,
            enable_trackpad_swipes: true,
            follow_app_activation: false,
            desktop_only_numbering: false,
        }
    }
}

impl AppSettings {
    pub fn sanitized(mut self) -> Self {
        self.duration_ms = self.duration_ms.min(500);
        self.zoom_percent = self.zoom_percent.clamp(0.0, 20.0);
        self.gap_px = self.gap_px.clamp(0.0, 80.0);
        self.depth_fade_percent = self.depth_fade_percent.clamp(0.0, 80.0);
        self
    }

    pub fn load(path: &PathBuf) -> Self {
        fs::read_to_string(path)
            .ok()
            .and_then(|s| serde_json::from_str::<Self>(&s).ok())
            .map(Self::sanitized)
            .unwrap_or_default()
    }

    pub fn save(&self, path: &PathBuf) -> Result<(), String> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| format!("create config dir: {e}"))?;
        }
        let json = serde_json::to_string_pretty(self).map_err(|e| format!("serialize settings: {e}"))?;
        fs::write(path, json).map_err(|e| format!("write settings: {e}"))
    }
}
