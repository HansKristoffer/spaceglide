#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SGMotionParams {
    /// 0 = ZoomSlide, 1 = DepthDeck, 2 = Slide, 3 = CrossFade, 4 = Instant
    pub style: u32,
    /// 0 = Snappy, 1 = Smooth, 2 = Spring
    pub easing: u32,
    /// +1 = move right (new space enters from right), -1 = move left
    pub direction: i32,
    /// 0.0 ..= 0.25 (e.g. 0.10 => scales down to 0.90 at peak)
    pub zoom_depth: f64,
    /// Visual gap between the two desktop cards at peak zoom (points)
    pub gap_px: f64,
    /// 0.0 ..= 0.85 (alpha fade intensity on outgoing/incoming spaces)
    pub depth_fade: f64,
    pub display_x: f64,
    pub display_y: f64,
    pub display_w: f64,
    pub display_h: f64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SGMotionFrame {
    pub old_a: f64,
    pub old_b: f64,
    pub old_c: f64,
    pub old_d: f64,
    pub old_tx: f64,
    pub old_ty: f64,

    pub new_a: f64,
    pub new_b: f64,
    pub new_c: f64,
    pub new_d: f64,
    pub new_tx: f64,
    pub new_ty: f64,

    pub old_scale: f64,
    pub new_scale: f64,
    pub old_dx: f64,
    pub new_dx: f64,
    pub old_alpha: f32,
    pub new_alpha: f32,
}

fn cubic_bezier(x: f64, x1: f64, y1: f64, x2: f64, y2: f64) -> f64 {
    let x = x.clamp(0.0, 1.0);
    if x <= 0.0 {
        return 0.0;
    }
    if x >= 1.0 {
        return 1.0;
    }

    let sample_x = |t: f64| -> f64 {
        let u = 1.0 - t;
        3.0 * u * u * t * x1 + 3.0 * u * t * t * x2 + t * t * t
    };
    let sample_dx = |t: f64| -> f64 {
        let u = 1.0 - t;
        3.0 * u * u * x1 + 6.0 * u * t * (x2 - x1) + 3.0 * t * t * (1.0 - x2)
    };
    let sample_y = |t: f64| -> f64 {
        let u = 1.0 - t;
        3.0 * u * u * t * y1 + 3.0 * u * t * t * y2 + t * t * t
    };

    let mut t = x;
    for _ in 0..8 {
        let err = sample_x(t) - x;
        if err.abs() < 1e-7 {
            break;
        }
        let dx = sample_dx(t);
        if dx.abs() < 1e-7 {
            break;
        }
        t = (t - err / dx).clamp(0.0, 1.0);
    }
    sample_y(t)
}

fn remap(t: f64, start: f64, end: f64) -> f64 {
    if end <= start {
        return if t >= end { 1.0 } else { 0.0 };
    }
    ((t - start) / (end - start)).clamp(0.0, 1.0)
}

fn smoothstep(edge0: f64, edge1: f64, x: f64) -> f64 {
    let u = remap(x, edge0, edge1);
    u * u * (3.0 - 2.0 * u)
}

/// Slide progression `0.0 -> 1.0` for the selected easing curve.
pub fn ease_slide(progress: f64, easing: u32) -> f64 {
    let t = progress.clamp(0.0, 1.0);
    match easing {
        // 0: Snappy — Apple iOS/iPadOS fluid drawer/page curve: fast decisive launch, silky settle
        0 => cubic_bezier(t, 0.32, 0.72, 0.0, 1.0),
        // 1: Smooth — dramatic strong S-curve with fast center glide and plush landings
        1 => cubic_bezier(t, 0.65, 0.0, 0.20, 1.0),
        // 2: Spring — fast critically-damped physical spring response
        _ => {
            if t <= 0.0 {
                0.0
            } else if t >= 1.0 {
                1.0
            } else {
                let k: f64 = 9.0;
                let end = 1.0 - (1.0 + k) * (-k).exp();
                (1.0 - (1.0 + k * t) * (-k * t).exp()) / end
            }
        }
    }
}

/// 3-beat overlapping zoom envelope (`0 -> 1 -> 0`):
/// - Fast pull-back (`0.00 -> 0.28`) so you immediately feel the desktop lift off
/// - Sustained zoom plateau (`0.28 -> 0.54`) while the two desktops glide past each other
/// - Lush zoom-in (`0.54 -> 1.00`) landing cleanly at 1.0 with zero snap
pub fn zoom_envelope(progress: f64) -> f64 {
    let t = progress.clamp(0.0, 1.0);
    if t <= 0.0 || t >= 1.0 {
        return 0.0;
    }
    if t < 0.28 {
        cubic_bezier(t / 0.28, 0.16, 1.0, 0.30, 1.0)
    } else if t <= 0.54 {
        1.0
    } else {
        let u = (t - 0.54) / 0.46;
        1.0 - cubic_bezier(u, 0.32, 0.0, 0.20, 1.0)
    }
}

