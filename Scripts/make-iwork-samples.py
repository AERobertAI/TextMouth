#!/usr/bin/env python3
"""Makes the Pages, Keynote, and Numbers samples of TestData/format-samples.

No app of Apple's is used: the files are written here, object by object, in
the form research/IWORK-READING-2026-11-28.md describes (a ZIP of
`Index/*.iwa`, each a run of Snappy chunks around protobuf messages). They
hold what TextMouth's reader reads and nothing else (no styles' looks, no
theme, no previews), so Apple's apps would not open them; the reader itself is
checked against real documents, as the research page says. The text is made
up for this script, so the samples are CC0-1.0.

  pages/allotment-minutes.pages     headings by built-in style and by outline
                                    level, a table in the text, a footnote, a
                                    tracked deletion, a line break, a page
                                    break, a floating text box and a picture
  keynote/tide-table-talk.key       four slides: a title set after the body,
                                    notes, a slide without a title holding a
                                    table and a group, a skipped slide, a text
                                    box of the old field, and a master slide
  keynote/tide-table-talk-package.key
                                    the same talk as a zipped package
                                    (Name.key/Index.zip inside the ZIP)
  numbers/plant-sale.numbers        three sheets, one hidden: text, numbers,
                                    percent, currency, a checkbox, dates, a
                                    duration, a rich text, an error, hidden
                                    rows and a hidden column, a string list in
                                    segments, old cell records, three tiles
  numbers/locked.numbers            a document with a password's verifier

IWorkSampleTests pins what each reads as: change a sentence here only
together with that test.

Usage: python3 -I -B Scripts/make-iwork-samples.py [output-folder]
The default folder is TestData/format-samples.
"""
import io
import os
import struct
import sys
import zipfile
from decimal import Decimal

REPOSITORY = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_FOLDER = os.path.join(REPOSITORY, "TestData/format-samples")

# A fixed timestamp, so the files' bytes are the same at every run.
ZIP_TIME = (2026, 11, 28, 0, 0, 0)


# ---------------------------------------------------------------- protobuf

class Fixed32(float):
    """A float written as a 4-byte field."""


def varint(value):
    """`value` as a protobuf base-128 varint."""
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def message(*fields):
    """A message of (number, value) pairs, in order. An int or a bool is a
    varint, a Fixed32 four bytes, a float a double, a str UTF-8, and bytes a
    nested message or a buffer. None leaves the field out."""
    out = bytearray()
    for number, value in fields:
        if value is None:
            continue
        if isinstance(value, bool):
            value = int(value)
        if isinstance(value, Fixed32):
            out += varint(number << 3 | 5) + struct.pack("<f", value)
        elif isinstance(value, float):
            out += varint(number << 3 | 1) + struct.pack("<d", value)
        elif isinstance(value, int):
            out += varint(number << 3 | 0) + varint(value)
        else:
            data = value.encode("utf-8") if isinstance(value, str) else bytes(value)
            out += varint(number << 3 | 2) + varint(len(data)) + data
    return bytes(out)


def reference(identifier):
    """A TSP.Reference to the object `identifier`."""
    return message((1, identifier))


def references(number, identifiers):
    """The (number, reference) pairs of a repeated reference field."""
    return [(number, reference(identifier)) for identifier in identifiers]


# ------------------------------------------------------------------ snappy

def snappy(data):
    """`data` as one raw Snappy block: literals, and a copy wherever the next
    four bytes were seen before within reach of a 16-bit offset."""
    out = bytearray(varint(len(data)))
    seen = {}
    literal_start = 0
    position = 0

    def flush(end):
        """Write the literal bytes from `literal_start` up to `end`."""
        start = literal_start
        while start < end:
            size = min(end - start, 65536)
            if size <= 60:
                out.append((size - 1) << 2)
            elif size <= 256:
                out.extend((60 << 2, size - 1))
            else:
                out.extend((61 << 2, (size - 1) & 0xFF, (size - 1) >> 8))
            out.extend(data[start:start + size])
            start += size

    while position + 4 <= len(data):
        key = data[position:position + 4]
        earlier = seen.get(key)
        seen[key] = position
        if earlier is None or position - earlier > 0xFFFF:
            position += 1
            continue
        length = 4
        while length < 64 and position + length < len(data) and data[earlier + length] == data[position + length]:
            length += 1
        flush(position)
        out.extend(((length - 1) << 2 | 2, (position - earlier) & 0xFF, (position - earlier) >> 8))
        position += length
        literal_start = position
    flush(len(data))
    return bytes(out)


