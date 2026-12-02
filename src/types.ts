export type TransitionStyle = "zoom-slide" | "depth-deck" | "slide" | "cross-fade" | "instant";

export type EasingCurve = "snappy" | "smooth" | "spring";

export type ModifierPreset =
  | "control"
  | "control-option"
  | "control-command"
  | "option-command"
  | "control-option-command";

export interface AppSettings {
  style: TransitionStyle;
  easing: EasingCurve;
  durationMs: number;
  zoomPercent: number;
  gapPx: number;
  depthFadePercent: number;
  wrapAround: boolean;
  crossfadeOnReduceMotion: boolean;
  enableArrowHotkeys: boolean;
  enableNumberHotkeys: boolean;
  modifierPreset: ModifierPreset;
  enableTrackpadSwipes: boolean;
  followAppActivation: boolean;
  desktopOnlyNumbering: boolean;
}

export interface SpaceEntry {
  id: number;
  type: number;
  isFullscreen: boolean;
  uuid: string;
}

export interface DisplaySpaces {
  identifier: string;
  isActive: boolean;
  currentSpaceId: number;
  width: number;
  height: number;
  spaces: SpaceEntry[];
}

export interface Diagnostics {
  skylightLoaded: boolean;
  loadError: string | null;
  macosVersion: string;
  hasAccessibility: boolean;
  gestureTapRunning: boolean;
  reduceMotion: boolean;
  macosSwitchOnActivate: boolean;
  hotkeysRegistered: number;
}

export interface ShortcutClash {
  binding: string;
  systemShortcutId: number;
  systemShortcutName: string;
}

export const DEFAULT_SETTINGS: AppSettings = {
  style: "zoom-slide",
  easing: "snappy",
  durationMs: 210,
  zoomPercent: 10,
  gapPx: 36,
  depthFadePercent: 40,
  wrapAround: false,
  crossfadeOnReduceMotion: false,
  enableArrowHotkeys: true,
  enableNumberHotkeys: true,
  modifierPreset: "control",
  enableTrackpadSwipes: true,
  followAppActivation: false,
  desktopOnlyNumbering: false,
};

export const MODIFIER_LABELS: Record<ModifierPreset, { symbols: string; name: string }> = {
  control: { symbols: "⌃", name: "Control" },
  "control-option": { symbols: "⌃⌥", name: "Control + Option" },
  "control-command": { symbols: "⌃⌘", name: "Control + Command" },
  "option-command": { symbols: "⌥⌘", name: "Option + Command" },
  "control-option-command": { symbols: "⌃⌥⌘", name: "Control + Option + Command" },
};
