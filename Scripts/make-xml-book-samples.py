#!/usr/bin/env python3
"""Makes the flat OpenDocument text sample of TestData/format-samples (FMT59).

Every word is made up for the tests, so the sample is CC0-1.0. It was written
from the format's specification (OpenDocument 1.3) and was not opened in an
office program.

  fodt/harbour.fodt     the package sample odt/handwritten.odt as one flat XML
                        file: its metadata, styles, and body, in the order a
                        flat document has them, with what no reader may read
                        aloud around them (settings, a master page's header
                        with a comment of its own, a picture's bytes, a
                        comment in the text). It must read as the package does.

Usage: python3 -I -B Scripts/make-xml-book-samples.py [output-folder]
The default folder is TestData/format-samples. Each run writes the same bytes,
and prints the line samples.tsv holds for each file.
"""
import hashlib
import re
import sys
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True

SAMPLES = Path(__file__).resolve().parent.parent / "TestData" / "format-samples"
SOURCE = "made on this Mac: python3 -I -B Scripts/make-xml-book-samples.py"

# A picture of one pixel, in base64: what an embedded picture's bytes look like in both formats.
PIXEL = ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAA"
         "AABJRU5ErkJggg==")

# ---------------------------------------------------- Flat OpenDocument text

# The namespaces a flat document declares once, on its root.
OPENDOCUMENT = {
    "office": "urn:oasis:names:tc:opendocument:xmlns:office:1.0",
    "text": "urn:oasis:names:tc:opendocument:xmlns:text:1.0",
    "table": "urn:oasis:names:tc:opendocument:xmlns:table:1.0",
    "style": "urn:oasis:names:tc:opendocument:xmlns:style:1.0",
    "fo": "urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0",
    "draw": "urn:oasis:names:tc:opendocument:xmlns:drawing:1.0",
    "config": "urn:oasis:names:tc:opendocument:xmlns:config:1.0",
    "meta": "urn:oasis:names:tc:opendocument:xmlns:meta:1.0",
    "dc": "http://purl.org/dc/elements/1.1/",
}

SETTINGS = """<office:settings><config:config-item-set config:name="ooo:view-settings">\
<config:config-item config:name="ViewAreaTop" config:type="long">0</config:config-item>\
</config:config-item-set></office:settings>"""

MASTER_PAGES = """<office:master-styles><style:master-page style:name="Standard" style:page-layout-name="pm1">\
<style:header><text:p>Draft of the harbour book<office:annotation><dc:creator>Header Editor</dc:creator>\
<text:p>Take the header out</text:p></office:annotation></text:p></style:header>\
<style:footer><text:p>Page <text:page-number>1</text:page-number></text:p></style:footer>\
</style:master-page></office:master-styles>"""

# What the body has besides the package's: a comment, and a picture with no description.
COMMENT = """<office:annotation><dc:creator>Second Reader</dc:creator><dc:date>2026-12-21T09:00:00</dc:date>\
<text:p>Check the hour</text:p></office:annotation>"""
PICTURE = f"""<text:p text:style-name="Standard"><draw:frame draw:name="Quay"><draw:image>\
<office:binary-data>{PIXEL}</office:binary-data></draw:image></draw:frame></text:p>"""


def element(part, name):
    """The whole element `name` of the XML text `part`, its tags included."""
    return re.search(f"<{name}[ >].*</{name}>", part, re.DOTALL).group(0)


def flat_text():
    """The package sample odt/handwritten.odt as one flat document."""
    with zipfile.ZipFile(SAMPLES / "odt/handwritten.odt") as package:
        content, styles, meta = (package.read(f"{part}.xml").decode("utf-8") for part in ("content", "styles", "meta"))
    body = element(content, "office:body")
    body = body.replace("The ferry leaves at seven.", COMMENT + "The ferry leaves at seven.", 1)
    body = body.replace("</office:text>", PICTURE + "\n</office:text>", 1)
    namespaces = "\n ".join(f'xmlns:{prefix}="{name}"' for prefix, name in OPENDOCUMENT.items())
    return "\n".join([
        '<?xml version="1.0" encoding="UTF-8"?>',
        f'<office:document {namespaces}\n office:version="1.3" office:mimetype="application/vnd.oasis.opendocument.text">',
        element(meta, "office:meta"), SETTINGS, element(styles, "office:styles"), MASTER_PAGES, body,
        "</office:document>", "",
    ]).encode("utf-8")


def main():
    """Writes every sample and prints its samples.tsv line."""
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else SAMPLES
    samples = [
        ("fodt/harbour.fodt", flat_text(),
         "the odt/handwritten.odt document as one flat XML file, with what is not read around it: settings, a master "
         "page's header holding a comment, a picture's base64 bytes, a comment in the text"),
    ]
    for name, data, exercises in samples:
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        print("\t".join([name.split("/")[0], name, SOURCE, "CC0-1.0", str(len(data)), hashlib.sha256(data).hexdigest(), exercises]))


if __name__ == "__main__":
    main()
