//! The tray icon, drawn as one colour from the Mac app's `StatusIcon` (StatusMenu.swift, an 18-point canvas): four
//! rounded tiles with the centre cut out (the letter's own shape, cleared) and a D standing in the opening. The
//! system would supply the ink on the Mac (a template image); on Windows the ink follows the taskbar theme — black on
//! a light taskbar, white on a dark one (`ink_for_light_theme`). While the model downloads or files index, the logo
//! is dimmed to 30% and gets its full ink back in a sweep from the top, clockwise, as far as it has come (in steps
//! of a fiftieth of a turn: a tray icon redraws only when the sweep visibly moves); while indexing is paused, two
//! bars take the D's place. An update waiting puts a solid red dot at the top right (this project's decision, kept
//! distinct from the monochrome body), with a gap cut round it so it reads as a dot on the logo and not part of it.

use std::f64::consts::TAU;
use tauri::image::Image;

/// The drawn icon's size, in pixels.
const SIZE: u32 = 64;
/// Supersampling per axis (4×4 samples per pixel) when the logo's coverage is measured.
const SUB: usize = 4;
/// The Mac canvas the shapes are given in, in points.
const CANVAS: f64 = 18.0;

/// What the icon shows: progress (0…1) or none, whether indexing is paused, and whether an update waits.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Look {
    /// In steps of a fiftieth of a turn (2%): a tray icon redraws only when the sweep visibly moves.
    pub step: Option<u8>,
    pub paused: bool,
    pub update: bool,
}

impl Look {
    pub fn new(progress: Option<f64>, paused: bool) -> Look {
        Look {
            step: progress.map(|progress| (progress.clamp(0.0, 1.0) * 50.0).round() as u8),
            paused,
            update: false,
        }
    }

    pub fn with_update(self, update: bool) -> Look {
        Look { update, ..self }
    }
}

/// The ink for a taskbar theme: black on a light taskbar, white on a dark one.
pub fn ink_for_light_theme(light: bool) -> [u8; 3] {
    if light {
        [0, 0, 0]
    } else {
        [255, 255, 255]
    }
}

pub fn image(look: Look) -> Image<'static> {
    image_with_ink(look, current_ink())
}

/// The icon in a given ink (for tests; `image` takes the ink from the taskbar's theme).
pub fn image_with_ink(look: Look, ink: [u8; 3]) -> Image<'static> {
    let coverage = logo_coverage(look.paused);
    let mut rgba = vec![0u8; (SIZE * SIZE * 4) as usize];
    let reached = look.step.map(|step| f64::from(step) / 50.0);
    for y in 0..SIZE {
        for x in 0..SIZE {
            let covered = coverage[(y * SIZE + x) as usize];
            if covered == 0 {
                continue;
            }
            // Full ink where the sweep has reached clockwise from the top; the dimmed logo elsewhere. Paused (and
            // no progress, and all the way round) is full ink throughout.
            let factor = if look.paused || reached.is_none() || reached == Some(1.0) {
                1.0
            } else {
                let dx = f64::from(x) + 0.5 - f64::from(SIZE) / 2.0;
                let dy = f64::from(y) + 0.5 - f64::from(SIZE) / 2.0;
                // How far round from the top, clockwise (0…1).
                if (dx.atan2(-dy) / TAU).rem_euclid(1.0) < reached.unwrap() {
                    1.0
                } else {
                    0.3
                }
            };
            let index = ((y * SIZE + x) * 4) as usize;
            rgba[index] = ink[0];
            rgba[index + 1] = ink[1];
            rgba[index + 2] = ink[2];
            rgba[index + 3] =
                (f64::from(covered) / (SUB * SUB) as f64 * factor * 255.0).round() as u8;
        }
    }
    if look.update {
        // The dot, with a gap cut round it so it reads as a dot on the logo and not part of it (the Mac's StatusIcon, at
        // 18 points: a gap 7 across and a dot 4.5 across, centered 3 points in from the top right).
        let scale = f64::from(SIZE) / CANVAS;
        let (center_x, center_y) = (15.0 * scale, 3.0 * scale);
        for (index, pixel) in rgba.chunks_mut(4).enumerate() {
            let x = (index as u32 % SIZE) as f64 + 0.5 - center_x;
            let y = (index as u32 / SIZE) as f64 + 0.5 - center_y;
            let distance = (x * x + y * y).sqrt();
            if distance <= 2.25 * scale {
                pixel.copy_from_slice(&[255, 59, 48, 255]);
            } else if distance <= 3.5 * scale {
                pixel.copy_from_slice(&[0, 0, 0, 0]);
            }
        }
    }
    Image::new_owned(rgba, SIZE, SIZE)
}

