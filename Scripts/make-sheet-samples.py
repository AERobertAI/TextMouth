#!/usr/bin/env python3
"""Makes the spreadsheet samples of TestData/format-samples (FMT35, FMT36, FMT15).

Every word and number is written here, so the samples are CC0-1.0. Each file
is built from the XML below with Python's own zipfile and a fixed timestamp,
so its bytes are the same at every run; none was opened in a spreadsheet
program.

  xlsx/ledger.xlsx      a workbook with what the reader has to meet: sheets in
                        an order their file names do not give, a hidden sheet,
                        an empty sheet, shared strings with rich text and a
                        phonetic guide, an inline string, booleans, an error,
                        formulas with cached values, dates and times through
                        built-in and custom number formats, a currency, a
                        percentage, a zero-padded code, a merged range whose
                        covered cell repeats its words, a hidden row, a hidden
                        column, and a title and author
  xlsx/dates1904.xlsx   a workbook that counts its dates from 1904
  xlsm/ledger.xlsm      the same workbook as a macro-enabled one, with a part
                        named xl/vbaProject.bin that no reader may open
  xltx/ledger.xltx      the same workbook as a template
  ods/ledger.ods        an OpenDocument spreadsheet with a hidden table, a
                        date, a percentage, a currency, a time, a boolean, a
                        merged range, a hidden row and column, a comment, and
                        a blank run that claims a million rows
  fods/ledger.fods      the same spreadsheet as one flat XML file
  csv/semicolons.csv    semicolons, a byte-order mark, decimal commas, CRLF
  csv/pipes.csv         pipes, and Excel's "sep=|" first line
  csv/latin1.csv        Windows-1252 bytes with accents and no mark

Usage: python3 -I Scripts/make-sheet-samples.py [output-folder]
The default folder is TestData/format-samples. The script prints one line for
samples.tsv for each file it writes.
"""
import hashlib
import os
import sys
import zipfile

REPOSITORY = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_FOLDER = os.path.join(REPOSITORY, "TestData/format-samples")
SOURCE = "made on this Mac: python3 -I Scripts/make-sheet-samples.py"

# A fixed timestamp, so each archive's bytes are the same at every run.
ZIP_TIME = (2026, 11, 28, 0, 0, 0)

XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
RELS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PACKAGE_RELS = "http://schemas.openxmlformats.org/package/2006/relationships"


def write_zip(path, entries, stored_first=None):
    """Writes the archive at path from (name, text or bytes) pairs, in order.

    The entry named stored_first is stored uncompressed, as an OpenDocument
    package's mimetype must be; the rest are deflated.
    """
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with zipfile.ZipFile(path, "w") as archive:
        for name, content in entries:
            data = content.encode("utf-8") if isinstance(content, str) else content
            info = zipfile.ZipInfo(name, ZIP_TIME)
            info.compress_type = zipfile.ZIP_STORED if name == stored_first else zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            archive.writestr(info, data)


