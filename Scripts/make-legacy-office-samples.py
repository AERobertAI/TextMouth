#!/usr/bin/env python3
"""Makes the legacy Excel and PowerPoint samples of TestData/format-samples
(FMT57): xls/harbour-log.xls, xls/excel95-ledger.xls, xls/protected-rota.xls,
and ppt/tide-talk.ppt.

Every word in them is made up here, so they are CC0-1.0. The files are
written record by record from Microsoft's published specifications
([MS-CFB], [MS-XLS], [MS-PPT], [MS-ODRAW], [MS-OFFCRYPTO]) with no library: a compound file
whose streams hold the records TextMouth's readers act on, and the few
around them that say what kind of file it is. They were not made by Excel or
PowerPoint and have not been opened in either; they are for TextMouth's own
tests of reading order, headings, dates, hidden things, and notes.

  harbour-log.xls      BIFF8: two visible sheets and a hidden one; a merged
                       heading; shared strings, one long enough to continue
                       over three records; NUMBER, RK, and MULRK cells; dates
                       by a built-in and a custom format; a percentage;
                       formulas with cached number, text, boolean, and error
                       results; a hidden row and a hidden column; a sheet
                       name outside Latin-1
  excel95-ledger.xls   BIFF5 in a Book stream: byte strings in Windows-1252,
                       LABEL cells, a custom number format, a text formula
  protected-rota.xls   BIFF8 encrypted as Excel encrypts a workbook whose
                       structure is protected: RC4 with the password Excel
                       itself supplies and never asks for, a key to each
                       1,024 bytes of a stream several blocks long
  tide-talk.ppt        four slides, the third hidden: titles in the slide
                       list, a title slide's subtitle, a title made last,
                       bullets at two levels, a
                       text box, a table, a described picture, a footer and a
                       slide number to leave out, notes on two slides, and a
                       second save whose copy of slide 2 replaces the first

Usage: python3 -I Scripts/make-legacy-office-samples.py [output-folder]
The default folder is TestData/format-samples. The bytes are the same at
every run.
"""
import hashlib
import os
import struct
import sys

REPOSITORY = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_FOLDER = os.path.join(REPOSITORY, "TestData/format-samples")


# ---------------------------------------------------------------------------
# The compound file ([MS-CFB], version 3: 512-byte sectors)
# ---------------------------------------------------------------------------

SECTOR = 512
MINI_SECTOR = 64
MINI_CUTOFF = 4096
END_OF_CHAIN = 0xFFFFFFFE
FREE = 0xFFFFFFFF
FAT_SECTOR = 0xFFFFFFFD


def padded(data, size):
    """`data` with zeros added up to a multiple of `size` bytes."""
    return data + b"\0" * (-len(data) % size)


def directory_entry(name, kind, right, child, start, size):
    """One 128-byte directory entry. `kind` is 5 for the root and 2 for a
    stream; `right` and `child` are entry numbers or FREE."""
    units = name.encode("utf-16-le")
    entry = units + b"\0" * (64 - len(units))
    entry += struct.pack("<HBB", len(units) + 2, kind, 1)   # name length with its null, type, black
    entry += struct.pack("<III", FREE, right, child)        # left, right, child
    entry += b"\0" * 36                                     # class id, state bits, two times
    entry += struct.pack("<IQ", start, size)
    return entry


