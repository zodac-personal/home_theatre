#!/usr/bin/env python3
"""Compact map of a draw.io diagram: every box with its ABSOLUTE position, and every edge by its end labels.

Reading the raw .drawio (~80 KB of escaped HTML) costs far more than this map. Usage (from the repo root):
    python3 .claude/skills/architecture-diagram/list_cells.py [doc/homelab.drawio] [--area X0 Y0 X1 Y1]
--area keeps only boxes whose top-left corner is inside that rectangle (and edges touching them).
"""
import html
import re
import sys
import xml.etree.ElementTree as ET

args = sys.argv[1:]
area = None
if "--area" in args:
    i = args.index("--area")
    area = tuple(float(v) for v in args[i + 1:i + 5])
    del args[i:i + 5]
path = args[0] if args else "doc/homelab.drawio"

cells = {c.get("id"): c for c in ET.parse(path).getroot().iter("mxCell")}


def label(c):
    text = re.sub(r"<[^>]+>", " ", html.unescape(c.get("value") or "")).replace("\xa0", " ")
    return " ".join(text.split())[:45]


def geometry(c):
    g = c.find("mxGeometry")
    if g is None:
        return 0.0, 0.0, 0.0, 0.0
    return tuple(float(g.get(k) or 0) for k in ("x", "y", "width", "height"))


def absolute(c):
    x, y, w, h = geometry(c)
    parent = c.get("parent")
    while parent in cells and parent not in ("0", "1"):
        px, py, _, _ = geometry(cells[parent])
        x, y = x + px, y + py
        parent = cells[parent].get("parent")
    return x, y, w, h


def kind(style):
    if style.startswith("image;"):
        return "image"
    if "ellipse" in style and "aspect=fixed" in style:
        fill = re.search(r"fillColor=([^;]+)", style)
        return "dot:" + {"#00ff00": "sso-on", "#fff2cc": "sso-todo", "#cdcdcd": "sso-unsupported",
                         "#f8cecc": "sso-never"}.get(fill.group(1) if fill else "", "?")
    if "fillColor=#cdcdcd" in style or "#cdcdcd" in style:
        return "internal"
    if "#fff2cc" in style and "dashed=1" in style:
        return "planned"
    if "#dae8fc" in style and "dashed=1" in style:
        return "testing"
    if "#f8cecc" in style:
        return "deprecated"
    if style.startswith("text;"):
        return "text"
    if "opacity=" in style and "rounded=0" in style:
        return "area"
    if "database" in style:
        return "disk"
    return "service"


def name(cid):
    return f"{label(cells[cid]) or '(area/group)'} [{cid}]" if cid in cells else "(free end)"


shown = set()
print("# id | kind | x y w h (absolute) | label")
for cid, c in cells.items():
    style = c.get("style") or ""
    if not c.get("vertex") or style.startswith("group") or c.get("parent") == "0":
        continue
    x, y, w, h = absolute(c)
    if area and not (area[0] <= x <= area[2] and area[1] <= y <= area[3]):
        continue
    shown.add(cid)
    print(f"{cid} | {kind(style)} | {x:.0f} {y:.0f} {w:.0f} {h:.0f} | {label(c)}")

print("\n# edges: id | source -> target | style flags")
for cid, c in cells.items():
    if not c.get("edge"):
        continue
    s, t = c.get("source"), c.get("target")
    if area and s not in shown and t not in shown:
        continue
    flags = ",".join(f for f in ("dashed=1",) if f in (c.get("style") or ""))
    print(f"{cid} | {name(s)} -> {name(t)} | {flags}")
