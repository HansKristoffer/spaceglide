import type { EasingCurve, TransitionStyle } from "../types.ts";

export interface PreviewFrame {
  oldScale: number;
  newScale: number;
  oldDx: number;
  newDx: number;
  oldOpacity: number;
  newOpacity: number;
}

function cubicBezier(x: number, x1: number, y1: number, x2: number, y2: number): number {
  const clamped = Math.max(0, Math.min(1, x));
  if (clamped <= 0) return 0;
  if (clamped >= 1) return 1;

  const sampleX = (t: number) => {
    const u = 1 - t;
    return 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t;
  };
  const sampleDx = (t: number) => {
    const u = 1 - t;
    return 3 * u * u * x1 + 6 * u * t * (x2 - x1) + 3 * t * t * (1 - x2);
  };
  const sampleY = (t: number) => {
    const u = 1 - t;
    return 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t;
  };

  let t = clamped;
  for (let i = 0; i < 8; i++) {
    const err = sampleX(t) - clamped;
    if (Math.abs(err) < 1e-7) break;
    const dx = sampleDx(t);
    if (Math.abs(dx) < 1e-7) break;
    t = Math.max(0, Math.min(1, t - err / dx));
  }
  return sampleY(t);
}

function remap(t: number, start: number, end: number): number {
  if (end <= start) return t >= end ? 1 : 0;
  return Math.max(0, Math.min(1, (t - start) / (end - start)));
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const u = remap(x, edge0, edge1);
  return u * u * (3 - 2 * u);
}

export function easeSlide(progress: number, easing: EasingCurve): number {
  const t = Math.max(0, Math.min(1, progress));
  if (easing === "snappy") {
    return cubicBezier(t, 0.32, 0.72, 0.0, 1.0);
  }
  if (easing === "smooth") {
    return cubicBezier(t, 0.65, 0.0, 0.2, 1.0);
  }
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  const k = 9.0;
  const end = 1 - (1 + k) * Math.exp(-k);
  return (1 - (1 + k * t) * Math.exp(-k * t)) / end;
}

export function zoomEnvelope(progress: number): number {
  const t = Math.max(0, Math.min(1, progress));
  if (t <= 0 || t >= 1) return 0;
  if (t < 0.28) {
    return cubicBezier(t / 0.28, 0.16, 1.0, 0.3, 1.0);
  }
  if (t <= 0.54) {
    return 1;
  }
  return 1 - cubicBezier((t - 0.54) / 0.46, 0.32, 0.0, 0.2, 1.0);
}

export function evaluatePreviewFrame(
  progress: number,
  options: {
    style: TransitionStyle;
    easing: EasingCurve;
    direction: 1 | -1;
    zoomPercent: number;
    gapPx: number;
    depthFadePercent: number;
    viewportWidth: number;
    referenceDisplayWidth?: number;
  },
): PreviewFrame {
  const t = Math.max(0, Math.min(1, progress));
  const { style, easing, direction, zoomPercent, gapPx, depthFadePercent, viewportWidth } = options;
  const refW = options.referenceDisplayWidth ?? 1512;

  if (style === "instant") {
    return {
      oldScale: 1,
      newScale: 1,
      oldDx: -direction * viewportWidth + 0,
      newDx: 0,
      oldOpacity: 0,
      newOpacity: 1,
    };
  }

  if (style === "cross-fade") {
    return {
      oldScale: 1,
      newScale: 1,
      oldDx: 0,
      newDx: 0,
      oldOpacity: 1 - t,
      newOpacity: t,
    };
  }

  const zoomDepth = Math.max(0, Math.min(0.25, zoomPercent / 100));
  const depthFade = Math.max(0, Math.min(0.85, depthFadePercent / 100));

  if (style === "zoom-slide") {
    const scaledGap = (Math.max(0, Math.min(80, gapPx)) / refW) * viewportWidth;
    const env = zoomDepth > 0 || scaledGap > 0 ? zoomEnvelope(t) : 0;
    const slideT = remap(t, 0.06, 0.9);
    const slide = easeSlide(slideT, easing);

    const exitExtra = smoothstep(0.35, 1.0, t) * 0.18;
    const oldScale = Math.max(0.65, Math.min(1, 1 - zoomDepth * env * (1 + exitExtra)));
    const newScale = Math.max(0.65, Math.min(1, 1 - zoomDepth * env));

    const stride = 0.5 * (oldScale + newScale) * viewportWidth + scaledGap * env;
    const oldOpacity = 1 - depthFade * smoothstep(0.18, 0.88, t);
    const newOpacity = 1 - depthFade * 0.65 * (1 - smoothstep(0.04, 0.52, t));

    return {
      oldScale,
      newScale,
      oldDx: -direction * slide * stride + 0,
      newDx: direction * (1 - slide) * stride + 0,
      oldOpacity,
      newOpacity,
    };
  }

  if (style === "depth-deck") {
    const slide = easeSlide(t, easing);
    const recede = cubicBezier(t, 0.22, 1.0, 0.36, 1.0);
    const oldScale = Math.max(0.65, Math.min(1, 1 - zoomDepth * 1.25 * recede));
    const newScale = Math.max(0.75, Math.min(1, 1 - zoomDepth * 0.45 * (1 - slide)));

    const effectiveFade = Math.min(0.85, Math.max(depthFade, 0.45));
    const oldOpacity = 1 - effectiveFade * smoothstep(0.05, 0.85, t);
    const newOpacity = 1 - effectiveFade * 0.45 * (1 - smoothstep(0.0, 0.4, t));

    return {
      oldScale,
      newScale,
      oldDx: -direction * recede * viewportWidth * 0.26 + 0,
      newDx: direction * (1 - slide) * viewportWidth + 0,
      oldOpacity,
      newOpacity,
    };
  }

  // Pure slide
  const slide = easeSlide(t, easing);
  return {
    oldScale: 1,
    newScale: 1,
    oldDx: -direction * slide * viewportWidth + 0,
    newDx: direction * (1 - slide) * viewportWidth + 0,
    oldOpacity: 1,
    newOpacity: 1,
  };
}
