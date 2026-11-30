#!/usr/bin/env python3
"""Makes the 7z samples of TestData/format-samples/7z (FMT60).

    python3 -I -B Scripts/make-7z-samples.py LIBARCHIVE_TESTS

Three kinds of sample, none made by running 7-Zip:

  libarchive-*.7z   copied unchanged from libarchive's own tests (BSD-2-Clause),
                    which 7-Zip wrote: LIBARCHIVE_TESTS is a folder holding
                    libarchive/test/test_read_format_7zip_*.7z.uu of libarchive
                    3.7.7, uudecoded (a line's first byte is its length; the
                    rest is four characters for each three bytes).
  tar-*.7z, *.cb7,  written here by macOS's own /usr/bin/tar (bsdtar, which is
  two-books.7z      libarchive's writer), from files this script makes or the
                    .cbz sample's pages: CC0-1.0.
  raw/*.bin         raw LZMA and LZMA2 streams, some behind a filter, written
                    by Python's lzma module (liblzma) from bytes this script
                    makes: CC0-1.0. raw/streams.tsv lists each one's coders,
                    properties, size, and CRC32, which SevenZipDecoderTests reads.

The files tar writes hold fixed dates, so the same libarchive writes the same
bytes at every run. The script prints the rows for samples.tsv.
"""
import hashlib, lzma, os, random, shutil, subprocess, sys, tempfile, zipfile, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'TestData', 'format-samples', '7z')
FIXED_TIME = 1_793_232_000  # 2026-10-29 00:00:00 UTC

# The libarchive tests kept, and what each is for.
LIBARCHIVE = {
    'copy': 'stored (Copy), one file', 'copy_2': 'stored, several files and folders',
    'lzma1': 'LZMA', 'lzma1_2': 'LZMA, several files', 'lzma2': 'LZMA2', 'lzma1_lzma2': 'LZMA and LZMA2 folders in one archive',
    'bzip2': 'BZip2', 'deflate': 'Deflate', 'ppmd': 'PPMd, a 102,400-byte file',
    'delta_lzma1': 'delta filter (distance 1) and LZMA', 'delta4_lzma2': 'delta filter (distance 4) and LZMA2',
    'bcj_lzma1': 'BCJ (x86) filter and LZMA: an x86 executable', 'bcj_lzma2': 'BCJ and LZMA2',
    'bcj_copy': 'BCJ over stored bytes', 'bcj2_lzma1_1': 'BCJ2 over three LZMA streams', 'bcj2_lzma2_2': 'BCJ2 with LZMA2',
    'bcj2_copy_1': 'BCJ2 over stored streams', 'bcj2_deflate': 'BCJ2 over Deflate', 'bcj2_bzip2': 'BCJ2 over BZip2',
    'lzma2_arm': 'ARM filter and LZMA2', 'lzma2_arm64': 'ARM64 filter and LZMA2', 'deflate_arm64': 'ARM64 filter and Deflate',
    'encryption': 'one file encrypted with 7zAES; password 12345678',
    'encryption_header': 'encrypted header and file; password 12345678',
    'encryption_partially': 'one plain file and one encrypted; password 12345678',
    'empty_archive': 'no members and no header', 'empty_file': 'one empty file',
    'extract_second': 'solid: the second file is read after the first is passed over',
    'symbolic_name': 'a file and a symbolic link to it', 'win_attrib': 'folders and files by Windows attributes',
    'packinfo_digests': 'CRC32s kept for the packed streams, which are passed over',
    'zstd': "Zstandard (7-Zip-zstd's method 04 F7 11 01): four files, each a folder of its own", 'malformed': 'damaged on purpose (a fuzzing find)',
    'malformed2': 'damaged on purpose (a fuzzing find)',
}

def words(count, seed):
    """`count` bytes of words, the same at every run."""
    source = random.Random(seed)
    stock = 'the tide ledger of a harbour office lists every lamp rope and bell kept ready for small boats'.split()
    text = []
    size = 0
    while size < count:
        text.append(source.choice(stock))
        size += len(text[-1]) + 1
    return ' '.join(text)[:count].encode()

def noise(count, seed):
    """`count` bytes no coder can pack, the same at every run."""
    return random.Random(seed).randbytes(count)