/// Computes the inverse `CGAffineTransform` (screen -> space) that visually draws a Space
/// scaled by `scale` around display center `(cx, cy)` and shifted horizontally by `dx`.
fn inverse_space_transform(scale: f64, dx: f64, cx: f64, cy: f64) -> (f64, f64, f64, f64) {
    let safe_scale = scale.clamp(0.5, 1.0);
    let inv = 1.0 / safe_scale;
    let tx = cx - inv * (cx + dx);
    let ty = cy - inv * cy;
    (inv, inv, tx, ty)
}

pub fn eval_transition(progress: f64, params: &SGMotionParams) -> SGMotionFrame {
    let t = progress.clamp(0.0, 1.0);
    let sign = if params.direction >= 0 { 1.0 } else { -1.0 };
    let w = params.display_w.max(1.0);
    let h = params.display_h.max(1.0);
    let cx = params.display_x + w * 0.5;
    let cy = params.display_y + h * 0.5;

    let zoom_depth = params.zoom_depth.clamp(0.0, 0.25);
    let gap_max = params.gap_px.clamp(0.0, 120.0);
    let depth_fade = params.depth_fade.clamp(0.0, 0.85);

    let (old_scale, new_scale, old_dx, new_dx, old_alpha, new_alpha) = match params.style {
        // 0: ZoomSlide — choreographed 3-beat zoom-out -> swift glide -> lush zoom-in
        0 => {
            let env = if zoom_depth > 0.0 || gap_max > 0.0 {
                zoom_envelope(t)
            } else {
                0.0
            };
            // Slide begins right after pull-back initiates (0.06) and settles slightly before zoom-in locks (0.90)
            let slide_t = remap(t, 0.06, 0.90);
            let slide = ease_slide(slide_t, params.easing);

            // Outgoing space recedes slightly deeper as it exits; incoming blooms crisply to 1.0
            let exit_extra = smoothstep(0.35, 1.0, t) * 0.18;
            let o_scale = (1.0 - zoom_depth * env * (1.0 + exit_extra)).clamp(0.65, 1.0);
            let n_scale = (1.0 - zoom_depth * env).clamp(0.65, 1.0);

            // Exact edge-to-edge separation using both cards' half-widths + dynamic gap
            let stride = 0.5 * (o_scale + n_scale) * w + gap_max * env;
            let o_dx = -sign * slide * stride;
            let n_dx = sign * (1.0 - slide) * stride;

            let o_alpha = 1.0 - depth_fade * smoothstep(0.18, 0.88, t);
            let n_alpha = 1.0 - depth_fade * 0.65 * (1.0 - smoothstep(0.04, 0.52, t));
            (o_scale, n_scale, o_dx, n_dx, o_alpha, n_alpha)
        }
        // 1: DepthDeck — outgoing desktop recedes in Z with subtle parallax while incoming card glides in
        1 => {
            let slide = ease_slide(t, params.easing);
            let recede = cubic_bezier(t, 0.22, 1.0, 0.36, 1.0);
            let o_scale = (1.0 - zoom_depth * 1.25 * recede).clamp(0.65, 1.0);
            let n_scale = (1.0 - zoom_depth * 0.45 * (1.0 - slide)).clamp(0.75, 1.0);

            let o_dx = -sign * recede * w * 0.26;
            let n_dx = sign * (1.0 - slide) * w;

            let effective_fade = depth_fade.clamp(0.45, 0.85);
            let o_alpha = 1.0 - effective_fade * smoothstep(0.05, 0.85, t);
            let n_alpha = 1.0 - effective_fade * 0.45 * (1.0 - smoothstep(0.0, 0.40, t));
            (o_scale, n_scale, o_dx, n_dx, o_alpha, n_alpha)
        }
        // 2: Slide — clean 120 Hz horizontal slide
        _ => {
            let slide = ease_slide(t, params.easing);
            let o_dx = -sign * slide * w;
            let n_dx = sign * (1.0 - slide) * w;
            (1.0, 1.0, o_dx, n_dx, 1.0, 1.0)
        }
    };

    let (old_a, old_d, old_tx, old_ty) = inverse_space_transform(old_scale, old_dx, cx, cy);
    let (new_a, new_d, new_tx, new_ty) = inverse_space_transform(new_scale, new_dx, cx, cy);

    SGMotionFrame {
        old_a,
        old_b: 0.0,
        old_c: 0.0,
        old_d,
        old_tx,
        old_ty,
        new_a,
        new_b: 0.0,
        new_c: 0.0,
        new_d,
        new_tx,
        new_ty,
        old_scale,
        new_scale,
        old_dx,
        new_dx,
        old_alpha: old_alpha.clamp(0.0, 1.0) as f32,
        new_alpha: new_alpha.clamp(0.0, 1.0) as f32,
    }
}