def write_bytes(path, data):
    """Writes data to the file at path, making its folder."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data)


# ---------------------------------------------------------------- Excel

# The strings the sheets share. Index 3 is rich text in two runs; index 8
# carries a phonetic guide, which is a second spelling and is not read.
SHARED_STRINGS = [
    "<si><t>Quarterly ledger of the Harbour Lending Library</t></si>",        # 0
    "<si><t>Date</t></si>",                                                   # 1
    "<si><t>Entry</t></si>",                                                  # 2
    '<si><r><t xml:space="preserve">Rope, </t></r><r><rPr><b/></rPr><t>40 metres</t></r></si>',  # 3
    "<si><t>Amount</t></si>",                                                 # 4
    "<si><t>Share</t></si>",                                                  # 5
    "<si><t>Internal code</t></si>",                                          # 6
    "<si><t>Shelf</t></si>",                                                  # 7
    "<si><t>Lamp oil</t><rPh sb=\"0\" eb=\"4\"><t>RAMPU</t></rPh></si>",        # 8
    "<si><t>Not for the listener</t></si>",                                   # 9
    "<si><t>Binding thread</t></si>",                                         # 10
    "<si><t>Checked</t></si>",                                                # 11
    "<si><t>Opened</t></si>",                                                 # 12
    "<si><t>A secret</t></si>",                                               # 13
    "<si><t>Line one_x000D_\nLine two</t></si>",                              # 14
]

# Cell styles: the index a cell names, and the number format of each.
STYLES = XML + f'''<styleSheet xmlns="{MAIN}">
<numFmts count="4">
<numFmt numFmtId="164" formatCode="yyyy\\-mm\\-dd\\ hh:mm"/>
<numFmt numFmtId="165" formatCode="[$€-407]\\ #,##0.00"/>
<numFmt numFmtId="166" formatCode="00000"/>
<numFmt numFmtId="167" formatCode="dddd\\,\\ d\\ mmmm\\ yyyy"/>
</numFmts>
<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
<fills count="1"><fill><patternFill patternType="none"/></fill></fills>
<borders count="1"><border/></borders>
<cellStyleXfs count="1"><xf numFmtId="9"/></cellStyleXfs>
<cellXfs count="9">
<xf numFmtId="0"/>
<xf numFmtId="14"/>
<xf numFmtId="164"/>
<xf numFmtId="165"/>
<xf numFmtId="10"/>
<xf numFmtId="166"/>
<xf numFmtId="20"/>
<xf numFmtId="167"/>
<xf numFmtId="46"/>
</cellXfs>
</styleSheet>'''

# The ledger: a merged title, a header row, three entries (one in a hidden
# row), a hidden column of internal codes, and a blank row before the last.
LEDGER_SHEET = XML + f'''<worksheet xmlns="{MAIN}">
<cols><col min="5" max="5" width="12" hidden="1"/></cols>
<sheetData>
<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>0</v></c></row>
<row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" t="s"><v>2</v></c><c r="C2" t="s"><v>4</v></c><c r="D2" t="s"><v>5</v></c><c r="E2" t="s"><v>6</v></c><c r="F2" t="s"><v>7</v></c></row>
<row r="3"><c r="A3" s="1"><v>45356</v></c><c r="B3" t="s"><v>3</v></c><c r="C3" s="3"><v>1234.5</v></c><c r="D3" s="4"><v>0.125</v></c><c r="E3" t="s"><v>13</v></c><c r="F3" s="5"><v>42</v></c></row>
<row r="4" hidden="1"><c r="A4" s="1"><v>45357</v></c><c r="B4" t="s"><v>9</v></c><c r="C4" s="3"><v>1</v></c></row>
<row r="5"><c r="A5" s="2"><v>45358.5625</v></c><c r="B5" t="s"><v>8</v></c><c r="C5" s="3"><v>-18</v></c><c r="D5" s="4"><v>0.5</v></c><c r="F5" s="5"><v>7</v></c></row>
<row r="7"><c r="A7" s="7"><v>45360</v></c><c r="B7" t="s"><v>10</v></c><c r="C7" s="3"><v>3.2</v></c><c r="F7" t="s"><v>14</v></c></row>
</sheetData>
<mergeCells count="1"><mergeCell ref="A1:D1"/></mergeCells>
</worksheet>'''

# The checks: booleans, an error, formulas by their cached values, an inline
# string, a time, and an elapsed time.
CHECKS_SHEET = XML + f'''<worksheet xmlns="{MAIN}">
<sheetData>
<row r="1"><c r="A1" t="s"><v>2</v></c><c r="B1" t="s"><v>11</v></c><c r="C1" t="s"><v>12</v></c></row>
<row r="2"><c r="A2" t="inlineStr"><is><t>Reading room</t></is></c><c r="B2" t="b"><v>1</v></c><c r="C2" s="6"><v>0.375</v></c></row>
<row r="3"><c r="A3" t="inlineStr"><is><r><t>Map </t></r><r><t>drawer</t></r></is></c><c r="B3" t="b"><v>0</v></c><c r="C3" s="8"><v>1.09375</v></c></row>
<row r="4"><c r="A4" t="str"><f>A2&amp;" total"</f><v>Reading room total</v></c><c r="B4"><f>SUM(1,2)</f><v>3</v></c><c r="C4" t="e"><f>1/0</f><v>#DIV/0!</v></c></row>
</sheetData>
</worksheet>'''

HIDDEN_SHEET = XML + f'''<worksheet xmlns="{MAIN}"><sheetData>
<row r="1"><c r="A1" t="s"><v>13</v></c></row>
</sheetData></worksheet>'''

EMPTY_SHEET = XML + f'<worksheet xmlns="{MAIN}"><sheetData/></worksheet>'

# The tabs' order is Ledger, Hidden notes, Checks, Sheet4, which is not the
# order of the parts' names: a reader must follow the relationships.
WORKBOOK = XML + f'''<workbook xmlns="{MAIN}" xmlns:r="{RELS}">
<workbookPr/>
<sheets>
<sheet name="Ledger" sheetId="4" r:id="rId3"/>
<sheet name="Hidden notes" sheetId="2" state="hidden" r:id="rId2"/>
<sheet name="Checks &amp; times" sheetId="1" r:id="rId1"/>
<sheet name="Sheet4" sheetId="3" r:id="rId4"/>
</sheets>
</workbook>'''

WORKBOOK_RELS = XML + f'''<Relationships xmlns="{PACKAGE_RELS}">
<Relationship Id="rId1" Type="{RELS}/worksheet" Target="worksheets/sheet1.xml"/>
<Relationship Id="rId2" Type="{RELS}/worksheet" Target="worksheets/sheet2.xml"/>
<Relationship Id="rId3" Type="{RELS}/worksheet" Target="/xl/worksheets/sheet3.xml"/>
<Relationship Id="rId4" Type="{RELS}/worksheet" Target="worksheets/sheet4.xml"/>
<Relationship Id="rId5" Type="{RELS}/sharedStrings" Target="sharedStrings.xml"/>
<Relationship Id="rId6" Type="{RELS}/styles" Target="styles.xml"/>
</Relationships>'''

ROOT_RELS = XML + f'''<Relationships xmlns="{PACKAGE_RELS}">
<Relationship Id="rId1" Type="{RELS}/officeDocument" Target="xl/workbook.xml"/>
<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
</Relationships>'''

CORE = XML + '''<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>Harbour Library Ledger</dc:title><dc:creator>Odile Banerjee</dc:creator>
</cp:coreProperties>'''

WORKBOOK_TYPES = {
    "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
    "xlsm": "application/vnd.ms-excel.sheet.macroEnabled.main+xml",
    "xltx": "application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml",
}


def content_types(kind, sheets):
    """The [Content_Types].xml of a workbook of the given kind with that many sheets."""
    overrides = f'<Override PartName="/xl/workbook.xml" ContentType="{WORKBOOK_TYPES[kind]}"/>'
    for number in range(1, sheets + 1):
        overrides += (f'<Override PartName="/xl/worksheets/sheet{number}.xml" ContentType='
                      '"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>')
    if kind == "xlsm":
        overrides += '<Override PartName="/xl/vbaProject.bin" ContentType="application/vnd.ms-office.vbaProject"/>'
    return XML + ('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                  '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                  '<Default Extension="xml" ContentType="application/xml"/>' + overrides + '</Types>')


def ledger_workbook(kind):
    """The parts of the ledger workbook, as the given kind of package."""
    strings = XML + f'<sst xmlns="{MAIN}" count="{len(SHARED_STRINGS)}" uniqueCount="{len(SHARED_STRINGS)}">' \
        + "".join(SHARED_STRINGS) + "</sst>"
    entries = [
        ("[Content_Types].xml", content_types(kind, 4)),
        ("_rels/.rels", ROOT_RELS),
        ("docProps/core.xml", CORE),
        ("xl/workbook.xml", WORKBOOK),
        ("xl/_rels/workbook.xml.rels", WORKBOOK_RELS),
        ("xl/styles.xml", STYLES),
        ("xl/sharedStrings.xml", strings),
        ("xl/worksheets/sheet1.xml", CHECKS_SHEET),
        ("xl/worksheets/sheet2.xml", HIDDEN_SHEET),
        ("xl/worksheets/sheet3.xml", LEDGER_SHEET),
        ("xl/worksheets/sheet4.xml", EMPTY_SHEET),
    ]
    if kind == "xlsm":
        # Not a macro project: bytes no reader has any reason to open.
        entries.append(("xl/vbaProject.bin", b"This part is never opened.\n"))
    return entries


def dates1904_workbook():
    """The parts of a one-sheet workbook that counts dates from 1904."""
    workbook = XML + (f'<workbook xmlns="{MAIN}" xmlns:r="{RELS}"><workbookPr date1904="1"/>'
                      '<sheets><sheet name="Tides" sheetId="1" r:id="rId1"/></sheets></workbook>')
    rels = XML + (f'<Relationships xmlns="{PACKAGE_RELS}">'
                  f'<Relationship Id="rId1" Type="{RELS}/worksheet" Target="worksheets/sheet1.xml"/>'
                  f'<Relationship Id="rId2" Type="{RELS}/styles" Target="styles.xml"/></Relationships>')
    styles = XML + (f'<styleSheet xmlns="{MAIN}"><cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs>'
                    '</styleSheet>')
    # Serial 43894 counted from 1904 is March 5, 2024, as 45356 is from 1900.
    sheet = XML + (f'<worksheet xmlns="{MAIN}"><sheetData>'
                   '<row r="1"><c r="A1" t="inlineStr"><is><t>High tide</t></is></c><c r="B1" s="1"><v>43894</v></c></row>'
                   '</sheetData></worksheet>')
    root = XML + (f'<Relationships xmlns="{PACKAGE_RELS}">'
                  f'<Relationship Id="rId1" Type="{RELS}/officeDocument" Target="xl/workbook.xml"/></Relationships>')
    return [
        ("[Content_Types].xml", content_types("xlsx", 1)),
        ("_rels/.rels", root),
        ("xl/workbook.xml", workbook),
        ("xl/_rels/workbook.xml.rels", rels),
        ("xl/styles.xml", styles),
        ("xl/worksheets/sheet1.xml", sheet),
    ]


# ---------------------------------------------------------- OpenDocument

ODF_NAMESPACES = (
    'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
    'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
    'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
    'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
    'xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"'
)
ODS_MIMETYPE = "application/vnd.oasis.opendocument.spreadsheet"

ODS_STYLES = '''<office:automatic-styles>
<style:style style:name="ta1" style:family="table"><style:table-properties table:display="true"/></style:style>
<style:style style:name="ta2" style:family="table"><style:table-properties table:display="false"/></style:style>
</office:automatic-styles>'''

ODS_META = '''<office:meta><meta:initial-creator>Ruairi Okonkwo-Lund</meta:initial-creator><dc:title>Harbour Library Ledger</dc:title><dc:creator>Odile Banerjee</dc:creator></office:meta>'''


def cell(kind=None, text=None, **attributes):
    """One table:table-cell of the given value type showing text."""
    written = f' office:value-type="{kind}"' if kind else ""
    for name, value in attributes.items():
        written += f' {name.replace("__", ":").replace("_", "-")}="{value}"'
    body = f"<text:p>{text}</text:p>" if text is not None else ""
    return f"<table:table-cell{written}>{body}</table:table-cell>"


# The ledger table: a merged title, a header, an entry with a date, a
# currency, and a percentage, a hidden row, a hidden column, a commented cell,
# a time and a boolean, and the blank run that ends a sheet LibreOffice saved.
ODS_BODY = f'''<office:body><office:spreadsheet>
<table:table table:name="Ledger" table:style-name="ta1">
<table:table-column table:number-columns-repeated="3"/>
<table:table-column table:visibility="collapse"/>
<table:table-column table:number-columns-repeated="16380"/>
<table:table-row>{cell("string", "Quarterly ledger of the Harbour Lending Library", table__number_columns_spanned="3")}<table:covered-table-cell table:number-columns-repeated="2"><text:p>Quarterly ledger of the Harbour Lending Library</text:p></table:covered-table-cell></table:table-row>
<table:table-row>{cell("string", "Date")}{cell("string", "Entry")}{cell("string", "Amount")}{cell("string", "Internal code")}{cell("string", "Share")}</table:table-row>
<table:table-row>{cell("date", "05/03/24", office__date_value="2024-03-05")}<table:table-cell office:value-type="string"><office:annotation><dc:creator>Odile</dc:creator><text:p>Ask the chandler</text:p></office:annotation><text:p>Rope,<text:s text:c="2"/>40 metres</text:p></table:table-cell>{cell("currency", "1.234,50 €", office__value="1234.5", office__currency="EUR")}{cell("string", "A secret")}{cell("percentage", "12,5 %", office__value="0.125")}</table:table-row>
<table:table-row table:visibility="collapse">{cell("date", "06/03/24", office__date_value="2024-03-06")}{cell("string", "Not for the listener")}</table:table-row>
<table:table-row>{cell("date", "07/03/24 13:30", office__date_value="2024-03-07T13:30:00")}{cell("string", "Lamp oil")}{cell("float", office__value="-18")}{cell()}{cell("percentage", office__value="0.5")}</table:table-row>
<table:table-row table:number-rows-repeated="2">{cell("string", "Binding thread")}<table:table-cell table:number-columns-repeated="16383"/></table:table-row>
<table:table-row>{cell("time", "09:00", office__time_value="PT09H00M00S")}{cell("boolean", office__boolean_value="true")}{cell("time", office__time_value="PT26H15M30S")}</table:table-row>
<table:table-row table:number-rows-repeated="1048568"><table:table-cell table:number-columns-repeated="16384"/></table:table-row>
</table:table>
<table:table table:name="Hidden notes" table:style-name="ta2">
<table:table-column/>
<table:table-row>{cell("string", "A secret")}</table:table-row>
</table:table>
<table:table table:name="Café menu" table:style-name="ta1">
<table:table-column table:number-columns-repeated="2"/>
<table:table-row>{cell("string", "Tea")}{cell("float", "2.50", office__value="2.5")}</table:table-row>
</table:table>
</office:spreadsheet></office:body>'''


def ods_package():
    """The parts of the OpenDocument spreadsheet, its media type first."""
    head = '<?xml version="1.0" encoding="UTF-8"?>\n'
    content = head + f'<office:document-content {ODF_NAMESPACES} office:version="1.3">{ODS_STYLES}{ODS_BODY}</office:document-content>'
    meta = head + f'<office:document-meta {ODF_NAMESPACES} office:version="1.3">{ODS_META}</office:document-meta>'
    manifest = head + ('<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">'
                       f'<manifest:file-entry manifest:full-path="/" manifest:media-type="{ODS_MIMETYPE}"/>'
                       '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>'
                       '<manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>'
                       '</manifest:manifest>')
    return [("mimetype", ODS_MIMETYPE), ("META-INF/manifest.xml", manifest), ("meta.xml", meta), ("content.xml", content)]


def flat_ods():
    """The same spreadsheet as one flat XML document."""
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            f'<office:document {ODF_NAMESPACES} office:version="1.3" office:mimetype="{ODS_MIMETYPE}">'
            f'{ODS_META}{ODS_STYLES}{ODS_BODY}</office:document>').encode("utf-8")


# -------------------------------------------------------- Delimited text

SEMICOLONS = ("Artikel;Menge;Preis;Notiz\r\n"
              "Tau;40;12,50;\"Hanf; gedreht\"\r\n"
              "Lampenöl;3;7,25;\r\n"
              "Zwirn;12;0,80;\"Zwei Zeilen:\r\ndie zweite\"\r\n")

PIPES = ("sep=|\n"
         "Shelf|Title|Copies\n"
         "A1|Ferries, Tides and Timetables|2\n"
         "B4|\"The pipe | in quotes\"|1\n")

LATIN1 = ("Titre,Auteur,Année\n"
          "Le Phare éteint,Maëlle Kervella,1987\n"
          "Où vont les marées,Søren Quéméneur,2004\n")


def main():
    """Writes every sample and prints its samples.tsv line."""
    folder = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_FOLDER
    made = []

    def note(relative, exercises):
        """Records the line samples.tsv holds for the file just written."""
        with open(os.path.join(folder, relative), "rb") as file:
            data = file.read()
        made.append("\t".join([relative.split("/")[0], relative, SOURCE, "CC0-1.0", str(len(data)),
                               hashlib.sha256(data).hexdigest(), exercises]))

    write_zip(os.path.join(folder, "xlsx/ledger.xlsx"), ledger_workbook("xlsx"))
    note("xlsx/ledger.xlsx", "sheet order by relationship, hidden sheet, empty sheet, rich text and phonetic shared strings, "
         "inline strings, booleans, error, cached formula values, built-in and custom date formats, currency, percentage, "
         "zero padding, merged range, hidden row and column, core properties")
    write_zip(os.path.join(folder, "xlsx/dates1904.xlsx"), dates1904_workbook())
    note("xlsx/dates1904.xlsx", "the 1904 date system: serial 43894 is March 5, 2024")
    write_zip(os.path.join(folder, "xlsm/ledger.xlsm"), ledger_workbook("xlsm"))
    note("xlsm/ledger.xlsm", "the ledger as a macro-enabled workbook; xl/vbaProject.bin is never opened")
    write_zip(os.path.join(folder, "xltx/ledger.xltx"), ledger_workbook("xltx"))
    note("xltx/ledger.xltx", "the ledger as a template")
    write_zip(os.path.join(folder, "ods/ledger.ods"), ods_package(), stored_first="mimetype")
    note("ods/ledger.ods", "hidden table, date, currency, percentage, time, boolean, merged range with a covered cell, "
         "hidden row and column, comment, repeated rows with words, a blank run of a million rows, meta.xml")
    write_bytes(os.path.join(folder, "fods/ledger.fods"), flat_ods())
    note("fods/ledger.fods", "the same spreadsheet as flat XML, with its own office:meta")
    write_bytes(os.path.join(folder, "csv/semicolons.csv"), b"\xef\xbb\xbf" + SEMICOLONS.encode("utf-8"))
    note("csv/semicolons.csv", "semicolon delimiter, UTF-8 byte-order mark, decimal commas, quoted semicolon and line break, CRLF")
    write_bytes(os.path.join(folder, "csv/pipes.csv"), PIPES.encode("utf-8"))
    note("csv/pipes.csv", "pipe delimiter named by a sep= line, commas in a field, a quoted pipe")
    write_bytes(os.path.join(folder, "csv/latin1.csv"), LATIN1.encode("cp1252"))
    note("csv/latin1.csv", "Windows-1252 without a mark: the encoding is guessed")
    print("\n".join(made))


if __name__ == "__main__":
    main()
