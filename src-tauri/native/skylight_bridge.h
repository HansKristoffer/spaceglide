#ifndef SKYLIGHT_BRIDGE_H
#define SKYLIGHT_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t style;      // 0 = ZoomSlide, 1 = DepthDeck, 2 = Slide, 3 = CrossFade, 4 = Instant
    uint32_t easing;     // 0 = Snappy, 1 = Smooth, 2 = Spring
    int32_t direction;   // +1 = move right (new enters from right), -1 = move left
    double zoom_depth;   // 0.0 .. 0.25 (e.g. 0.10 => scales to 0.90)
    double gap_px;       // gap between spaces at peak zoom, in points
    double depth_fade;   // 0.0 .. 0.85 (alpha dim on receding/entering spaces)
    double display_x;
    double display_y;
    double display_w;
    double display_h;
} SGMotionParams;

typedef struct {
    double old_a;
    double old_b;
    double old_c;
    double old_d;
    double old_tx;
    double old_ty;

    double new_a;
    double new_b;
    double new_c;
    double new_d;
    double new_tx;
    double new_ty;

    double old_scale;
    double new_scale;
    double old_dx;
    double new_dx;
    float old_alpha;
    float new_alpha;
} SGMotionFrame;

// Implemented in Rust (`src-tauri/src/motion.rs`) — single source of truth.
SGMotionFrame sg_eval_transition(double progress, const SGMotionParams *params);

typedef struct {
    uint32_t style;           // 0 = ZoomSlide, 1 = DepthDeck, 2 = Slide, 3 = CrossFade, 4 = Instant
    uint32_t easing;          // 0 = Snappy, 1 = Smooth, 2 = Spring
    uint32_t duration_ms;     // 0 .. 500
    double zoom_depth;        // 0.0 .. 0.25
    double gap_px;            // 0.0 .. 120.0
    double depth_fade;        // 0.0 .. 0.85
    bool wrap_around;
    bool crossfade_on_reduce_motion;
    bool enable_arrow_hotkeys;
    bool enable_number_hotkeys;
    uint32_t modifier_mask;   // Carbon modifier flags (controlKey, optionKey, cmdKey, shiftKey)
    bool enable_trackpad_swipes;
    bool follow_app_activation;
    bool desktop_only_numbering;
} SGConfig;

typedef void (*SGSpaceChangedCallback)(void);
typedef void (*SGTapStatusCallback)(bool running, bool has_accessibility);

// Lifecycle & configuration
bool sg_init(char *error_buf, int error_buf_len);
void sg_set_callbacks(SGSpaceChangedCallback on_space_changed, SGTapStatusCallback on_tap_status);
void sg_apply_config(const SGConfig *config);
void sg_shutdown(void);

// Queries (return heap-allocated UTF-8 JSON strings; caller frees with sg_free_string)
char *sg_copy_displays_json(void);
char *sg_copy_diagnostics_json(void);
char *sg_copy_shortcut_clashes_json(uint32_t modifier_mask, bool arrows, bool numbers);
void sg_free_string(char *ptr);

// Actions
bool sg_move_direction(int32_t direction); // -1 left, +1 right
bool sg_go_to_space_number(int32_t number); // 1-based
bool sg_switch_to_space_id(const char *display_id, uint64_t space_id);

// Permissions & macOS system settings
bool sg_has_accessibility_permission(void);
void sg_request_accessibility_permission(void);
bool sg_is_gesture_tap_running(void);
bool sg_get_macos_switch_on_activate(void);
bool sg_set_macos_switch_on_activate(bool enabled);
bool sg_get_reduce_motion(void);
void sg_open_accessibility_settings(void);
void sg_open_keyboard_shortcuts_settings(void);

#ifdef __cplusplus
}
#endif

#endif