/// # Safety
/// `params` must either be null or point to a valid `SGMotionParams` value.
#[no_mangle]
pub unsafe extern "C" fn sg_eval_transition(
    progress: f64,
    params: *const SGMotionParams,
) -> SGMotionFrame {
    if params.is_null() {
        return SGMotionFrame {
            old_a: 1.0,
            old_b: 0.0,
            old_c: 0.0,
            old_d: 1.0,
            old_tx: 0.0,
            old_ty: 0.0,
            new_a: 1.0,
            new_b: 0.0,
            new_c: 0.0,
            new_d: 1.0,
            new_tx: 0.0,
            new_ty: 0.0,
            old_scale: 1.0,
            new_scale: 1.0,
            old_dx: 0.0,
            new_dx: 0.0,
            old_alpha: 1.0,
            new_alpha: 1.0,
        };
    }
    let p = &*params;
    eval_transition(progress, p)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_params() -> SGMotionParams {
        SGMotionParams {
            style: 0,
            easing: 0,
            direction: 1,
            zoom_depth: 0.10,
            gap_px: 36.0,
            depth_fade: 0.40,
            display_x: 0.0,
            display_y: 0.0,
            display_w: 1512.0,
            display_h: 982.0,
        }
    }

    #[test]
    fn boundaries_are_exact_identity_and_offscreen() {
        let p = sample_params();

        let start = eval_transition(0.0, &p);
        assert!((start.old_a - 1.0).abs() < 1e-9);
        assert!((start.old_tx - 0.0).abs() < 1e-9);
        assert!((start.old_ty - 0.0).abs() < 1e-9);
        assert!((start.new_a - 1.0).abs() < 1e-9);
        assert!((start.new_tx - (-1512.0)).abs() < 1e-9);

        let end = eval_transition(1.0, &p);
        assert!((end.new_a - 1.0).abs() < 1e-9);
        assert!((end.new_d - 1.0).abs() < 1e-9);
        assert!((end.new_tx - 0.0).abs() < 1e-9);
        assert!((end.new_ty - 0.0).abs() < 1e-9);
        assert!((end.new_alpha - 1.0).abs() < 1e-6);
        assert!((end.old_tx - 1512.0).abs() < 1e-9);
    }

    #[test]
    fn zoom_plateau_holds_clean_gap_and_scales_around_center() {
        let p = sample_params();
        let mid = eval_transition(0.40, &p);

        assert!((mid.new_scale - 0.90).abs() < 1e-3);
        assert!((mid.new_a - (1.0 / mid.new_scale)).abs() < 1e-9);

        let center_dist = mid.new_dx - mid.old_dx;
        let expected_dist = 0.5 * (mid.old_scale + mid.new_scale) * p.display_w + p.gap_px;
        assert!((center_dist - expected_dist).abs() < 1e-6);

        let cx = p.display_x + p.display_w * 0.5;
        let cy = p.display_y + p.display_h * 0.5;
        let px = mid.new_a * (cx + mid.new_dx) + mid.new_tx;
        let py = mid.new_d * cy + mid.new_ty;
        assert!((px - cx).abs() < 1e-6);
        assert!((py - cy).abs() < 1e-6);
    }

    #[test]
    fn depth_deck_recedes_outgoing_and_lands_incoming_cleanly() {
        let mut p = sample_params();
        p.style = 1; // DepthDeck
        let mid = eval_transition(0.5, &p);
        assert!(mid.old_scale < mid.new_scale);
        assert!(mid.old_alpha < mid.new_alpha);

        let end = eval_transition(1.0, &p);
        assert!((end.new_a - 1.0).abs() < 1e-9);
        assert!((end.new_tx - 0.0).abs() < 1e-9);
        assert!((end.new_alpha - 1.0).abs() < 1e-6);
    }

    #[test]
    fn pure_slide_is_translation_only() {
        let mut p = sample_params();
        p.style = 2; // Slide
        let mid = eval_transition(0.5, &p);
        assert!((mid.old_a - 1.0).abs() < 1e-9);
        assert!((mid.new_a - 1.0).abs() < 1e-9);
        assert!((mid.old_ty - 0.0).abs() < 1e-9);
        assert!((mid.new_ty - 0.0).abs() < 1e-9);
        assert!((mid.old_tx - (-mid.old_dx)).abs() < 1e-9);
        assert!((mid.new_tx - (-mid.new_dx)).abs() < 1e-9);
    }

    #[test]
    fn secondary_display_offset_preserves_center() {
        let mut p = sample_params();
        p.display_x = 1512.0;
        p.display_y = -200.0;
        let mid = eval_transition(0.4, &p);
        let cx = p.display_x + p.display_w * 0.5;
        let cy = p.display_y + p.display_h * 0.5;

        let mapped_x = mid.old_a * (cx + mid.old_dx) + mid.old_tx;
        let mapped_y = mid.old_d * cy + mid.old_ty;
        assert!((mapped_x - cx).abs() < 1e-6);
        assert!((mapped_y - cy).abs() < 1e-6);
    }
}
