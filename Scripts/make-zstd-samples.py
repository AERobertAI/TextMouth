#!/usr/bin/env python3
"""Makes the Zstandard samples of TestData/format-samples/zstd (phase 1 of
Zstandard support: TextMouth's own decoder, ZstdDecoder).

    python3.14 -I -B Scripts/make-zstd-samples.py ZSTD_TESTS

Python 3.14 or later: its standard library's compression.zstd (zstd 1.5.7)
writes every sample that is not copied. Nothing here runs zstd or any
downloaded code. Two kinds of sample:

  golden-*.zst      zstd's own test files (Meta Platforms; zstd is BSD or
                    GPLv2, and these are used under BSD). ZSTD_TESTS is a
                    folder holding the folders golden-decompression,
                    golden-decompression-errors, and golden-compression of
                    zstd 1.5.7's tests. The first two are copied unchanged;
                    each input of the third is packed here at level 19 with a
                    checksum, and only the packed form is kept.
  the rest          written here from bytes this script makes: CC0-1.0.

streams.tsv lists every sample with what it must decode to (its size and
SHA-256) or the refusal it must meet; ZstdSampleTests reads it. The script
prints the rows for samples.tsv.
"""
import hashlib
import os
import random
import sys
from compression import zstd
from compression.zstd import CompressionParameter as P, DecompressionParameter, ZstdCompressor, ZstdDecompressor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'TestData', 'format-samples', 'zstd')
MADE_HERE = 'made here: python3.14 -I -B Scripts/make-zstd-samples.py (Python compression.zstd, zstd 1.5.7)'
GOLDEN = 'https://github.com/facebook/zstd tests/{folder}/{name} (v1.5.7)'
GOLDEN_LICENCE = 'BSD-3-Clause (zstd, dual BSD/GPLv2, used under BSD)'

WORDS = ('ledger pump valve meadow copper parcel window ladder signal harbour kettle quarry thimble walnut '
         'furnace lantern orchard cabinet ribbon saddle bucket granite pebble mortar tunnel pocket ferry hinge').split()


def mixed_text(size, seed):
    """`size` bytes of prose-like text: words, numbers, punctuation, line
    breaks, and a little markup, the same at every run."""
    source = random.Random(seed)
    parts = []
    total = 0
    while total < size:
        roll = source.random()
        if roll < 0.80:
            piece = source.choice(WORDS)
        elif roll < 0.88:
            piece = str(source.randint(0, 99999))
        elif roll < 0.94:
            piece = source.choice([',', '.', ';', ':', '!', '?']) + ('\n' if source.random() < 0.3 else '')
        else:
            piece = f'<p class="n{source.randint(0, 9)}">'
        parts.append(piece)
        total += len(piece) + 1
    return ' '.join(parts).encode()[:size]


def noise(size, seed):
    """`size` bytes no coder can pack, the same at every run."""
    return random.Random(seed).randbytes(size)


