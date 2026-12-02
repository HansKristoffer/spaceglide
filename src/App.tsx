import { useCallback, useEffect, useState } from "react";
import { Button, Chip, Kbd, ScrollShadow, Toast, toast } from "@heroui/react";
import { AppShell, useAppUpdate, useAppVersion } from "@hanskristoffer/taurio/react";
import { messageOf } from "@hanskristoffer/taurio/runtime";
import {
  AlertTriangle,
  CheckCircle2,
  Cpu,
  ExternalLink,
  Keyboard,
  Layers,
  RefreshCw,
  Sliders,
  Sparkles,
} from "lucide-react";
import * as api from "./lib/api.ts";
import { SettingRow, SliderRow, ToggleSwitch } from "./components/SettingRow.tsx";
import { TransitionPreview } from "./components/TransitionPreview.tsx";
import {
  DEFAULT_SETTINGS,
  MODIFIER_LABELS,
  type AppSettings,
  type Diagnostics,
  type DisplaySpaces,
  type EasingCurve,
  type ModifierPreset,
  type ShortcutClash,
  type TransitionStyle,
} from "./types.ts";

type TabId = "motion" | "controls" | "system";

const STYLE_OPTIONS: { id: TransitionStyle; label: string; hint: string }[] = [
  { id: "zoom-slide", label: "Zoom Glide", hint: "3-beat zoom out, glide, zoom in" },
  { id: "depth-deck", label: "Depth Deck", hint: "Receding parallax + layered glide" },
  { id: "slide", label: "Slide", hint: "Pure VSync horizontal slide" },
  { id: "cross-fade", label: "Fade", hint: "WindowServer dissolve" },
  { id: "instant", label: "Instant", hint: "0 ms cut" },
];

const EASING_OPTIONS: { id: EasingCurve; label: string }[] = [
  { id: "snappy", label: "Snappy" },
  { id: "spring", label: "Spring" },
  { id: "smooth", label: "Smooth" },
];

const SPEED_PRESETS: {
  label: string;
  patch: Partial<AppSettings>;
}[] = [
  {
    label: "Zoom Glide (210 ms)",
    patch: { style: "zoom-slide", easing: "snappy", durationMs: 210, zoomPercent: 10, gapPx: 36, depthFadePercent: 40 },
  },
  {
    label: "Snap Zoom (150 ms)",
    patch: { style: "zoom-slide", easing: "spring", durationMs: 150, zoomPercent: 8, gapPx: 28, depthFadePercent: 30 },
  },
  {
    label: "Depth Deck (230 ms)",
    patch: { style: "depth-deck", easing: "snappy", durationMs: 230, zoomPercent: 11, depthFadePercent: 55 },
  },
  {
    label: "Silky (280 ms)",
    patch: { style: "zoom-slide", easing: "smooth", durationMs: 280, zoomPercent: 12, gapPx: 44, depthFadePercent: 45 },
  },
  {
    label: "Instant",
    patch: { style: "instant", durationMs: 0 },
  },
];

