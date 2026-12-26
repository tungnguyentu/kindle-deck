#!/usr/bin/env python3
"""Text measuring and PNG output for preview.lua. Needs Pillow, rsvg-convert and Noto Sans Bold."""
import io
import os
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont, ImageOps

FONT = os.environ.get("KINDLE_DECK_FONT") or subprocess.check_output(
    ["fc-match", "-f", "%{file}", "Noto Sans:bold"], text=True)


def font(size):
    return ImageFont.truetype(FONT, int(size))


def measure(size, max_width, text):
    face, width = font(size), int(max_width)
    if width and face.getlength(text) > width:
        print("TRUNCATED", text, file=sys.stderr)
        while text and face.getlength(text + "…") > width:
            text = text[:-1]
        text += "…"
    print(round(face.getlength(text)))
    print(text)


def draw(commands, width, height, output):
    image = Image.new("L", (int(width), int(height)), 255)
    pen = ImageDraw.Draw(image)
    for line in open(commands):
        kind, *args = line.rstrip("\n").split("\t")
        if kind == "T":
            x, y, size, text, color = args
            pen.text((int(x), int(y)), text, font=font(size), fill=int(color), anchor="ls")
            continue
        if kind == "I":
            path, *box = args
            x, y, w, h = map(int, box)
            png = subprocess.check_output(["rsvg-convert", "-w", str(w), "-h", str(h), path])
            icon = Image.open(io.BytesIO(png)).convert("RGBA")
            image.paste(icon.convert("L"), (x, y), icon.getchannel("A"))
            continue
        x, y, w, h, *rest = map(int, args)
        box = (x, y, x + w - 1, y + h - 1)
        if x < 0 or y < 0 or x + w > image.width or y + h > image.height:
            print("OUT OF SCREEN", line.strip(), file=sys.stderr)
        if kind == "R":
            pen.rounded_rectangle(box, radius=rest[1], fill=rest[0])
        elif kind == "B":
            pen.rounded_rectangle(box, radius=rest[1], outline=rest[2], width=rest[0])
        elif kind == "N":
            crop = (x, y, x + w, y + h)
            image.paste(ImageOps.invert(image.crop(crop)), crop)
    image.save(output)


{"measure": measure, "draw": draw}[sys.argv[1]](*sys.argv[2:])