def iwa(objects):
    """An .iwa file of `objects`, (identifier, type, payload) each: the
    archives back to back, cut into chunks of 64 KiB, each a Snappy block
    behind its 4-byte header."""
    stream = bytearray()
    for identifier, kind, payload in objects:
        info = message((1, identifier), (2, message((1, kind), (2, bytes((1, 0, 5))), (3, len(payload)))))
        stream += varint(len(info)) + info + payload
    out = bytearray()
    for start in range(0, len(stream), 65536):
        block = snappy(bytes(stream[start:start + 65536]))
        out += b"\x00" + len(block).to_bytes(3, "little") + block
    return bytes(out)


def archive(entries):
    """The bytes of a ZIP of `entries`, (path, data) each, with fixed times.
    Object files are stored, as Apple's apps store them; the rest deflated."""
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as output:
        for path, data in entries:
            info = zipfile.ZipInfo(path, ZIP_TIME)
            info.compress_type = zipfile.ZIP_STORED if path.endswith(".iwa") else zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            output.writestr(info, data)
    return buffer.getvalue()


PROPERTIES = b"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>fileFormatVersion</key><string>26.0.0</string></dict></plist>
"""


def document(files):
    """A single-file document: `files` maps an object file's name in `Index`
    to its objects."""
    entries = [(f"Index/{name}.iwa", iwa(objects)) for name, objects in files.items()]
    return archive(entries + [("Metadata/Properties.plist", PROPERTIES)])


# -------------------------------------------------------------------- text

def utf16_index(text, needle):
    """Where `needle` starts in `text`, in UTF-16 units."""
    return len(text[:text.index(needle)].encode("utf-16-le")) // 2


def attribute_table(entries):
    """A TSWP.ObjectAttributeTable of (index, identifier or None) entries."""
    return message(*[(1, message((1, index), (2, None if target is None else reference(target))))
                     for index, target in entries])


def storage(kind, text, styles=None, attachments=None, deletions=None):
    """A TSWP.StorageArchive: its kind, its text, and its attribute tables."""
    return message(
        (1, kind),
        (3, text),
        (5, attribute_table(styles) if styles else None),
        (9, attribute_table(attachments) if attachments else None),
        (22, attribute_table(deletions) if deletions else None),
    )


def paragraph_style(name, identifier=None, parent=None, outline=None):
    """A TSWP.ParagraphStyleArchive: its TSS.StyleArchive (1) and, when it has
    an outline level, its paragraph properties (12)."""
    base = message((1, name), (2, identifier), (3, None if parent is None else reference(parent)))
    return message((1, base), (12, None if outline is None else message((27, outline))))


def drawable(description=None):
    """A TSD.DrawableArchive, with a picture's description when it has one."""
    return message((8, description))


def shape(storage_id, old_field=False):
    """A TSWP.ShapeInfoArchive holding the text `storage_id`: in
    `owned_storage` (4), or in the field old files used (2)."""
    return message((1, message((1, drawable()))), (2 if old_field else 4, reference(storage_id)))


# ------------------------------------------------------------------ tables

def decimal128(value):
    """`value` (a Decimal) as the 16 bytes of an IEEE 754 decimal128."""
    sign, digits, exponent = Decimal(value).as_tuple()
    coefficient = int("".join(map(str, digits)))
    raw = coefficient | (exponent + 6176) << 113 | sign << 127
    return raw.to_bytes(16, "little")


def cell(kind, decimal=None, double=None, seconds=None, string=None, rich=None, number_format=None, currency_format=None):
    """A version 5 cell record: its 12-byte header and the fields its mask names."""
    mask = 0
    body = bytearray()
    for bit, value, pack in (
        (0x1, decimal, decimal128),
        (0x2, double, lambda v: struct.pack("<d", v)),
        (0x4, seconds, lambda v: struct.pack("<d", v)),
        (0x8, string, lambda v: struct.pack("<i", v)),
        (0x10, rich, lambda v: struct.pack("<i", v)),
        (0x2000, number_format, lambda v: struct.pack("<i", v)),
        (0x4000, currency_format, lambda v: struct.pack("<i", v)),
    ):
        if value is not None:
            mask |= bit
            body += pack(value)
    return bytes((5, kind, 0, 0, 0, 0, 0, 0)) + struct.pack("<I", mask) + bytes(body)


