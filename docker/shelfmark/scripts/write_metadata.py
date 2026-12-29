#!/usr/bin/env python3
"""Writes metadata.opf and the ebook's cover beside a book, for AudioBookShelf.

AudioBookShelf ignores an ebook's own metadata and cover when the book also has an audiobook, but ranks an OPF file and a
'cover' picture above both. Shelfmark runs this after each download (CUSTOM_SCRIPT in compose/shelfmark.yml): the title,
author, year and series are those of the book picked in Shelfmark, and the rest comes from the EPUB, if there is one.

A failure here must not fail the download, so it's only logged. Files it didn't write itself are never replaced.
"""
import json
import os
import posixpath
import re
import sys
import zipfile
from urllib.parse import unquote
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape, quoteattr

MARK = "<!-- Written by write_metadata.py -->"
OPF = "metadata.opf"
IMAGES = {".jpg": ".jpg", ".jpeg": ".jpg", ".png": ".png", ".webp": ".webp"}
MAX_XML, MAX_IMAGE = 5 * 1024 ** 2, 30 * 1024 ** 2


def _log(message):
    try:  # Shelfmark drops what a successful script prints, so write to the container's own log
        with open("/proc/1/fd/2", "w", encoding="utf-8") as f:
            print(f"write_metadata.py: {message}", file=f)
    except OSError:
        print(message, file=sys.stderr)


def _local(tag):
    return tag.rsplit("}", 1)[-1] if isinstance(tag, str) else ""


def _attr(element, name):
    return next((v for k, v in element.attrib.items() if _local(k) == name), "")


def _read(book, name, limit):
    if book.getinfo(name).file_size > limit:
        raise ValueError(f"{name} is too big")
    return book.read(name)


def read_epub(path):
    """The EPUB's metadata, and its cover as (extension, bytes) or None."""
    with zipfile.ZipFile(path) as book:
        container = ET.fromstring(_read(book, "META-INF/container.xml", MAX_XML))
        opf_name = next(_attr(e, "full-path") for e in container.iter() if _local(e.tag) == "rootfile")
        package = ET.fromstring(_read(book, opf_name, MAX_XML))
        found = {"authors": [], "subjects": [], "series": []}
        metas, items, roles = [], [], {}
        creators = []
        for e in package.iter():
            tag, text = _local(e.tag), " ".join("".join(e.itertext()).split())
            if tag == "meta":
                metas.append(e)
                if _attr(e, "property") == "role":
                    roles[_attr(e, "refines").lstrip("#")] = text
            elif tag == "item":
                items.append(e)
            elif not text:
                continue
            elif tag == "creator":
                creators.append((text, _attr(e, "role"), _attr(e, "id")))
            elif tag == "subject":
                found["subjects"].append(text)
            elif tag in ("title", "date", "description", "publisher", "language"):
                found.setdefault(tag, text)
            elif tag == "identifier":
                isbn = re.sub(r"[^0-9Xx]", "", re.sub(r"(?i)urn:isbn:|isbn", "", text))
                if re.fullmatch(r"97[89]\d{10}", isbn) or (_attr(e, "scheme").upper() == "ISBN" and len(isbn) == 10):
                    found.setdefault("isbn", isbn)
        found["authors"] = [n for n, role, i in creators if (role or roles.get(i) or "aut") == "aut"]
        named = {_attr(m, "name"): _attr(m, "content") for m in metas if _attr(m, "name")}
        if named.get("calibre:series"):
            found["series"] = [(named["calibre:series"], named.get("calibre:series_index", ""))]

        cover = next((i for i in items if "cover-image" in _attr(i, "properties").split()), None)
        if cover is None and named.get("cover"):
            cover = next((i for i in items if _attr(i, "id") == named["cover"]), None)
        picture = None
        if cover is not None:
            name = posixpath.normpath(posixpath.join(posixpath.dirname(opf_name), unquote(_attr(cover, "href"))))
            extension = IMAGES.get(posixpath.splitext(name)[1].lower())
            if extension and name in book.namelist():
                picture = (extension, _read(book, name, MAX_IMAGE))
        return found, picture


