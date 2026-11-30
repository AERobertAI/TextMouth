#!/usr/bin/env python3
"""Makes the tar samples of TestData/format-samples/tar (FMT61), and their
Zstandard kin (FMT62).

    python3.14 -I -B Scripts/make-tar-samples.py LIBARCHIVE_TESTS

Python 3.14 or later: its standard library's compression.zstd (zstd 1.5.7)
writes the Zstandard samples. The others come out byte for byte as Python
3.11's standard library made them.

Two kinds of sample, none made by running tar, gzip, bzip2, xz, or zstd:

  libarchive-*      copied from libarchive's own tests (BSD-2-Clause), which
                    other tar writers made: LIBARCHIVE_TESTS is a folder
                    holding libarchive/test/test_*.uu of libarchive 3.7.7,
                    which this script uudecodes (binascii.a2b_uu, line by line).
  everything else   written here with Python's standard library alone
                    (tarfile, gzip, bz2, lzma, compression.zstd, zlib, wave),
                    and by hand where no module writes the form (a v7
                    header, a base-256 size, a GNU sparse member, a gzip
                    header with every optional field, an xz block with its
                    sizes or the ARM64 filter): CC0-1.0. The comic's pages
                    are the .cbz sample's.

Every member has a fixed date, owner, and mode, and every gzip member a
date of 0, so the same bytes come out at every run. The script prints the
rows for samples.tsv.
"""
import binascii, bz2, gzip, hashlib, io, lzma, math, os, random, struct, sys, tarfile, wave, zipfile, zlib
from compression import zstd

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'TestData', 'format-samples', 'tar')
FIXED_TIME = 1_796_000_000  # 2026-11-29 UTC
MADE = 'made on this Mac: python3 -I -B Scripts/make-tar-samples.py (Python standard library)'
MADE_ZSTD = 'made on this Mac: python3.14 -I -B Scripts/make-tar-samples.py (Python compression.zstd, zstd 1.5.7)'
CC0 = 'CC0-1.0'

# The libarchive tests kept, by their file's name, and what each holds.
LIBARCHIVE = {
    'test_compat_gtar_1.tar': 'GNU tar: a long name and a long symbolic link target (L and K records)',
    'test_compat_gtar_2.tar': 'GNU tar: a base-256 uid and an octal gid with no NUL',
    'test_compat_tar_hardlink_1.tar': 'old tar: a file, then a hard link to it that gives a size but no bytes',
    'test_read_format_tar_empty_filename.tar': 'ustar: a folder with an empty name',
    'test_read_format_tar_invalid_pax_size.tar': 'pax: a size record of a large negative value (a fuzzing find)',
    'test_compat_tar_directory_1.tar': 'old tar: a folder by its trailing slash with a size of 1 and no bytes, and a ustar folder',
    'test_compat_perl_archive_tar.tar': "Perl's Archive::Tar: one file, file1",
    'test_compat_plexus_archiver_tar.tar': 'plexus-archiver 2.6.2: uid and gid fields of spaces only',
    'test_read_format_tar_concatenated.tar': 'two tar archives one after the other: only the first is read',
    'test_compat_solaris_tar_acl.tar': "Solaris tar: ACL records (type A) before a file",
    'test_compat_star_acl_posix1e.tar': "star: pax ACL records (SCHILY.acl)",
    'test_compat_gzip_1.tgz': 'gzip: a tar archive compressed by gzip',
    'test_compat_gzip_2.tgz': 'gzip: a tar archive compressed by gzip, followed by garbage',
    'test_compat_bzip2_1.tbz': 'bzip2: a tar archive compressed by bzip2',
    'test_compat_bzip2_2.tbz': 'bzip2: a tar archive compressed by bzip2, followed by garbage',
    'test_compat_xz_1.txz': 'xz: a tar archive compressed by xz',
    'test_compat_zstd_1.tar.zst': 'Zstandard: a tar archive compressed by zstd',
}


