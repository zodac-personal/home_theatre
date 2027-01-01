#!/usr/bin/env python3
"""Turns Tandoor's recipes into one PDF: a title page, the contents, then each recipe from a new page.

Reads a tar on stdin, made by scripts/backup/exports/tandoor.sh: 'recipe-<id>.json' (GET /api/recipe/<id>/), and the
pictures 'image-<recipe id>' and 'file-<file id>'. Writes the PDF to stdout. Nothing is downloaded: a recipe's text can
come from any website, so the container has no network.
"""

import html
import json
import logging
import re
import sys
import tarfile
import tempfile
import time
from pathlib import Path
from typing import Any

from weasyprint import HTML

CSS = """
@page { size: A4; margin: 18mm; @bottom-center { content: counter(page); font: 9pt DejaVu Sans } }
@page :first { @bottom-center { content: none } }
body { font: 10.5pt/1.4 DejaVu Sans, Noto Color Emoji }
h1 { bookmark-level: 1; font-size: 20pt; margin: 0 0 4mm }
h2, h3 { bookmark-level: none; break-after: avoid }
h2 { font-size: 13pt; margin: 5mm 0 2mm }
h3 { font-size: 11pt }
.title { bookmark-level: none; font-size: 34pt; margin-top: 90mm; text-align: center }
.date { text-align: center }
nav, article { break-before: page }
nav a { color: black; display: block; margin: 2mm 0; text-decoration: none }
nav a::after { content: leader('.') target-counter(attr(href), page) }
img { display: block; margin: 3mm 0; max-height: 70mm; max-width: 100% }
.facts, .source, .note { color: #444; font-size: 9pt }
.source { overflow-wrap: anywhere }
.ingredients td { padding: 0 5mm 1mm 0; vertical-align: top }
.ingredients td:first-child { font-weight: bold; white-space: nowrap }
.ingredients th { padding-top: 2mm; text-align: left }
.nested { border-left: 1mm solid #ccc; padding-left: 4mm }
"""


def text(value: object) -> str:
    """Return a value as HTML text, and nothing at all as an empty one."""
    return html.escape(str(value or "").strip())


def number(value: float | str) -> str:
    """Return an amount with two decimals at most, and none that are zero."""
    return f"{float(value):.2f}".rstrip("0").rstrip(".")


def name(item: dict[str, Any] | None, amount: float | None) -> str:
    """Return a food's or unit's name, in the plural unless there is one of it, as Tandoor shows it."""
    if not item:
        return ""
    return text(item["name"] if amount in {None, 1} or not item.get("plural_name") else item["plural_name"])


def ingredient(item: dict[str, Any]) -> str:
    """Return an ingredient, or the heading of a group of them, as a row of the table."""
    if item["is_header"]:
        return f"<tr><th colspan=2>{text(item['note'])}</th></tr>"
    amount = None if item["no_amount"] else float(item["amount"])
    quantity = "" if not amount else number(amount)
    note = f" <i>({text(item['note'])})</i>" if text(item["note"]) else ""
    return f"<tr><td>{quantity} {name(item['unit'], amount)}</td><td>{name(item['food'], amount)}{note}</td></tr>"


def instructions(markup: str | None) -> str:
    """Return Tandoor's HTML, with the tags its web page fills in replaced by their values, and without pictures (not in the tar)."""

    def attribute(tag: str, key: str) -> str:
        return html.unescape(re.search(rf"{key}=[\"']([^\"']*)", tag)[1])

    def plural(match: re.Match[str]) -> str:
        is_one = float(attribute(match[1], "amount")) == 1  # ruff: ignore[float-equality-comparison] read from text, not worked out
        return html.escape(attribute(match[1], "singular" if is_one else "plural"))

    markup = re.sub(r"<img\b[^>]*>", "", markup or "")
    markup = re.sub(r"<scalable-number\b([^>]*)>(</scalable-number>)?", lambda m: number(attribute(m[1], "number")), markup)
    return re.sub(r"<plural-name\b([^>]*)>(</plural-name>)?", plural, markup)


def picture(path: Path) -> str:
    """Return the picture, or nothing if it isn't in the tar."""
    return f"<img src='{path.as_uri()}'>" if path.is_file() else ""


