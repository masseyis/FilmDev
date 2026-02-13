#!/usr/bin/env python3
"""
Generate an HTML diagnostic report from Swift test harness output.

Usage:
    python report.py <output_dir>

Opens the generated report.html in the default browser.
"""

import sys
import json
import base64
import webbrowser
from pathlib import Path


def img_to_data_uri(path: Path) -> str:
    """Convert an image file to a base64 data URI for inline HTML embedding."""
    if not path.exists():
        return ""
    suffix = path.suffix.lower()
    mime = {
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".png": "image/png",
    }.get(suffix, "image/jpeg")
    data = path.read_bytes()
    b64 = base64.b64encode(data).decode("ascii")
    return f"data:{mime};base64,{b64}"


def parse_diagnostics_txt(path: Path) -> dict:
    """Parse the Swift harness diagnostics.txt into a dict."""
    diag = {}
    if not path.exists():
        return diag
    for line in path.read_text().splitlines():
        line = line.strip()
        if ":" in line and not line.startswith("topLeft") and not line.startswith("topRight") \
                and not line.startswith("bottomLeft") and not line.startswith("bottomRight"):
            key, _, value = line.partition(":")
            diag[key.strip()] = value.strip()
    return diag


def generate_report(output_dir: Path):
    """Generate a self-contained HTML report with all pipeline stages."""

    image_dirs = sorted(
        d for d in output_dir.iterdir()
        if d.is_dir() and (d / "01_original.jpg").exists()
    )

    if not image_dirs:
        print(f"No processed image directories found in {output_dir}")
        sys.exit(1)

    html_parts = [
        """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>FilmDev Swift — Processing Report</title>
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body {
    font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
    background: #1a1a1a; color: #e0e0e0; padding: 20px;
}
h1 { text-align: center; margin-bottom: 10px; font-size: 1.8em; color: #fff; }
.subtitle { text-align: center; color: #888; margin-bottom: 30px; font-size: 0.9em; }
.image-card {
    background: #252525; border-radius: 12px; margin-bottom: 40px;
    padding: 24px; border: 1px solid #333;
}
.image-card h2 { color: #4fc3f7; margin-bottom: 16px; font-size: 1.3em; }
.stages {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(280px, 1fr));
    gap: 16px; margin-bottom: 16px;
}
.stage { text-align: center; }
.stage img {
    width: 100%; border-radius: 8px; border: 1px solid #444;
    background: #111;
}
.stage-label {
    margin-top: 6px; font-size: 0.85em; color: #aaa; font-weight: 500;
}
.diag {
    margin-top: 16px; padding: 12px; background: #1e1e1e;
    border-radius: 8px; font-family: 'SF Mono', monospace; font-size: 0.8em;
    color: #ccc; white-space: pre-wrap; max-height: 200px; overflow-y: auto;
    border: 1px solid #333;
}
.status-badge {
    display: inline-block; padding: 3px 10px; border-radius: 12px;
    font-size: 0.75em; font-weight: 600; margin-left: 10px;
}
.status-ok { background: #2e7d32; color: #c8e6c9; }
.status-warn { background: #e65100; color: #ffe0b2; }
.status-error { background: #c62828; color: #ffcdd2; }
.comparison {
    display: grid; grid-template-columns: 1fr 1fr; gap: 16px;
    margin-top: 16px;
}
.comparison h3 { color: #aaa; font-size: 0.9em; margin-bottom: 8px; text-align: center; }
.comparison img {
    width: 100%; border-radius: 8px; border: 1px solid #444;
}
</style>
</head>
<body>
<h1>🎞️ FilmDev Swift — Processing Report</h1>
<p class="subtitle">"""
        + f"{len(image_dirs)} image(s) processed"
        + """</p>
"""
    ]

    # Swift harness output stages
    stages = [
        ("01_original.jpg", "① Original"),
        ("02_rect_overlay.jpg", "② Rectangle Detection"),
        ("03_cropped.jpg", "③ Perspective Corrected"),
        ("04_inverted.jpg", "④ Inverted"),
        ("06_final.jpg", "⑤ Final Result"),
    ]

    # Check for Python output for side-by-side comparison
    python_output = output_dir.parent / "output_results"
    has_python = python_output.is_dir()

    for img_dir in image_dirs:
        # Load diagnostics
        diag = parse_diagnostics_txt(img_dir / "diagnostics.txt")

        status = diag.get("Status", "unknown")
        if "OK" in status:
            badge_class = "status-ok"
            badge_text = "OK"
        elif "ERROR" in status:
            badge_class = "status-error"
            badge_text = "ERROR"
        else:
            badge_class = "status-warn"
            badge_text = status

        html_parts.append(f"""
<div class="image-card">
<h2>{img_dir.name} <span class="status-badge {badge_class}">{badge_text}</span></h2>
<div class="stages">
""")

        for filename, label in stages:
            img_path = img_dir / filename
            data_uri = img_to_data_uri(img_path)
            if data_uri:
                html_parts.append(f"""
    <div class="stage">
        <img src="{data_uri}" alt="{label}">
        <div class="stage-label">{label}</div>
    </div>
""")

        html_parts.append("</div>")  # close .stages

        # Side-by-side comparison with Python output
        if has_python:
            py_dir = python_output / img_dir.name
            py_final = py_dir / "05_final.jpg"
            sw_final = img_dir / "06_final.jpg"
            if py_final.exists() and sw_final.exists():
                py_uri = img_to_data_uri(py_final)
                sw_uri = img_to_data_uri(sw_final)
                html_parts.append(f"""
<div class="comparison">
    <div>
        <h3>Swift Output</h3>
        <img src="{sw_uri}" alt="Swift final">
    </div>
    <div>
        <h3>Python Output</h3>
        <img src="{py_uri}" alt="Python final">
    </div>
</div>
""")

        # Diagnostics
        diag_text = (img_dir / "diagnostics.txt").read_text() if (img_dir / "diagnostics.txt").exists() else "No diagnostics"
        html_parts.append(f"""
<div class="diag">{diag_text}</div>
</div>
""")

    html_parts.append("</body></html>")

    report_path = output_dir / "report.html"
    report_path.write_text("".join(html_parts))
    return report_path


def main():
    if len(sys.argv) < 2:
        print("Usage: python report.py <output_dir>")
        sys.exit(1)

    output_dir = Path(sys.argv[1])
    if not output_dir.is_dir():
        print(f"Error: {output_dir} is not a directory")
        sys.exit(1)

    report_path = generate_report(output_dir)
    print(f"✓ Report generated: {report_path}")
    webbrowser.open(f"file://{report_path.resolve()}")


if __name__ == "__main__":
    main()