/// How much of each pixel the logo covers (0…16 samples), supersampled 4×4. The shapes are the Mac's, on its
/// 18-point canvas (y down here; every shape is symmetric about the canvas's middle, so the Mac's y-up points are
/// the same numbers): four 7.4-point rounded tiles (radius 1.5) at the corners, the centre cleared by the letter's
/// shape at (5.8, 4.6, 7.8×8.8), then the D — its outer letter path at (6.7, 5.6, 6.1×6.8) minus the inner at
/// (8.3, 7.2, 3×3.6) (the even-odd fill) — or, paused, two rounded bars where the D stands.
fn logo_coverage(paused: bool) -> Vec<u8> {
    let tiles = [(1.0, 1.0), (9.6, 1.0), (1.0, 9.6), (9.6, 9.6)];
    let cleared = letter_polygon(5.8, 4.6, 7.8, 8.8);
    let bars = [(7.0, 6.0), (10.0, 6.0)];
    let (outer, inner) = if paused {
        (Vec::new(), Vec::new())
    } else {
        (
            letter_polygon(6.7, 5.6, 6.1, 6.8),
            letter_polygon(8.3, 7.2, 3.0, 3.6),
        )
    };
    let mut coverage = vec![0u8; (SIZE * SIZE) as usize];
    for y in 0..SIZE {
        for x in 0..SIZE {
            let mut covered = 0u8;
            for sy in 0..SUB {
                for sx in 0..SUB {
                    let px =
                        (f64::from(x) + (sx as f64 + 0.5) / SUB as f64) * CANVAS / f64::from(SIZE);
                    let py =
                        (f64::from(y) + (sy as f64 + 0.5) / SUB as f64) * CANVAS / f64::from(SIZE);
                    let on_tiles = tiles
                        .iter()
                        .any(|&(tx, ty)| in_rounded_rect(px, py, tx, ty, 7.4, 7.4, 1.5));
                    let mut inside = on_tiles && !in_polygon(px, py, &cleared);
                    if !inside {
                        inside = if paused {
                            bars.iter()
                                .any(|&(bx, by)| in_rounded_rect(px, py, bx, by, 1.8, 6.0, 0.6))
                        } else {
                            in_polygon(px, py, &outer) && !in_polygon(px, py, &inner)
                        };
                    }
                    if inside {
                        covered += 1;
                    }
                }
            }
            coverage[(y * SIZE + x) as usize] = covered;
        }
    }
    coverage
}

/// The Mac's `letter` path for a rect, flattened: from the top-left corner along the top to 43% across, a cubic out
/// to the matching point at the bottom (both control points 119% across), then back along the left edge.
fn letter_polygon(x: f64, y: f64, w: f64, h: f64) -> Vec<(f64, f64)> {
    const SEGMENTS: usize = 24;
    let (x1, y1) = (x + w * 0.43, y);
    let (cx, x2) = (x + w * 1.19, x + w * 0.43);
    let mut polygon = vec![(x, y), (x1, y1)];
    for i in 1..=SEGMENTS {
        let t = i as f64 / SEGMENTS as f64;
        let (m, n) = (1.0 - t, t);
        let px = m * m * m * x1 + 3.0 * m * m * n * cx + 3.0 * m * n * n * cx + n * n * n * x2;
        let py =
            m * m * m * y1 + 3.0 * m * m * n * y1 + 3.0 * m * n * n * (y + h) + n * n * n * (y + h);
        polygon.push((px, py));
    }
    polygon.push((x, y + h));
    polygon
}

/// Whether a point is inside a (closed) polygon, by counting crossings of the ray to its right.
fn in_polygon(px: f64, py: f64, polygon: &[(f64, f64)]) -> bool {
    let mut inside = false;
    let mut previous = *polygon.last().unwrap_or(&(px, py));
    for &point in polygon {
        let (x1, y1) = previous;
        let (x2, y2) = point;
        if (y1 > py) != (y2 > py) && px < x1 + (py - y1) * (x2 - x1) / (y2 - y1) {
            inside = !inside;
        }
        previous = point;
    }
    inside
}

/// Whether a point is inside a rounded rect: within its radius of the rect shrunk by the radius on each side.
fn in_rounded_rect(px: f64, py: f64, x: f64, y: f64, w: f64, h: f64, radius: f64) -> bool {
    let dx = px - px.clamp(x + radius, x + w - radius);
    let dy = py - py.clamp(y + radius, y + h - radius);
    dx * dx + dy * dy <= radius * radius
}