export default function App() {
  const [tab, setTab] = useState<TabId>("motion");
  const [settings, setSettings] = useState<AppSettings>(DEFAULT_SETTINGS);
  const [displays, setDisplays] = useState<DisplaySpaces[]>([]);
  const [diag, setDiag] = useState<Diagnostics | null>(null);
  const [clashes, setClashes] = useState<ShortcutClash[]>([]);
  const version = useAppVersion();
  const updater = useAppUpdate({ enabled: true });

  useEffect(() => {
    if (!updater.update) return;
    const id = toast(`SpaceGlide ${updater.update.version} is ready.`, {
      timeout: 0,
      onClose: updater.dismiss,
      actionProps: {
        children: updater.installing ? "Installing…" : "Restart to install",
        onPress: () => void updater.install().catch((e) => toast.danger(messageOf(e))),
      },
    });
    return () => toast.close(id);
  }, [updater.update, updater.installing, updater.install, updater.dismiss]);

  const refreshSystem = useCallback(async () => {
    const [d, g, c] = await Promise.all([
      api.getDisplays(),
      api.getDiagnostics(),
      api.getShortcutClashes(),
    ]);
    setDisplays(d);
    setDiag(g);
    setClashes(c);
  }, []);

  useEffect(() => {
    void api.getSettings().then((s) => setSettings(s));
    void refreshSystem();

    let unlistenSpace: (() => void) | undefined;
    let unlistenDiag: (() => void) | undefined;
    void api.onNativeEvent("space-changed", () => void api.getDisplays().then(setDisplays)).then((fn) => {
      unlistenSpace = fn;
    });
    void api.onNativeEvent("diagnostics-changed", () => void refreshSystem()).then((fn) => {
      unlistenDiag = fn;
    });

    const poll = window.setInterval(() => {
      void api.getDiagnostics().then(setDiag);
    }, 3000);

    return () => {
      unlistenSpace?.();
      unlistenDiag?.();
      window.clearInterval(poll);
    };
  }, [refreshSystem]);

  const patchSettings = useCallback(
    (patch: Partial<AppSettings>) => {
      setSettings((prev) => {
        const next = { ...prev, ...patch };
        void api.updateSettings(next).then((saved) => {
          setSettings(saved);
          void api.getShortcutClashes().then(setClashes);
          void api.getDiagnostics().then(setDiag);
        });
        return next;
      });
    },
    [],
  );

  const activeDisplay = displays.find((d) => d.isActive) ?? displays[0];
  const hasMultipleSpaces = (activeDisplay?.spaces.length ?? 0) >= 2;
  const modSymbol = MODIFIER_LABELS[settings.modifierPreset].symbols;

  const navItems: { id: TabId; label: string; icon: typeof Sparkles; badge?: string }[] = [
    { id: "motion", label: "Motion", icon: Sparkles },
    {
      id: "controls",
      label: "Controls",
      icon: Keyboard,
      badge: clashes.length > 0 ? String(clashes.length) : undefined,
    },
    {
      id: "system",
      label: "System",
      icon: Cpu,
      badge: diag && !diag.hasAccessibility && settings.enableTrackpadSwipes ? "!" : undefined,
    },
  ];

  const sidebar = (
    <div className="flex h-full flex-col">
      <div className="tau-drag-strip" />
      <div className="px-3.5 pb-3 pt-1">
        <div className="flex items-center gap-2">
          <div className="flex h-7 w-7 items-center justify-center rounded-lg bg-[var(--accent)] text-white shadow-sm">
            <Layers className="h-4 w-4" />
          </div>
          <div>
            <div className="text-[13px] font-semibold leading-tight">SpaceGlide</div>
            <div className="text-[11px] text-[var(--muted)]">120 Hz Space Switcher</div>
          </div>
        </div>
      </div>

      <nav className="flex flex-1 flex-col gap-0.5 px-2">
        {navItems.map((item) => {
          const Icon = item.icon;
          const active = tab === item.id;
          return (
            <button
              key={item.id}
              type="button"
              onClick={() => setTab(item.id)}
              className={`flex w-full items-center justify-between rounded-lg px-2.5 py-2 text-left text-[13px] font-medium transition-colors ${
                active
                  ? "bg-[var(--accent)]/15 text-[var(--accent)]"
                  : "text-[var(--foreground)]/80 hover:bg-[var(--default)]"
              }`}
            >
              <span className="flex items-center gap-2.5">
                <Icon className="h-4 w-4 shrink-0" />
                {item.label}
              </span>
              {item.badge && (
                <span className="sg-mono rounded-full bg-amber-500/20 px-1.5 py-0.5 text-[10px] font-semibold text-amber-500">
                  {item.badge}
                </span>
              )}
            </button>
          );
        })}
      </nav>

      {/* Bottom engine status pill */}
      <div className="p-3">
        <div className="rounded-xl border border-[var(--border)] bg-[var(--surface)]/70 p-2.5 text-[11px]">
          <div className="flex items-center justify-between">
            <span className="text-[var(--muted)]">SkyLight Engine</span>
            {diag?.skylightLoaded ? (
              <span className="flex items-center gap-1 font-medium text-emerald-500">
                <CheckCircle2 className="h-3 w-3" /> Ready
              </span>
            ) : (
              <span className="flex items-center gap-1 font-medium text-amber-500">
                <AlertTriangle className="h-3 w-3" /> Offline
              </span>
            )}
          </div>
          <div className="mt-1.5 flex items-center justify-between">
            <span className="text-[var(--muted)]">Trackpad Tap</span>
            <span className="font-medium">
              {!settings.enableTrackpadSwipes
                ? "Off"
                : diag?.gestureTapRunning
                  ? "Active"
                  : "Needs Access"}
            </span>
          </div>
        </div>
      </div>
    </div>
  );

  return (
    <AppShell sidebar={sidebar}>
      <ScrollShadow className="h-full overflow-y-auto px-6 pb-8 pt-2">
        <div className="mx-auto max-w-[640px] space-y-5">
          {/* Header */}
          <div className="flex items-center justify-between">
            <div>
              <h1 className="text-[18px] font-semibold tracking-tight">
                {tab === "motion"
                  ? "Transition Motion"
                  : tab === "controls"
                    ? "Shortcuts & Gestures"
                    : "System & Diagnostics"}
              </h1>
              <p className="text-[12px] text-[var(--muted)]">
                {tab === "motion"
                  ? "Switches the active Space at frame 0 so your new desktop is immediately reactive."
                  : tab === "controls"
                    ? "Intercepts trackpad swipes and global hotkeys before the Dock starts its slow slide."
                    : "Permissions, macOS Space preferences, and SkyLight bridge status."}
              </p>
            </div>
            <Button size="sm" variant="secondary" onPress={() => void refreshSystem()}>
              <RefreshCw className="h-3.5 w-3.5" />
              Refresh
            </Button>
          </div>

          {tab === "motion" && (
            <>
              <TransitionPreview
                settings={settings}
                canRealSwitch={Boolean(diag?.skylightLoaded && hasMultipleSpaces)}
                onRealMove={(dir) => {
                  void api.moveSpace(dir);
                }}
              />

              {/* Real Spaces Strip */}
              {activeDisplay && (
                <div className="sg-section p-3.5">
                  <div className="mb-2 flex items-center justify-between text-[12px]">
                    <span className="font-medium">
                      Active Display ({Math.round(activeDisplay.width)}×{Math.round(activeDisplay.height)})
                    </span>
                    <span className="text-[var(--muted)]">
                      {activeDisplay.spaces.length} {activeDisplay.spaces.length === 1 ? "Space" : "Spaces"}
                    </span>
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {activeDisplay.spaces.map((sp, index) => {
                      const isCurrent = sp.id === activeDisplay.currentSpaceId;
                      return (
                        <Button
                          key={sp.id}
                          size="sm"
                          variant={isCurrent ? "primary" : "secondary"}
                          onPress={() => void api.switchToSpace(activeDisplay.identifier, sp.id)}
                        >
                          {sp.isFullscreen ? `Full ${index + 1}` : `Desktop ${index + 1}`}
                        </Button>
                      );
                    })}
                  </div>
                  {!hasMultipleSpaces && (
                    <div className="mt-2 text-[11px] text-[var(--muted)]">
                      Add another desktop in Mission Control (⌃↑ → +) to test real Space switching.
                    </div>
                  )}
                </div>
              )}

              {/* Quick feel presets */}
              <div className="flex flex-wrap items-center gap-1.5">
                <span className="mr-1 flex items-center gap-1 text-[12px] text-[var(--muted)]">
                  <Sliders className="h-3.5 w-3.5" /> Presets:
                </span>
                {SPEED_PRESETS.map((preset) => (
                  <Button
                    key={preset.label}
                    size="sm"
                    variant="secondary"
                    onPress={() => patchSettings(preset.patch)}
                  >
                    {preset.label}
                  </Button>
                ))}
              </div>

              {/* Style & Tuning Controls */}
              <div className="sg-section">
                <SettingRow title="Transition style" description="VSync-locked on your display's native refresh rate">
                  <div className="flex flex-wrap justify-end gap-1">
                    {STYLE_OPTIONS.map((opt) => (
                      <Button
                        key={opt.id}
                        size="sm"
                        variant={settings.style === opt.id ? "primary" : "secondary"}
                        onPress={() => patchSettings({ style: opt.id })}
                      >
                        {opt.label}
                      </Button>
                    ))}
                  </div>
                </SettingRow>

                <SliderRow
                  title="Animation speed"
                  description="Lower is faster and more immediate. Native macOS takes ~600–900 ms including input lock."
                  value={settings.durationMs}
                  valueLabel={`${settings.durationMs} ms`}
                  min={0}
                  max={450}
                  step={10}
                  disabled={settings.style === "instant"}
                  onChange={(durationMs) => patchSettings({ durationMs })}
                />

                <SliderRow
                  title="Zoom-out depth"
                  description="How far desktops pull back during Zoom Glide or Depth Deck."
                  value={settings.zoomPercent}
                  valueLabel={`${settings.zoomPercent}% (→ ${(100 - settings.zoomPercent).toFixed(0)}%)`}
                  min={0}
                  max={18}
                  step={1}
                  disabled={settings.style !== "zoom-slide" && settings.style !== "depth-deck"}
                  onChange={(zoomPercent) => patchSettings({ zoomPercent })}
                />

                <SliderRow
                  title="Desktop gap"
                  description="Separation between outgoing and incoming desktops at peak zoom."
                  value={settings.gapPx}
                  valueLabel={`${settings.gapPx} pt`}
                  min={0}
                  max={64}
                  step={4}
                  disabled={settings.style !== "zoom-slide"}
                  onChange={(gapPx) => patchSettings({ gapPx })}
                />

                <SliderRow
                  title="Depth fade"
                  description="Softly dims the outgoing desktop while brightening the arriving one via WindowServer alpha."
                  value={settings.depthFadePercent}
                  valueLabel={`${settings.depthFadePercent}%`}
                  min={0}
                  max={75}
                  step={5}
                  disabled={settings.style !== "zoom-slide" && settings.style !== "depth-deck"}
                  onChange={(depthFadePercent) => patchSettings({ depthFadePercent })}
                />

                <SettingRow
                  title="Motion curve"
                  description="Snappy gets the new desktop in front of your eyes in the first half of the switch."
                >
                  <div className="flex gap-1">
                    {EASING_OPTIONS.map((opt) => (
                      <Button
                        key={opt.id}
                        size="sm"
                        variant={settings.easing === opt.id ? "primary" : "secondary"}
                        isDisabled={settings.style === "instant" || settings.style === "cross-fade"}
                        onPress={() => patchSettings({ easing: opt.id })}
                      >
                        {opt.label}
                      </Button>
                    ))}
                  </div>
                </SettingRow>

                <SettingRow
                  title="Wrap around edges"
                  description="Switching right from the last Space jumps cleanly to the first (and vice versa)."
                >
                  <ToggleSwitch
                    isSelected={settings.wrapAround}
                    onChange={(wrapAround) => patchSettings({ wrapAround })}
                    ariaLabel="Wrap around edges"
                  />
                </SettingRow>

                <SettingRow
                  title="Cross-fade when Reduce Motion is on"
                  description="Respect macOS Accessibility → Reduce Motion by dissolving instead of zooming."
                >
                  <ToggleSwitch
                    isSelected={settings.crossfadeOnReduceMotion}
                    onChange={(crossfadeOnReduceMotion) =>
                      patchSettings({ crossfadeOnReduceMotion })
                    }
                    ariaLabel="Cross-fade on Reduce Motion"
                  />
                </SettingRow>
              </div>
            </>
          )}

          {tab === "controls" && (
            <>
              {/* Trackpad Swipes */}
              <div className="sg-section">
                <SettingRow
                  title="Intercept trackpad swipes"
                  description="Replaces the Dock's slow 3/4-finger swipe with SpaceGlide's instant zoom-slide. Requires Accessibility access."
                >
                  <ToggleSwitch
                    isSelected={settings.enableTrackpadSwipes}
                    onChange={(enableTrackpadSwipes) => patchSettings({ enableTrackpadSwipes })}
                    ariaLabel="Intercept trackpad swipes"
                  />
                </SettingRow>

                {settings.enableTrackpadSwipes && diag && !diag.hasAccessibility && (
                  <div className="sg-row bg-amber-500/10">
                    <div className="flex items-start gap-2.5 text-[12px]">
                      <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-500" />
                      <div>
                        <div className="font-medium text-amber-500">
                          Accessibility permission required for trackpad swipes
                        </div>
                        <div className="text-[var(--muted)]">
                          Grant SpaceGlide access in Privacy & Security → Accessibility, then click Re-enable Tap.
                        </div>
                      </div>
                    </div>
                    <div className="flex shrink-0 gap-1.5">
                      <Button
                        size="sm"
                        variant="primary"
                        onPress={() => {
                          void api.requestAccessibility();
                          void api.openAccessibilitySettings();
                        }}
                      >
                        Grant Access
                      </Button>
                      <Button
                        size="sm"
                        variant="secondary"
                        onPress={() => void api.retryGestureTap().then(setDiag)}
                      >
                        Re-enable Tap
                      </Button>
                    </div>
                  </div>
                )}
              </div>

              {/* Keyboard Shortcuts */}
              <div className="sg-section">
                <SettingRow
                  title="Modifier keys"
                  description="Held with Left/Right arrows or digits 1–9. Registered globally via Carbon (no Accessibility needed)."
                >
                  <div className="flex flex-wrap justify-end gap-1">
                    {(Object.keys(MODIFIER_LABELS) as ModifierPreset[]).map((preset) => (
                      <Button
                        key={preset}
                        size="sm"
                        variant={settings.modifierPreset === preset ? "primary" : "secondary"}
                        onPress={() => patchSettings({ modifierPreset: preset })}
                      >
                        {MODIFIER_LABELS[preset].symbols}
                      </Button>
                    ))}
                  </div>
                </SettingRow>

                <SettingRow
                  title="Previous / Next Space"
                  description="Step one Space left or right on the active display."
                >
                  <div className="flex items-center gap-3">
                    <div className="flex items-center gap-1">
                      <Kbd>{modSymbol}←</Kbd>
                      <Kbd>{modSymbol}→</Kbd>
                    </div>
                    <ToggleSwitch
                      isSelected={settings.enableArrowHotkeys}
                      onChange={(enableArrowHotkeys) => patchSettings({ enableArrowHotkeys })}
                      ariaLabel="Enable arrow shortcuts"
                    />
                  </div>
                </SettingRow>

                <SettingRow
                  title="Jump directly to Space 1–9"
                  description="Slides directly from your current Space to the target Space in one jump."
                >
                  <div className="flex items-center gap-3">
                    <Kbd>{modSymbol}1–9</Kbd>
                    <ToggleSwitch
                      isSelected={settings.enableNumberHotkeys}
                      onChange={(enableNumberHotkeys) => patchSettings({ enableNumberHotkeys })}
                      ariaLabel="Enable number shortcuts"
                    />
                  </div>
                </SettingRow>

                <SettingRow
                  title="Count desktops only"
                  description="Skip full-screen app Spaces when numbering 1–9 and in the menu bar badge."
                >
                  <ToggleSwitch
                    isSelected={settings.desktopOnlyNumbering}
                    onChange={(desktopOnlyNumbering) => patchSettings({ desktopOnlyNumbering })}
                    ariaLabel="Count desktops only"
                  />
                </SettingRow>
              </div>

              {/* Clashes Warning */}
              {clashes.length > 0 && (
                <div className="sg-section p-4">
                  <div className="flex items-start justify-between gap-3">
                    <div className="flex items-start gap-2.5">
                      <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-500" />
                      <div>
                        <div className="text-[13px] font-semibold">
                          {clashes.length} macOS shortcut {clashes.length === 1 ? "conflict" : "conflicts"} detected
                        </div>
                        <p className="mt-0.5 text-[12px] text-[var(--muted)]">
                          Disable Mission Control&apos;s matching shortcuts in System Settings → Keyboard → Keyboard Shortcuts → Mission Control so macOS doesn&apos;t also trigger its slow slide.
                        </p>
                      </div>
                    </div>
                    <Button
                      size="sm"
                      variant="secondary"
                      onPress={() => void api.openKeyboardShortcutsSettings()}
                    >
                      Open Settings
                      <ExternalLink className="h-3 w-3" />
                    </Button>
                  </div>
                  <div className="mt-3 flex flex-wrap gap-1.5">
                    {clashes.map((c) => (
                      <Chip key={`${c.binding}-${c.systemShortcutId}`} size="sm" color="warning" variant="soft">
                        {modSymbol} {c.binding} ↔ {c.systemShortcutName}
                      </Chip>
                    ))}
                  </div>
                </div>
              )}

              {/* Cmd+Tab Following */}
              <div className="sg-section">
                <SettingRow
                  title="Animate ⌘Tab app switching"
                  description="When activating an app on another Space via ⌘Tab or the Dock, switch using SpaceGlide. Turn off macOS's built-in switch option below to avoid a double slide."
                >
                  <ToggleSwitch
                    isSelected={settings.followAppActivation}
                    onChange={(followAppActivation) => patchSettings({ followAppActivation })}
                    ariaLabel="Animate Cmd+Tab app switching"
                  />
                </SettingRow>

                <SettingRow
                  title="macOS: Switch Space on app activation"
                  description="Native macOS Mission Control setting. Turn OFF when using SpaceGlide's ⌘Tab animation above."
                >
                  <ToggleSwitch
                    isSelected={diag?.macosSwitchOnActivate ?? true}
                    onChange={(enabled) => {
                      void api.setMacosSwitchOnActivate(enabled).then(() => refreshSystem());
                    }}
                    ariaLabel="macOS switch Space on app activation"
                  />
                </SettingRow>
              </div>
            </>
          )}

          {tab === "system" && (
            <>
              <div className="sg-section">
                <SettingRow
                  title="SkyLight & WindowManagement Bridge"
                  description={
                    diag?.loadError
                      ? diag.loadError
                      : "Uses Apple's private SkyLight bridged Space transform operations with SIP fully enabled."
                  }
                >
                  <Chip
                    size="sm"
                    color={diag?.skylightLoaded ? "success" : "danger"}
                    variant="soft"
                  >
                    {diag?.skylightLoaded ? "Loaded" : "Unavailable"}
                  </Chip>
                </SettingRow>

                <SettingRow
                  title="macOS Version"
                  description="Automatically adapts trackpad gesture handling across macOS 14–27."
                >
                  <span className="sg-mono text-[12px]">{diag?.macosVersion ?? "—"}</span>
                </SettingRow>

                <SettingRow
                  title="Accessibility Permission"
                  description="Only needed for intercepting 3/4-finger trackpad swipes. Hotkeys work without it."
                >
                  <div className="flex items-center gap-2">
                    <Chip
                      size="sm"
                      color={diag?.hasAccessibility ? "success" : "warning"}
                      variant="soft"
                    >
                      {diag?.hasAccessibility ? "Granted" : "Not Granted"}
                    </Chip>
                    {!diag?.hasAccessibility && (
                      <Button
                        size="sm"
                        variant="secondary"
                        onPress={() => {
                          void api.requestAccessibility();
                          void api.openAccessibilitySettings();
                        }}
                      >
                        Open
                      </Button>
                    )}
                  </div>
                </SettingRow>

                <SettingRow
                  title="Trackpad Gesture Tap"
                  description="CGEventTap intercepting horizontal Dock swipes before the Dock sees them."
                >
                  <div className="flex items-center gap-2">
                    <Chip
                      size="sm"
                      color={diag?.gestureTapRunning ? "success" : "default"}
                      variant="soft"
                    >
                      {diag?.gestureTapRunning ? "Running" : "Stopped"}
                    </Chip>
                    {settings.enableTrackpadSwipes && !diag?.gestureTapRunning && (
                      <Button
                        size="sm"
                        variant="secondary"
                        onPress={() => void api.retryGestureTap().then(setDiag)}
                      >
                        Start Tap
                      </Button>
                    )}
                  </div>
                </SettingRow>

                <SettingRow
                  title="Registered Global Hotkeys"
                  description="Active Carbon hotkey bindings listening right now."
                >
                  <span className="sg-mono text-[12px]">{diag?.hotkeysRegistered ?? 0}</span>
                </SettingRow>

                <SettingRow
                  title="Updates"
                  description={`SpaceGlide ${version ? `v${version}` : "dev"} — automatic updates via GitHub Releases.`}
                >
                  <Button
                    size="sm"
                    variant="secondary"
                    isDisabled={updater.status === "checking" || updater.installing}
                    onPress={() => void updater.check()}
                  >
                    {updater.status === "checking"
                      ? "Checking…"
                      : updater.status === "latest"
                        ? "Up to date"
                        : "Check for updates"}
                  </Button>
                </SettingRow>
              </div>

              <div className="sg-section p-4 text-[12px] leading-relaxed text-[var(--muted)]">
                <div className="mb-1 text-[13px] font-semibold text-[var(--foreground)]">
                  Why SpaceGlide feels instantly reactive
                </div>
                Unlike macOS&apos;s native slide (where the Dock locks focus and delays input until the full
                ~400–500 ms slide finishes), SpaceGlide tells WindowServer to make the destination Space active
                at <strong>t = 0 ms</strong>, then drives both Spaces&apos; GPU transforms directly at 120 Hz via{" "}
                <code>SLSBridgedSpaceSetTransformOperation</code>. You can start typing or trigger another
                switch immediately—even mid-animation.
              </div>
            </>
          )}
        </div>
      </ScrollShadow>
      <Toast.Provider placement="bottom end" />
    </AppShell>
  );
}
