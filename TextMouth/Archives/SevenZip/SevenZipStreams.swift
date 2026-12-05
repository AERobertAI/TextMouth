// 7z reading (FMT60): the stages a folder's bytes pass through, written for
// TextMouth after the coder chain of 7-Zip's LZMA SDK (C/7zDec.c; Igor
// Pavlov, public domain). Deflate is zlib's, BZip2 the system's libbz2, and
// AES-CBC CommonCrypto's (through `RARCrypto`, which the RAR reader shares).

import CBZip2
import Foundation
import zlib

/// One stage of a folder's decoding: packed bytes read from the archive, or
/// a coder's output. Each stage pulls from the one before it, so a folder is
/// decoded as its bytes are asked for and never held whole.
package protocol SevenZipStream: AnyObject {
    /// The next bytes, in order: any number of them, and none only at the
    /// stream's end.
    func read() throws -> [UInt8]
}

/// A stage that holds memory of the size its coder's properties declare:
/// a dictionary window, or a PPMd model's.
package protocol SevenZipMemoryHolder: SevenZipStream {
    /// The most memory the stage may come to hold.
    var reservedMemory: Int64 { get }
}

/// How many bytes a stage reads or makes at a time.
package let sevenZipChunkSize = 1 << 16

/// Reads a stage's bytes one at a time, for the decoders that take them so
/// (the range decoders of LZMA, PPMd, and BCJ2).
package struct SevenZipByteReader: PPMdByteSource {
    /// The stage read from.
    private let source: any SevenZipStream
    /// The piece being read, and the index of its next byte.
    private var buffer: [UInt8] = []
    private var index = 0
    /// The bytes of the pieces before this one.
    private var consumedBefore: Int64 = 0

    /// A reader of `source`.
    package init(_ source: any SevenZipStream) {
        self.source = source
    }

    /// How many bytes have been read.
    package var consumed: Int64 { consumedBefore + Int64(index) }

    /// The next byte.
    /// - Throws: `truncated` at the stream's end.
    @inline(__always)
    package mutating func readByte() throws -> UInt8 {
        if index < buffer.count {
            let byte = buffer[index]
            index += 1
            return byte
        }
        guard let byte = try nextByte() else { throw SevenZipError.truncated }
        return byte
    }

    /// The next byte, or nil at the stream's end.
    package mutating func nextByte() throws -> UInt8? {
        if index >= buffer.count {
            consumedBefore += Int64(buffer.count)
            index = 0
            buffer = try source.read()
            guard !buffer.isEmpty else { return nil }
        }
        let byte = buffer[index]
        index += 1
        return byte
    }

    /// The next `count` bytes.
    /// - Throws: `truncated` when the stream ends first.
    package mutating func read(_ count: Int) throws -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count)
        while bytes.count < count {
            if index >= buffer.count {
                guard let byte = try nextByte() else { throw SevenZipError.truncated }
                bytes.append(byte)
                continue
            }
            let taken = min(count - bytes.count, buffer.count - index)
            bytes += buffer[index..<(index + taken)]
            index += taken
        }
        return bytes
    }
}

// MARK: - Packed bytes

/// One packed stream: a stretch of the archive's file, read a piece at a time.
package final class SevenZipPackStream: SevenZipStream {
    private let volume: any ArchiveVolume
    private var offset: Int64
    private var left: Int64

    /// The `size` bytes at `offset` of `volume`.
    package init(volume: any ArchiveVolume, offset: Int64, size: Int64) {
        self.volume = volume
        self.offset = offset
        left = size
    }

    package func read() throws -> [UInt8] {
        guard left > 0 else { return [] }
        let piece = try volume.bytes(at: offset, count: Int(min(left, Int64(sevenZipChunkSize))))
        // The file ends inside the stream.
        guard !piece.isEmpty else { throw SevenZipError.truncated }
        offset += Int64(piece.count)
        left -= Int64(piece.count)
        return piece
    }
}

// MARK: - AES

