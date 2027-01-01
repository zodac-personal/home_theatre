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
from collections.abc import Callable, Iterable
from pathlib import Path
from typing import Any, NamedTuple
from urllib.parse import unquote

# defusedxml isn't in Shelfmark's image: what is parsed is limited in size (MAX_XML), and expat stops entity expansion itself
from xml.etree import ElementTree as ET  # ruff: ignore[suspicious-xml-etree-import]
from xml.sax.saxutils import escape, quoteattr

MARK = "<!-- Written by write_metadata.py -->"
OPF = "metadata.opf"
IMAGES = {".jpg": ".jpg", ".jpeg": ".jpg", ".png": ".png", ".webp": ".webp"}
MAX_XML, MAX_IMAGE = 5 * 1024 ** 2, 30 * 1024 ** 2
ISBN_10_LENGTH = 10

type Series = list[tuple[str, str]]  # Each series' name, and the book's number in it ('' if it has none)
type Picture = tuple[str, bytes]  # Its extension and contents


class Book(NamedTuple):
    """What is known about a book without opening it."""

    title: str
    authors: list[str]
    year: int | str | None
    series: Series


def _log(message: str) -> None:
    try:  # Shelfmark drops what a successful script prints, so write to the container's own log
        Path("/proc/1/fd/2").write_text(f"write_metadata.py: {message}\n", encoding="utf-8")
    except OSError:
        sys.stderr.write(f"{message}\n")


def _parse(xml: str | bytes) -> ET.Element:
    return ET.fromstring(xml)  # ruff: ignore[suspicious-xml-element-tree-usage] see the import


def _local(tag: object) -> str:
    return tag.rsplit("}", 1)[-1] if isinstance(tag, str) else ""


def _attr(element: ET.Element, name: str) -> str:
    return next((v for k, v in element.attrib.items() if _local(k) == name), "")


def _read(book: zipfile.ZipFile, name: str, limit: int) -> bytes:
    if book.getinfo(name).file_size > limit:
        message = f"{name} is too big"
        raise ValueError(message)
    return book.read(name)


def _named_metas(package: ET.Element) -> dict[str, str]:
    metas = [e for e in package.iter() if _local(e.tag) == "meta"]
    return {_attr(m, "name"): _attr(m, "content") for m in metas if _attr(m, "name")}


def _series(named: dict[str, str]) -> Series:
    return [(named["calibre:series"], named.get("calibre:series_index", ""))] if named.get("calibre:series") else []


def _isbn(identifier: ET.Element, text: str) -> str:
    isbn = re.sub(r"[^0-9Xx]", "", re.sub(r"(?i)urn:isbn:|isbn", "", text))
    is_isbn_10 = _attr(identifier, "scheme").upper() == "ISBN" and len(isbn) == ISBN_10_LENGTH
    return isbn if is_isbn_10 or re.fullmatch(r"97[89]\d{10}", isbn) else ""


def _metadata(package: ET.Element) -> dict[str, Any]:
    found: dict[str, Any] = {"subjects": []}
    roles, creators = {}, []
    for e in package.iter():
        tag, text = _local(e.tag), " ".join("".join(e.itertext()).split())
        if tag == "meta" and _attr(e, "property") == "role":
            roles[_attr(e, "refines").lstrip("#")] = text
        elif not text:
            continue
        elif tag == "creator":
            creators.append((text, _attr(e, "role"), _attr(e, "id")))
        elif tag == "subject":
            found["subjects"].append(text)
        elif tag in {"title", "date", "description", "publisher", "language"}:
            found.setdefault(tag, text)
        elif tag == "identifier" and (isbn := _isbn(e, text)):
            found.setdefault("isbn", isbn)
    found["authors"] = [name for name, role, i in creators if (role or roles.get(i) or "aut") == "aut"]
    found["series"] = _series(_named_metas(package))
    return found


def _cover(book: zipfile.ZipFile, package: ET.Element, opf_name: str) -> Picture | None:
    items = [e for e in package.iter() if _local(e.tag) == "item"]
    cover = next((i for i in items if "cover-image" in _attr(i, "properties").split()), None)
    cover_id = _named_metas(package).get("cover")
    if cover is None and cover_id:
        cover = next((i for i in items if _attr(i, "id") == cover_id), None)
    if cover is None:
        return None
    name = posixpath.normpath(posixpath.join(posixpath.dirname(opf_name), unquote(_attr(cover, "href"))))
    extension = IMAGES.get(posixpath.splitext(name)[1].lower())
    return (extension, _read(book, name, MAX_IMAGE)) if extension and name in book.namelist() else None


