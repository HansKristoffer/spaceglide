import { useCallback, useEffect, useRef, useState } from "react";
import { Button } from "@heroui/react";
import { ChevronLeft, ChevronRight, Play } from "lucide-react";
import { evaluatePreviewFrame, type PreviewFrame } from "../lib/motion.ts";
import type { AppSettings } from "../types.ts";

interface MockDesktop {
  id: number;
  label: string;
  gradient: string;
  accent: string;
}

const MOCK_DESKTOPS: MockDesktop[] = [
  {
    id: 1,
    label: "Desktop 1 — Editor",
    gradient: "linear-gradient(135deg, #1b2845 0%, #274060 55%, #335c81 100%)",
    accent: "#60a5fa",
  },
  {
    id: 2,
    label: "Desktop 2 — Browser",
    gradient: "linear-gradient(135deg, #2d1b4e 0%, #4b2a7b 55%, #6b3fa0 100%)",
    accent: "#c084fc",
  },
  {
    id: 3,
    label: "Desktop 3 — Terminal",
    gradient: "linear-gradient(135deg, #132a2e 0%, #1d4d4f 55%, #2c7873 100%)",
    accent: "#34d399",
  },
];

function DesktopCard({
  desktop,
  scale,
  dx,
  opacity,
}: {
  desktop: MockDesktop;
  scale: number;
  dx: number;
  opacity: number;
}) {
  return (
    <div
      className="absolute inset-0 overflow-hidden rounded-[8px]"
      style={{
        background: desktop.gradient,
        opacity,
        transform: `translate3d(${dx.toFixed(2)}px, 0, 0) scale(${scale.toFixed(4)})`,
        transformOrigin: "center center",
        willChange: "transform, opacity",
        boxShadow: scale < 0.999 ? "0 12px 32px rgba(0,0,0,0.45)" : "none",
      }}
    >
      {/* Top menu bar */}
      <div className="flex h-4 items-center justify-between bg-black/25 px-2.5 text-[9px] text-white/80">
        <span className="font-medium">{desktop.label}</span>
        <span className="sg-mono opacity-70">120 Hz</span>
      </div>

      {/* Stylized app windows */}
      <div className="relative h-full p-3">
        <div className="h-[68%] w-[64%] rounded-md border border-white/15 bg-black/30 p-2 backdrop-blur-sm">
          <div className="mb-2 flex gap-1">
            <span className="h-1.5 w-1.5 rounded-full bg-rose-400/80" />
            <span className="h-1.5 w-1.5 rounded-full bg-amber-300/80" />
            <span className="h-1.5 w-1.5 rounded-full bg-emerald-400/80" />
          </div>
          <div className="space-y-1.5">
            <div className="h-1.5 w-3/4 rounded-full bg-white/25" />
            <div className="h-1.5 w-1/2 rounded-full bg-white/15" />
            <div
              className="mt-2 h-1.5 w-2/3 rounded-full"
              style={{ backgroundColor: desktop.accent, opacity: 0.7 }}
            />
          </div>
        </div>
        <div className="absolute right-3 bottom-7 h-[46%] w-[34%] rounded-md border border-white/15 bg-white/10 p-2 backdrop-blur-sm">
          <div className="h-1.5 w-2/3 rounded-full bg-white/30" />
          <div className="mt-1.5 h-1.5 w-1/2 rounded-full bg-white/20" />
        </div>
      </div>
    </div>
  );
}