def compound_file(streams):
    """A compound file whose root storage holds `streams`, a list of
    (name, bytes). Streams under 4,096 bytes go in the mini stream."""
    # The directory is a binary tree ordered by name length, then by the
    # upper-cased name; a list that leans right in that order is such a tree.
    streams = sorted(streams, key=lambda item: (len(item[0]), item[0].upper()))
    sectors = []      # every sector after the header
    fat = []          # the next sector of each

    def allocate(data):
        """Appends `data` as a chain of sectors; returns the first, or END_OF_CHAIN."""
        if not data:
            return END_OF_CHAIN
        data = padded(data, SECTOR)
        first = len(sectors)
        count = len(data) // SECTOR
        for index in range(count):
            sectors.append(data[index * SECTOR:(index + 1) * SECTOR])
            fat.append(END_OF_CHAIN if index + 1 == count else first + index + 1)
        return first

    # Small streams, cut into 64-byte mini sectors chained by the mini FAT.
    mini_stream = b""
    mini_fat = []
    starts = {}
    for name, data in streams:
        if 0 < len(data) < MINI_CUTOFF:
            first = len(mini_stream) // MINI_SECTOR
            count = -(-len(data) // MINI_SECTOR)
            starts[name] = first
            mini_fat += [first + index + 1 for index in range(count - 1)] + [END_OF_CHAIN]
            mini_stream += padded(data, MINI_SECTOR)
    mini_start = allocate(mini_stream)
    for name, data in streams:
        if len(data) >= MINI_CUTOFF:
            starts[name] = allocate(data)
        elif not data:
            starts[name] = END_OF_CHAIN
    mini_fat_bytes = b"".join(struct.pack("<I", value) for value in mini_fat)
    mini_fat_bytes += struct.pack("<I", FREE) * (-len(mini_fat) % (SECTOR // 4))
    mini_fat_start = allocate(mini_fat_bytes)

    directory = directory_entry("Root Entry", 5, FREE, 1 if streams else FREE, mini_start, len(mini_stream))
    for index, (name, data) in enumerate(streams):
        right = index + 2 if index + 1 < len(streams) else FREE
        directory += directory_entry(name, 2, right, FREE, starts[name], len(data))
    while len(directory) % SECTOR:
        directory += directory_entry("", 0, FREE, FREE, 0, 0)
    directory_start = allocate(directory)

    # The FAT's own sectors, counted until they cover themselves.
    per_sector = SECTOR // 4
    fat_count = 0
    while (len(sectors) + fat_count + per_sector - 1) // per_sector != fat_count:
        fat_count = (len(sectors) + fat_count + per_sector - 1) // per_sector
    assert fat_count <= 109, "a sample this large would need DIFAT sectors"
    fat_sectors = list(range(len(sectors), len(sectors) + fat_count))
    fat += [FAT_SECTOR] * fat_count
    fat += [FREE] * (fat_count * per_sector - len(fat))
    fat_bytes = b"".join(struct.pack("<I", value) for value in fat)

    header = b"\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1" + b"\0" * 16
    header += struct.pack("<HHHHH", 0x003E, 3, 0xFFFE, 9, 6) + b"\0" * 6
    header += struct.pack("<IIIII", 0, fat_count, directory_start, 0, MINI_CUTOFF)
    header += struct.pack("<II", mini_fat_start if mini_fat else END_OF_CHAIN, len(mini_fat_bytes) // SECTOR)
    header += struct.pack("<II", END_OF_CHAIN, 0)
    header += b"".join(struct.pack("<I", value) for value in fat_sectors + [FREE] * (109 - fat_count))
    assert len(header) == SECTOR
    return header + b"".join(sectors) + fat_bytes


# ---------------------------------------------------------------------------
# Legacy Excel ([MS-XLS])
# ---------------------------------------------------------------------------

def biff(kind, data=b""):
    """One BIFF record: its number, its data's length, its data."""
    assert len(data) <= 8224, "a record's data is 8,224 bytes at most"
    return struct.pack("<HH", kind, len(data)) + data


def unicode_string(text, length_width):
    """A BIFF8 string: its length, an option byte, and its characters, one
    byte each when they all fit, else two."""
    wide = any(ord(character) > 0xFF for character in text)
    units = text.encode("utf-16-le")
    count = len(units) // 2
    body = units if wide else bytes(units[::2])
    return struct.pack("<H" if length_width == 2 else "<B", count) + bytes([1 if wide else 0]) + body


def shared_strings(strings):
    """The SST record and its CONTINUE records. A string's header is never
    broken; its characters are broken between two of them, and the rest
    begins the next record with an option byte of its own."""
    records = b""
    current = struct.pack("<II", len(strings), len(strings))
    kind = 0x00FC
    for text in strings:
        wide = any(ord(character) > 0xFF for character in text)
        units = [text.encode("utf-16-le")[index:index + 2] for index in range(0, len(text.encode("utf-16-le")), 2)]
        header = struct.pack("<HB", len(units), 1 if wide else 0)
        if len(current) + len(header) > 8224:
            records += biff(kind, current)
            current, kind = b"", 0x003C
        current += header
        width = 2 if wide else 1
        while units:
            room = (8224 - len(current)) // width
            if room == 0:
                records += biff(kind, current)
                current, kind = bytes([1 if wide else 0]), 0x003C
                continue
            for unit in units[:room]:
                current += unit if wide else unit[:1]
            units = units[room:]
    return records + biff(kind, current)


def cell_start(row, column, cell_format=0):
    """The six bytes every cell record begins with."""
    return struct.pack("<HHH", row, column, cell_format)


def rk_integer(value, hundredths=False):
    """An RK number: a 30-bit integer, divided by 100 when `hundredths`."""
    return struct.pack("<I", ((value << 2) & 0xFFFFFFFF) | 0x02 | (0x01 if hundredths else 0))


def formula(row, column, result, cell_format=0):
    """A FORMULA record with the 8 bytes of its cached result and the one
    token of a formula that is the number 1 (the readers take the result)."""
    tokens = b"\x1E\x01\x00"
    return biff(0x0006, cell_start(row, column, cell_format) + result + struct.pack("<HIH", 0, 0, len(tokens)) + tokens)


def special_result(kind, value=0):
    """A formula's result that is not a number: 0 text (in the STRING record
    that follows), 1 a boolean, 2 an error."""
    return bytes([kind, 0, value, 0, 0, 0, 0xFF, 0xFF])


def biff8_globals_start(uses_1904=False, file_pass=b""):
    """The records that begin a BIFF8 workbook's globals, up to the fonts;
    `file_pass` is the FILEPASS record of an encrypted workbook, which
    follows the BOF record."""
    records = biff(0x0809, struct.pack("<HHHHII", 0x0600, 0x0005, 0x0DBB, 0x07CC, 0x41, 0x06)) + file_pass
    records += biff(0x0042, struct.pack("<H", 1200))                                   # CODEPAGE: Unicode
    records += biff(0x003D, struct.pack("<hhhhHHHHH", 0, 0, 16000, 9000, 0x38, 0, 0, 1, 600))  # WINDOW1
    records += biff(0x0022, struct.pack("<H", 1 if uses_1904 else 0))                  # DATEMODE
    for _ in range(5):                                                                 # FONT: Arial 10
        records += biff(0x0031, struct.pack("<HHHHHBBBB", 200, 0, 0x7FFF, 400, 0, 0, 0, 0, 0) + unicode_string("Arial", 1))
    return records


def extended_format(number_format, is_style=False):
    """One BIFF8 XF record: the font, the number format, then the rest."""
    flags = 0xFFF5 if is_style else 0x0001
    return biff(0x00E0, struct.pack("<HHHBBBBIIH", 0, number_format, flags, 0x20, 0, 0, 0, 0, 0, 0x20C0))


def worksheet(cells, hidden_rows=(), hidden_columns=(), merges=(), rows=1, columns=1):
    """A BIFF8 worksheet's records around its cell records `cells`."""
    records = biff(0x0809, struct.pack("<HHHHII", 0x0600, 0x0010, 0x0DBB, 0x07CC, 0x41, 0x06))
    for first, last in hidden_columns:                                   # COLINFO, hidden
        records += biff(0x007D, struct.pack("<HHHHHH", first, last, 0, 15, 0x0001, 0))
    records += biff(0x0200, struct.pack("<IIHHH", 0, rows, 0, columns, 0))  # DIMENSIONS
    for row in hidden_rows:                                              # ROW, its height zero
        records += biff(0x0208, struct.pack("<HHHHHHHH", row, 0, columns, 0xFF, 0, 0, 0x0120, 0x000F))
    records += cells
    records += biff(0x023E, struct.pack("<HHHIHHI", 0x06B6, 0, 0, 0x40, 0, 0, 0))  # WINDOW2
    if merges:
        data = struct.pack("<H", len(merges))
        for first_row, last_row, first_column, last_column in merges:
            data += struct.pack("<HHHH", first_row, last_row, first_column, last_column)
        records += biff(0x00E5, data)
    return records + biff(0x000A)


def workbook_stream(globals_before_sheets, sheets, globals_after_sheets):
    """A Workbook stream: the globals, with a BOUNDSHEET record for each of
    `sheets` (name bytes, state, records) pointing at the sheet's records."""
    entries = [biff(0x0085, struct.pack("<IBB", 0, state, 0) + name) for name, state, _ in sheets]
    globals_length = len(globals_before_sheets) + sum(len(entry) for entry in entries) + len(globals_after_sheets)
    stream = globals_before_sheets
    offset = globals_length
    for (name, state, records) in sheets:
        stream += biff(0x0085, struct.pack("<IBB", offset, state, 0) + name)
        offset += len(records)
    stream += globals_after_sheets
    for _, _, records in sheets:
        stream += records
    return stream


LONG_NOTE = " ".join(
    "Berth %d was sounded at low water and found clear of weed and silt." % number for number in range(1, 301)
)


def harbour_log():
    """xls/harbour-log.xls: the BIFF8 sample."""
    strings = []

    def text(row, column, words):
        """A LABELSST cell; the words join the shared strings."""
        if words not in strings:
            strings.append(words)
        return biff(0x00FD, cell_start(row, column) + struct.pack("<I", strings.index(words)))

    # Cell formats 15 to 20, after the 15 style formats every workbook has:
    # General, the built-in short date, a custom date, a percentage, two decimals, a time.
    general, short_date, long_date, percent, decimals, clock = 15, 16, 17, 18, 19, 20

    log = text(0, 0, "Harbour log, autumn soundings")
    for column, heading in enumerate(["Berth", "Depth in metres", "Sounded on", "Checked", "Share of quay", "Keeper's code", "Remarks"]):
        log += text(1, column, heading)
    log += text(2, 0, "Alder Quay") + biff(0x0203, cell_start(2, 1, decimals) + struct.pack("<d", 4.25))
    log += biff(0x0203, cell_start(2, 2, short_date) + struct.pack("<d", 45123.0))          # July 16, 2023
    log += biff(0x0205, cell_start(2, 3) + bytes([1, 0]))                                     # TRUE
    log += biff(0x0203, cell_start(2, 4, percent) + struct.pack("<d", 0.255))
    log += text(2, 5, "K-17") + text(2, 6, "Weed on the lower steps")
    log += text(3, 0, "Mole Stairs") + biff(0x027E, cell_start(3, 1, decimals) + rk_integer(310, hundredths=True))
    log += biff(0x0203, cell_start(3, 2, long_date) + struct.pack("<d", 45200.0))             # October 1, 2023
    log += biff(0x0205, cell_start(3, 3) + bytes([0, 0]))                                     # FALSE
    log += biff(0x0203, cell_start(3, 4, percent) + struct.pack("<d", 0.5))
    log += text(3, 5, "K-02")
    # A hidden row: its words must not be read.
    log += text(4, 0, "Scratch row") + biff(0x0203, cell_start(4, 1, decimals) + struct.pack("<d", 99.0))
    log += text(5, 0, "Old Slip")
    log += biff(0x00BD, struct.pack("<HH", 5, 1) + struct.pack("<H", decimals) + rk_integer(6)
                + struct.pack("<H", short_date) + rk_integer(45291) + struct.pack("<H", 2))  # MULRK: 6, then December 31, 2023
    log += biff(0x0205, cell_start(5, 3) + bytes([0x07, 1]))                                  # #DIV/0!
    log += text(5, 5, "K-31") + text(5, 6, LONG_NOTE)
    log += text(6, 0, "Total") + formula(6, 1, struct.pack("<d", 13.35), decimals)
    log += formula(6, 3, special_result(1, 1))                                                # a formula that is TRUE
    log += formula(6, 4, special_result(2, 0x2A))                                             # a formula that is #N/A
    log += formula(6, 6, special_result(0)) + biff(0x0207, unicode_string("Deepest: Old Slip", 2))
    log += biff(0x0203, cell_start(7, 0, clock) + struct.pack("<d", 0.5625)) + text(7, 1, "next sounding")  # 1:30 PM
    log_sheet = worksheet(log, hidden_rows=[4], hidden_columns=[(5, 5)], merges=[(0, 0, 0, 6)], rows=8, columns=7)

    tides = text(0, 0, "Port") + text(0, 1, "High water") + text(0, 2, "潮位")
    tides += text(1, 0, "Später Hafen") + biff(0x0203, cell_start(1, 1, general) + struct.pack("<d", 1234567.891))
    tides += biff(0x027E, cell_start(1, 2, general) + rk_integer(-7))
    tides_sheet = worksheet(tides, rows=2, columns=3)

    scratch_sheet = worksheet(text(0, 0, "A hidden sheet's words") + text(1, 0, "must not be read"), rows=2, columns=1)

    before = biff8_globals_start()
    before += biff(0x041E, struct.pack("<H", 164) + unicode_string("dddd, mmmm d, yyyy", 2))  # FORMAT 164
    for _ in range(15):
        before += extended_format(0, is_style=True)
    for number_format in (0, 14, 164, 10, 2, 18):
        before += extended_format(number_format)
    before += biff(0x0293, struct.pack("<HBB", 0x8000, 0, 0xFF))                             # STYLE: Normal
    after = shared_strings(strings) + biff(0x000A)
    stream = workbook_stream(before, [
        (unicode_string("Harbour log", 1), 0, log_sheet),
        (unicode_string("Scratch", 1), 1, scratch_sheet),
        (unicode_string("Tides 潮", 1), 0, tides_sheet),
    ], after)
    return compound_file([("Workbook", stream), ("\x05SummaryInformation", summary_information("Harbour log", "Ilse Varga"))])


def excel95_ledger():
    """xls/excel95-ledger.xls: the BIFF5 sample, its strings in Windows-1252."""
    def byte_string(words, length_width):
        data = words.encode("cp1252")
        return struct.pack("<H" if length_width == 2 else "<B", len(data)) + data

    def label(row, column, words):
        return biff(0x0204, cell_start(row, column) + byte_string(words, 2))

    beginning = lambda kind: biff(0x0809, struct.pack("<HHHH", 0x0500, kind, 0x096C, 0x07C9))
    cells = label(0, 0, "Café ledger") + label(1, 0, "Item") + label(1, 1, "Price") + label(1, 2, "Paid")
    cells += label(2, 0, "Crème brûlée") + biff(0x0203, cell_start(2, 1, 1) + struct.pack("<d", 6.5))
    cells += biff(0x0205, cell_start(2, 2) + bytes([1, 0]))
    cells += label(3, 0, "Smörgås") + biff(0x027E, cell_start(3, 1, 1) + rk_integer(1250, hundredths=True))
    cells += formula(3, 2, special_result(0)) + biff(0x0207, byte_string("owed — £12.50", 2))
    sheet = beginning(0x0010) + biff(0x0200, struct.pack("<HHHHH", 0, 4, 0, 3, 0)) + cells + biff(0x000A)

    before = beginning(0x0005) + biff(0x0042, struct.pack("<H", 1252)) + biff(0x0022, struct.pack("<H", 0))
    before += biff(0x041E, struct.pack("<H", 164) + byte_string('"£"#,##0.00', 1))
    for number_format in (0, 164):                                                           # XF, 16 bytes in BIFF5
        before += biff(0x00E0, struct.pack("<HHHHII", 0, number_format, 0x0001, 0x20, 0, 0))
    stream = workbook_stream(before, [(byte_string("Ledger", 1), 0, sheet)], biff(0x000A))
    return compound_file([("Book", stream)])


# ---------------------------------------------------------------------------
# A workbook encrypted with Excel's own password ([MS-OFFCRYPTO] 2.3.6, [MS-XLS] 2.2.10)
# ---------------------------------------------------------------------------

DEFAULT_PASSWORD = "VelvetSweatshop"
BLOCK = 1024
# The records whose data stays plain: BOF, FILEPASS, INTERFACEHDR, RRDHEAD, USREXCL, FILELOCK, RRDINFO.
PLAIN_RECORDS = {0x0809, 0x002F, 0x00E1, 0x0138, 0x0194, 0x0195, 0x0196}


def rc4(key, data):
    """`data` encrypted, or decrypted, by RC4 under `key`."""
    state = list(range(256))
    second = 0
    for first in range(256):
        second = (second + state[first] + key[first % len(key)]) & 0xFF
        state[first], state[second] = state[second], state[first]
    first = second = 0
    result = bytearray()
    for byte in data:
        first = (first + 1) & 0xFF
        second = (second + state[first]) & 0xFF
        state[first], state[second] = state[second], state[first]
        result.append(byte ^ state[(state[first] + state[second]) & 0xFF])
    return bytes(result)


def rc4_base_key(password, salt):
    """The five bytes every block's key is made from."""
    password_hash = hashlib.md5(password.encode("utf-16-le")).digest()
    return hashlib.md5((password_hash[:5] + salt) * 16).digest()[:5]


def rc4_block_key(base_key, block):
    """The key of block number `block` of the stream."""
    return hashlib.md5(base_key + struct.pack("<I", block)).digest()


def rc4_file_pass(password, salt, verifier):
    """The FILEPASS record: RC4, version 1.1, the salt, then the verifier
    and its MD5 hash, encrypted one after the other with block 0's key."""
    encrypted = rc4(rc4_block_key(rc4_base_key(password, salt), 0), verifier + hashlib.md5(verifier).digest())
    return biff(0x002F, struct.pack("<HHH", 1, 1, 1) + salt + encrypted)


def rc4_encrypted(stream, password, salt):
    """`stream` with its records' data encrypted. Headers stay plain, and so
    do the data of a few records and the first four bytes of a BOUNDSHEET
    record, but a byte's place in the stream says which byte of its block's
    key stream it meets, whatever is left plain before it."""
    base_key = rc4_base_key(password, salt)
    key_streams = {}
    result = bytearray(stream)
    position = 0
    while position + 4 <= len(stream):
        kind, length = struct.unpack_from("<HH", stream, position)
        first = position + 4 + (4 if kind == 0x0085 else 0)
        if kind not in PLAIN_RECORDS:
            for index in range(first, position + 4 + length):
                block = index // BLOCK
                if block not in key_streams:
                    key_streams[block] = rc4(rc4_block_key(base_key, block), bytes(BLOCK))
                result[index] ^= key_streams[block][index % BLOCK]
        position += 4 + length
    return bytes(result)


def protected_rota():
    """xls/protected-rota.xls: the BIFF8 sample encrypted with Excel's own password."""
    strings = []

    def text(row, column, words):
        """A LABELSST cell; the words join the shared strings."""
        if words not in strings:
            strings.append(words)
        return biff(0x00FD, cell_start(row, column) + struct.pack("<I", strings.index(words)))

    cells = text(0, 0, "Watch") + text(0, 1, "Keeper") + text(0, 2, "Hours")
    keepers = ["Ilse Varga", "Tomasz Wrona", "Odile Ferrand", "Später — 潮"]
    for row in range(1, 41):
        cells += text(row, 0, "Watch %d at the harbour mouth light" % row) + text(row, 1, keepers[row % 4])
        cells += biff(0x027E, cell_start(row, 2, 15) + rk_integer(row * 25, hundredths=True))
    cells += text(41, 0, "Hours in all") + formula(41, 2, struct.pack("<d", 205.0), 15)
    sheet = worksheet(cells, rows=42, columns=3)

    salt = bytes(range(0x21, 0x31))
    before = biff8_globals_start(file_pass=rc4_file_pass(DEFAULT_PASSWORD, salt, bytes(range(0x50, 0x60))))
    for _ in range(15):
        before += extended_format(0, is_style=True)
    before += extended_format(0)
    before += biff(0x0293, struct.pack("<HBB", 0x8000, 0, 0xFF))
    stream = workbook_stream(before, [(unicode_string("Rota", 1), 0, sheet)], shared_strings(strings) + biff(0x000A))
    return compound_file([("Workbook", rc4_encrypted(stream, DEFAULT_PASSWORD, salt))])


# ---------------------------------------------------------------------------
# The summary information ([MS-OLEPS]): a title and an author
# ---------------------------------------------------------------------------

def summary_information(title, author):
    """A SummaryInformation stream with a code page, a title, and an author."""
    def string_property(words):
        data = words.encode("cp1252") + b"\0"
        return struct.pack("<II", 30, len(data)) + padded(data, 4)      # VT_LPSTR

    properties = [(1, struct.pack("<IHH", 2, 1252, 0)), (2, string_property(title)), (4, string_property(author))]
    offset = 8 + 8 * len(properties)
    table, values = b"", b""
    for identifier, value in properties:
        table += struct.pack("<II", identifier, offset + len(values))
        values += value
    section = struct.pack("<II", offset + len(values), len(properties)) + table + values
    format_id = bytes.fromhex("E0859FF2F94F6810AB9108002B27B3D9")
    return struct.pack("<HHI", 0xFFFE, 0, 0x00020105) + b"\0" * 16 + struct.pack("<I", 1) + format_id + struct.pack("<I", 48) + section


# ---------------------------------------------------------------------------
# Legacy PowerPoint ([MS-PPT], with the drawing records of [MS-ODRAW])
# ---------------------------------------------------------------------------

TITLE, BODY, NOTES, OTHER, CENTER_BODY, CENTER_TITLE = 0, 1, 2, 4, 5, 6


def ppt(kind, data=b"", version=0, instance=0):
    """One record: version and instance, number, data length, data."""
    return struct.pack("<HHI", version | instance << 4, kind, len(data)) + data


def container(kind, children, instance=0):
    """A record that holds records."""
    return ppt(kind, children, version=0xF, instance=instance)


def text_records(kind, words, levels=None, field_at=None):
    """A text: its header, its characters (one byte each when they fit, else
    UTF-16), paragraph levels when given as (characters, level, bullet), and
    a slide-number field at a character when given."""
    records = ppt(0x0F9F, struct.pack("<I", kind))
    if all(ord(character) < 0x100 for character in words):
        records += ppt(0x0FA8, words.encode("latin-1"))
    else:
        records += ppt(0x0FA0, words.encode("utf-16-le"))
    if levels:
        runs = b""
        for count, level, bullet in levels:
            # The mask's bit 0 announces the bullet flags, whose bit 0 is the bullet.
            runs += struct.pack("<IHIH", count, level, 0x00000001, 1 if bullet else 0)
        runs += struct.pack("<II", len(words) + 1, 0)       # one character run, no properties
        records += ppt(0x0FA1, runs)
    if field_at is not None:
        records += ppt(0x0FD8, struct.pack("<I", field_at))
    return records


def shape_record(kind=1):
    """The record every shape begins with."""
    return ppt(0xF00A, struct.pack("<II", 1024, 0x0A00), version=2, instance=kind)


def placeholder(kind):
    """A placeholder's client data: what the placeholder is for."""
    return container(0xF011, ppt(0x0BC3, struct.pack("<IBBH", 0, kind, 0, 0)))


def list_text_shape(index, placeholder_kind):
    """A placeholder whose text is the slide list's text number `index`."""
    return container(0xF004, shape_record() + placeholder(placeholder_kind) + container(0xF00D, ppt(0x0F9E, struct.pack("<I", index))))


def text_shape(kind, words, placeholder_kind=None, anchor=None, **options):
    """A shape with its own text, and a place in its group when given."""
    records = shape_record(202)
    if anchor:
        records += ppt(0xF00F, struct.pack("<iiii", anchor[0], anchor[1], anchor[0] + 100, anchor[1] + 50))
    if placeholder_kind is not None:
        records += placeholder(placeholder_kind)
    return container(0xF004, records + container(0xF00D, text_records(kind, words, **options)))


def picture_shape(description):
    """A picture with a description: the picture's property, then the
    description's, whose UTF-16 words follow the table."""
    words = description.encode("utf-16-le") + b"\0\0"
    table = struct.pack("<HI", 0x4104, 1) + struct.pack("<HI", 0x8381, len(words))
    return container(0xF004, shape_record(75) + ppt(0xF00B, table + words, version=3, instance=2))


def group_shape(children, is_table=False):
    """A group; a table is a group whose own shape says so."""
    own = ppt(0xF009, b"\0" * 16, version=1) + shape_record(0)
    if is_table:
        own += ppt(0xF122, struct.pack("<HI", 0x039F, 0x00010001), version=3, instance=1)
    return container(0xF003, container(0xF004, own) + children)


def drawing(shapes):
    """A slide's drawing: one group that holds its shapes, back to front."""
    return container(0x040C, container(0xF002, ppt(0xF008, struct.pack("<II", 1, 1024), instance=1) + group_shape(shapes)))


def slide_record(shapes, notes_identifier=0, hidden=False):
    """A slide: its atom (the notes page it names), whether it is hidden, its drawing."""
    children = ppt(0x03EF, b"\0" * 12 + struct.pack("<IIHH", 0x80000000, notes_identifier, 0, 0), version=2)
    if hidden:
        children += ppt(0x03F9, struct.pack("<iIBBHBBH", 0, 0, 0, 0, 0x0004, 0, 0, 0))
    return container(0x03EE, children + drawing(shapes))


def persist_directory(entries):
    """A directory of (persist identifier, offset) pairs, one entry each."""
    return ppt(0x1772, b"".join(struct.pack("<II", identifier | 1 << 20, offset) for identifier, offset in entries))


def user_edit(directory_offset, previous_edit_offset):
    """An edit: the edit before it, its directory, and the document's identifier."""
    return ppt(0x0FF5, struct.pack("<IHBBIIIIHH", 0x100, 0, 0, 3, previous_edit_offset, directory_offset, 1, 100, 0, 0))


def tide_talk():
    """ppt/tide-talk.ppt: the PowerPoint sample."""
    # Each slide: its list texts, its shapes, and its notes, if any.
    table = group_shape(
        text_shape(OTHER, "4.2", anchor=(200, 60)) + text_shape(OTHER, "Port", anchor=(0, 0))
        + text_shape(OTHER, "High water in metres", anchor=(200, 0)) + text_shape(OTHER, "Alder Quay", anchor=(0, 60))
        + text_shape(OTHER, "Mole Stairs", anchor=(0, 120)) + text_shape(OTHER, "3.1", anchor=(200, 120)),
        is_table=True,
    )
    slides = [
        {
            "texts": text_records(CENTER_TITLE, "Reading the tide table") + text_records(CENTER_BODY, "A talk for the harbour board\rIlse Varga"),
            "shapes": list_text_shape(0, 0x0F) + list_text_shape(1, 0x10),
            "notes": "Welcome everyone.\rSay who paid for the soundings.",
        },
        {
            # The title was made last, so it is the last shape; the footer and the number repeat on every slide.
            "texts": text_records(BODY, "Two tides a day\rHigh water\rLow water\rSlack water between them",
                                  levels=[(16, 0, True), (11, 1, True), (10, 1, True), (25, 0, True)])
            + text_records(TITLE, "What the table says"),
            "shapes": text_shape(OTHER, "Harbour board, autumn meeting", placeholder_kind=0x09)
            + text_shape(OTHER, "*", placeholder_kind=0x08, field_at=0)
            + list_text_shape(0, 0x0E) + text_shape(OTHER, "Times are local,\x0bnot Greenwich.")
            + picture_shape("A harbour wall at low tide, with weed on the steps.") + list_text_shape(1, 0x0D),
            "notes": None,
        },
        {
            "texts": text_records(TITLE, "A slide the show skips") + text_records(BODY, "Nobody hears this."),
            "shapes": list_text_shape(0, 0x0D) + list_text_shape(1, 0x0E),
            "notes": None,
            "hidden": True,
        },
        {
            "texts": text_records(TITLE, "Heights this week — 潮位"),
            "shapes": list_text_shape(0, 0x0D) + table + text_shape(OTHER, "Später: the spring tides."),
            "notes": "Read the table row by row.",
        },
    ]

    stream = b""
    # The first save: an older copy of slide 2, which the second save replaces.
    stale_offset = len(stream)
    stream += slide_record(text_shape(OTHER, "An older draft of slide two."))
    older_directory = len(stream)
    stream += persist_directory([(3, stale_offset)])
    older_edit = len(stream)
    stream += user_edit(older_directory, 0)

    # The second save: every slide, the notes pages, and the document.
    entries = []
    slide_list, notes_list = b"", b""
    for position, slide in enumerate(slides):
        slide_identifier, notes_persist, notes_identifier = 2 + position, 20 + position, 0x300 + position
        entries.append((slide_identifier, len(stream)))
        stream += slide_record(slide["shapes"], notes_identifier if slide["notes"] else 0, slide.get("hidden", False))
        slide_list += ppt(0x03F3, struct.pack("<IIIII", slide_identifier, 0, 2, 0x100 + position, 0)) + slide["texts"]
        if slide["notes"]:
            entries.append((notes_persist, len(stream)))
            # The notes page: its number placeholder, then the notes themselves.
            stream += container(0x03F0, drawing(text_shape(OTHER, "*", placeholder_kind=0x08, field_at=0) + text_shape(NOTES, slide["notes"], placeholder_kind=0x0C)))
            notes_list += ppt(0x03F3, struct.pack("<IIIII", notes_persist, 0, 0, notes_identifier, 0))
    entries.append((1, len(stream)))
    document_atom = ppt(0x03E9, struct.pack("<iiiiiiIIHHBBBB", 5760, 4320, 4320, 5760, 5, 10, 0, 0, 1, 0, 0, 0, 0, 1), version=1)
    stream += container(0x03E8, document_atom + container(0x0FF0, slide_list, instance=0) + container(0x0FF0, notes_list, instance=2))
    directory = len(stream)
    stream += persist_directory(entries)
    edit = len(stream)
    stream += user_edit(directory, older_edit)

    # The Current User stream names the newest edit.
    current_user = ppt(0x0FF6, struct.pack("<IIIHHBBH", 0x14, 0xE391C05F, edit, 0, 0x03F4, 3, 0, 0) + struct.pack("<I", 8))
    return compound_file([
        ("PowerPoint Document", stream), ("Current User", current_user),
        ("\x05SummaryInformation", summary_information("Reading the tide table", "Ilse Varga")),
    ])


# ---------------------------------------------------------------------------

def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_FOLDER
    for path, data in (
        ("xls/harbour-log.xls", harbour_log()),
        ("xls/excel95-ledger.xls", excel95_ledger()),
        ("xls/protected-rota.xls", protected_rota()),
        ("ppt/tide-talk.ppt", tide_talk()),
    ):
        target = os.path.join(folder, path)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as handle:
            handle.write(data)
        print("%s: %d bytes" % (path, len(data)))


if __name__ == "__main__":
    main()