/// 7zAES's cipher: AES-256 in CBC mode over whole blocks. What follows the
/// last whole block is dropped, as the padding of the last block is cut by
/// the size of the coder after it.
package final class SevenZipAESStream: SevenZipStream {
    private let source: any SevenZipStream
    private let key: [UInt8]
    /// The IV of the next bytes: the last encrypted block read.
    private var iv: [UInt8]
    /// Encrypted bytes short of a whole block.
    private var carried: [UInt8] = []

    /// `source` decrypted with `key` and `iv`.
    package init(source: any SevenZipStream, key: [UInt8], iv: [UInt8]) {
        self.source = source
        self.key = key
        self.iv = iv
    }

    package func read() throws -> [UInt8] {
        while true {
            let piece = try source.read()
            guard !piece.isEmpty else { return [] }
            carried += piece
            let whole = carried.count - carried.count % RARCrypto.blockSize
            guard whole > 0 else { continue }
            let plain: [UInt8]
            do {
                plain = try RARCrypto.decryptCBC(carried[..<whole], key: key, iv: iv)
            } catch {
                throw SevenZipError.damaged(.coderProperties)
            }
            iv = Array(carried[(whole - RARCrypto.blockSize)..<whole])
            carried.removeFirst(whole)
            return plain
        }
    }
}

// MARK: - Deflate and BZip2

/// A decoder of a C library that takes input and gives output through one
/// stream record: zlib's `inflate`, and libbz2's `BZ2_bzDecompress`.
package protocol SevenZipLibraryDecoder {
    /// What a damaged stream of this kind is reported as.
    static var damage: SevenZipError.Damage { get }
    /// Starts the decoder; nil when the library refuses.
    init?()
    /// Decodes from `input` into `output`.
    /// - Returns: the bytes taken and made, and whether the stream ended;
    ///   nil for a damaged stream.
    mutating func decode(
        _ input: UnsafeMutableRawBufferPointer, into output: UnsafeMutableRawBufferPointer
    ) -> (taken: Int, made: Int, ended: Bool)?
    /// Frees the decoder.
    mutating func end()
}

/// zlib's inflater over a raw Deflate stream.
package struct SevenZipInflater: SevenZipLibraryDecoder {
    package static let damage = SevenZipError.Damage.deflate
    /// zlib's record, at an address that never moves: zlib checks it.
    private let stream: UnsafeMutablePointer<z_stream>

    package init?() {
        // A window of 15 bits, negative for a stream with no zlib header.
        self.init(windowBits: -MAX_WBITS)
    }

    /// zlib's inflater with `windowBits` of window and framing, as
    /// `inflateInit2` takes them: negative for raw Deflate, as here, and 16
    /// more than the window for gzip's members (`GzipInflater`, FMT61).
    package init?(windowBits: Int32) {
        stream = .allocate(capacity: 1)
        stream.initialize(to: z_stream())
        guard inflateInit2_(stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            stream.deallocate()
            return nil
        }
    }

    package mutating func decode(
        _ input: UnsafeMutableRawBufferPointer, into output: UnsafeMutableRawBufferPointer
    ) -> (taken: Int, made: Int, ended: Bool)? {
        stream.pointee.next_in = input.bindMemory(to: Bytef.self).baseAddress
        stream.pointee.avail_in = uInt(input.count)
        stream.pointee.next_out = output.bindMemory(to: Bytef.self).baseAddress
        stream.pointee.avail_out = uInt(output.count)
        let status = inflate(stream, Z_NO_FLUSH)
        // Z_BUF_ERROR says only that nothing could be done with what was given.
        guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else { return nil }
        return (input.count - Int(stream.pointee.avail_in), output.count - Int(stream.pointee.avail_out), status == Z_STREAM_END)
    }

    package mutating func end() {
        inflateEnd(stream)
        stream.deallocate()
    }
}

/// libbz2's decoder over a BZip2 stream.
package struct SevenZipBZip2Decoder: SevenZipLibraryDecoder {
    package static let damage = SevenZipError.Damage.bzip2
    /// libbz2's record, at an address that never moves: libbz2 checks it.
    private let stream: UnsafeMutablePointer<bz_stream>

    package init?() {
        stream = .allocate(capacity: 1)
        stream.initialize(to: bz_stream())
        // Verbosity 0, and the faster algorithm (`small` 0).
        guard BZ2_bzDecompressInit(stream, 0, 0) == BZ_OK else {
            stream.deallocate()
            return nil
        }
    }

    package mutating func decode(
        _ input: UnsafeMutableRawBufferPointer, into output: UnsafeMutableRawBufferPointer
    ) -> (taken: Int, made: Int, ended: Bool)? {
        stream.pointee.next_in = input.bindMemory(to: CChar.self).baseAddress
        stream.pointee.avail_in = UInt32(input.count)
        stream.pointee.next_out = output.bindMemory(to: CChar.self).baseAddress
        stream.pointee.avail_out = UInt32(output.count)
        let status = BZ2_bzDecompress(stream)
        guard status == BZ_OK || status == BZ_STREAM_END else { return nil }
        return (input.count - Int(stream.pointee.avail_in), output.count - Int(stream.pointee.avail_out), status == BZ_STREAM_END)
    }

    package mutating func end() {
        BZ2_bzDecompressEnd(stream)
        stream.deallocate()
    }
}