def old_cell(kind, string=None, double=None):
    """A version 4 cell record: the type at byte 1, the flags at byte 4, then
    a string's key (0x10) or a double (0x20)."""
    flags = (0x10 if string is not None else 0) | (0x20 if double is not None else 0)
    body = b""
    if string is not None:
        body += struct.pack("<I", string)
    if double is not None:
        body += struct.pack("<d", double)
    return bytes((4, kind, 0, 0)) + struct.pack("<I", flags) + bytes(4) + body


def row(index, cells, columns, old=False, wide=False):
    """A TST.TileRowInfo: `cells` maps a column to its record. The records go
    back to back in one buffer, with a 16-bit offset for each column."""
    buffer = bytearray()
    offsets = []
    for column in range(columns):
        record = cells.get(column)
        if record is None:
            offsets.append(0xFFFF)
            continue
        offsets.append(len(buffer) // (4 if wide else 1))
        buffer += record
    packed = struct.pack(f"<{columns}H", *offsets)
    empty = struct.pack(f"<{columns}H", *([0xFFFF] * columns))
    return message(
        (1, index), (2, len(cells)),
        (3, bytes(buffer) if old else b""), (4, packed if old else empty),
        (5, 4 if old else 5),
        (6, None if old else bytes(buffer)), (7, None if old else packed),
        (8, wide or None),
    )


def data_list(kind, entries, segments=()):
    """A TST.TableDataList of `kind` with (key, field, value) entries."""
    return message((1, kind), (2, len(entries) + 1),
                   *[(3, message((1, key), (2, 1), (field, value))) for key, field, value in entries],
                   *references(4, segments))


def header_bucket(hidden):
    """A TST.HeaderStorageBucket whose headers hide the indexes in `hidden`."""
    return message((1, 1), *[(2, message((1, index), (2, Fixed32(20.0)), (3, 1), (4, 0))) for index in hidden])


class Table:
    """One table's objects, numbered from `base`: the info (base), the model
    (base + 1), its lists and buckets (base + 2 to base + 7), and its tiles
    (from base + 10)."""

    def __init__(self, base, name, name_shown, columns, rows, tiles, strings, tile_size=None,
                 hidden_rows=(), hidden_columns=(), rich=(), formats=(), string_segment=()):
        self.base = base
        self.objects = []
        tile_references = []
        for position, (tile_number, row_infos) in enumerate(tiles):
            identifier = base + 10 + position
            tile_references.append((1, message((1, tile_number), (2, reference(identifier)))))
            self.objects.append((identifier, 6002, message(
                (1, columns - 1), (2, rows - 1), (3, 0), (4, len(row_infos)),
                *[(5, info) for info in row_infos], (6, 5), (7, True))))
        # A long list keeps the later strings in a segment of their own.
        segment = [base + 7] if string_segment else []
        if string_segment:
            self.objects.append((base + 7, 6011, message(
                (1, 1), (2, message((1, 0), (2, 0))),
                *[(3, message((1, key), (2, 1), (3, text))) for key, text in string_segment])))
        self.objects += [
            (base + 2, 6005, data_list(1, [(key, 3, text) for key, text in strings], segment)),
            (base + 3, 6005, data_list(8, [(key, 9, reference(payload)) for key, payload in rich])),
            (base + 4, 6005, data_list(2, [(key, 6, struct_) for key, struct_ in formats])),
            (base + 5, 6006, header_bucket(hidden_rows)),
            (base + 6, 6006, header_bucket(hidden_columns)),
        ]
        store = message(
            (1, message((1, 1), (2, reference(base + 5)))),
            (2, reference(base + 6)),
            (3, message(*tile_references, (2, tile_size))),
            (4, reference(base + 2)),
            (17, reference(base + 3)),
            (22, reference(base + 4)),
        )
        self.objects += [
            (base, 6000, message((1, drawable()), (2, reference(base + 1)))),
            (base + 1, 6001, message((1, f"table-{base}"), (4, store), (6, rows), (7, columns),
                                     (8, name), (22, name_shown))),
        ]


def text_table(base, name, name_shown, rows):
    """A table of text cells only: `rows` is a list of lists of strings."""
    strings, keys, row_infos = [], {}, []
    for index, texts in enumerate(rows):
        cells = {}
        for column, text in enumerate(texts):
            if text not in keys:
                keys[text] = len(keys) + 1
                strings.append((keys[text], text))
            cells[column] = cell(3, string=keys[text])
        row_infos.append(row(index, cells, len(rows[0])))
    return Table(base, name, name_shown, len(rows[0]), len(rows), [(0, row_infos)], strings)


# ------------------------------------------------------------------- Pages

def pages_document():
    """allotment-minutes.pages."""
    body = (
        "Minutes of the Plot Holders\n"
        "Spring meeting, village hall\n"
        "Present\n"
        "Nine plot holders came, and the hall kettle worked for once.\n"
        "Water and the standpipe\n"
        "The standpipe by plot 14 drips.￼ It was agreed to mend it before the dry months.\n"
        "Rota\n"
        "￼\n"
        "Any other business\n"
        "The shed key is still missing kept behind the notice board.\n"
        "\u0005"
        "Next meeting on the first Tuesday of June.\n"
        "Nothing more was raised."
    )
    at = lambda needle: utf16_index(body, needle)  # noqa: E731
    styles = [
        (at("Minutes"), 201), (at("Spring meeting"), 207), (at("Present"), 202), (at("Nine plot"), 204),
        (at("Water"), 203), (at("The standpipe"), 204), (at("Rota"), 205), (at("￼\n"), 204),
        (at("Any other"), 206), (at("The shed key"), 204), (at("\u0005"), None),
        (at("Next meeting"), 208),
        # No reference: the last paragraph carries on the style before it.
        (at("Nothing more"), None),
    ]
    attachments = [(at("￼ It was"), 501), (at("￼\n"), 502)]
    deletions = [(at("missing "), 601), (at("kept behind"), None)]
    rota = text_table(400, "Rota", False, [
        ["Week", "Watering", "Compost"],
        ["One", "Ingrid", "Tomasz"],
        ["Two", "Bashir", "Ingrid"],
    ])
    floating = message((1, message(
        (1, 0),
        (4, message((1, reference(310)))),
        (4, message((1, reference(320)))),
        # The table is anchored in the text too, and is read once.
        (4, message((1, reference(400)))),
    )))
    return document({
        "Document": [
            (1, 10000, message((3, reference(300)), (4, reference(100)))),
            (100, 2001, storage(0, body, styles, attachments, deletions)),
            (110, 2001, storage(2, "The plumber quoted for a new washer and an hour of work.")),
            (120, 2001, storage(1, "Plot Holders' Society")),
            (300, 10012, floating),
            (310, 2011, shape(311)),
            (311, 2001, storage(3, "Seed swap: bring labelled envelopes.")),
            (320, 3005, message((1, drawable("A hand-drawn map of the plots,\nnumbered one to thirty.")))),
            (501, 2008, message((2, reference(110)))),
            (502, 2003, message((1, reference(400)))),
            (601, 2060, message((1, 2))),
        ],
        "DocumentStylesheet": [
            # Names in another language: the reader goes by the identifiers.
            (201, 2022, paragraph_style("Titel", "text-0-paragraphstyle-Title")),
            (202, 2022, paragraph_style("Überschrift", "text-11-paragraphstyle-Heading 1", outline=0)),
            (203, 2022, paragraph_style("Überschrift 2", "text-12-paragraphstyle-Heading 2", outline=1)),
            (204, 2022, paragraph_style("Text", "text-20-paragraphstyle-Body 1", outline=0xFFFFFFFF)),
            # A variation of Heading 2 with no identifier of its own.
            (205, 2022, paragraph_style("", None, parent=203)),
            # A style of an old document: no built-in identifier, an outline level.
            (206, 2022, paragraph_style("Abschnitt", "paragraph-style-33", outline=2)),
            (207, 2022, paragraph_style("Untertitel", "text-6-paragraphstyle-Subtitle")),
            # A body style with an outline level: the identifier decides.
            (208, 2022, paragraph_style("Text 2", "text-21-paragraphstyle-Body 2", outline=0)),
        ],
        "Tables/DataList": rota.objects,
    })


# ----------------------------------------------------------------- Keynote

def placeholder(storage_id, kind):
    """A KN.PlaceholderArchive: its shape (1) and its kind (2)."""
    return message((1, shape(storage_id)), (2, kind))


def keynote_files():
    """The object files of tide-table-talk.key."""
    tuesday = text_table(2230, "Tuesday", True, [
        ["Time", "Height"],
        ["04:12", "0.8"],
        ["10:31", "4.6"],
    ])
    return {
        "Document": [
            (1, 1, message((2, reference(2)))),
            (2, 2, message((2, reference(3)), (3, message(*references(2, [11, 12, 13, 14]))))),
            (11, 4, message((2, reference(21)), (4, False))),
            (12, 4, message((2, reference(22)), (4, False))),
            (13, 4, message((2, reference(23)), (4, True))),
            (14, 4, message((2, reference(24)), (4, False))),
        ],
        "Slide-21": [
            # The body was placed before the title: the title is still read first.
            (21, 5, message((5, reference(211)), (6, reference(212)), *references(7, [212, 211, 213]),
                            (27, reference(219)))),
            (211, 7, placeholder(2110, 2)),
            (2110, 2001, storage(3, "Reading a Tide Table")),
            (212, 7, placeholder(2120, 3)),
            (2120, 2001, storage(3, "High water and low water\nSprings and neaps\nWhy the times drift")),
            (213, 7, placeholder(2130, 1)),
            (2130, 2001, storage(3, "￼", attachments=[(0, 2131)])),
            (2131, 2043, message((3, "1"))),
            (219, 15, message((1, reference(2190)))),
            (2190, 2001, storage(4, "Open with the harbour photograph.\nLeave time for questions.")),
        ],
        "Slide-22": [
            # The title and body placeholders were removed: not among the owned drawables.
            (22, 5, message((5, reference(221)), (6, reference(222)), *references(7, [2230, 224]),
                            (27, reference(229)))),
            (221, 7, placeholder(2210, 2)),
            (2210, 2001, storage(3, "A title nobody sees")),
            (222, 7, placeholder(2220, 3)),
            (2220, 2001, storage(3, "")),
            (224, 3008, message((1, drawable()), *references(2, [225, 226]))),
            (225, 2011, shape(2250)),
            (2250, 2001, storage(3, "Heights are in metres above chart datum.")),
            (226, 3005, message((1, drawable("A graph of one day's tide, two peaks and two troughs.")))),
            (229, 15, message((1, reference(2290)))),
            (2290, 2001, storage(4, "")),
        ] + tuesday.objects,
        "Slide-23": [
            (23, 5, message((5, reference(231)), *references(7, [231]))),
            (231, 7, placeholder(2310, 2)),
            (2310, 2001, storage(3, "Spare slide")),
        ],
        "Slide-24": [
            (24, 5, message((5, reference(241)), *references(7, [241, 242]))),
            (241, 7, placeholder(2410, 2)),
            (2410, 2001, storage(3, "Questions")),
            # A text box that names its text in the field old files used.
            (242, 2011, shape(2420, old_field=True)),
            (2420, 2001, storage(3, "Thank you for listening.")),
        ],
        "MasterSlide": [
            # A master slide is no slide of the show.
            (30, 6, message((5, reference(301)), *references(7, [301]))),
            (301, 7, placeholder(3010, 2)),
            (3010, 2001, storage(3, "Click to edit the title")),
        ],
    }


def keynote_package(files):
    """The talk as a zipped package: every entry under the package's name,
    and the objects in an Index.zip inside."""
    index = archive([(f"Index/{name}.iwa", iwa(objects)) for name, objects in files.items()])
    return archive([
        ("Tide Table Talk.key/Index.zip", index),
        ("Tide Table Talk.key/Metadata/Properties.plist", PROPERTIES),
    ])


# ----------------------------------------------------------------- Numbers

def seconds_since_2001(year, month, day, hour=0, minute=0):
    """A date and time as seconds since the start of 2001."""
    import datetime
    return (datetime.datetime(year, month, day, hour, minute) - datetime.datetime(2001, 1, 1)).total_seconds()


def numbers_document():
    """plant-sale.numbers."""
    # Sheet one: every kind of cell of the newer record, with wide offsets.
    strings = [(1, "Item"), (2, "Sold"), (3, "Share"), (4, "Takings"), (5, "Checked"), (6, "Code"),
               (7, "Tomato seedlings"), (8, "T1"), (9, "Runner beans"), (10, "R2")]
    segment = [(11, "Damaged stock"), (12, "Herb pots"), (13, "Total")]
    text = lambda key: cell(3, string=key)  # noqa: E731
    percent = lambda value: cell(2, decimal=Decimal(value), number_format=1)  # noqa: E731
    pounds = lambda value: cell(10, decimal=Decimal(value), currency_format=2)  # noqa: E731
    number = lambda value: cell(2, decimal=Decimal(value))  # noqa: E731
    checkbox = lambda ticked: cell(6, double=1.0 if ticked else 0.0)  # noqa: E731
    saturday_rows = [
        row(0, {0: text(1), 1: text(2), 2: text(3), 3: text(4), 4: text(5), 5: text(6)}, 6, wide=True),
        row(1, {0: text(7), 1: number("24"), 2: percent("0.4"), 3: pounds("36"), 4: checkbox(True), 5: text(8)}, 6, wide=True),
        row(2, {0: text(9), 1: number("15"), 2: percent("0.25"), 3: pounds("22.5"), 4: checkbox(False), 5: text(10)}, 6, wide=True),
        # Row 3 holds nothing, and row 4 is hidden.
        row(3, {}, 6, wide=True),
        row(4, {0: text(11), 1: number("3")}, 6, wide=True),
        row(5, {0: text(12), 2: percent("0.125"), 3: pounds("18.75"), 4: checkbox(True)}, 6, wide=True),
        # A formula's error, and an empty cell's record, read as nothing.
        row(6, {0: text(13), 1: number("39"), 3: pounds("77.25"), 4: cell(8), 5: cell(0)}, 6, wide=True),
    ]
    saturday = Table(
        500, "Saturday", True, 6, 7, [(0, saturday_rows)], strings,
        hidden_rows=[4], hidden_columns=[5], string_segment=segment,
        formats=[(1, message((1, 258), (2, 253))), (2, message((1, 257), (2, 2), (3, "GBP")))],
    )
    # Sheet two: dates, a duration, and a rich text.
    rota_rows = [
        row(0, {0: cell(3, string=1), 1: cell(3, string=2), 2: cell(3, string=3), 3: cell(3, string=4)}, 4),
        row(1, {0: cell(5, seconds=seconds_since_2001(2026, 5, 9)),
                1: cell(5, seconds=seconds_since_2001(2026, 5, 9, 8, 30)),
                2: cell(7, double=5400.0),
                3: cell(9, rich=1)}, 4),
    ]
    rota = Table(600, "Table 1", False, 4, 2, [(0, rota_rows)],
                 [(1, "Day"), (2, "Opens"), (3, "Shift"), (4, "Helper")], rich=[(1, 650)])
    # Old cell records, two rows to a tile, the tiles and rows out of order.
    tray_strings = [(1, "Tray"), (2, "Count"), (3, "A"), (4, "B"), (5, "C"), (6, "D")]
    old_text = lambda key: old_cell(3, string=key)  # noqa: E731
    trays = Table(700, "Trays", True, 2, 5, [
        (2, [row(0, {0: old_text(6), 1: old_cell(2, double=0.1 + 0.2)}, 2, old=True)]),
        (0, [row(1, {0: old_text(3), 1: old_cell(2, double=12.0)}, 2, old=True),
             row(0, {0: old_text(1), 1: old_text(2)}, 2, old=True)]),
        (1, [row(0, {0: old_text(4), 1: old_cell(2, double=7.5)}, 2, old=True),
             row(1, {0: old_text(5), 1: old_cell(8)}, 2, old=True)]),
    ], tray_strings, tile_size=2)
    scratch = text_table(800, "Workings", True, [["Not for reading"]])
    return document({
        "Document": [
            (1, 1, message(*references(1, [50, 60, 70]))),
            (50, 2, message((1, "Stall takings"), *references(2, [500, 590]))),
            (60, 2, message((1, "Rota and times"), *references(2, [600, 700]))),
            (70, 2, message((1, "Scratch"), *references(2, [800]), (25, True))),
            (590, 2011, shape(591)),
            (591, 2001, storage(3, "Float counted by Odile before opening.")),
            (650, 6218, message((1, reference(651)))),
            (651, 2001, storage(5, "Odile\nand Per")),
        ],
        "Tables/Tile": saturday.objects + rota.objects,
        "Tables/DataList": trays.objects + scratch.objects,
    })


def locked_document():
    """locked.numbers: a document with a password. Its object files are
    encrypted in a real one; here they are noise, which must never be read."""
    return archive([
        ("Index/Document.iwa", bytes(range(256)) * 2),
        (".iwpv2", bytes(104)),
        (".iwph", b"The year the society began"),
        ("Metadata/Properties.plist", PROPERTIES),
    ])


def main():
    """Write every sample into the output folder."""
    folder = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_FOLDER
    talk = keynote_files()
    samples = {
        "pages/allotment-minutes.pages": pages_document(),
        "keynote/tide-table-talk.key": document(talk),
        "keynote/tide-table-talk-package.key": keynote_package(talk),
        "numbers/plant-sale.numbers": numbers_document(),
        "numbers/locked.numbers": locked_document(),
    }
    for path, data in samples.items():
        target = os.path.join(folder, path)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as out:
            out.write(data)
        print(f"{path}: {len(data)} bytes")


if __name__ == "__main__":
    main()
