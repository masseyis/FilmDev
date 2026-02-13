#!/usr/bin/env python3
"""
Film-negative → positive processing pipeline (desktop test harness).

Faithfully replicates the FilmDev iOS pipeline so we can tune parameters
without redeploying to a phone.

Usage:
    python process.py <input_dir> <output_dir>

Each input image produces a subfolder in <output_dir> containing:
    01_original.jpg        – Unchanged input
    02_edges_overlay.jpg   – Detected quad drawn on original
    03_cropped.jpg         – Perspective-corrected crop
    04_inverted.jpg        – Tonal inversion
    05_final.jpg           – Auto-levelled positive
    histogram.png          – Before/after luminance histograms
    diagnostics.json       – All numeric parameters used
"""

import sys
import os
import json
import math
import argparse
from pathlib import Path

import cv2
import numpy as np

# ── Tunable Parameters ───────────────────────────────────────────────────────
# Adjust these and re-run to iterate.

PARAMS = {
    # ── Edge Detection ──────────────────────────────────────────────────
    "edge_blur_kernel": 5,           # Gaussian blur before Canny
    "canny_low": 20,                 # Canny low threshold (lowered for curled negatives)
    "canny_high": 80,                # Canny high threshold (lowered)
    "dilate_kernel": 5,              # Dilation to close gaps in edges (bigger kernel)
    "dilate_iterations": 3,          # Number of dilation iterations (more to bridge gaps)
    "min_quad_area_ratio": 0.08,     # Quad must cover >= 8% of image (more forgiving)
    "max_quad_area_ratio": 0.98,     # Quad must cover <= 98% of image area
    "contour_epsilon_ratio": 0.04,   # approxPolyDP epsilon — more generous (was 0.02)
    "min_confidence_solidity": 0.5,  # Lowered from 0.7 for curled edges

    # ── Adaptive Threshold (strategy 2) ─────────────────────────────────
    "adaptive_block_size": 51,       # Block size for adaptive threshold
    "adaptive_C": 5,                 # Constant subtracted from mean
    "morph_close_kernel": 15,        # Morphological close kernel to fill gaps

    # ── Convex Hull Fallback (strategy 3) ────────────────────────────────
    "hull_min_area_ratio": 0.10,     # Minimum area for convex hull approach
    "hull_approx_epsilon": 0.03,     # Epsilon for hull → quad approximation

    # ── Inner Frame Detection ───────────────────────────────────────────
    "frame_morph_close_size": 25,     # Morphological close kernel to merge content
    "frame_morph_close_iters": 3,     # Close iterations
    "frame_erode_size": 35,           # Erosion kernel — bigger to handle curl (was 15)
    "frame_erode_iters": 2,           # Erosion iterations — heavier (was 1)
    "frame_min_area_ratio": 0.15,     # Min blob area as % of strip crop
    "frame_extra_trim_pct": 2.5,      # Extra % to trim inward past detected border (was 1.0)
    "frame_min_result_ratio": 0.25,   # Result must be >= 25% of strip in each dimension

    # ── Auto-Levels ─────────────────────────────────────────────────────
    "shadow_percentile": 5.0,        # Percentile for black point (aggressive for deep blacks)
    "highlight_percentile": 99.5,    # Percentile for white point (user says highlights are fine)
    "midtone_gamma": 1.0,            # Gamma correction (>1 lifts midtones, <1 darkens)
}


# ── Edge Detection & Crop ────────────────────────────────────────────────────

def order_points(pts):
    """Order 4 points as: top-left, top-right, bottom-right, bottom-left."""
    rect = np.zeros((4, 2), dtype="float32")
    s = pts.sum(axis=1)
    rect[0] = pts[np.argmin(s)]   # top-left has smallest x+y
    rect[2] = pts[np.argmax(s)]   # bottom-right has largest x+y
    d = np.diff(pts, axis=1)
    rect[1] = pts[np.argmin(d)]   # top-right has smallest x-y
    rect[3] = pts[np.argmax(d)]   # bottom-left has largest x-y
    return rect


