import { describe, expect, test } from "bun:test";
import { easeSlide, evaluatePreviewFrame, zoomEnvelope } from "../src/lib/motion.ts";

describe("motion curves", () => {
  test("zoomEnvelope starts and ends at 0 and peaks near t=0.4", () => {
    expect(zoomEnvelope(0)).toBe(0);
    expect(zoomEnvelope(1)).toBe(0);
    const peak = zoomEnvelope(0.397);
    expect(peak).toBeGreaterThan(0.99);
    expect(peak).toBeLessThanOrEqual(1);
  });

  test("easeSlide is monotonic from 0 to 1 for all curves", () => {
    for (const easing of ["snappy", "smooth", "spring"] as const) {
      expect(easeSlide(0, easing)).toBe(0);
      expect(easeSlide(1, easing)).toBe(1);
      let prev = 0;
      for (let i = 1; i <= 20; i++) {
        const val = easeSlide(i / 20, easing);
        expect(val).toBeGreaterThanOrEqual(prev - 1e-6);
        prev = val;
      }
    }
  });

  test("evaluatePreviewFrame lands cleanly at scale 1 and dx 0", () => {
    const start = evaluatePreviewFrame(0, {
      style: "zoom-slide",
      easing: "snappy",
      direction: 1,
      zoomPercent: 10,
      gapPx: 36,
      depthFadePercent: 40,
      viewportWidth: 400,
    });
    expect(start.oldScale).toBe(1);
    expect(start.oldDx).toBe(0);
    expect(start.newDx).toBe(400);

    const end = evaluatePreviewFrame(1, {
      style: "zoom-slide",
      easing: "snappy",
      direction: 1,
      zoomPercent: 10,
      gapPx: 36,
      depthFadePercent: 40,
      viewportWidth: 400,
    });
    expect(end.newScale).toBe(1);
    expect(end.newDx).toBe(0);
    expect(end.oldDx).toBe(-400);
    expect(end.newOpacity).toBe(1);
  });

  test("depth-deck recedes outgoing space while incoming lands cleanly", () => {
    const mid = evaluatePreviewFrame(0.5, {
      style: "depth-deck",
      easing: "snappy",
      direction: 1,
      zoomPercent: 11,
      gapPx: 0,
      depthFadePercent: 55,
      viewportWidth: 400,
    });
    expect(mid.oldScale).toBeLessThan(mid.newScale);
    expect(mid.oldOpacity).toBeLessThan(mid.newOpacity);

    const end = evaluatePreviewFrame(1, {
      style: "depth-deck",
      easing: "snappy",
      direction: 1,
      zoomPercent: 11,
      gapPx: 0,
      depthFadePercent: 55,
      viewportWidth: 400,
    });
    expect(end.newScale).toBe(1);
    expect(end.newDx).toBe(0);
    expect(end.newOpacity).toBe(1);
  });
});