def tar(target, folder, names, compression):
    """Writes the files `names` of `folder` as a 7z archive with macOS's tar."""
    for base, directories, files in os.walk(folder):
        for name in directories + files: os.utime(os.path.join(base, name), (FIXED_TIME, FIXED_TIME))
    if os.path.exists(target): os.truncate(target, 0)
    subprocess.run(['/usr/bin/tar', '--format', '7zip', '--options', f'7zip:compression={compression}', '--uid', '0', '--gid', '0',
                    '-cf', target, '-C', folder] + names, check=True)

def raw(name, data, filters, coders, properties):
    """Writes `data` as a raw stream through `filters`, and returns its row for streams.tsv."""
    packed = lzma.compress(data, format=lzma.FORMAT_RAW, filters=filters)
    open(os.path.join(OUT, 'raw', name), 'wb').write(packed)
    return '\t'.join([name, coders, properties, str(len(data)), f'{zlib.crc32(data):08x}'])

def lzma1_properties(lc, lp, pb, dictionary):
    """The five bytes 7z keeps for an LZMA coder."""
    return (bytes([(pb * 5 + lp) * 9 + lc]) + dictionary.to_bytes(4, 'little')).hex()

def lzma1(lc, lp, pb, dictionary):
    return {'id': lzma.FILTER_LZMA1, 'lc': lc, 'lp': lp, 'pb': pb, 'dict_size': dictionary}

def lzma2(dictionary=1 << 16):
    return {'id': lzma.FILTER_LZMA2, 'preset': 6, 'dict_size': dictionary}

def code(count, seed, opcodes):
    """`count` bytes that look like machine code: four-byte instructions, some of them calls."""
    source = random.Random(seed)
    made = bytearray()
    while len(made) < count:
        if source.random() < 0.3:
            made += source.choice(opcodes)(len(made), source)
        else:
            made += bytes([source.randrange(0x40), 0x10, 0x20, 0x30])
    return bytes(made[:count])

