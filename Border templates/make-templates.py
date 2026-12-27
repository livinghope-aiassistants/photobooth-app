"""Makes the blank border templates. You only need this to change them.

Each one is a gray page with see-through windows where the photos go. The window
positions match the plain layouts in PrintLayout.swift.
"""
from pathlib import Path
from PIL import Image, ImageDraw

pages = {
    "Sideways 4x6 - 1 photo": ((1800, 1200), [(60, 60, 1680, 980)]),
    "Sideways 4x6 - 4 photos": ((1800, 1200), [(60 + c * 860, 50 + r * 520, 820, 490) for r in (0, 1) for c in (0, 1)]),
    "Upright 4x6 - 2 photos": ((1200, 1800), [(60, 60 + r * 750, 1080, 720) for r in (0, 1)]),
    "Photo strip 2x6 - 3 photos": ((600, 1800), [(40, 40 + r * 480, 520, 450) for r in range(3)]),
}
for name, (size, windows) in pages.items():
    page = Image.new("RGBA", size, (138, 147, 150, 255))
    draw = ImageDraw.Draw(page)
    for x, y, w, h in windows:
        draw.rectangle((x, y, x + w - 1, y + h - 1), fill=(0, 0, 0, 0))
    page.save(Path(__file__).parent / f"{name}.png", dpi=(300, 300))
