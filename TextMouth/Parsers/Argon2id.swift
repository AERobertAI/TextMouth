import Foundation
import TextMouthArchives
import TextMouthBase

// MARK: - BLAKE2b (RFC 7693) and Argon2id (RFC 9106)

/// BLAKE2b (RFC 7693) and Argon2id (RFC 9106, version 0x13) for opening
/// OpenDocument files protected with LibreOffice's newer encryption (FU138).
///
/// The memory matrix and its three Argon2i helper blocks occupy one flat
/// `[UInt64]` allocated inside `derive(...)`, so large buffers (such as
/// LibreOffice's 64 MiB) are returned to the OS immediately on return or throw.
package enum Argon2id {

    // MARK: Limits

    /// Maximum memory in KiB accepted from an untrusted file (256 MiB).
    package static let maxMemoryKiB = 256 * 1024
    /// Maximum parallelism (lanes) accepted from an untrusted file.
    package static let maxLanes = 16
    /// Maximum number of passes (iterations) accepted from an untrusted file.
    package static let maxIterations = 10
    /// Largest salt length accepted here.
    package static let maxSaltLength = 1024

    /// RFC 9106 version (v1.3), Argon2id type identifier, block word count, and slice count.
    private static let version: UInt32 = 0x13
    private static let typeArgon2id: UInt32 = 2
    private static let blockWords = 128
    private static let sliceCount = 4

    /// Whether the parameters meet RFC 9106's minimums and TextMouth's bounds.
    package static func accepts(
        iterations: Int, memoryKiB: Int, lanes: Int, outputLength: Int = 32, saltLength: Int = 16
    ) -> Bool {
        (1...maxLanes).contains(lanes)
            && (1...maxIterations).contains(iterations)
            && (8 * lanes...maxMemoryKiB).contains(memoryKiB)
            && (4...1024).contains(outputLength)
            && (0...maxSaltLength).contains(saltLength)
    }

    // MARK: Argon2id Key Derivation (RFC 9106)

    /// Derives `outputLength` bytes using Argon2id (RFC 9106, v0x13).
    /// - Throws: `OfficeCryptoDecryptor.Failure.unsupported` for out-of-bounds
    ///   parameters, `CancellationError`, `ImportCancelled`, or what
    ///   `checkCancellation` throws.
    package static func derive(
        password: [UInt8], salt: [UInt8], secret: [UInt8] = [], associatedData: [UInt8] = [],
        iterations: Int, memoryKiB: Int, lanes: Int, outputLength: Int,
        checkCancellation: () throws -> Void = defaultCancellationCheck
    ) throws -> [UInt8] {
        guard accepts(iterations: iterations, memoryKiB: memoryKiB, lanes: lanes, outputLength: outputLength, saltLength: salt.count) else {
            throw OfficeCryptoDecryptor.Failure.unsupported
        }
        try checkCancellation()

        // Step 1 (RFC 9106 §3.2): initial 64-byte digest H_0.
        let h0 = initialHash(
            password: password, salt: salt, secret: secret, associatedData: associatedData,
            iterations: iterations, memoryKiB: memoryKiB, lanes: lanes, outputLength: outputLength
        )

        // Step 2: m' blocks rounded down to a multiple of 4 * p, plus 3 helper
        // blocks at the end (zeros, Argon2i input, Argon2i addresses).
        let segmentLength = memoryKiB / (sliceCount * lanes)
        let laneLength = segmentLength * sliceCount
        let blockCount = laneLength * lanes
        var memory = [UInt64](repeating: 0, count: (blockCount + 3) * blockWords)

        // Steps 3 and 4: fill the first two blocks of every lane via H'^1024.
        var seed = h0 + [UInt8](repeating: 0, count: 8)
        for lane in 0..<lanes {
            seed.setLittleEndianWord32(UInt32(lane), at: 68)
            for column in 0..<2 {
                seed.setLittleEndianWord32(UInt32(column), at: 64)
                let bytes = variableHash(seed, outputLength: 1024)
                let base = (lane * laneLength + column) * blockWords
                for i in 0..<blockWords { memory[base + i] = bytes.littleEndianWord64(at: i * 8) }
            }
        }

        // Steps 5 and 6: iterate passes, slices, lanes, and segment blocks.
        var work = [UInt64](repeating: 0, count: blockWords)
        for pass in 0..<iterations {
            for slice in 0..<sliceCount {
                try checkCancellation()
                for lane in 0..<lanes {
                    fillSegment(
                        memory: &memory, work: &work, pass: pass, slice: slice, lane: lane,
                        iterations: iterations, lanes: lanes, blockCount: blockCount,
                        laneLength: laneLength, segmentLength: segmentLength
                    )
                }
            }
        }

        // Steps 7 and 8: XOR the last block of each lane into C and compute H'^T(C).
        for i in 0..<blockWords { work[i] = 0 }
        for lane in 0..<lanes {
            let base = (lane * laneLength + laneLength - 1) * blockWords
            for i in 0..<blockWords { work[i] ^= memory[base + i] }
        }
        var finalBytes: [UInt8] = []
        finalBytes.reserveCapacity(1024)
        for word in work { withUnsafeBytes(of: word.littleEndian) { finalBytes.append(contentsOf: $0) } }
        return variableHash(finalBytes, outputLength: outputLength)
    }

    /// Default cancellation check: stops when the enclosing `Task` or
    /// `ImportCancellation` has been cancelled.
    package static func defaultCancellationCheck() throws {
        if Task.isCancelled { throw CancellationError() }
        try ImportCancellation.throwIfCancelled()
    }

    /// Computes H_0 from all Argon2id inputs (RFC 9106 §3.2 Figure 1).
    private static func initialHash(
        password: [UInt8], salt: [UInt8], secret: [UInt8], associatedData: [UInt8],
        iterations: Int, memoryKiB: Int, lanes: Int, outputLength: Int
    ) -> [UInt8] {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(40 + password.count + salt.count + secret.count + associatedData.count)
        for value in [UInt32(lanes), UInt32(outputLength), UInt32(memoryKiB), UInt32(iterations), version, typeArgon2id] {
            withUnsafeBytes(of: value.littleEndian) { buffer.append(contentsOf: $0) }
        }
        for part in [password, salt, secret, associatedData] {
            withUnsafeBytes(of: UInt32(part.count).littleEndian) { buffer.append(contentsOf: $0) }
            buffer.append(contentsOf: part)
        }
        return blake2b(buffer, outputLength: 64)
    }

    /// Fills one segment (lane × slice) of the memory matrix (RFC 9106 §3.4).
    private static func fillSegment(
        memory: inout [UInt64], work: inout [UInt64],
        pass: Int, slice: Int, lane: Int,
        iterations: Int, lanes: Int, blockCount: Int, laneLength: Int, segmentLength: Int
    ) {
        let dataIndependent = (pass == 0 && slice < 2)
        let zeroSlot = blockCount, inputSlot = blockCount + 1, addressSlot = blockCount + 2
        if dataIndependent {
            let base = inputSlot * blockWords
            for i in 0..<blockWords { memory[base + i] = 0 }
            memory[base + 0] = UInt64(pass)
            memory[base + 1] = UInt64(lane)
            memory[base + 2] = UInt64(slice)
            memory[base + 3] = UInt64(blockCount)
            memory[base + 4] = UInt64(iterations)
            memory[base + 5] = UInt64(typeArgon2id)
        }

        let startIndex = (pass == 0 && slice == 0) ? 2 : 0
        // In pass 0 slice 0, blocks 0 and 1 are prefilled, so counter 1's
        // address block must be generated before index 2 reads it.
        if dataIndependent && startIndex > 0 && startIndex < segmentLength {
            nextAddresses(memory: &memory, work: &work, zeroSlot: zeroSlot, inputSlot: inputSlot, addressSlot: addressSlot)
        }

        let laneBase = lane * laneLength
        var currOffset = slice * segmentLength + startIndex
        var prevOffset = currOffset == 0 ? laneLength - 1 : currOffset - 1

        for index in startIndex..<segmentLength {
            if currOffset == 0 { prevOffset = laneLength - 1 }
            let pseudoRand: UInt64
            if dataIndependent {
                let slot = index % blockWords
                if slot == 0 {
                    nextAddresses(memory: &memory, work: &work, zeroSlot: zeroSlot, inputSlot: inputSlot, addressSlot: addressSlot)
                }
                pseudoRand = memory[addressSlot * blockWords + slot]
            } else {
                pseudoRand = memory[(laneBase + prevOffset) * blockWords]
            }

            let j1 = UInt32(truncatingIfNeeded: pseudoRand)
            let j2 = UInt32(truncatingIfNeeded: pseudoRand >> 32)
            let refLane = (pass == 0 && slice == 0) ? lane : Int(j2 % UInt32(lanes))
            let refIndex = referenceIndex(
                j1: j1, pass: pass, slice: slice, index: index,
                sameLane: refLane == lane, laneLength: laneLength, segmentLength: segmentLength
            )
            compress(
                memory: &memory, prev: laneBase + prevOffset, ref: refLane * laneLength + refIndex,
                dest: laneBase + currOffset, xor: pass > 0, work: &work
            )
            prevOffset = currOffset
            currOffset += 1
        }
    }

    /// Generates the next 128 Argon2i `(J_1, J_2)` pairs (RFC 9106 §3.4.1.2).
    private static func nextAddresses(
        memory: inout [UInt64], work: inout [UInt64], zeroSlot: Int, inputSlot: Int, addressSlot: Int
    ) {
        memory[inputSlot * blockWords + 6] &+= 1
        compress(memory: &memory, prev: zeroSlot, ref: inputSlot, dest: addressSlot, xor: false, work: &work)
        compress(memory: &memory, prev: zeroSlot, ref: addressSlot, dest: addressSlot, xor: false, work: &work)
    }

    /// Maps `J_1` to a column index within the reference area `W` (RFC 9106 §3.4.2).
    private static func referenceIndex(
        j1: UInt32, pass: Int, slice: Int, index: Int,
        sameLane: Bool, laneLength: Int, segmentLength: Int
    ) -> Int {
        let areaSize: Int
        if pass == 0 {
            if slice == 0 {
                areaSize = index - 1
            } else {
                areaSize = slice * segmentLength + (sameLane ? index - 1 : (index == 0 ? -1 : 0))
            }
        } else {
            areaSize = laneLength - segmentLength + (sameLane ? index - 1 : (index == 0 ? -1 : 0))
        }
        var relative = UInt64(j1)
        relative = (relative &* relative) >> 32
        relative = UInt64(areaSize) &- 1 &- ((UInt64(areaSize) &* relative) >> 32)
        let startPosition = (pass == 0 || slice == sliceCount - 1) ? 0 : (slice + 1) * segmentLength
        return (startPosition + Int(relative)) % laneLength
    }

    // MARK: Compression Function G (RFC 9106 §3.5–3.6)

    /// Computes `G(memory[prev], memory[ref])` into `memory[dest]`, XORing with
    /// the existing destination when `xor` is true. Reading `ref` before writing
    /// `dest` and permuting in `work` makes `dest == ref` safe for the second
    /// Argon2i address step.
    private static func compress(
        memory: inout [UInt64], prev: Int, ref: Int, dest: Int, xor: Bool, work: inout [UInt64]
    ) {
        let p = prev * blockWords, r = ref * blockWords, d = dest * blockWords
        for i in 0..<blockWords {
            let w = memory[p + i] ^ memory[r + i]
            work[i] = w
            memory[d + i] = (xor ? memory[d + i] : 0) ^ w
        }
        // Row-wise then column-wise permutation P on the 8×8 matrix of 16-byte registers.
        for row in 0..<8 {
            let b = row * 16
            permuteGroup(&work, b, b+1, b+2, b+3, b+4, b+5, b+6, b+7, b+8, b+9, b+10, b+11, b+12, b+13, b+14, b+15)
        }
        for col in 0..<8 {
            let c = col * 2
            permuteGroup(&work, c, 1+c, 16+c, 17+c, 32+c, 33+c, 48+c, 49+c, 64+c, 65+c, 80+c, 81+c, 96+c, 97+c, 112+c, 113+c)
        }
        for i in 0..<blockWords { memory[d + i] ^= work[i] }
    }

    /// Loads 16 words from `z`, applies permutation `P` in registers, and writes back.
    @inline(__always)
    private static func permuteGroup(
        _ z: inout [UInt64],
        _ i0: Int, _ i1: Int, _ i2: Int, _ i3: Int, _ i4: Int, _ i5: Int, _ i6: Int, _ i7: Int,
        _ i8: Int, _ i9: Int, _ i10: Int, _ i11: Int, _ i12: Int, _ i13: Int, _ i14: Int, _ i15: Int
    ) {
        var v0 = z[i0], v1 = z[i1], v2 = z[i2], v3 = z[i3], v4 = z[i4], v5 = z[i5], v6 = z[i6], v7 = z[i7]
        var v8 = z[i8], v9 = z[i9], v10 = z[i10], v11 = z[i11], v12 = z[i12], v13 = z[i13], v14 = z[i14], v15 = z[i15]

        gb(&v0, &v4, &v8, &v12);  gb(&v1, &v5, &v9, &v13);  gb(&v2, &v6, &v10, &v14); gb(&v3, &v7, &v11, &v15)
        gb(&v0, &v5, &v10, &v15); gb(&v1, &v6, &v11, &v12); gb(&v2, &v7, &v8, &v13);  gb(&v3, &v4, &v9, &v14)

        z[i0] = v0; z[i1] = v1; z[i2] = v2; z[i3] = v3; z[i4] = v4; z[i5] = v5; z[i6] = v6; z[i7] = v7
        z[i8] = v8; z[i9] = v9; z[i10] = v10; z[i11] = v11; z[i12] = v12; z[i13] = v13; z[i14] = v14; z[i15] = v15
    }

    /// Quarter-round `GB` with 32-bit truncated multiplication (RFC 9106 §3.6).
    @inline(__always)
    private static func gb(_ a: inout UInt64, _ b: inout UInt64, _ c: inout UInt64, _ d: inout UInt64) {
        a = a &+ b &+ 2 &* (a & 0xFFFF_FFFF) &* (b & 0xFFFF_FFFF)
        d = rotateRight(d ^ a, by: 32)
        c = c &+ d &+ 2 &* (c & 0xFFFF_FFFF) &* (d & 0xFFFF_FFFF)
        b = rotateRight(b ^ c, by: 24)
        a = a &+ b &+ 2 &* (a & 0xFFFF_FFFF) &* (b & 0xFFFF_FFFF)
        d = rotateRight(d ^ a, by: 16)
        c = c &+ d &+ 2 &* (c & 0xFFFF_FFFF) &* (d & 0xFFFF_FFFF)
        b = rotateRight(b ^ c, by: 63)
    }

    // MARK: Variable-Length Hash H' (RFC 9106 §3.3)

    /// Variable-length hash `H'^T` built on BLAKE2b (RFC 9106 §3.3 Figure 8).
    private static func variableHash(_ input: [UInt8], outputLength: Int) -> [UInt8] {
        var prefixed: [UInt8] = []
        prefixed.reserveCapacity(4 + input.count)
        withUnsafeBytes(of: UInt32(outputLength).littleEndian) { prefixed.append(contentsOf: $0) }
        prefixed.append(contentsOf: input)
        if outputLength <= 64 { return blake2b(prefixed, outputLength: outputLength) }

        let rounds = ((outputLength + 31) / 32) - 2
        var result: [UInt8] = []
        result.reserveCapacity(outputLength)
        var block = blake2b(prefixed, outputLength: 64)
        result.append(contentsOf: block.prefix(32))
        for _ in 1..<rounds {
            block = blake2b(block, outputLength: 64)
            result.append(contentsOf: block.prefix(32))
        }
        result.append(contentsOf: blake2b(block, outputLength: outputLength - 32 * rounds))
        return result
    }

    // MARK: BLAKE2b (RFC 7693)

    /// BLAKE2b initialization vector (SHA-512 fractional square roots, RFC 7693 §2.6).
    private static let blake2bIV: [UInt64] = [
        0x6a09_e667_f3bc_c908, 0xbb67_ae85_84ca_a73b, 0x3c6e_f372_fe94_f82b, 0xa54f_f53a_5f1d_36f1,
        0x510e_527f_ade6_82d1, 0x9b05_688c_2b3e_6c1f, 0x1f83_d9ab_fb41_bd6b, 0x5be0_cd19_137e_2179
    ]

    /// Computes an unkeyed BLAKE2b digest (RFC 7693) of `message` with
    /// `outputLength` (`1...64` bytes); returns empty if out of range.
    package static func blake2b(_ message: [UInt8], outputLength: Int = 64) -> [UInt8] {
        guard (1...64).contains(outputLength) else { return [] }
        var state = blake2bIV
        state[0] ^= 0x0101_0000 ^ UInt64(outputLength)

        var block = [UInt8](repeating: 0, count: 128)
        var counter: UInt64 = 0
        var offset = 0
        while message.count - offset > 128 {
            for i in 0..<128 { block[i] = message[offset + i] }
            offset += 128
            counter &+= 128
            blake2bCompress(&state, block: block, counter: counter, isLast: false)
        }
        let remaining = message.count - offset
        for i in 0..<remaining { block[i] = message[offset + i] }
        for i in remaining..<128 { block[i] = 0 }
        counter &+= UInt64(remaining)
        blake2bCompress(&state, block: block, counter: counter, isLast: true)

        var out: [UInt8] = []
        out.reserveCapacity(64)
        for word in state { withUnsafeBytes(of: word.littleEndian) { out.append(contentsOf: $0) } }
        return Array(out.prefix(outputLength))
    }

    /// BLAKE2b compression function `F` (RFC 7693 §3.2).
    private static func blake2bCompress(_ h: inout [UInt64], block: [UInt8], counter: UInt64, isLast: Bool) {
        let m = (0..<16).map { block.littleEndianWord64(at: $0 * 8) }
        var v0 = h[0], v1 = h[1], v2 = h[2], v3 = h[3], v4 = h[4], v5 = h[5], v6 = h[6], v7 = h[7]
        var v8 = blake2bIV[0], v9 = blake2bIV[1], v10 = blake2bIV[2], v11 = blake2bIV[3]
        var v12 = blake2bIV[4] ^ counter, v13 = blake2bIV[5]
        var v14 = isLast ? ~blake2bIV[6] : blake2bIV[6], v15 = blake2bIV[7]

        for round in 0..<12 {
            let s = Blake2.sigmaRows[round % 10]
            blake2bMix(&v0, &v4, &v8, &v12, m[s[0]], m[s[1]])
            blake2bMix(&v1, &v5, &v9, &v13, m[s[2]], m[s[3]])
            blake2bMix(&v2, &v6, &v10, &v14, m[s[4]], m[s[5]])
            blake2bMix(&v3, &v7, &v11, &v15, m[s[6]], m[s[7]])
            blake2bMix(&v0, &v5, &v10, &v15, m[s[8]], m[s[9]])
            blake2bMix(&v1, &v6, &v11, &v12, m[s[10]], m[s[11]])
            blake2bMix(&v2, &v7, &v8, &v13, m[s[12]], m[s[13]])
            blake2bMix(&v3, &v4, &v9, &v14, m[s[14]], m[s[15]])
        }
        h[0] ^= v0 ^ v8; h[1] ^= v1 ^ v9; h[2] ^= v2 ^ v10; h[3] ^= v3 ^ v11
        h[4] ^= v4 ^ v12; h[5] ^= v5 ^ v13; h[6] ^= v6 ^ v14; h[7] ^= v7 ^ v15
    }

    /// BLAKE2b mixing function `G` (RFC 7693 §3.1).
    @inline(__always)
    private static func blake2bMix(
        _ a: inout UInt64, _ b: inout UInt64, _ c: inout UInt64, _ d: inout UInt64, _ x: UInt64, _ y: UInt64
    ) {
        a = a &+ b &+ x; d = rotateRight(d ^ a, by: 32)
        c = c &+ d;      b = rotateRight(b ^ c, by: 24)
        a = a &+ b &+ y; d = rotateRight(d ^ a, by: 16)
        c = c &+ d;      b = rotateRight(b ^ c, by: 63)
    }

    /// Rotates a 64-bit word right by `bits` (`1...63`).
    @inline(__always)
    private static func rotateRight(_ value: UInt64, by bits: UInt64) -> UInt64 {
        (value >> bits) | (value << (64 &- bits))
    }
}
