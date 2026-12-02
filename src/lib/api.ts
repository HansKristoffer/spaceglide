import { invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import {
  DEFAULT_SETTINGS,
  type AppSettings,
  type Diagnostics,
  type DisplaySpaces,
  type ShortcutClash,
} from "../types.ts";

const isTauri = () => typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

export async function getSettings(): Promise<AppSettings> {
  if (!isTauri()) return DEFAULT_SETTINGS;
  return invoke<AppSettings>("get_settings");
}

export async function updateSettings(settings: AppSettings): Promise<AppSettings> {
  if (!isTauri()) return settings;
  return invoke<AppSettings>("update_settings", { settings });
}

export async function getDisplays(): Promise<DisplaySpaces[]> {
  if (!isTauri()) {
    return [
      {
        identifier: "Main",
        isActive: true,
        currentSpaceId: 1,
        width: 1512,
        height: 982,
        spaces: [
          { id: 1, type: 0, isFullscreen: false, uuid: "preview-1" },
          { id: 2, type: 0, isFullscreen: false, uuid: "preview-2" },
          { id: 3, type: 0, isFullscreen: false, uuid: "preview-3" },
        ],
      },
    ];
  }
  return invoke<DisplaySpaces[]>("get_displays");
}

export async function getDiagnostics(): Promise<Diagnostics> {
  if (!isTauri()) {
    return {
      skylightLoaded: true,
      loadError: null,
      macosVersion: "26.6.2 (browser preview)",
      hasAccessibility: true,
      gestureTapRunning: true,
      reduceMotion: false,
      macosSwitchOnActivate: true,
      hotkeysRegistered: 11,
    };
  }
  return invoke<Diagnostics>("get_diagnostics");
}

export async function getShortcutClashes(): Promise<ShortcutClash[]> {
  if (!isTauri()) return [];
  return invoke<ShortcutClash[]>("get_shortcut_clashes");
}

export async function moveSpace(direction: -1 | 1): Promise<boolean> {
  if (!isTauri()) return false;
  return invoke<boolean>("move_space", { direction });
}

export async function switchToSpace(displayId: string | null, spaceId: number): Promise<boolean> {
  if (!isTauri()) return false;
  return invoke<boolean>("switch_to_space", { displayId, spaceId });
}

export async function requestAccessibility(): Promise<void> {
  if (!isTauri()) return;
  await invoke("request_accessibility");
}

export async function retryGestureTap(): Promise<Diagnostics> {
  if (!isTauri()) return getDiagnostics();
  return invoke<Diagnostics>("retry_gesture_tap");
}

export async function setMacosSwitchOnActivate(enabled: boolean): Promise<boolean> {
  if (!isTauri()) return true;
  return invoke<boolean>("set_macos_switch_on_activate", { enabled });
}

export async function openAccessibilitySettings(): Promise<void> {
  if (!isTauri()) return;
  await invoke("open_accessibility_settings");
}

export async function openKeyboardShortcutsSettings(): Promise<void> {
  if (!isTauri()) return;
  await invoke("open_keyboard_shortcuts_settings");
}

export async function onNativeEvent(
  eventName: "space-changed" | "diagnostics-changed",
  handler: () => void,
): Promise<UnlistenFn> {
  if (!isTauri()) return () => {};
  return listen(eventName, () => handler());
}
