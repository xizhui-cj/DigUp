//! Where the search panel sits for a tray icon on a taskbar (pure geometry, in physical pixels, so a screen at a
//! negative origin or a scaled one needs no special casing from the caller): the panel is its usual logical size
//! (with floors) capped to the work area minus a safe margin, kept a gap away from the tray on the taskbar's side,
//! centred on the tray along the taskbar, and finally clamped on both axes into the work area's safe frame — the
//! clamp wins over the gap, so on a bottom taskbar the panel's bottom stops the safe margin above the work area's
//! bottom rather than a gap above the tray icon sitting in the taskbar strip below it. The second return value is where
//! the tray's centre falls inside the panel (0…1 per axis), for anchoring the panel's opening animation: the edge
//! the taskbar is on is the far edge (`1.0` for a bottom taskbar, say), the tray's own centre the other coordinate.

/// A rectangle in physical pixels (signed, so a screen left of or above the primary has negative coordinates).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Rect {
    pub fn right(&self) -> i32 {
        self.x + self.w
    }

    pub fn bottom(&self) -> i32 {
        self.y + self.h
    }

    pub fn center_x(&self) -> f64 {
        self.x as f64 + self.w as f64 / 2.0
    }

    pub fn center_y(&self) -> f64 {
        self.y as f64 + self.h as f64 / 2.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Edge {
    Bottom,
    Top,
    Left,
    Right,
}

/// The taskbar's edge: first the largest side the work area stops short of the full screen on (the taskbar's
/// strip), and only when the work area fills the screen — an auto-hiding taskbar, whose strip takes no room —
/// the side of the full screen the tray is nearest.
fn taskbar_edge(work: Rect, full: Rect, tray: Rect) -> Edge {
    let gaps = [
        (Edge::Top, work.y - full.y),
        (Edge::Bottom, full.bottom() - work.bottom()),
        (Edge::Left, work.x - full.x),
        (Edge::Right, full.right() - work.right()),
    ];
    let mut widest: Option<(Edge, i32)> = None;
    for (edge, gap) in gaps {
        if gap > 0 && widest.is_none_or(|(_, widest_gap)| gap > widest_gap) {
            widest = Some((edge, gap));
        }
    }
    if let Some((edge, _)) = widest {
        return edge;
    }
    let distances = [
        (Edge::Bottom, full.bottom() - tray.bottom()),
        (Edge::Top, tray.y - full.y),
        (Edge::Left, tray.x - full.x),
        (Edge::Right, full.right() - tray.right()),
    ];
    let mut nearest: Option<(Edge, i32)> = None;
    for (edge, distance) in distances {
        if nearest.is_none_or(|(_, nearest_distance)| distance < nearest_distance) {
            nearest = Some((edge, distance));
        }
    }
    nearest.map_or(Edge::Bottom, |(edge, _)| edge)
}

fn clamped(value: i32, min: i32, max: i32) -> i32 {
    if max < min {
        min
    } else {
        value.clamp(min, max)
    }
}

/// The panel's frame and the tray centre's place inside it (see the module). `work` is the screen's work area,
/// `full` the whole screen and `tray` the tray icon's rect, all in physical pixels; `scale` is the screen's scale
/// factor and `height_log` the panel's height in logical pixels (its width is the usual 780, capped alike).
pub fn frame(
    work: Rect,
    full: Rect,
    tray: Rect,
    scale: f64,
    height_log: f64,
) -> (Rect, (f64, f64)) {
    let scale = if scale > 0.0 && scale.is_finite() {
        scale
    } else {
        1.0
    };
    let gap = (8.0 * scale).round() as i32;
    let safe = (10.0 * scale).round() as i32;
    // The panel's logical size, capped to the work area less the safe margin on each side, with floors so a small
    // work area still gets a usable panel (the clamps below then pin it to the safe edge).
    let width_log = (work.w as f64 / scale - 20.0).max(240.0).min(780.0);
    let height_log = height_log.min((work.h as f64 / scale - 20.0).max(56.0));
    let (w, h) = (
        ((width_log * scale).round() as i32).max(0),
        ((height_log * scale).round() as i32).max(0),
    );

    let (tray_cx, tray_cy) = (tray.center_x(), tray.center_y());
    let (x, y) = match taskbar_edge(work, full, tray) {
        // Off the tray on the taskbar's side, centred on the tray along it, clamped into the work area's safe frame.
        Edge::Bottom => (
            clamped(
                (tray_cx - w as f64 / 2.0).round() as i32,
                work.x + safe,
                work.right() - safe - w,
            ),
            tray.y - gap - h,
        ),
        Edge::Top => (
            clamped(
                (tray_cx - w as f64 / 2.0).round() as i32,
                work.x + safe,
                work.right() - safe - w,
            ),
            tray.bottom() + gap,
        ),
        Edge::Left => (
            tray.right() + gap,
            clamped(
                (tray_cy - h as f64 / 2.0).round() as i32,
                work.y + safe,
                work.bottom() - safe - h,
            ),
        ),
        Edge::Right => (
            tray.x - gap - w,
            clamped(
                (tray_cy - h as f64 / 2.0).round() as i32,
                work.y + safe,
                work.bottom() - safe - h,
            ),
        ),
    };
    // Finally both axes into the work area's safe frame: the clamp wins over the gap (a tray icon sits in the
    // taskbar strip, outside the work area, so anchoring on it alone would put the panel over the taskbar).
    let (x, y) = (
        clamped(x, work.x + safe, work.right() - safe - w),
        clamped(y, work.y + safe, work.bottom() - safe - h),
    );
    let panel = Rect { x, y, w, h };
    let origin = (
        (w > 0)
            .then(|| ((tray_cx - x as f64) / w as f64).clamp(0.0, 1.0))
            .unwrap_or(0.0),
        (h > 0)
            .then(|| ((tray_cy - y as f64) / h as f64).clamp(0.0, 1.0))
            .unwrap_or(0.0),
    );
    (panel, origin)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rect(x: i32, y: i32, w: i32, h: i32) -> Rect {
        Rect { x, y, w, h }
    }

    fn assert_origin(origin: (f64, f64), expected: (f64, f64)) {
        assert!(
            (origin.0 - expected.0).abs() < 1e-9,
            "origin x: {origin:?} != {expected:?}"
        );
        assert!(
            (origin.1 - expected.1).abs() < 1e-9,
            "origin y: {origin:?} != {expected:?}"
        );
    }

    #[test]
    fn taskbar_on_each_edge() {
        // Bottom (the usual), centred on the tray. Anchoring alone would put the panel's bottom a gap (8) above
        // the tray's top (1052), but the tray icon sits in the taskbar strip below the work area, so the final
        // clamp into the work area's safe frame wins (the ruling): the panel's bottom stops at
        // work.bottom() - safe = 1030 and never presses on the taskbar.
        let (panel, origin) = frame(
            rect(0, 0, 1920, 1040),
            rect(0, 0, 1920, 1080),
            rect(900, 1052, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(522, 630, 780, 400));
        assert_eq!(panel.bottom(), 1040 - 10);
        assert_origin(origin, (0.5, 1.0));

        // Top: the mirror image (the final clamp puts the panel's top at work.y + safe, not tray.bottom() + gap).
        let (panel, origin) = frame(
            rect(0, 40, 1920, 1040),
            rect(0, 0, 1920, 1080),
            rect(900, 8, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(522, 50, 780, 400));
        assert_origin(origin, (0.5, 0.0));

        // Left (anchored x = tray.right() + gap = 44, clamped to work.x + safe = 58).
        let (panel, origin) = frame(
            rect(48, 0, 1872, 1080),
            rect(0, 0, 1920, 1080),
            rect(12, 528, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(58, 340, 780, 400));
        assert_origin(origin, (0.0, 0.5));

        // Right (anchored x = 1096, clamped so the panel's right is work.right() - safe).
        let (panel, origin) = frame(
            rect(0, 0, 1872, 1080),
            rect(0, 0, 1920, 1080),
            rect(1884, 528, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(1082, 340, 780, 400));
        assert_origin(origin, (1.0, 0.5));
    }

    #[test]
    fn negative_origin_screen() {
        // A secondary screen at a negative origin (work.x = -2560): every coordinate follows, clamp included.
        let (panel, origin) = frame(
            rect(-2560, 0, 2560, 1040),
            rect(-2560, 0, 2560, 1080),
            rect(-1292, 1052, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(-1670, 630, 780, 400));
        assert_origin(origin, (0.5, 1.0));
    }

    #[test]
    fn tray_at_the_right_end_clamps_the_panel_in() {
        // The tray's centre would put the panel past the work area's right safe edge (and the tray also touches
        // the screen's right side, but the taskbar's strip — the work area's shortfall — says bottom). The panel
        // stops at the safe edge instead.
        let (panel, origin) = frame(
            rect(0, 0, 1920, 1040),
            rect(0, 0, 1920, 1080),
            rect(1896, 1052, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(1130, 630, 780, 400));
        assert!(panel.right() <= 1920 - 10);
        assert_origin(origin, ((1908.0 - 1130.0) / 780.0, 1.0));
    }

    #[test]
    fn auto_hiding_taskbar_takes_the_tray_side() {
        // The work area fills the screen (no strip to read), so the side of the screen the tray is nearest
        // decides — touching it or merely near it.
        let (panel, origin) = frame(
            rect(0, 0, 1920, 1080),
            rect(0, 0, 1920, 1080),
            rect(900, 1056, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(522, 648, 780, 400));
        assert_origin(origin, (0.5, 1.0));

        let (panel, origin) = frame(
            rect(0, 0, 1920, 1080),
            rect(0, 0, 1920, 1080),
            rect(0, 528, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(32, 340, 780, 400));
        assert_origin(origin, (0.0, 0.5));

        // Not touching any side (6px short of the bottom): still the bottom, by nearness.
        let (panel, origin) = frame(
            rect(0, 0, 1920, 1080),
            rect(0, 0, 1920, 1080),
            rect(900, 1050, 24, 24),
            1.0,
            400.0,
        );
        assert_eq!(panel, rect(522, 642, 780, 400));
        assert_origin(origin, (0.5, 1.0));
    }

    #[test]
    fn panel_size_caps_and_floors() {
        // Both dimensions cap to the work area less its safe margins, however tall the panel wants to be.
        let (panel, origin) = frame(
            rect(0, 0, 500, 400),
            rect(0, 0, 500, 440),
            rect(238, 408, 24, 24),
            1.0,
            600.0,
        );
        assert_eq!(panel, rect(10, 10, 480, 380));
        assert_origin(origin, (0.5, 1.0));

        // A work area narrower than the panel's floor (240 logical): the panel keeps the floor's width — wider
        // than the work area — and the clamp's empty interval pins it to the safe edge (work.x + safe).
        let (panel, origin) = frame(
            rect(0, 0, 200, 300),
            rect(0, 0, 200, 340),
            rect(88, 308, 24, 24),
            1.0,
            600.0,
        );
        assert_eq!(panel, rect(10, 10, 240, 280));
        assert!(panel.w > 200);
        assert_origin(origin, (0.375, 1.0));
    }

    #[test]
    fn scaled_screen() {
        // 150%: a 1920×1080 logical screen is 2880×1620 physical, the gap is 12 and the safe margin 15, and the
        // 780×400 logical panel is 1170×600 physical.
        let (panel, origin) = frame(
            rect(0, 0, 2880, 1560),
            rect(0, 0, 2880, 1620),
            rect(1422, 1572, 36, 36),
            1.5,
            400.0,
        );
        // Anchoring alone gives y = 960; the final clamp (work.bottom() - safe - h = 945) wins, as at 100%.
        assert_eq!(panel, rect(855, 945, 1170, 600));
        assert_origin(origin, (0.5, 1.0));
    }
}