def _find_quad_from_contours(contours, image_area, diagnostics, strategy_name):
    """
    Shared logic: given a list of contours, find the best quadrilateral.
    Tries exact 4-point match first, then reduces higher-point polygons to 4.
    Returns ordered corner points (4×2 float32) or None.
    """
    min_area = image_area * PARAMS["min_quad_area_ratio"]
    max_area = image_area * PARAMS["max_quad_area_ratio"]

    # Sort contours by area descending
    contours = sorted(contours, key=cv2.contourArea, reverse=True)

    # Pass 1: Look for exact 4-point polygons
    for i, contour in enumerate(contours[:15]):
        area = cv2.contourArea(contour)
        if area < min_area or area > max_area:
            continue

        peri = cv2.arcLength(contour, True)
        approx = cv2.approxPolyDP(
            contour, PARAMS["contour_epsilon_ratio"] * peri, True
        )

        if len(approx) == 4:
            hull = cv2.convexHull(approx)
            hull_area = cv2.contourArea(hull)
            solidity = area / hull_area if hull_area > 0 else 0
            if solidity < PARAMS["min_confidence_solidity"]:
                continue

            pts = approx.reshape(4, 2).astype("float32")
            ordered = order_points(pts)

            diagnostics["quad_status"] = "detected"
            diagnostics["quad_strategy"] = strategy_name
            diagnostics["quad_area_ratio"] = round(area / image_area, 4)
            diagnostics["quad_solidity"] = round(solidity, 4)
            diagnostics["quad_points_raw"] = len(approx)
            diagnostics["quad_corners"] = ordered.tolist()
            return ordered

    # Pass 2: For larger contours (4-12 sides), reduce to 4 via bounding quadrilateral
    for i, contour in enumerate(contours[:15]):
        area = cv2.contourArea(contour)
        if area < min_area or area > max_area:
            continue

        peri = cv2.arcLength(contour, True)
        approx = cv2.approxPolyDP(
            contour, PARAMS["contour_epsilon_ratio"] * peri, True
        )

        if 4 < len(approx) <= 12:
            # Use the convex hull's min-area rotated rect to get 4 corners
            hull = cv2.convexHull(contour)
            rect = cv2.minAreaRect(hull)
            box = cv2.boxPoints(rect)
            pts = box.astype("float32")
            ordered = order_points(pts)

            # Verify the resulting rect still covers a reasonable area
            rect_area = cv2.contourArea(pts)
            if rect_area < min_area:
                continue

            diagnostics["quad_status"] = "detected_from_polygon"
            diagnostics["quad_strategy"] = strategy_name
            diagnostics["quad_area_ratio"] = round(rect_area / image_area, 4)
            diagnostics["quad_points_raw"] = len(approx)
            diagnostics["quad_corners"] = ordered.tolist()
            return ordered

    return None


def detect_quad_strategy1_canny(image, gray, diagnostics):
    """Strategy 1: Classic Canny edge detection + contour finding."""
    blurred = cv2.GaussianBlur(
        gray,
        (PARAMS["edge_blur_kernel"], PARAMS["edge_blur_kernel"]),
        0,
    )
    edges = cv2.Canny(blurred, PARAMS["canny_low"], PARAMS["canny_high"])

    kernel = np.ones(
        (PARAMS["dilate_kernel"], PARAMS["dilate_kernel"]), np.uint8
    )
    edges = cv2.dilate(edges, kernel, iterations=PARAMS["dilate_iterations"])

    contours, _ = cv2.findContours(edges, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    diagnostics["s1_contours_found"] = len(contours)

    if not contours:
        return None

    image_area = image.shape[0] * image.shape[1]
    return _find_quad_from_contours(contours, image_area, diagnostics, "canny")


def detect_quad_strategy2_adaptive(image, gray, diagnostics):
    """Strategy 2: Adaptive thresholding — better for uneven lighting/curled film."""
    blurred = cv2.GaussianBlur(gray, (5, 5), 0)
    thresh = cv2.adaptiveThreshold(
        blurred, 255,
        cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv2.THRESH_BINARY_INV,
        PARAMS["adaptive_block_size"],
        PARAMS["adaptive_C"],
    )

    # Morphological close to fill gaps from curled edges
    k = PARAMS["morph_close_kernel"]
    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (k, k))
    closed = cv2.morphologyEx(thresh, cv2.MORPH_CLOSE, kernel)

    contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    diagnostics["s2_contours_found"] = len(contours)

    if not contours:
        return None

    image_area = image.shape[0] * image.shape[1]
    return _find_quad_from_contours(contours, image_area, diagnostics, "adaptive")