def main():
    if len(sys.argv) != 2: sys.exit(__doc__)
    libarchive = sys.argv[1]
    os.makedirs(os.path.join(OUT, 'raw'), exist_ok=True)
    rows = []

    for name, what in LIBARCHIVE.items():
        target = os.path.join(OUT, f'libarchive-{name}.7z')
        shutil.copyfile(os.path.join(libarchive, f'test_read_format_7zip_{name}.7z'), target)
        rows.append((target, f'https://github.com/libarchive/libarchive libarchive/test/test_read_format_7zip_{name}.7z.uu (v3.7.7), uudecoded',
                     'BSD-2-Clause (libarchive)', what))

    with tempfile.TemporaryDirectory() as work:
        tree = os.path.join(work, 'tree')
        os.makedirs(os.path.join(tree, 'sub'))
        files = {'alpha.txt': words(5_000, 1), 'beta.txt': words(40_000, 2), 'empty.txt': b'',
                 'sub/gamma.bin': noise(3_000, 3), 'sub/delta.txt': b'Line one\nLine two\n' * 40}
        for name, data in files.items(): open(os.path.join(tree, name), 'wb').write(data)
        for compression in ['copy', 'deflate', 'bzip2', 'lzma1', 'lzma2', 'ppmd']:
            target = os.path.join(OUT, f'tar-{compression}.7z')
            tar(target, tree, ['alpha.txt', 'beta.txt', 'empty.txt', 'sub'], compression)
            rows.append((target, 'made on this Mac: python3 -I -B Scripts/make-7z-samples.py (macOS /usr/bin/tar)', 'CC0-1.0',
                         f'solid, {compression}: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 '
                         '("Line one", "Line two" forty times), and the folder sub'))

        comic = os.path.join(work, 'comic')
        with zipfile.ZipFile(os.path.join(ROOT, 'TestData/format-samples/cbz/harbour-notices.cbz')) as pages: pages.extractall(comic)
        target = os.path.join(OUT, 'harbour-notices.cb7')
        # The pages out of order, so only their names can put them right.
        tar(target, comic, ['page-002.png', 'ComicInfo.xml', 'page-001.png'], 'lzma2')
        rows.append((target, 'made on this Mac: python3 -I -B Scripts/make-7z-samples.py from cbz/harbour-notices.cbz', 'CC0-1.0',
                     'the .cbz sample as a 7z comic: page-002.png, ComicInfo.xml, page-001.png in that order, LZMA2, solid'))

        books = os.path.join(work, 'books')
        os.makedirs(os.path.join(books, 'Books'))
        open(os.path.join(books, 'Books/first.txt'), 'w').write('The first book.\n\nIt has two paragraphs.\n')
        open(os.path.join(books, 'Books/second.md'), 'w').write('# The second book\n\nIt has a heading.\n')
        open(os.path.join(books, 'Books/notes.dat'), 'w').write('not a book')
        target = os.path.join(OUT, 'two-books.7z')
        tar(target, books, ['Books'], 'lzma2')
        rows.append((target, 'made on this Mac: python3 -I -B Scripts/make-7z-samples.py (macOS /usr/bin/tar)', 'CC0-1.0',
                     'a batch: Books/first.txt, Books/second.md, and Books/notes.dat, which is no book'))

    # A long run of lines that pack well: past the 2 MB one LZMA2 chunk holds.
    lines = b''.join(b'Notice %06d: the lamp at berth %d is lit.\n' % (index, index % 37) for index in range(60_000))
    x86 = lambda position, source: b'\xE8' + source.randrange(0x4000).to_bytes(4, 'little')
    arm = lambda position, source: source.randrange(0x1000).to_bytes(3, 'little') + b'\xEB'
    streams = [
        raw('lzma-text.bin', words(30_000, 4), [lzma1(3, 0, 2, 1 << 16)], 'lzma', lzma1_properties(3, 0, 2, 1 << 16)),
        raw('lzma-lc0-lp2-pb0.bin', words(9_000, 5) + noise(600, 6) + words(9_000, 5), [lzma1(0, 2, 0, 4096)], 'lzma',
            lzma1_properties(0, 2, 0, 4096)),
        # The same 6,000 bytes twice: the second half is one match after another, each 6,000 bytes back.
        raw('lzma-far-match.bin', noise(6_000, 14) * 2, [lzma1(3, 0, 2, 1 << 16)], 'lzma', lzma1_properties(3, 0, 2, 1 << 16)),
        raw('lzma-lc1-lp3-pb4.bin', code(24_000, 7, [x86]), [lzma1(1, 3, 4, 1 << 20)], 'lzma', lzma1_properties(1, 3, 4, 1 << 20)),
        # Dictionary byte 8 is 64 KB. Chunks: LZMA with everything reset, stored, LZMA with the state reset, LZMA with nothing reset.
        raw('lzma2-every-chunk.bin', words(40_000, 8) + noise(150_000, 9) + lines, [lzma2()], 'lzma2', '08'),
        # Chunks: stored with the dictionary reset, then LZMA with new properties and no dictionary reset.
        raw('lzma2-stored-first.bin', noise(70_000, 10) + words(20_000, 11), [lzma2()], 'lzma2', '08'),
        raw('x86-lzma2.bin', code(40_000, 12, [x86]), [{'id': lzma.FILTER_X86}, lzma2()], 'x86+lzma2', '08'),
        raw('arm-lzma2.bin', code(40_000, 13, [arm]), [{'id': lzma.FILTER_ARM}, lzma2()], 'arm+lzma2', '08'),
        raw('delta3-lzma2.bin', bytes((index * 7 + index // 3) & 0xFF for index in range(30_000)),
            [{'id': lzma.FILTER_DELTA, 'dist': 3}, lzma2()], 'delta3+lzma2', '08'),
    ]
    open(os.path.join(OUT, 'raw', 'streams.tsv'), 'w').write('file\tcoders\tproperties\tsize\tcrc32\n' + '\n'.join(streams) + '\n')
    for name in sorted(os.listdir(os.path.join(OUT, 'raw'))):
        target = os.path.join(OUT, 'raw', name)
        what = 'the list of the raw streams' if name.endswith('.tsv') else 'a raw stream (raw/streams.tsv says of what)'
        rows.append((target, 'made on this Mac: python3 -I -B Scripts/make-7z-samples.py (Python lzma)', 'CC0-1.0', what))

    for target, source, licence, what in rows:
        data = open(target, 'rb').read()
        relative = os.path.relpath(target, os.path.join(ROOT, 'TestData', 'format-samples'))
        print('\t'.join(['7z', relative, source, licence, str(len(data)), hashlib.sha256(data).hexdigest(), what]))

if __name__ == '__main__':
    main()