def read_epub(path: Path) -> tuple[dict[str, Any], Picture | None]:
    """Return the EPUB's metadata, and its cover if it has one."""
    with zipfile.ZipFile(path) as book:
        container = _parse(_read(book, "META-INF/container.xml", MAX_XML))
        opf_name = next(_attr(e, "full-path") for e in container.iter() if _local(e.tag) == "rootfile")
        package = _parse(_read(book, opf_name, MAX_XML))
        return _metadata(package), _cover(book, package, opf_name)


def build_opf(book: Book, epub: dict[str, Any]) -> str:
    """Return the OPF file's text: the book's own details, and the rest from its EPUB."""
    lines = ['<?xml version="1.0" encoding="utf-8"?>', MARK,
             '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">',
             '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">',
             f"    <dc:title>{escape(book.title)}</dc:title>"]
    lines += [f'    <dc:creator opf:role="aut">{escape(a)}</dc:creator>' for a in book.authors]
    if book.year:
        lines.append(f"    <dc:date>{escape(str(book.year))}</dc:date>")
    lines += [f"    <dc:{tag}>{escape(epub[tag])}</dc:{tag}>" for tag in ("publisher", "language", "description") if epub.get(tag)]
    if epub.get("isbn"):
        lines.append(f'    <dc:identifier opf:scheme="ISBN">{epub["isbn"]}</dc:identifier>')
    lines += [f"    <dc:subject>{escape(s)}</dc:subject>" for s in dict.fromkeys(epub.get("subjects", []))]
    for name, number in book.series:
        lines.append(f'    <meta name="calibre:series" content={quoteattr(name)}/>')
        if number:
            lines.append(f'    <meta name="calibre:series_index" content={quoteattr(str(number))}/>')
    return "\n".join([*lines, "  </metadata>", "</package>", ""])


def _write(path: Path, data: bytes) -> None:
    temporary = Path(f"{path}.{os.getpid()}.tmp")
    temporary.write_bytes(data)
    temporary.replace(path)


def own_series(path: Path) -> Series:
    """Return the series in an OPF file written earlier by this script."""
    return _series(_named_metas(_parse(path.read_text(encoding="utf-8"))))


def write_sidecars(folder: Path, book: Book, more_authors: Callable[[list[str], list[str]], Iterable[str]] | None = None) -> list[Path]:
    """Write the files that belong in a book's folder.

    Args:
        folder: the book's folder.
        book: what is known about the book.
        more_authors: given the book's authors and its EPUB's, returns them all: for co-authors that aren't in the folder's name.

    Returns:
        The paths of the new files.

    """
    names = [path.name for path in folder.iterdir()]
    epubs = [n for n in names if n.lower().endswith(".epub") and not n.startswith(".")]
    epub, picture, new = {}, None, []
    if len(epubs) == 1:
        try:
            epub, picture = read_epub(folder / epubs[0])
        except Exception as e:  # ruff: ignore[catch-exception-or-base-exception] broken EPUBs fail in many ways, and the rest is still worth writing
            _log(f"Can't read {epubs[0]}: {e!r}")

    if picture and not any(re.fullmatch(r"cover\.[^.]+", n) for n in names):
        path = folder / f"cover{picture[0]}"
        _write(path, picture[1])
        new.append(path)

    path = folder / OPF
    series = book.series
    if path.exists():
        with path.open(encoding="utf-8", errors="replace") as f:
            if MARK not in f.read(500):
                return new
        series = series or own_series(path)
    elif any(n.lower().endswith(".opf") for n in names):
        return new
    else:
        new.append(path)
    authors = list(more_authors(book.authors, epub.get("authors", []))) if more_authors else book.authors
    _write(path, build_opf(book._replace(authors=authors, series=series or epub.get("series", [])), epub).encode())
    return new


def main() -> None:
    """Write the files for the download that Shelfmark describes on stdin, as JSON."""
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
    for folder in {Path(p).parent for p in payload["paths"]["final_paths"]}:
        write_sidecars(folder, Book(task["title"], authors, task.get("year"), series))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # ruff: ignore[catch-exception-or-base-exception] a failure here must not fail the download
        _log(repr(error))