def detect_quad_strategy3_hull(image, gray, diagnostics):
    """
    Strategy 3: Find the largest dark region (the negative) via Otsu threshold,
    then fit a min-area rotated rectangle around it.
    Most forgiving — works even with very curled/irregular edges.
    """
    blurred = cv2.GaussianBlur(gray, (7, 7), 0)
    _, thresh = cv2.threshold(blurred, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)

    # Clean up with morphological operations
    k = PARAMS["morph_close_kernel"]
    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (k, k))
    closed = cv2.morphologyEx(thresh, cv2.MORPH_CLOSE, kernel, iterations=2)
    closed = cv2.morphologyEx(closed, cv2.MORPH_OPEN, kernel, iterations=1)

    contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    diagnostics["s3_contours_found"] = len(contours)

    if not contours:
        return None

    image_area = image.shape[0] * image.shape[1]
    min_area = image_area * PARAMS["hull_min_area_ratio"]

    # Find the largest contour
    largest = max(contours, key=cv2.contourArea)
    area = cv2.contourArea(largest)

    if area < min_area:
        diagnostics["s3_status"] = f"largest_too_small ({round(area/image_area, 4)})"
        return None

    # Fit minimum-area rotated rectangle
    rect = cv2.minAreaRect(largest)
    box = cv2.boxPoints(rect)
    pts = order_points(box.astype("float32"))

    rect_area = cv2.contourArea(pts)
    diagnostics["quad_status"] = "detected_from_hull"
    diagnostics["quad_strategy"] = "otsu_hull"
    diagnostics["quad_area_ratio"] = round(rect_area / image_area, 4)
    diagnostics["quad_corners"] = pts.tolist()
    return pts


def detect_quad(image, diagnostics):
    """
    Multi-strategy quad detection. Tries 3 approaches in order of precision:
    1. Canny edge → exact quad
    2. Adaptive threshold → quad (better for uneven lighting)
    3. Otsu → largest dark blob → min-area rect (most forgiving)
    """
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)

    # Strategy 1: Classic Canny
    result = detect_quad_strategy1_canny(image, gray, diagnostics)
    if result is not None:
        return result

    # Strategy 2: Adaptive threshold
    result = detect_quad_strategy2_adaptive(image, gray, diagnostics)
    if result is not None:
        return result

    # Strategy 3: Otsu + convex hull (most forgiving)
    result = detect_quad_strategy3_hull(image, gray, diagnostics)
    if result is not None:
        return result

    diagnostics["quad_status"] = "no_valid_quad"
    return None


def perspective_crop(image, pts):
    """Warp a detected quad to a flat, axis-aligned rectangle."""
    tl, tr, br, bl = pts

    # Compute output width and height
    w1 = np.linalg.norm(br - bl)
    w2 = np.linalg.norm(tr - tl)
    width = int(max(w1, w2))

    h1 = np.linalg.norm(tr - br)
    h2 = np.linalg.norm(tl - bl)
    height = int(max(h1, h2))

    # Guard against degenerate dimensions
    if width < 10 or height < 10:
        return image

    dst = np.array(
        [[0, 0], [width - 1, 0], [width - 1, height - 1], [0, height - 1]],
        dtype="float32",
    )
    M = cv2.getPerspectiveTransform(pts, dst)
    return cv2.warpPerspective(image, M, (width, height))