def step(item: dict[str, Any], folder: Path) -> str:
    """Return a step of a recipe, with the steps of the recipe it uses, if any."""
    parts = []
    minutes = f" ({item['time']} min)" if item["time"] else ""
    if text(item["name"]) or minutes:
        parts.append(f"<h2>{text(item['name']) or 'Step'}{minutes}</h2>")
    if item["ingredients"]:
        parts.append(f"<table class=ingredients>{''.join(map(ingredient, item['ingredients']))}</table>")
    parts.append(f"<div>{instructions(item['instructions_markdown'])}</div>")
    if item["file"]:
        parts.append(picture(folder / f"file-{item['file']['id']}") or
                     f"<p class=note>Attached file, only in Tandoor: {text(item['file']['name'])}</p>")
    if nested := item.get("step_recipe_data"):
        steps = "".join(step(s, folder) for s in nested["steps"])
        parts.append(f"<div class=nested><h2>{text(nested['name'])}</h2>{steps}</div>")
    elif item["step_recipe"]:  # Tandoor only includes one level of recipes inside recipes
        parts.append("<p class=note>This step uses another recipe: see its own page.</p>")
    return f"<section>{''.join(parts)}</section>"


def recipe(item: dict[str, Any], folder: Path) -> str:
    """Return a whole recipe, which starts a new page."""
    servings = f"{item['servings']} {text(item['servings_text']) or ('serving' if item['servings'] == 1 else 'servings')}" if item["servings"] else ""
    facts = [servings, item["working_time"] and f"{item['working_time']} min work",
             item["waiting_time"] and f"{item['waiting_time']} min wait",
             ", ".join(text(k["label"] if "label" in k else k["name"]) for k in item["keywords"])]
    parts = [f"<h1>{text(item['name'])}</h1>", picture(folder / f"image-{item['id']}"),
             f"<p>{text(item['description'])}</p>", f"<p class=facts>{' &middot; '.join(f for f in facts if f)}</p>"]
    if not item["internal"]:
        parts.append("<p class=note>This recipe is a file (such as a PDF), only in Tandoor.</p>")
    parts += [step(s, folder) for s in item["steps"]]
    if text(item["source_url"]):
        parts.append(f"<p class=source>From {text(item['source_url'])}</p>")
    return f"<article id=recipe-{item['id']}>{''.join(parts)}</article>"


def sort_key(item: dict[str, Any]) -> list[int | str]:
    """Return what sorts recipes by name, ignoring case, and with numbers in order (2 before 10)."""
    return [int(part) if part.isdecimal() else part for part in re.split(r"(\d+)", item["name"].casefold())]


def report_left_out(recipes: list[dict[str, Any]], folder: Path) -> None:
    """List on stderr, for the backup's log, what a reader would need Tandoor for."""
    for item in recipes:
        nested = [s for outer in item["steps"] for s in (outer.get("step_recipe_data") or {}).get("steps", [])]
        files = [s["file"] for s in item["steps"] + nested if s["file"]]
        left_out = [f["name"] for f in files if not (folder / f"file-{f['id']}").is_file()]
        if not item["internal"]:
            left_out.append("the recipe itself, which is a file")
        if left_out:
            sys.stderr.write(f"  Not in the book: {item['name']}: {', '.join(left_out)}\n")


def main() -> None:
    """Read the tar on stdin, and write the PDF to stdout."""
    logging.getLogger("weasyprint").setLevel(logging.ERROR)
    with tempfile.TemporaryDirectory() as directory:
        folder = Path(directory)
        with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as tar:
            tar.extractall(folder, filter="data")
        recipes = [json.loads(path.read_text()) for path in folder.glob("recipe-*.json")]
        recipes.sort(key=sort_key)
        report_left_out(recipes, folder)
        contents = "".join(f"<a href='#recipe-{r['id']}'>{text(r['name'])}</a>" for r in recipes)
        page = (f"<html lang=en><head><title>Recipes</title><style>{CSS}</style></head><body><h1 class=title>Recipes</h1>"
                f"<p class=date>{time.strftime('%-d %B %Y')} &middot; {len(recipes)} recipes</p>"
                f"<nav><h2>Contents</h2>{contents}</nav>{''.join(recipe(r, folder) for r in recipes)}</body></html>")
        sys.stdout.buffer.write(HTML(string=page).write_pdf(optimize_images=True, jpeg_quality=75, dpi=150))


if __name__ == "__main__":
    main()