def build_opf(title, authors, year, series, epub):
    lines = ['<?xml version="1.0" encoding="utf-8"?>', MARK,
             '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">',
             '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">',
             f"    <dc:title>{escape(title)}</dc:title>"]
    lines += [f'    <dc:creator opf:role="aut">{escape(a)}</dc:creator>' for a in authors]
    if year:
        lines.append(f"    <dc:date>{escape(str(year))}</dc:date>")
    for tag in ("publisher", "language", "description"):
        if epub.get(tag):
            lines.append(f"    <dc:{tag}>{escape(epub[tag])}</dc:{tag}>")
    if epub.get("isbn"):
        lines.append(f'    <dc:identifier opf:scheme="ISBN">{epub["isbn"]}</dc:identifier>')
    lines += [f"    <dc:subject>{escape(s)}</dc:subject>" for s in dict.fromkeys(epub.get("subjects", []))]
    for name, number in series:
        lines.append(f'    <meta name="calibre:series" content={quoteattr(name)}/>')
        if number:
            lines.append(f'    <meta name="calibre:series_index" content={quoteattr(str(number))}/>')
    return "\n".join(lines + ["  </metadata>", "</package>", ""])


def _write(path, data):
    temporary = f"{path}.{os.getpid()}.tmp"
    with open(temporary, "wb") as f:
        f.write(data)
    os.replace(temporary, path)


def own_series(path):
    """The series in an OPF file written earlier by this script."""
    with open(path, encoding="utf-8") as f:
        metas = {_attr(m, "name"): _attr(m, "content") for m in ET.fromstring(f.read()).iter() if _local(m.tag) == "meta"}
    return [(metas["calibre:series"], metas.get("calibre:series_index", ""))] if metas.get("calibre:series") else []


def write_sidecars(folder, title, authors, year, series=(), more_authors=None):
    """Writes the files that belong in a book's folder, and returns the paths of the new ones.

    more_authors(epub's authors) can add to the authors, for co-authors that aren't in the folder's name.
    """
    names = os.listdir(folder)
    epubs = [n for n in names if n.lower().endswith(".epub") and not n.startswith(".")]
    epub, picture, new = {}, None, []
    if len(epubs) == 1:
        try:
            epub, picture = read_epub(os.path.join(folder, epubs[0]))
        except Exception as e:  # Broken EPUBs fail in many ways, and the rest is still worth writing
            _log(f"Can't read {epubs[0]}: {e!r}")

    if picture and not any(re.fullmatch(r"cover\.[^.]+", n) for n in names):
        path = os.path.join(folder, "cover" + picture[0])
        _write(path, picture[1])
        new.append(path)

    path = os.path.join(folder, OPF)
    series = list(series)
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            if MARK not in f.read(500):
                return new
        series = series or own_series(path)
    elif any(n.lower().endswith(".opf") for n in names):
        return new
    else:
        new.append(path)
    if more_authors:
        authors = more_authors(authors, epub.get("authors", []))
    _write(path, build_opf(title, authors, year, series or epub.get("series", []), epub).encode())
    return new


def main():
    payload = json.loads(sys.stdin.read() or "{}")
    if payload.get("phase") != "post_transfer" or payload.get("output", {}).get("mode") != "folder":
        return
    task = payload["task"]
    if not task.get("title"):
        return
    authors = [a.strip() for a in re.split(r"[,;]", task.get("author") or "") if a.strip()]
    position = task.get("series_position")
    number = f"{position:g}" if isinstance(position, (int, float)) else str(position or "")
    series = [(task["series_name"], number)] if task.get("series_name") else []
    for folder in {os.path.dirname(p) for p in payload["paths"]["final_paths"]}:
        write_sidecars(folder, task["title"], authors, task.get("year"), series)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        _log(repr(error))