def rows(size):
    """`size` bytes of one line again and again: long matches, repeated offsets."""
    line = b'Row 0042: the same entry again, and again, and again.\n'
    return (line * (size // len(line) + 1))[:size]


def packed(data, level=3, checksum=False, content_size=True, **extra):
    """`data` in one frame, written in one call (the content size known)."""
    options = {P.compression_level: level, P.checksum_flag: int(checksum), P.content_size_flag: int(content_size)}
    options.update({getattr(P, key): value for key, value in extra.items()})
    return zstd.compress(data, options=options)


def streamed(data, level=3, checksum=False, **extra):
    """`data` in one frame written as a stream: no content size, so the frame
    header gives the window descriptor that `window_log` sets."""
    options = {P.compression_level: level, P.checksum_flag: int(checksum)}
    options.update({getattr(P, key): value for key, value in extra.items()})
    compressor = ZstdCompressor(options=options)
    return compressor.compress(data) + compressor.flush(mode=ZstdCompressor.FLUSH_FRAME)


def skippable(magic_low, data):
    """A skippable frame of `data`, with magic number 0x184D2A5 and `magic_low`."""
    return (0x184D2A50 | magic_low).to_bytes(4, 'little') + len(data).to_bytes(4, 'little') + data


def reference(data):
    """What zstd 1.5.7 decodes every frame of `data` to, windows of up to
    2 GB allowed."""
    decoded = b''
    while data:
        reader = ZstdDecompressor(options={DecompressionParameter.window_log_max: 31})
        decoded += reader.decompress(data)
        assert reader.eof, 'a frame ends early'
        data = reader.unused_data
    return decoded


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    tests = sys.argv[1]
    os.makedirs(OUT, exist_ok=True)
    # name: (bytes, what it decodes to or None, expected refusal, source, licence, what it holds)
    samples = {}

    def made(name, data, decoded, holds, refusal='decodes'):
        samples[name] = (data, decoded, refusal, MADE_HERE, 'CC0-1.0', holds)

    text = mixed_text(150_000, 7)
    made('text-l1.zst', packed(text, 1), text, 'level 1, content size, no checksum: 150,000 bytes of mixed text, 2 blocks')
    made('text-l3.zst', packed(text, 3, checksum=True), text, 'level 3, content size and checksum: the same text')
    made('text-l19.zst', packed(text, 19, checksum=True, content_size=False), text, 'level 19, checksum, no content size: the same text')
    made('text-l22.zst', streamed(text, 22), text, 'level 22 written as a stream: no content size, no checksum: the same text')
    mixed = mixed_text(20_000, 8) + noise(4_000, 9) + rows(24_000)
    made('window-log-10.zst', streamed(mixed, checksum=True, window_log=10), mixed,
         'window_log 10 (1 KB window, 1 KB blocks), checksum: 48,000 bytes of text, noise, and rows')
    wide = mixed_text(90_000, 10) + noise(6_000, 11) + rows(60_000)
    made('window-log-20.zst', streamed(wide, checksum=True, window_log=20), wide,
         'window_log 20 (1 MB window), checksum: 156,000 bytes of text, noise, and rows')
    made('window-log-27.zst', streamed(wide + wide, 19, checksum=True, window_log=27, enable_long_distance_matching=1), wide + wide,
         'window_log 27 (128 MB window), long-distance matching, checksum: the window-log-20 bytes twice')
    made('noise.zst', packed(noise(16_000, 12), 3, checksum=True), noise(16_000, 12), 'random bytes: one raw block, checksum')
    made('rows.zst', packed(rows(400_000), 19, checksum=True), rows(400_000), 'one 54-byte line repeated to 400,000 bytes: 4 blocks, checksum')
    runs = mixed_text(2_000, 13) + b'\x00' * 300_000 + b'end'
    made('rle-blocks.zst', packed(runs, 3, checksum=True), runs, 'text, then 300,000 zero bytes as RLE blocks, then 3 bytes; checksum')
    made('empty.zst', packed(b''), b'', 'an empty frame: one empty raw block')
    made('one-byte.zst', packed(b'Q', 3, checksum=True), b'Q', 'one byte, "Q", with a checksum')
    parts = [mixed_text(5_000, 14), noise(3_000, 15), rows(9_000)]
    made('three-frames.zst', packed(parts[0], 3) + packed(parts[1], 19, checksum=True) + streamed(parts[2], 1), b''.join(parts),
         'three frames, one after another: text, noise, and rows')
    made('skippable.zst', skippable(0xA, b'skipped user data') + packed(parts[0], 3) + skippable(0x0, b'') + packed(parts[2], 3, checksum=True),
         parts[0] + parts[2], 'skippable frames before and between two frames, one of them empty')
    examples = [(f'record {i}: name=item{i % 17} value={i * 37 % 1000} status=' + ('open' if i % 3 else 'closed')).encode() for i in range(2000)]
    dictionary = zstd.train_dict(examples, 4096)
    made('dictionary.zst', zstd.compress(examples[5] + examples[6], options={P.compression_level: 3}, zstd_dict=dictionary), None,
         f'a frame packed with a trained dictionary (ID {dictionary.dict_id}): refused', 'needsDictionary')
    made('window-log-31.zst', streamed(b'window log thirty-one ' * 50, window_log=31), b'window log thirty-one ' * 50,
         'window_log 31: a 2 GB window, over both apps\' limits: refused', 'tooLarge:window')

    expected = {'off0.bin.zst': 'damaged:offset', 'truncated_huff_state.zst': 'damaged:huffmanTable',
                'zeroSeq_extraneous.zst': 'damaged:sequences'}
    for folder in ['golden-decompression', 'golden-decompression-errors']:
        for name in sorted(os.listdir(os.path.join(tests, folder))):
            if not name.endswith('.zst'):
                continue
            data = open(os.path.join(tests, folder, name), 'rb').read()
            refusal = expected.get(name, 'decodes')
            decoded = reference(data) if refusal == 'decodes' else None
            target = ('golden-error-' if folder.endswith('errors') else 'golden-') + name
            samples[target] = (data, decoded, refusal, GOLDEN.format(folder=folder, name=name), GOLDEN_LICENCE,
                               'refused by zstd 1.5.7 too' if decoded is None else f'decodes to {len(decoded)} bytes')
    for name in sorted(os.listdir(os.path.join(tests, 'golden-compression'))):
        data = open(os.path.join(tests, 'golden-compression', name), 'rb').read()
        samples[f'golden-compression-{name}-l19.zst'] = (packed(data, 19, checksum=True), data, 'decodes',
            GOLDEN.format(folder='golden-compression', name=name) + ', packed here at level 19', GOLDEN_LICENCE,
            f'the input of {len(data)} bytes, packed with a checksum')

    lines = ['file\texpect\tsize\tsha256']
    for name, (data, decoded, refusal, source, licence, holds) in samples.items():
        open(os.path.join(OUT, name), 'wb').write(data)
        if decoded is not None:
            # What each sample decodes to is checked against the reference.
            assert reference(data) == decoded, name
            lines.append(f'{name}\t{refusal}\t{len(decoded)}\t{hashlib.sha256(decoded).hexdigest()}')
        else:
            lines.append(f'{name}\t{refusal}\t\t')
    open(os.path.join(OUT, 'streams.tsv'), 'w').write('\n'.join(lines) + '\n')
    samples['streams.tsv'] = (open(os.path.join(OUT, 'streams.tsv'), 'rb').read(), None, '', MADE_HERE, 'CC0-1.0',
                              'the list of the samples: what each decodes to, or its refusal')
    for name, (data, _, _, source, licence, holds) in samples.items():
        print('\t'.join(['zstd', f'zstd/{name}', source, licence, str(len(data)), hashlib.sha256(data).hexdigest(), holds]))


if __name__ == '__main__':
    main()