/// The ink the taskbar's theme calls for. On Windows that is the `AppsUseLightTheme` DWORD (1 on a light taskbar)
/// under `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`. Anything unreadable (and every other
/// system) falls back to a dark taskbar's white ink.
fn current_ink() -> [u8; 3] {
    #[cfg(windows)]
    if let Some(light) = taskbar_light_theme() {
        return ink_for_light_theme(light);
    }
    ink_for_light_theme(false)
}

#[cfg(windows)]
fn taskbar_light_theme() -> Option<bool> {
    light_theme_dword("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize")
        .map(|value| value != 0)
}

/// `AppsUseLightTheme` under a key of `HKEY_CURRENT_USER`, by `RegGetValueW` (windows-sys 0.61) as a DWORD.
#[cfg(windows)]
fn light_theme_dword(subkey: &str) -> Option<u32> {
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_DWORD};
    let wide = |text: &str| {
        text.encode_utf16()
            .chain(std::iter::once(0))
            .collect::<Vec<u16>>()
    };
    let (subkey, name) = (wide(subkey), wide("AppsUseLightTheme"));
    let mut value = 0u32;
    let mut size = 4u32;
    // SAFETY: the strings are NUL-terminated UTF-16 that live for the call; the buffer is the DWORD the
    // RRF_RT_REG_DWORD flag asks for, and its size goes in and out by `size`.
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            name.as_ptr(),
            RRF_RT_REG_DWORD,
            std::ptr::null_mut(),
            (&mut value as *mut u32).cast(),
            &mut size,
        )
    };
    (status == ERROR_SUCCESS && size == 4).then_some(value)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pixels(look: Look, ink: [u8; 3]) -> Vec<u8> {
        image_with_ink(look, ink).rgba().to_vec()
    }

    #[test]
    fn ink_follows_theme() {
        assert_eq!(ink_for_light_theme(true), [0, 0, 0]);
        assert_eq!(ink_for_light_theme(false), [255, 255, 255]);
    }

    #[test]
    fn draws_each_look() {
        let ink = [12, 34, 56];
        let idle = pixels(Look::new(None, false), ink);
        let none = pixels(Look::new(Some(0.0), false), ink);
        let paused = pixels(Look::new(None, true), ink);
        assert_ne!(idle, none);
        assert_ne!(none, paused);
        assert_ne!(idle, paused);
        assert_eq!(pixels(Look::new(Some(1.0), false), ink), idle); // all the way round: the logo
                                                                    // One ink throughout: every pixel that shows anything carries the ink's colour.
        for look in [
            Look::new(None, false),
            Look::new(Some(0.0), false),
            Look::new(Some(0.5), false),
            Look::new(None, true),
        ] {
            for pixel in pixels(look, ink).chunks_exact(4) {
                if pixel[3] > 0 {
                    assert_eq!(pixel[..3], ink);
                }
            }
        }
        // Half way: the top right has its full ink back, the top left is still dimmed to 30% of it (a fully covered
        // tile pixel: round(0.3 * 255) = 77).
        let half = pixels(Look::new(Some(0.5), false), ink);
        let width = image(Look::new(None, false)).width() as usize;
        let at = |rgba: &[u8], x: usize, y: usize| {
            rgba[(y * width + x) * 4..(y * width + x) * 4 + 4].to_vec()
        };
        assert_eq!(at(&half, 53, 10)[3], 255);
        assert_eq!(at(&half, 10, 10)[3], 77);
        assert!(at(&half, 10, 10)[3] < at(&half, 53, 10)[3]);
        assert_eq!(
            at(&half, width * 3 / 4, width / 4),
            at(&idle, width * 3 / 4, width / 4)
        );
        assert_eq!(
            at(&half, width / 4, width * 3 / 4),
            at(&none, width / 4, width * 3 / 4)
        );
        // Progress is quantized in 2% steps (50 to the turn).
        assert_eq!(Look::new(Some(0.5), false).step, Some(25));
        assert_eq!(Look::new(Some(0.504), false), Look::new(Some(0.5), false));
        assert_ne!(Look::new(Some(0.52), false).step, Some(25));
        // An update waiting: a solid red dot at the top right, the rest the ink's — and the dot anywhere is the
        // only red.
        let dotted = pixels(Look::new(None, false).with_update(true), ink);
        assert_eq!(
            at(&dotted, width * 15 / 18, width * 3 / 18),
            vec![255, 59, 48, 255]
        );
        assert_eq!(
            at(&dotted, width / 2, width / 2),
            at(&idle, width / 2, width / 2)
        );
        for pixel in dotted.chunks_exact(4) {
            if pixel[3] > 0 && pixel[..3] != [255, 59, 48] {
                assert_eq!(pixel[..3], ink);
            }
        }
    }
}
