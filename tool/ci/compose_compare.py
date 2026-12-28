#!/usr/bin/env python3
"""Compose a side-by-side comparison PNG: reference mock on the left, real
implementation screenshot on the right. The two inputs are scaled to a common
height and placed on a labelled canvas.

Usage:
  compose_compare.py <mock.png> <impl.png> <out.png> [leftLabel] [rightLabel]
"""
import sys

from PIL import Image, ImageDraw, ImageFont

LABEL_H = 36
PAD = 12
BG = (238, 242, 244)
LABEL_COLOR = (14, 27, 44)


def load_font(size):
    for name in ("DejaVuSans.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        return 2
    mock_path, impl_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
    left_label = sys.argv[4] if len(sys.argv) > 4 else "Reference mock"
    right_label = sys.argv[5] if len(sys.argv) > 5 else "Implementation"

    impl = Image.open(impl_path).convert("RGB")

    if mock_path.upper() == "NONE":
        # No reference mock exists for this breakpoint. Place an annotated
        # placeholder on the left at the implementation's size so the layout
        # regression is still reviewable side by side.
        mock = Image.new("RGB", (impl.width, impl.height), (250, 251, 252))
        ph_draw = ImageDraw.Draw(mock)
        note_font = load_font(max(18, impl.width // 28))
        note = "No preview mock for this size"
        bbox = ph_draw.textbbox((0, 0), note, font=note_font)
        ph_draw.text(
            ((impl.width - (bbox[2] - bbox[0])) // 2, (impl.height - (bbox[3] - bbox[1])) // 2),
            note, fill=(110, 122, 130), font=note_font)
    else:
        mock = Image.open(mock_path).convert("RGB")

    target_h = max(mock.height, impl.height)

    def fit(img):
        if img.height == target_h:
            return img
        w = round(img.width * target_h / img.height)
        return img.resize((w, target_h), Image.LANCZOS)

    mock = fit(mock)
    impl = fit(impl)

    width = PAD + mock.width + PAD + impl.width + PAD
    height = LABEL_H + PAD + target_h + PAD
    canvas = Image.new("RGB", (width, height), BG)
    canvas.paste(mock, (PAD, LABEL_H + PAD))
    canvas.paste(impl, (PAD + mock.width + PAD, LABEL_H + PAD))

    draw = ImageDraw.Draw(canvas)
    font = load_font(20)
    draw.text((PAD, 8), left_label, fill=LABEL_COLOR, font=font)
    draw.text((PAD + mock.width + PAD, 8), right_label, fill=LABEL_COLOR, font=font)

    canvas.save(out_path)
    print(f"wrote {out_path} ({width}x{height})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