def uudecode(path):
    """The bytes the uuencoded file at `path` holds."""
    out = bytearray()
    inside = False
    for line in open(path, 'rb').read().splitlines():
        if line.startswith(b'begin '):
            inside = True
        elif line.strip() == b'end':
            break
        elif inside and line:
            try:
                out += binascii.a2b_uu(line)
            except binascii.Error:
                # A line padded short, as some encoders write: its length byte says how much.
                count = (line[0] - 32) & 63
                out += binascii.a2b_uu(line[:1 + (count * 4 + 2) // 3])
    return bytes(out)


def words(count, seed):
    """`count` bytes of words, the same at every run."""
    source = random.Random(seed)
    stock = 'the tide ledger of a harbour office lists every lamp rope and bell kept ready for small boats'.split()
    text, size = [], 0
    while size < count:
        text.append(source.choice(stock))
        size += len(text[-1]) + 1
    return ' '.join(text)[:count].encode()


def info(name, size=0, kind=tarfile.REGTYPE, **fields):
    """A member's header with a fixed date, owner, and mode."""
    member = tarfile.TarInfo(name)
    member.size, member.type, member.mtime = size, kind, FIXED_TIME
    member.uid = member.gid = 0
    member.uname = member.gname = 'harbour'
    member.mode = 0o755 if kind == tarfile.DIRTYPE else 0o644
    for key, value in fields.items():
        setattr(member, key, value)
    return member


def tar_bytes(members, tar_format, pax_headers=None):
    """A tar archive of `members`, each a TarInfo and its bytes or None."""
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode='w', format=tar_format, pax_headers=pax_headers or {}) as archive:
        for member, data in members:
            archive.addfile(member, io.BytesIO(data) if data is not None else None)
    return buffer.getvalue()


def checksum_field(block):
    """`block` with its checksum field filled in, as ustar writes it."""
    block = bytearray(block)
    block[148:156] = b' ' * 8
    block[148:156] = b'%06o\0 ' % sum(block)
    return bytes(block)


def header(name, size, kind, magic=b'ustar\x0000', size_field=None, extra=None):
    """A header block made by hand: `magic` b'' for v7, b'ustar  \\0' for GNU."""
    block = bytearray(512)
    block[0:len(name)] = name
    block[100:108] = b'0000644\0'
    block[108:116] = block[116:124] = b'0000000\0'
    block[124:136] = size_field if size_field is not None else b'%011o\0' % size
    block[136:148] = b'%011o\0' % FIXED_TIME
    block[156:157] = kind
    block[257:257 + len(magic)] = magic
    for offset, value in (extra or {}).items():
        block[offset:offset + len(value)] = value
    return checksum_field(block)


def padded(data):
    """`data` and the zeros that fill its last block."""
    return data + b'\0' * (-len(data) % 512)


def end_blocks():
    """Two zero blocks, as every archive ends."""
    return b'\0' * 1024


def gzip_bytes(data, name=None):
    """`data` as one gzip member dated 0, naming `name` when given (FNAME)."""
    buffer = io.BytesIO()
    with gzip.GzipFile(filename=name or '', mode='wb', fileobj=buffer, mtime=0) as stream:
        stream.write(data)
    return buffer.getvalue()


def gzip_with_every_field(data):
    """`data` as a gzip member whose header holds FTEXT, FHCRC, FEXTRA, FNAME,
    and FCOMMENT (RFC 1952, 2.3.1), made by hand."""
    head = bytearray(b'\x1f\x8b\x08' + bytes([0x01 | 0x02 | 0x04 | 0x08 | 0x10]) + struct.pack('<I', 0) + b'\x00\x03')
    extra = b'TM' + struct.pack('<H', 4) + b'tide'
    head += struct.pack('<H', len(extra)) + extra + b'fields.txt\0' + b'A notice of the harbour office\0'
    head += struct.pack('<H', zlib.crc32(head) & 0xFFFF)
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    return bytes(head) + packer.compress(data) + packer.flush() + struct.pack('<II', zlib.crc32(data), len(data))


def xz(data, check=lzma.CHECK_CRC64, filters=None):
    """`data` as an .xz stream, by Python's lzma module (liblzma)."""
    return lzma.compress(data, format=lzma.FORMAT_XZ, check=check, filters=filters)


def zstd_frame(data, level=3, stream=False):
    """`data` as one Zstandard frame with a checksum, by Python's
    compression.zstd: written in one call, its size in the header, or as a
    stream, as `tar --zstd` pipes it, which declares no size."""
    options = {zstd.CompressionParameter.compression_level: level, zstd.CompressionParameter.checksum_flag: 1}
    if not stream:
        return zstd.compress(data, options=options)
    compressor = zstd.ZstdCompressor(options=options)
    return compressor.compress(data) + compressor.flush(mode=zstd.ZstdCompressor.FLUSH_FRAME)


def zstd_with_sizes(frames):
    """`frames` one after another, each after a skippable frame (RFC 8878,
    3.1.2) holding its size, as pzstd writes them."""
    return b''.join(struct.pack('<III', 0x184D2A50, 4, len(frame)) + frame for frame in frames)


def varint(value):
    """The xz format's variable-length number (1.2)."""
    out = bytearray()
    while value >= 0x80:
        out.append(value & 0x7F | 0x80)
        value >>= 7
    out.append(value)
    return bytes(out)


def xz_by_hand(blocks):
    """An .xz stream with a CRC32 check, written by hand from the format's
    description: each block (its filters as (ID, properties), its raw LZMA2
    data, its bytes, and whether its header declares its two sizes)."""
    flags = bytes([0, 0x01])
    out = bytearray(b'\xfd7zXZ\x00' + flags + struct.pack('<I', zlib.crc32(flags)))
    records = []
    for filters, packed, data, declares in blocks:
        body = bytearray([(len(filters) - 1) | (0xC0 if declares else 0)])
        if declares:
            body += varint(len(packed)) + varint(len(data))
        for identifier, properties in filters:
            body += varint(identifier) + varint(len(properties)) + properties
        size = 1 + len(body) + 4
        size += -size % 4
        head = bytes([size // 4 - 1]) + body + b'\0' * (size - 5 - len(body))
        head += struct.pack('<I', zlib.crc32(head))
        out += head + packed + b'\0' * (-len(packed) % 4) + struct.pack('<I', zlib.crc32(data))
        records.append((len(head) + len(packed) + 4, len(data)))
    index = bytearray(b'\0' + varint(len(records)))
    for unpadded, uncompressed in records:
        index += varint(unpadded) + varint(uncompressed)
    index += b'\0' * (-len(index) % 4)
    index += struct.pack('<I', zlib.crc32(index))
    backward = struct.pack('<I', len(index) // 4 - 1) + flags
    return bytes(out + index + struct.pack('<I', zlib.crc32(backward)) + backward + b'YZ')


def raw_lzma2(data, dictionary=1 << 20):
    """`data` as raw LZMA2, and its one properties byte."""
    lzma2 = {'id': lzma.FILTER_LZMA2, 'preset': 6, 'dict_size': dictionary}
    return lzma.compress(data, format=lzma.FORMAT_RAW, filters=[lzma2]), lzma._encode_filter_properties(lzma2)


def x86_code(count, seed):
    """Bytes with a CALL (E8) or JMP (E9) and a near address every few, as
    the BCJ filter converts them."""
    source = random.Random(seed)
    out = bytearray()
    while len(out) < count:
        out += bytes(source.randrange(256) for _ in range(source.randrange(3, 12)))
        out += bytes([source.choice([0xE8, 0xE9])]) + struct.pack('<i', source.randrange(-60000, 60000))
    return bytes(out[:count])


def arm_code(count, seed, arm64=False):
    """Words of branches (ARM's BL, top byte EB; ARM64's BL, top six bits
    100101) between no-ops, as the ARM and ARM64 filters convert them."""
    source = random.Random(seed)
    out = bytearray()
    for index in range(count // 4):
        if index % 2 == 0:
            out += struct.pack('<I', (0x94000000 if arm64 else 0xEB000000) | source.randrange(1 << (26 if arm64 else 24)))
        else:
            out += struct.pack('<I', 0xD503201F if arm64 else 0xE1A00000)
    return bytes(out)


def arm64_encoded(data, start=0):
    """`data` with each ARM64 BL made absolute, as the encoder does
    (the inverse of the decoder in 7-Zip's C/Bra.c, public domain)."""
    out = bytearray(data)
    for index in range(0, len(out) - 3, 4):
        word = struct.unpack_from('<I', out, index)[0]
        if (word - 0x94000000) & 0xFC000000 == 0:
            pc = start + index
            struct.pack_into('<I', out, index, 0x94000000 | ((word + (pc >> 2)) & 0x03FFFFFF))
    return bytes(out)


def tone(seconds, frequency, rate=8000):
    """A sine tone as a WAVE file: 16-bit mono, never speech."""
    buffer = io.BytesIO()
    with wave.open(buffer, 'wb') as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(rate)
        frames = int(seconds * rate)
        out.writeframes(b''.join(struct.pack('<h', int(9000 * math.sin(2 * math.pi * frequency * n / rate))) for n in range(frames)))
    return buffer.getvalue()


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    libarchive = sys.argv[1]
    os.makedirs(OUT, exist_ok=True)
    samples = {}

    def keep(name, data, source, licence, what):
        samples[name] = (data, source, licence, what)

    for name, what in LIBARCHIVE.items():
        keep(f'libarchive-{name}', uudecode(os.path.join(libarchive, name + '.uu')),
             f'https://github.com/libarchive/libarchive libarchive/test/{name}.uu (v3.7.7), uudecoded',
             'BSD-2-Clause (libarchive)', what)

    first, second = b'The first book.\n\nIt has two paragraphs.\n', b'# The second book\n\nIt has a heading.\n'
    long_folder = 'Notices/' + 'a-folder-named-at-length-for-the-ustar-prefix-' * 2 + '/'
    keep('ustar.tar', tar_bytes([
        (info('Notices/', kind=tarfile.DIRTYPE), None),
        (info('Notices/first.txt', len(first)), first),
        (info('Notices/second.md', len(second)), second),
        (info('Notices/empty.txt'), b''),
        (info('Notices/link-to-first', kind=tarfile.SYMTYPE, linkname='first.txt'), None),
        (info('Notices/hard-first', kind=tarfile.LNKTYPE, linkname='Notices/first.txt'), None),
        (info('Notices/pipe', kind=tarfile.FIFOTYPE), None),
        (info('Notices/tty', kind=tarfile.CHRTYPE, devmajor=4, devminor=2), None),
        (info('Notices/disk', kind=tarfile.BLKTYPE, devmajor=1, devminor=3), None),
        (info(long_folder + 'deep.txt', 11), b'Deep notice'),
    ], tarfile.USTAR_FORMAT), MADE, CC0,
        'ustar: a folder, first.txt (40 bytes), second.md (37), an empty file, a symbolic and a hard link, a FIFO, '
        'a character and a block device, and deep.txt (11 bytes) under a name the prefix field continues')

    long_name = 'Harbour/' + 'Ünter dem Leuchtfeuer, ein Bericht des Hafenamts ' * 3 + '.txt'
    keep('pax.tar', tar_bytes([
        (info(long_name, 14), b'Long and wide.'),
        (info('Harbour/far-link', kind=tarfile.SYMTYPE, linkname='Harbour/' + 'x' * 120), None),
        (info('Harbour/sized.txt', 10, pax_headers={'size': '10'}), b'Ten bytes.'),
        # GNU sparse 1.0: the map ("1 region, at 0, of 4 bytes") in a block of its own, then the region.
        (info('Harbour/sparse.bin', 516, pax_headers={'GNU.sparse.major': '1', 'GNU.sparse.minor': '0',
                                                    'GNU.sparse.name': 'Harbour/sparse.bin', 'GNU.sparse.realsize': '4096'}),
         padded(b'1\n0\n4\n') + b'\x01\x02\x03\x04'),
    ], tarfile.PAX_FORMAT, pax_headers={'comment': 'a global header'}), MADE, CC0,
        'pax: a global header; a UTF-8 name of 160 characters (14 bytes); a symbolic link to a long target; '
        'sized.txt with a pax size record (10 bytes); and a pax GNU sparse member, which is left out')

    gnu = tar_bytes([
        (info('Ledger/' + 'a-long-name-of-the-gnu-kind-' * 5 + '.txt', 9), b'Long name'),
        (info('Ledger/long-link', kind=tarfile.SYMTYPE, linkname='Ledger/' + 'y' * 130), None),
        (info('Ledger/after.txt', 5), b'After'),
    ], tarfile.GNU_FORMAT)
    # An old GNU sparse member made by hand, before the two zero blocks: its
    # map goes on in one extension block, and its 4 stored bytes follow.
    sparse = header(b'Ledger/sparse.img', 4, b'S', magic=b'ustar  \0', extra={482: b'\x01', 483: b'%011o\0' % 8192})
    end = gnu.index(b'Ledger/after.txt')
    end = end + 512 + 512  # its header and its one block of bytes
    keep('gnu.tar', gnu[:end] + sparse + b'\0' * 512 + padded(b'data') + end_blocks(), MADE, CC0,
         'GNU tar: a long name (L, 9 bytes), a symbolic link to a long target (K), after.txt (5 bytes), '
         'and an old GNU sparse member (S) whose map goes on in a block of its own, which is left out')

    keep('v7.tar', header(b'v7dir/', 1, b'\0', magic=b'') + header(b'v7dir/old.txt', 7, b'\0', magic=b'')
         + padded(b'Old one') + end_blocks(), MADE, CC0,
         'v7: a folder by its trailing slash, with a size of 1 and no bytes, and old.txt (7 bytes)')

    base256 = header(b'big-size.txt', 0, b'0', magic=b'ustar  \0', size_field=b'\x80' + (5).to_bytes(11, 'big'))
    keep('base256.tar', base256 + padded(b'HELLO') + end_blocks(), MADE, CC0,
         'GNU tar: big-size.txt (5 bytes, "HELLO"), its size in base 256 as GNU tar writes sizes past 8 GB')

    keep('appended.tar', tar_bytes([
        (info('notes.txt', 3), b'old'), (info('other.txt', 5), b'other'), (info('notes.txt', 3), b'new'),
    ], tarfile.USTAR_FORMAT), MADE, CC0, 'ustar: notes.txt twice ("old", then "new", as an archive appended to holds it) and other.txt')

    keep('escape.tar', tar_bytes([(info('inside.txt', 6), b'inside'), (info('../escape.txt', 6), b'escape')],
                                 tarfile.USTAR_FORMAT), MADE, CC0, 'ustar: inside.txt, and ../escape.txt, a name that climbs out')

    books = tar_bytes([
        (info('Books/', kind=tarfile.DIRTYPE), None),
        (info('Books/first.txt', len(first)), first),
        (info('Books/second.md', len(second)), second),
        (info('Books/readme.dat', 10), b'not a book'),
    ], tarfile.USTAR_FORMAT)
    what_books = 'Books/first.txt and Books/second.md, two books, and Books/readme.dat, which is none'
    keep('books.tar.gz', gzip_bytes(books), MADE, CC0, 'a tar archive compressed by gzip: ' + what_books)
    changed = books.replace(first, first.replace(b'first', b'FIRST'))
    keep('books-changed.tar.gz', gzip_bytes(changed), MADE, CC0,
         'books.tar.gz with first.txt\'s word "first" in capitals, the same sizes: what a changed file decodes to')
    keep('books.tar.bz2', bz2.compress(books, 9), MADE, CC0, 'a tar archive compressed by bzip2: ' + what_books)
    keep('books.tar.xz', xz(books), MADE, CC0, 'a tar archive compressed by xz (CRC64): ' + what_books)
    half = len(books) // 2
    keep('two-members.tar.gz', gzip_bytes(books[:half]) + gzip_bytes(books[half:]), MADE, CC0,
         'the books archive as two gzip members (RFC 1952: "a series of members")')
    keep('two-streams.tar.bz2', bz2.compress(books[:half], 9) + bz2.compress(books[half:], 9), MADE, CC0,
         'the books archive as two bzip2 streams, as pbzip2 writes')
    keep('two-streams.tar.xz', xz(books[:half]) + b'\0' * 8 + xz(books[half:], check=lzma.CHECK_CRC32) + b'\0' * 4, MADE, CC0,
         'the books archive as two xz streams (CRC64, then CRC32), with stream padding between and after')
    keep('books.tar.zst', zstd_frame(books), MADE_ZSTD, CC0,
         'a tar archive compressed by zstd (level 3, its size and a checksum in the frame): ' + what_books)
    keep('two-frames.tar.zst', zstd_with_sizes([zstd_frame(books[:half]), zstd_frame(books[half:], stream=True)]), MADE_ZSTD, CC0,
         'the books archive as two Zstandard frames, each after a skippable frame holding its size, as pzstd writes')

    story = words(3_000, 4) + b'\n'
    keep('story.txt.gz', gzip_bytes(story, name='story.txt'), MADE, CC0, 'one text file (3,001 bytes) compressed by gzip, its name in FNAME')
    keep('story.txt.bz2', bz2.compress(story, 9), MADE, CC0, 'the same text compressed by bzip2')
    keep('story.txt.xz', xz(story), MADE, CC0, 'the same text compressed by xz, with a CRC64 check')
    for check, name in [(lzma.CHECK_NONE, 'none'), (lzma.CHECK_CRC32, 'crc32'), (lzma.CHECK_SHA256, 'sha256')]:
        keep(f'check-{name}.txt.xz', xz(story, check=check), MADE, CC0, f'the same text compressed by xz, with check {name}')
    keep('fields.txt.gz', gzip_with_every_field(story), MADE, CC0,
         'the same text as a gzip member with FTEXT, FHCRC, FEXTRA, FNAME (fields.txt), and FCOMMENT')
    keep('story.txt.zst', zstd_frame(story, level=19), MADE_ZSTD, CC0,
         'the same text compressed by zstd (level 19, its size and a checksum in the frame)')

    lzma2 = {'id': lzma.FILTER_LZMA2, 'preset': 6}
    code = x86_code(24_000, 5)
    keep('x86.bin.xz', xz(code, filters=[{'id': lzma.FILTER_X86}, lzma2]), MADE, CC0,
         '24,000 bytes of CALLs and JMPs compressed by xz behind the BCJ x86 filter')
    keep('x86-offset.bin.xz', xz(code, filters=[{'id': lzma.FILTER_X86, 'start_offset': 256}, lzma2]), MADE, CC0,
         'the same behind the BCJ x86 filter with a start offset of 256')
    arm = arm_code(16_000, 6)
    keep('arm.bin.xz', xz(arm, filters=[{'id': lzma.FILTER_ARM, 'start_offset': 64}, lzma2]), MADE, CC0,
         '16,000 bytes of ARM branches compressed by xz behind the ARM filter with a start offset of 64')
    samples_delta = bytes((index * 7 + (index // 100)) & 0xFF for index in range(20_000))
    keep('delta.bin.xz', xz(samples_delta, filters=[{'id': lzma.FILTER_DELTA, 'dist': 4}, lzma2]), MADE, CC0,
         '20,000 bytes of a sampled ramp compressed by xz behind the delta filter (distance 4)')
    keep('sparc.bin.xz', xz(code, filters=[{'id': lzma.FILTER_SPARC}, lzma2]), MADE, CC0,
         'bytes compressed by xz behind the SPARC filter, which is refused by name')
    arm64 = arm_code(16_000, 7, arm64=True)
    packed, properties = raw_lzma2(arm64_encoded(arm64))
    keep('arm64.bin.xz', xz_by_hand([([(0x0A, b''), (0x21, properties)], packed, arm64, False)]), MADE, CC0,
         '16,000 bytes of ARM64 branches behind the ARM64 filter (made by hand: no Python module writes it)')
    halves = [story[:1_500], story[1_500:]]
    sized = [([(0x21, raw_lzma2(part)[1])], raw_lzma2(part)[0], part, True) for part in halves]
    keep('sized.txt.xz', xz_by_hand(sized), MADE, CC0,
         'the same text as an xz stream of two blocks whose headers declare both their sizes (made by hand)')

    comic = zipfile.ZipFile(os.path.join(ROOT, 'TestData', 'format-samples', 'cbz', 'harbour-notices.cbz'))
    pages = [(info(name, len(comic.read(name))), comic.read(name)) for name in ['page-002.png', 'ComicInfo.xml', 'page-001.png']]
    keep('harbour-notices.cbt', tar_bytes(pages, tarfile.USTAR_FORMAT), MADE + " from cbz/harbour-notices.cbz's entries", CC0,
         "the .cbz sample's two pages and ComicInfo.xml as a tar archive, page 2 before page 1")

    tracks = tar_bytes([
        (info('Harbour Talks/', kind=tarfile.DIRTYPE), None),
        (info('Harbour Talks/01 Arrival.wav', len(tone(0.5, 440))), tone(0.5, 440)),
        (info('Harbour Talks/02 Departure.wav', len(tone(0.5, 660))), tone(0.5, 660)),
    ], tarfile.USTAR_FORMAT)
    keep('tracks.tar.gz', gzip_bytes(tracks), MADE, CC0, "two half-second tones (440 and 660 Hz WAVE), an audiobook's tracks")
    keep('tracks.tzst', zstd_frame(tracks, stream=True), MADE_ZSTD, CC0,
         'the same tracks compressed by zstd as a stream, as tar --zstd writes: no size in the frame, a checksum')

    for name, (data, source, licence, what) in sorted(samples.items()):
        with open(os.path.join(OUT, name), 'wb') as out:
            out.write(data)
        print('\t'.join(['tar', f'tar/{name}', source, licence, str(len(data)), hashlib.sha256(data).hexdigest(), what]))
    print(f'{len(samples)} samples, {sum(len(value[0]) for value in samples.values()):,} bytes', file=sys.stderr)


if __name__ == '__main__':
    main()
