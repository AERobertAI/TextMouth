#!/usr/bin/env python3
"""Makes the flat OpenDocument text and FictionBook samples of
TestData/format-samples (FMT59, FMT26).

Every word is made up for the tests, so the samples are CC0-1.0. They were
written from the formats' specifications (OpenDocument 1.3, and the schema of
FictionBook 2.21) and were not opened in another program.

  fodt/harbour.fodt     the package sample odt/handwritten.odt as one flat XML
                        file: its metadata, styles, and body, in the order a
                        flat document has them, with what no reader may read
                        aloud around them (settings, a master page's header
                        with a comment of its own, a picture's bytes, a
                        comment in the text). It must read as the package does.
  fb2/tariff-office.fb2 a FictionBook with what the harbour samples lack: two
                        authors, a series, the original of a translation, a
                        printed edition, two parts of numbered chapters, titles
                        of two lines, a quotation, a table, a described
                        picture, a link, and notes whose body has a title.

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


# --------------------------------------------------------------- FictionBook

FICTION_BOOK = f"""<?xml version="1.0" encoding="UTF-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:xlink="http://www.w3.org/1999/xlink">
<stylesheet type="text/css">p {{ margin: 0 }}</stylesheet>
<description>
<title-info>
<genre>prose_contemporary</genre>
<author><first-name>Odile</first-name><middle-name>P.</middle-name><last-name>Banerjee</last-name></author>
<author><nickname>Quayside</nickname></author>
<book-title>The Tariff Office</book-title>
<annotation><p>Two clerks and a crate that nobody will sign for.</p></annotation>
<date value="2025-03-01">March 2025</date>
<coverpage><image xlink:href="#crane.png"/></coverpage>
<lang>en</lang>
<src-lang>fr</src-lang>
<translator><first-name>Bram</first-name><last-name>Oyelaran</last-name></translator>
<sequence name="Harbour Tales" number="2"/>
</title-info>
<src-title-info>
<genre>prose_contemporary</genre>
<author><first-name>Odile</first-name><last-name>Banerjee</last-name></author>
<book-title>Le Bureau des tarifs</book-title>
<lang>fr</lang>
<sequence name="Contes du port" number="2"/>
</src-title-info>
<document-info>
<author><nickname>sample-maker</nickname></author>
<date value="2026-12-21">21 December 2026</date>
<id>textmouth-sample-tariff</id>
<version>1.0</version>
<publisher><nickname>The file's own publisher</nickname></publisher>
</document-info>
<publish-info>
<book-name>The Tariff Office, pocket edition</book-name>
<publisher>Pierhead Press</publisher>
<city>Leith</city>
<year>2026</year>
<isbn>978-0-00-000000-2</isbn>
<sequence name="Pierhead Pocket" number="14"/>
</publish-info>
</description>
<body>
<image xlink:href="#crane.png" alt="A crane over the quay"/>
<title><p>Odile P. Banerjee</p><p>The Tariff Office</p></title>
<epigraph><p>Weigh it twice, charge it once.</p><text-author>Dockside saying</text-author></epigraph>
<section>
<title><p>Part One</p><p>Inward</p></title>
<section>
<title><p>1</p></title>
<p>The crate came in on the <emphasis>Marigold</emphasis> with no papers<a xlink:href="#note1" type="note">[1]</a>.
Pilar read the stencil aloud: <strong>DO NOT WEIGH</strong>.</p>
<cite><p>Goods without papers are weighed, whatever they say.</p><text-author>Rule 9</text-author></cite>
<subtitle>* * *</subtitle>
<p>Rule 9 is on <a xlink:href="https://example.com/rules">the office's page</a>, and on the wall
(<a xlink:href="#rates">see the rates</a>).</p>
</section>
<section>
<title><p>2</p><p>Who Signs?</p></title>
<p>Nobody signed<a xlink:href="#note2" type="note"><sup>2</sup></a>, so Pilar drew up the table.</p>
<subtitle>The rates</subtitle>
<table id="rates">
<tr><th>Goods</th><th>By weight</th><th>By crate</th></tr>
<tr><td>Rope</td><td>4</td><td>11</td></tr>
<tr><td>Lamp oil, sealed</td><td></td><td>9</td></tr>
</table>
<image xlink:href="#crane.png" alt="The scales, empty" title="The scales on Monday"/>
<p>Half of the lamp oil was H<sub>2</sub>O.</p>
</section>
</section>
<section>
<title><p>Part Two</p><p>Outward</p></title>
<section>
<title><p>3</p></title>
<poem>
<title><p>The Clerk's Round</p></title>
<epigraph><p>To be sung while stamping.</p></epigraph>
<stanza><v>Stamp it once for the rope,</v><v>stamp it twice for the oil,</v></stanza>
<stanza><v>and once more for the crate</v><v>that nobody will open.</v></stanza>
<text-author>Pilar, of the day shift</text-author>
<date value="2025-03-01">1 March</date>
</poem>
</section>
<section><p>The crate went out on the evening boat, still unweighed.</p></section>
</section>
</body>
<body name="notes">
<title><p>Notes</p></title>
<section id="note1"><title><p>1</p></title><p>The <emphasis>Marigold</emphasis> never had any.</p></section>
<section id="note2"><title><p>2</p></title><p>Signing was the night shift's work.</p></section>
<section id="staff"><title><p>The office staff</p></title><p>Two clerks, one stamp.</p></section>
</body>
<binary id="crane.png" content-type="image/png">{PIXEL}</binary>
</FictionBook>
"""


def main():
    """Writes every sample and prints its samples.tsv line."""
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else SAMPLES
    samples = [
        ("fodt/harbour.fodt", flat_text(),
         "the odt/handwritten.odt document as one flat XML file, with what is not read around it: settings, a master "
         "page's header holding a comment, a picture's base64 bytes, a comment in the text"),
        ("fb2/tariff-office.fb2", FICTION_BOOK.encode("utf-8"),
         "FictionBook 2.21: two authors, a series, a translation's original, a printed edition, two parts of numbered "
         "chapters, titles of two lines, a quotation, a scene break, a table, described pictures, a poem with a title, "
         "links, notes with a title"),
    ]
    for name, data, exercises in samples:
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        print("\t".join([name.split("/")[0], name, SOURCE, "CC0-1.0", str(len(data)), hashlib.sha256(data).hexdigest(), exercises]))


if __name__ == "__main__":
    main()