export function TransitionPreview({
  settings,
  onRealMove,
  canRealSwitch,
}: {
  settings: AppSettings;
  onRealMove: (dir: -1 | 1) => void;
  canRealSwitch: boolean;
}) {
  const stageRef = useRef<HTMLDivElement>(null);
  const rafRef = useRef<number | null>(null);
  const [activeIdx, setActiveIdx] = useState(0);
  const [slowMo, setSlowMo] = useState(false);
  const [anim, setAnim] = useState<{
    fromIdx: number;
    toIdx: number;
    frame: PreviewFrame;
  } | null>(null);

  const stopAnim = useCallback(() => {
    if (rafRef.current !== null) {
      cancelAnimationFrame(rafRef.current);
      rafRef.current = null;
    }
  }, []);

  useEffect(() => () => stopAnim(), [stopAnim]);

  const triggerPreview = useCallback(
    (direction: 1 | -1) => {
      stopAnim();
      const fromIdx = activeIdx;
      const toIdx = (fromIdx + direction + MOCK_DESKTOPS.length) % MOCK_DESKTOPS.length;
      setActiveIdx(toIdx);

      const width = stageRef.current?.clientWidth || 380;
      const duration = settings.style === "instant" ? 0 : settings.durationMs * (slowMo ? 4 : 1);
      if (duration <= 0) {
        setAnim(null);
        return;
      }

      const start = performance.now();
      const tick = (now: number) => {
        const progress = Math.min(1, (now - start) / duration);
        if (progress >= 1) {
          setAnim(null);
          rafRef.current = null;
          return;
        }
        const frame = evaluatePreviewFrame(progress, {
          style: settings.style,
          easing: settings.easing,
          direction,
          zoomPercent: settings.zoomPercent,
          gapPx: settings.gapPx,
          depthFadePercent: settings.depthFadePercent,
          viewportWidth: width,
        });
        setAnim({ fromIdx, toIdx, frame });
        rafRef.current = requestAnimationFrame(tick);
      };
      rafRef.current = requestAnimationFrame(tick);
    },
    [activeIdx, settings, slowMo, stopAnim],
  );

  const currentDesktop = MOCK_DESKTOPS[activeIdx];

  return (
    <div className="sg-section p-4">
      <div className="mb-3 flex items-center justify-between">
        <div>
          <div className="text-[13px] font-semibold">Live Motion Preview</div>
          <div className="text-[12px] text-[var(--muted)]">
            {settings.style === "instant"
              ? "Instant cut (0 ms)"
              : settings.style === "zoom-slide"
                ? `Zoom to ${(100 - settings.zoomPercent).toFixed(0)}%, glide in ${settings.durationMs} ms · ${settings.depthFadePercent}% depth fade`
                : settings.style === "depth-deck"
                  ? `Recede + card glide in ${settings.durationMs} ms · ${settings.zoomPercent}% depth`
                  : `${settings.style === "slide" ? "Pure VSync slide" : "Cross-fade"} in ${settings.durationMs} ms`}
          </div>
        </div>
        <div className="flex items-center gap-1.5">
          <Button
            size="sm"
            variant={slowMo ? "primary" : "secondary"}
            onPress={() => setSlowMo((s) => !s)}
          >
            0.25× Slow-Mo
          </Button>
          <Button size="sm" variant="secondary" onPress={() => triggerPreview(-1)} aria-label="Preview left">
            <ChevronLeft className="h-3.5 w-3.5" />
          </Button>
          <Button size="sm" variant="primary" onPress={() => triggerPreview(1)}>
            <Play className="h-3 w-3" />
            Preview
          </Button>
        </div>
      </div>

      {/* Miniature screen stage */}
      <div
        ref={stageRef}
        onClick={() => triggerPreview(1)}
        role="button"
        tabIndex={0}
        onKeyDown={(e) => {
          if (e.key === "ArrowLeft") triggerPreview(-1);
          if (e.key === "ArrowRight" || e.key === " ") triggerPreview(1);
        }}
        className="relative h-44 w-full cursor-pointer overflow-hidden rounded-[10px] border border-white/10 bg-[#080a0f]"
      >
        {anim ? (
          <>
            <DesktopCard
              desktop={MOCK_DESKTOPS[anim.fromIdx]}
              scale={anim.frame.oldScale}
              dx={anim.frame.oldDx}
              opacity={anim.frame.oldOpacity}
            />
            <DesktopCard
              desktop={MOCK_DESKTOPS[anim.toIdx]}
              scale={anim.frame.newScale}
              dx={anim.frame.newDx}
              opacity={anim.frame.newOpacity}
            />
          </>
        ) : (
          <DesktopCard desktop={currentDesktop} scale={1} dx={0} opacity={1} />
        )}
      </div>

      {/* Real desktop switch bar */}
      <div className="mt-3 flex items-center justify-between gap-2 text-[12px]">
        <span className="text-[var(--muted)]">
          Click the preview above or test on your real macOS Spaces:
        </span>
        <div className="flex items-center gap-1.5">
          <Button
            size="sm"
            variant="secondary"
            isDisabled={!canRealSwitch}
            onPress={() => onRealMove(-1)}
          >
            <ChevronLeft className="h-3.5 w-3.5" />
            Switch Left
          </Button>
          <Button
            size="sm"
            variant="secondary"
            isDisabled={!canRealSwitch}
            onPress={() => onRealMove(1)}
          >
            Switch Right
            <ChevronRight className="h-3.5 w-3.5" />
          </Button>
        </div>
      </div>
    </div>
  );
}