def draw_quad_overlay(image, pts):
    """Draw the detected quad on a copy of the image for diagnostic display."""
    overlay = image.copy()
    pts_int = pts.astype(int)
    cv2.polylines(overlay, [pts_int], isClosed=True, color=(0, 255, 0), thickness=4)
    for pt in pts_int:
        cv2.circle(overlay, tuple(pt), 12, (0, 0, 255), -1)
    return overlay


def find_inner_frame(image, diagnostics):
    """
    After cropping to the film strip, find the actual image frame within it.

    Film negatives have:
    - BRIGHT areas: film base, sprocket holes, unexposed borders (~170-240)
    - DARK areas: actual image content (~40-130)

    Strategy:
    1. Otsu threshold separates bright film base from dark image content
    2. Morphological close merges content into one blob
    3. Heavy erosion pulls inward past curved/ragged edges
    4. minAreaRect fits a rotation-aware rectangle to the blob
    5. Perspective warp straightens the rotated frame
    6. Extra trim ensures we're safely inside the image area
    """
    h, w = image.shape[:2]
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY) if len(image.shape) == 3 else image

    # Step 1: Otsu threshold
    blurred = cv2.GaussianBlur(gray, (7, 7), 0)
    otsu_thresh, binary = cv2.threshold(
        blurred, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU
    )
    diagnostics["frame_otsu_threshold"] = float(otsu_thresh)

    # Step 2: Morphological close to merge image content
    close_size = PARAMS["frame_morph_close_size"]
    close_kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (close_size, close_size))
    closed = cv2.morphologyEx(
        binary, cv2.MORPH_CLOSE, close_kernel,
        iterations=PARAMS["frame_morph_close_iters"]
    )

    # Step 3: Heavy erosion to pull back from edges (handles curl)
    erode_size = PARAMS["frame_erode_size"]
    erode_kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (erode_size, erode_size))
    eroded = cv2.morphologyEx(
        closed, cv2.MORPH_ERODE, erode_kernel,
        iterations=PARAMS["frame_erode_iters"]
    )

    # Step 4: Find the largest contour
    contours, _ = cv2.findContours(eroded, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    diagnostics["frame_contours_found"] = len(contours)

    if not contours:
        diagnostics["inner_frame_status"] = "no_contours"
        return image

    largest = max(contours, key=cv2.contourArea)
    area = cv2.contourArea(largest)
    image_area = w * h

    if area < image_area * PARAMS["frame_min_area_ratio"]:
        diagnostics["inner_frame_status"] = "blob_too_small"
        diagnostics["frame_blob_area_ratio"] = round(area / image_area, 4)
        return image

    # Step 5: Fit a minimum-area rotated rectangle
    rect = cv2.minAreaRect(largest)
    center, (rw, rh), angle = rect
    box = cv2.boxPoints(rect)

    diagnostics["frame_rotation_angle"] = round(angle, 2)
    diagnostics["frame_blob_area_ratio"] = round(area / image_area, 4)

    # Step 6: Perspective warp with extra inward trim
    ordered = order_points(box.astype("float32"))
    tl, tr, br, bl = ordered

    # Compute output dimensions from corner distances (preserves orientation)
    out_w_raw = np.linalg.norm(tr - tl)
    out_h_raw = np.linalg.norm(bl - tl)

    # Apply extra trim: move each corner inward toward center
    extra_pct = PARAMS["frame_extra_trim_pct"] / 100.0

    def lerp(p1, p2, t):
        return p1 + (p2 - p1) * t

    src_tl = lerp(tl, br, extra_pct)
    src_tr = lerp(tr, bl, extra_pct)
    src_br = lerp(br, tl, extra_pct)
    src_bl = lerp(bl, tr, extra_pct)

    # Output dimensions after trim
    out_w = int(out_w_raw * (1 - 2 * extra_pct))
    out_h = int(out_h_raw * (1 - 2 * extra_pct))

    if out_w < w * PARAMS["frame_min_result_ratio"] or \
       out_h < h * PARAMS["frame_min_result_ratio"]:
        diagnostics["inner_frame_status"] = "too_small_after_trim"
        return image

    src_pts = np.array([src_tl, src_tr, src_br, src_bl], dtype="float32")
    dst_pts = np.array([
        [0, 0], [out_w - 1, 0],
        [out_w - 1, out_h - 1], [0, out_h - 1]
    ], dtype="float32")

    M = cv2.getPerspectiveTransform(src_pts, dst_pts)
    result = cv2.warpPerspective(image, M, (out_w, out_h))

    diagnostics["inner_frame_status"] = "trimmed"
    diagnostics["inner_frame_output_size"] = [out_w, out_h]
    diagnostics["inner_frame_trim_pct"] = {
        "extra_pct": PARAMS["frame_extra_trim_pct"],
        "rotation_deg": round(angle, 2),
    }

    return result


# ── Inversion & Auto-Levels ──────────────────────────────────────────────────

def invert(image):
    """Invert tonal values — negative → positive."""
    return cv2.bitwise_not(image)


def desaturate(image):
    """Convert to grayscale (removes film base colour cast)."""
    if len(image.shape) == 3:
        return cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    return image


def auto_levels(gray, diagnostics):
    """
    Remap luminance so that the shadow_percentile becomes 0
    and the highlight_percentile becomes 255, with optional gamma.
    """
    shadow = np.percentile(gray, PARAMS["shadow_percentile"])
    highlight = np.percentile(gray, PARAMS["highlight_percentile"])

    diagnostics["shadow_clip"] = float(shadow)
    diagnostics["highlight_clip"] = float(highlight)
    diagnostics["tonal_range_input"] = float(highlight - shadow)

    if highlight <= shadow:
        diagnostics["levels_status"] = "degenerate_range"
        return gray

    # Linear remap to 0–1
    result = (gray.astype(np.float64) - shadow) / (highlight - shadow)
    result = np.clip(result, 0.0, 1.0)

    # Optional gamma correction for midtone adjustment
    gamma = PARAMS["midtone_gamma"]
    if gamma != 1.0:
        result = np.power(result, 1.0 / gamma)

    diagnostics["levels_status"] = "ok"
    return (result * 255).astype(np.uint8)


# ── Histogram Plotting ───────────────────────────────────────────────────────

def save_histogram(before_gray, after_gray, output_path):
    """Save a before/after histogram comparison as a PNG."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(12, 4))

    ax1.hist(before_gray.ravel(), bins=256, range=(0, 255),
             color="gray", alpha=0.8, linewidth=0)
    ax1.set_title("After Inversion (before levels)")
    ax1.set_xlabel("Luminance")
    ax1.set_ylabel("Pixel count")
    ax1.set_xlim(0, 255)

    ax2.hist(after_gray.ravel(), bins=256, range=(0, 255),
             color="black", alpha=0.8, linewidth=0)
    ax2.set_title("Final Output (after levels)")
    ax2.set_xlabel("Luminance")
    ax2.set_ylabel("Pixel count")
    ax2.set_xlim(0, 255)

    plt.tight_layout()
    plt.savefig(str(output_path), dpi=100)
    plt.close()


# ── Full Pipeline ─────────────────────────────────────────────────────────────

def process_single(input_path: Path, output_dir: Path):
    """Run the full pipeline on one image, saving intermediates."""
    diagnostics = {"input": str(input_path), "params": dict(PARAMS)}

    image = cv2.imread(str(input_path))
    if image is None:
        diagnostics["error"] = "failed_to_read"
        return diagnostics

    img_dir = output_dir / input_path.stem
    img_dir.mkdir(parents=True, exist_ok=True)

    diagnostics["input_size"] = [image.shape[1], image.shape[0]]

    # 1. Save original
    cv2.imwrite(str(img_dir / "01_original.jpg"), image)

    # 2. Edge detection — find the film strip
    quad = detect_quad(image, diagnostics)

    if quad is not None:
        overlay = draw_quad_overlay(image, quad)
        cv2.imwrite(str(img_dir / "02_edges_overlay.jpg"), overlay)
        strip_crop = perspective_crop(image, quad)
    else:
        # No quad found — use the whole image
        diagnostics["crop_fallback"] = "using_full_image"
        cv2.imwrite(str(img_dir / "02_edges_overlay.jpg"), image)
        strip_crop = image.copy()

    diagnostics["strip_crop_size"] = [strip_crop.shape[1], strip_crop.shape[0]]
    cv2.imwrite(str(img_dir / "03_strip_crop.jpg"), strip_crop)

    # 3. Inner frame detection — trim sprockets and film base
    cropped = find_inner_frame(strip_crop, diagnostics)
    diagnostics["cropped_size"] = [cropped.shape[1], cropped.shape[0]]
    cv2.imwrite(str(img_dir / "03b_inner_frame.jpg"), cropped)

    # 4. Invert
    inverted = invert(cropped)
    cv2.imwrite(str(img_dir / "04_inverted.jpg"), inverted)

    # 5. Desaturate
    gray_inverted = desaturate(inverted)

    # 6. Auto-levels
    final = auto_levels(gray_inverted, diagnostics)
    cv2.imwrite(str(img_dir / "05_final.jpg"), final)

    # 6. Histogram
    save_histogram(gray_inverted, final, img_dir / "histogram.png")

    # 7. Save diagnostics
    with open(img_dir / "diagnostics.json", "w") as f:
        json.dump(diagnostics, f, indent=2)

    return diagnostics


# ── Main ──────────────────────────────────────────────────────────────────────

SUPPORTED_EXTENSIONS = {".jpg", ".jpeg", ".png", ".tiff", ".tif", ".bmp", ".heic"}


def main():
    parser = argparse.ArgumentParser(
        description="Film negative → positive test harness"
    )
    parser.add_argument("input_dir", help="Directory of input negative images")
    parser.add_argument("output_dir", help="Directory for output results")
    args = parser.parse_args()

    input_dir = Path(args.input_dir)
    output_dir = Path(args.output_dir)

    if not input_dir.is_dir():
        print(f"Error: {input_dir} is not a directory")
        sys.exit(1)

    output_dir.mkdir(parents=True, exist_ok=True)

    images = sorted(
        p for p in input_dir.iterdir()
        if p.suffix.lower() in SUPPORTED_EXTENSIONS
    )

    if not images:
        print(f"No supported images found in {input_dir}")
        print(f"Supported formats: {', '.join(SUPPORTED_EXTENSIONS)}")
        sys.exit(1)

    print(f"Found {len(images)} image(s) to process\n")

    all_diagnostics = []
    for i, img_path in enumerate(images, 1):
        print(f"[{i}/{len(images)}] Processing {img_path.name}...", end=" ", flush=True)
        diag = process_single(img_path, output_dir)
        all_diagnostics.append(diag)

        status = diag.get("quad_status", "unknown")
        levels = diag.get("levels_status", "unknown")
        fallback = diag.get("crop_fallback", "")
        info_parts = [f"quad={status}", f"levels={levels}"]
        if fallback:
            info_parts.append(f"crop={fallback}")
        print(" | ".join(info_parts))

    # Save summary
    with open(output_dir / "summary.json", "w") as f:
        json.dump(all_diagnostics, f, indent=2)

    print(f"\n✓ Done. Results in: {output_dir}/")
    print(f"  Run: python report.py {output_dir}   to generate the HTML report")


if __name__ == "__main__":
    main()