/// A stage decoded by a C library's decoder.
package final class SevenZipLibraryStream<Decoder: SevenZipLibraryDecoder>: SevenZipStream {
    private let source: any SevenZipStream
    private var decoder: Decoder
    /// The packed piece being decoded, and how much of it is used.
    private var input: [UInt8] = []
    private var used = 0
    private var ended = false

    /// `source` decoded.
    /// - Throws: `damaged` when the library cannot start.
    package init(source: any SevenZipStream) throws {
        guard let decoder = Decoder() else { throw SevenZipError.damaged(Decoder.damage) }
        self.source = source
        self.decoder = decoder
    }

    deinit {
        decoder.end()
    }

    package func read() throws -> [UInt8] {
        guard !ended else { return [] }
        var output = [UInt8](repeating: 0, count: sevenZipChunkSize)
        // Each turn takes input or makes output, or ends the loop.
        while true {
            if used == input.count {
                input = try source.read()
                used = 0
            }
            let sourceEnded = input.isEmpty
            let unused = used
            let step = input.withUnsafeMutableBytes { packed in
                output.withUnsafeMutableBytes { made in
                    decoder.decode(UnsafeMutableRawBufferPointer(rebasing: packed[unused...]), into: made)
                }
            }
            guard let step else { throw SevenZipError.damaged(Decoder.damage) }
            used += step.taken
            ended = step.ended
            if step.made > 0 || ended {
                output.removeLast(output.count - step.made)
                return output
            }
            // Nothing made of nothing given: the packed bytes ran out.
            if sourceEnded { throw SevenZipError.truncated }
            guard step.taken > 0 || used == input.count else { throw SevenZipError.damaged(Decoder.damage) }
        }
    }
}

// MARK: - Zstandard

/// A Zstandard coder's output (FMT62): method 04 F7 11 01, which the
/// 7-Zip-zstd fork writes (DOC/Methods.txt lists it among the external
/// codecs, as libarchive's 7-Zip reader names it), decoded by TextMouth's own
/// decoder. The coder's properties, the zstd version and level that packed
/// it, are not needed to decode it and are not read, as libarchive's reader
/// leaves them.
///
/// The stream is held to the coder's declared size: no frame's window is
/// larger than that size needs (`ZstdDecoder.decodedSize`), and a byte past
/// it is damage. Once the last byte is decoded, the rest of its frame is
/// read, and the frame's checksum with it, before that byte is given, so the
/// folder's last file is never given whole when its frame fails its check.
/// What follows that frame is left unread, as every coder leaves what
/// follows its declared size: in an encrypted folder it is the zeros that
/// pad the last AES block (`SevenZipAESStream`).
package final class SevenZipZstdStream: SevenZipMemoryHolder {
    /// The most memory it may hold: its window and one block, never more
    /// than the size the coder declares needs, nor than the folder's cap.
    package let reservedMemory: Int64
    private let source: any SevenZipStream
    private var decoder: ZstdDecoder
    /// The bytes still to decode.
    private var left: Int64

    /// `source` decoded to `unpackedSize` bytes, with windows of
    /// `memoryLimit` at most.
    package init(source: any SevenZipStream, unpackedSize: Int64, memoryLimit: Int64) {
        let size = max(unpackedSize, 0)
        self.source = source
        decoder = ZstdDecoder(windowLimit: Int(clamping: max(memoryLimit, 0)), decodedSize: Int(clamping: size))
        // A header may declare any size: the sum saturates.
        let needed = ArchiveInspection.saturatingSum(size, Int64(ZstdDecoder.maxBlockSize))
        reservedMemory = max(min(memoryLimit, needed), 0)
        left = size
    }

    package func read() throws -> [UInt8] {
        guard left > 0 else { return [] }
        do {
            let piece = try decoder.read(from: source.read)
            left -= Int64(piece.count)
            if left == 0 {
                // The decoder refuses a byte past the declared size itself,
                // so only the end of the last byte's frame can follow: it is
                // read here, and its checks made.
                guard try decoder.read(from: source.read).isEmpty else { throw SevenZipError.damaged(.zstandard) }
            }
            return piece
        } catch let refusal as ZstdError {
            throw SevenZipError(zstandard: refusal)
        }
    }
}
