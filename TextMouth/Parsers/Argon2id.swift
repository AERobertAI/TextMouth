import Foundation
import TextMouthBase

// MARK: - BLAKE2b (RFC 7693) and Argon2id (RFC 9106)

/// BLAKE2b (RFC 7693) and Argon2id (RFC 9106, version 0x13) for opening
/// OpenDocument files protected with LibreOffice's newer encryption (FU138).
///
/// The memory matrix is kept as one flat `[UInt64]` allocated inside
/// `derive(...)`, so large buffers (such as LibreOffice's 64 MiB) are freed at
/// once when key derivation finishes or stops on cancellation.
package enum Argon2id {

    /// Why key derivation was refused before doing work.
    package enum Failure: Error, Equatable, SelfDescribingCase {
        /// A parameter falls outside RFC 9106's minimums or TextMouth's safety
        /// bounds (memory, lanes, passes, salt length, or output length).
        case unsupported
    }

    // MARK: Limits

    /// Maximum memory in KiB accepted from an untrusted file (256 MiB).
    package static let maxMemoryKiB = 256 * 1024
    /// Maximum parallelism (lanes) accepted from an untrusted file.
    package static let maxLanes = 16
    /// Maximum number of passes (iterations) accepted from an untrusted file.
    package static let maxIterations = 10
    /// Smallest tag length RFC 9106 §3.1 permits.
    package static let minOutputLength = 4
    /// Largest tag length accepted here.
    package static let maxOutputLength = 1024
    /// Largest salt length accepted here.
    package static let maxSaltLength = 1024

    /// RFC 9106 version number (v1.3) and type identifier for Argon2id.
    private static let version: UInt32 = 0x13
    private static let typeArgon2id: UInt32 = 2
    /// Number of 64-bit words in one 1024-byte Argon2 block.
    private static let blockWords = 128
    /// Number of vertical synchronization slices per pass (RFC 9106 §3.4).
    private static let sliceCount = 4

    /// Whether the Argon2id parameters are within RFC 9106's minimums and
    /// TextMouth's upper bounds.
    package static func accepts(
        iterations: Int, memoryKiB: Int, lanes: Int, outputLength: Int = 32, saltLength: Int = 16
    ) -> Bool {
        (1...maxLanes).contains(lanes)
            && (1...maxIterations).contains(iterations)
            && (8 * lanes...maxMemoryKiB).contains(memoryKiB)
            && (minOutputLength...maxOutputLength).contains(outputLength)
            && (0...maxSaltLength).contains(saltLength)
    }

    // MARK: Argon2id Key Derivation (RFC 9106)

    /// Derives `outputLength` bytes using Argon2id (RFC 9106, v0x13).
    /// - Parameters:
    ///   - password: Input message `P` (for OpenDocument, the SHA-256/SHA-1 start key).
    ///   - salt: Nonce `S`.
    ///   - secret: Optional secret key `K` (empty for OpenDocument).
    ///   - associatedData: Optional associated data `X` (empty for OpenDocument).
    ///   - iterations: Number of passes `t` (`1...maxIterations`).
    ///   - memoryKiB: Memory size `m` in KiB (`8 * lanes...maxMemoryKiB`).
    ///   - lanes: Degree of parallelism `p` (`1...maxLanes`).
    ///   - outputLength: Tag length `T` in bytes (`4...maxOutputLength`).
    ///   - checkCancellation: Asked before allocation and between passes/slices;
    ///     by default checks Swift `Task.isCancelled` and `ImportCancellation`.
    /// - Throws: `Failure.unsupported`, `CancellationError`, `ImportCancelled`,
    ///   or what `checkCancellation` throws.
    package static func derive(
        password: [UInt8],
        salt: [UInt8],
        secret: [UInt8] = [],
        associatedData: [UInt8] = [],
        iterations: Int,
        memoryKiB: Int,
        lanes: Int,
        outputLength: Int,
        checkCancellation: () throws -> Void = defaultCancellationCheck
    ) throws -> [UInt8] {
        guard accepts(
            iterations: iterations, memoryKiB: memoryKiB, lanes: lanes,
            outputLength: outputLength, saltLength: salt.count
        ) else {
            throw Failure.unsupported
        }
        guard password.count <= Int(UInt32.max), secret.count <= Int(UInt32.max),
              associatedData.count <= Int(UInt32.max) else {
            throw Failure.unsupported
        }
        try checkCancellation()

        // Step 1 (RFC 9106 §3.2): initial 64-byte digest H_0.
        let h0 = initialHash(
            password: password, salt: salt, secret: secret, associatedData: associatedData,
            iterations: iterations, memoryKiB: memoryKiB, lanes: lanes, outputLength: outputLength
        )

        // Step 2: m' blocks rounded down to a multiple of 4 * p; q columns per lane.
        let segmentLength = memoryKiB / (sliceCount * lanes)
        let laneLength = segmentLength * sliceCount
        let blockCount = laneLength * lanes

        // Allocate the whole matrix in one contiguous array so the OS reclaims
        // it immediately when this function returns or throws.
        var memory = [UInt64](repeating: 0, count: blockCount * blockWords)

        // Steps 3 and 4: fill the first two blocks of every lane using H'^1024.
        var seed = h0 + [UInt8](repeating: 0, count: 8)
        for lane in 0..<lanes {
            writeLE32(UInt32(lane), to: &seed, at: 68)
            writeLE32(0, to: &seed, at: 64)
            let b0 = variableHash(seed, outputLength: 1024)
            storeBlock(b0, into: &memory, blockIndex: lane * laneLength)

            writeLE32(1, to: &seed, at: 64)
            let b1 = variableHash(seed, outputLength: 1024)
            storeBlock(b1, into: &memory, blockIndex: lane * laneLength + 1)
        }

        // Reusable scratch buffers for compression G and Argon2i index blocks.
        var workR = [UInt64](repeating: 0, count: blockWords)
        var workZ = [UInt64](repeating: 0, count: blockWords)
        var zeroBlock = [UInt64](repeating: 0, count: blockWords)
        var inputBlock = [UInt64](repeating: 0, count: blockWords)
        var addressBlock = [UInt64](repeating: 0, count: blockWords)

        // Steps 5 and 6: iterate passes, slices, lanes, and segment blocks.
        for pass in 0..<iterations {
            for slice in 0..<sliceCount {
                try checkCancellation()
                let dataIndependent = (pass == 0 && slice < 2)
                for lane in 0..<lanes {
                    fillSegment(
                        memory: &memory,
                        workR: &workR,
                        workZ: &workZ,
                        zeroBlock: &zeroBlock,
                        inputBlock: &inputBlock,
                        addressBlock: &addressBlock,
                        pass: pass,
                        slice: slice,
                        lane: lane,
                        iterations: iterations,
                        lanes: lanes,
                        blockCount: blockCount,
                        laneLength: laneLength,
                        segmentLength: segmentLength,
                        dataIndependent: dataIndependent
                    )
                }
            }
        }

        // Step 7: XOR the last block of every lane into C.
        var finalWords = [UInt64](repeating: 0, count: blockWords)
        for lane in 0..<lanes {
            let base = (lane * laneLength + laneLength - 1) * blockWords
            for i in 0..<blockWords {
                finalWords[i] ^= memory[base + i]
            }
        }

        // Step 8: compute the T-byte tag as H'^T(C).
        var finalBytes = [UInt8](repeating: 0, count: 1024)
        for i in 0..<blockWords {
            writeLE64(finalWords[i], to: &finalBytes, at: i * 8)
        }
        return variableHash(finalBytes, outputLength: outputLength)
    }

    /// Default cancellation check: stops when the enclosing Swift `Task` or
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
        appendLE32(UInt32(lanes), to: &buffer)
        appendLE32(UInt32(outputLength), to: &buffer)
        appendLE32(UInt32(memoryKiB), to: &buffer)
        appendLE32(UInt32(iterations), to: &buffer)
        appendLE32(version, to: &buffer)
        appendLE32(typeArgon2id, to: &buffer)
        appendLE32(UInt32(password.count), to: &buffer)
        buffer.append(contentsOf: password)
        appendLE32(UInt32(salt.count), to: &buffer)
        buffer.append(contentsOf: salt)
        appendLE32(UInt32(secret.count), to: &buffer)
        buffer.append(contentsOf: secret)
        appendLE32(UInt32(associatedData.count), to: &buffer)
        buffer.append(contentsOf: associatedData)
        return blake2b(buffer, outputLength: 64)
    }

    /// Fills one segment (lane × slice) of the memory matrix (RFC 9106 §3.4).
    private static func fillSegment(
        memory: inout [UInt64],
        workR: inout [UInt64],
        workZ: inout [UInt64],
        zeroBlock: inout [UInt64],
        inputBlock: inout [UInt64],
        addressBlock: inout [UInt64],
        pass: Int,
        slice: Int,
        lane: Int,
        iterations: Int,
        lanes: Int,
        blockCount: Int,
        laneLength: Int,
        segmentLength: Int,
        dataIndependent: Bool
    ) {
        if dataIndependent {
            for i in 0..<blockWords { inputBlock[i] = 0 }
            inputBlock[0] = UInt64(pass)
            inputBlock[1] = UInt64(lane)
            inputBlock[2] = UInt64(slice)
            inputBlock[3] = UInt64(blockCount)
            inputBlock[4] = UInt64(iterations)
            inputBlock[5] = UInt64(typeArgon2id)
            inputBlock[6] = 0
        }

        let startIndex = (pass == 0 && slice == 0) ? 2 : 0
        // In pass 0 slice 0, blocks 0 and 1 are prefilled, so the first
        // Argon2i address block (counter = 1) must be generated before index 2.
        if dataIndependent && startIndex > 0 && startIndex < segmentLength {
            nextAddresses(
                inputBlock: &inputBlock, zeroBlock: &zeroBlock,
                addressBlock: &addressBlock, workR: &workR, workZ: &workZ
            )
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
                    nextAddresses(
                        inputBlock: &inputBlock, zeroBlock: &zeroBlock,
                        addressBlock: &addressBlock, workR: &workR, workZ: &workZ
                    )
                }
                pseudoRand = addressBlock[slot]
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
                memory: &memory,
                prevBase: (laneBase + prevOffset) * blockWords,
                refBase: (refLane * laneLength + refIndex) * blockWords,
                destBase: (laneBase + currOffset) * blockWords,
                xorIntoDestination: pass > 0,
                workR: &workR,
                workZ: &workZ
            )

            prevOffset = currOffset
            currOffset += 1
        }
    }

    /// Generates the next 128 Argon2i `(J_1, J_2)` pairs (RFC 9106 §3.4.1.2).
    private static func nextAddresses(
        inputBlock: inout [UInt64],
        zeroBlock: inout [UInt64],
        addressBlock: inout [UInt64],
        workR: inout [UInt64],
        workZ: inout [UInt64]
    ) {
        inputBlock[6] &+= 1
        compressStandalone(x: zeroBlock, y: inputBlock, out: &addressBlock, workR: &workR, workZ: &workZ)
        let intermediate = addressBlock
        compressStandalone(x: zeroBlock, y: intermediate, out: &addressBlock, workR: &workR, workZ: &workZ)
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
            } else if sameLane {
                areaSize = slice * segmentLength + index - 1
            } else {
                areaSize = slice * segmentLength + (index == 0 ? -1 : 0)
            }
        } else if sameLane {
            areaSize = laneLength - segmentLength + index - 1
        } else {
            areaSize = laneLength - segmentLength + (index == 0 ? -1 : 0)
        }

        var relative = UInt64(j1)
        relative = (relative &* relative) >> 32
        relative = UInt64(areaSize) &- 1 &- ((UInt64(areaSize) &* relative) >> 32)

        let startPosition = (pass == 0 || slice == sliceCount - 1) ? 0 : (slice + 1) * segmentLength
        return (startPosition + Int(relative)) % laneLength
    }

    // MARK: Compression Function G (RFC 9106 §3.5–3.6)

    /// Computes `G(memory[prevBase], memory[refBase])` into `memory[destBase]`,
    /// XORing with the existing destination on passes after the first.
    private static func compress(
        memory: inout [UInt64],
        prevBase: Int,
        refBase: Int,
        destBase: Int,
        xorIntoDestination: Bool,
        workR: inout [UInt64],
        workZ: inout [UInt64]
    ) {
        for i in 0..<blockWords {
            let value = memory[prevBase + i] ^ memory[refBase + i]
            workR[i] = value
            workZ[i] = value
        }
        permuteMatrix(&workZ)
        if xorIntoDestination {
            for i in 0..<blockWords {
                memory[destBase + i] ^= workZ[i] ^ workR[i]
            }
        } else {
            for i in 0..<blockWords {
                memory[destBase + i] = workZ[i] ^ workR[i]
            }
        }
    }

    /// Computes `G(x, y)` into `out` for two standalone 128-word blocks.
    private static func compressStandalone(
        x: [UInt64], y: [UInt64], out: inout [UInt64], workR: inout [UInt64], workZ: inout [UInt64]
    ) {
        for i in 0..<blockWords {
            let value = x[i] ^ y[i]
            workR[i] = value
            workZ[i] = value
        }
        permuteMatrix(&workZ)
        for i in 0..<blockWords {
            out[i] = workZ[i] ^ workR[i]
        }
    }

    /// Applies permutation `P` to every row and then every column of an 8×8
    /// matrix of 16-byte registers stored in `z` (RFC 9106 §3.5 Figure 15).
    private static func permuteMatrix(_ z: inout [UInt64]) {
        // Row-wise: each row is 16 consecutive 64-bit words.
        for row in 0..<8 {
            let b = row * 16
            permuteGroup(&z, b, b + 1, b + 2, b + 3, b + 4, b + 5, b + 6, b + 7,
                         b + 8, b + 9, b + 10, b + 11, b + 12, b + 13, b + 14, b + 15)
        }
        // Column-wise: each column takes 8 pairs of 64-bit words strided by 16.
        for col in 0..<8 {
            let c = col * 2
            permuteGroup(&z, c, 1 + c, 16 + c, 17 + c, 32 + c, 33 + c, 48 + c, 49 + c,
                         64 + c, 65 + c, 80 + c, 81 + c, 96 + c, 97 + c, 112 + c, 113 + c)
        }
    }

    /// Loads 16 words from `z`, applies permutation `P` in local registers, and
    /// stores the results back to the same positions.
    @inline(__always)
    private static func permuteGroup(
        _ z: inout [UInt64],
        _ i0: Int, _ i1: Int, _ i2: Int, _ i3: Int,
        _ i4: Int, _ i5: Int, _ i6: Int, _ i7: Int,
        _ i8: Int, _ i9: Int, _ i10: Int, _ i11: Int,
        _ i12: Int, _ i13: Int, _ i14: Int, _ i15: Int
    ) {
        var v0 = z[i0], v1 = z[i1], v2 = z[i2], v3 = z[i3]
        var v4 = z[i4], v5 = z[i5], v6 = z[i6], v7 = z[i7]
        var v8 = z[i8], v9 = z[i9], v10 = z[i10], v11 = z[i11]
        var v12 = z[i12], v13 = z[i13], v14 = z[i14], v15 = z[i15]

        permute(
            &v0, &v1, &v2, &v3, &v4, &v5, &v6, &v7,
            &v8, &v9, &v10, &v11, &v12, &v13, &v14, &v15
        )

        z[i0] = v0; z[i1] = v1; z[i2] = v2; z[i3] = v3
        z[i4] = v4; z[i5] = v5; z[i6] = v6; z[i7] = v7
        z[i8] = v8; z[i9] = v9; z[i10] = v10; z[i11] = v11
        z[i12] = v12; z[i13] = v13; z[i14] = v14; z[i15] = v15
    }

    /// BLAKE2b-based permutation `P` over 16 64-bit words (RFC 9106 §3.6).
    @inline(__always)
    private static func permute(
        _ v0: inout UInt64, _ v1: inout UInt64, _ v2: inout UInt64, _ v3: inout UInt64,
        _ v4: inout UInt64, _ v5: inout UInt64, _ v6: inout UInt64, _ v7: inout UInt64,
        _ v8: inout UInt64, _ v9: inout UInt64, _ v10: inout UInt64, _ v11: inout UInt64,
        _ v12: inout UInt64, _ v13: inout UInt64, _ v14: inout UInt64, _ v15: inout UInt64
    ) {
        gb(&v0, &v4, &v8, &v12)
        gb(&v1, &v5, &v9, &v13)
        gb(&v2, &v6, &v10, &v14)
        gb(&v3, &v7, &v11, &v15)

        gb(&v0, &v5, &v10, &v15)
        gb(&v1, &v6, &v11, &v12)
        gb(&v2, &v7, &v8, &v13)
        gb(&v3, &v4, &v9, &v14)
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
        appendLE32(UInt32(outputLength), to: &prefixed)
        prefixed.append(contentsOf: input)

        if outputLength <= 64 {
            return blake2b(prefixed, outputLength: outputLength)
        }

        let rounds = ((outputLength + 31) / 32) - 2
        var result: [UInt8] = []
        result.reserveCapacity(outputLength)
        var block = blake2b(prefixed, outputLength: 64)
        result.append(contentsOf: block.prefix(32))
        for _ in 1..<rounds {
            block = blake2b(block, outputLength: 64)
            result.append(contentsOf: block.prefix(32))
        }
        let remainder = outputLength - 32 * rounds
        result.append(contentsOf: blake2b(block, outputLength: remainder))
        return result
    }

    // MARK: BLAKE2b (RFC 7693)

    /// BLAKE2b initialization vector (SHA-512 fractional square roots, RFC 7693 §2.6).
    private static let blake2bIV: [UInt64] = [
        0x6a09_e667_f3bc_c908, 0xbb67_ae85_84ca_a73b,
        0x3c6e_f372_fe94_f82b, 0xa54f_f53a_5f1d_36f1,
        0x510e_527f_ade6_82d1, 0x9b05_688c_2b3e_6c1f,
        0x1f83_d9ab_fb41_bd6b, 0x5be0_cd19_137e_2179
    ]

    /// BLAKE2b message word schedule (RFC 7693 §2.7).
    private static let blake2bSigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
    ]

    /// Computes a BLAKE2b digest (RFC 7693) of `message` with optional `key`
    /// (`0...64` bytes) and `outputLength` (`1...64` bytes); returns empty if
    /// those bounds are violated.
    package static func blake2b(_ message: [UInt8], key: [UInt8] = [], outputLength: Int = 64) -> [UInt8] {
        guard (1...64).contains(outputLength), key.count <= 64 else { return [] }
        var state = blake2bIV
        state[0] ^= 0x0101_0000 ^ (UInt64(key.count) << 8) ^ UInt64(outputLength)

        var block = [UInt8](repeating: 0, count: 128)
        var counter: UInt64 = 0

        // When a key is supplied, it occupies the first padded 128-byte block.
        if !key.isEmpty {
            for i in 0..<key.count { block[i] = key[i] }
            if message.isEmpty {
                blake2bCompress(&state, block: block, counter: 128, isLast: true)
                return blake2bOutput(state, length: outputLength)
            }
            counter = 128
            blake2bCompress(&state, block: block, counter: counter, isLast: false)
        }

        if message.isEmpty {
            for i in 0..<128 { block[i] = 0 }
            blake2bCompress(&state, block: block, counter: 0, isLast: true)
            return blake2bOutput(state, length: outputLength)
        }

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
        return blake2bOutput(state, length: outputLength)
    }

    /// BLAKE2b compression function `F` (RFC 7693 §3.2).
    private static func blake2bCompress(_ h: inout [UInt64], block: [UInt8], counter: UInt64, isLast: Bool) {
        var m = [UInt64](repeating: 0, count: 16)
        for i in 0..<16 { m[i] = readLE64(block, at: i * 8) }

        var v0 = h[0], v1 = h[1], v2 = h[2], v3 = h[3]
        var v4 = h[4], v5 = h[5], v6 = h[6], v7 = h[7]
        var v8 = blake2bIV[0], v9 = blake2bIV[1], v10 = blake2bIV[2], v11 = blake2bIV[3]
        var v12 = blake2bIV[4] ^ counter
        var v13 = blake2bIV[5]
        var v14 = isLast ? ~blake2bIV[6] : blake2bIV[6]
        var v15 = blake2bIV[7]

        for round in 0..<12 {
            let s = blake2bSigma[round % 10]
            blake2bMix(&v0, &v4, &v8, &v12, m[s[0]], m[s[1]])
            blake2bMix(&v1, &v5, &v9, &v13, m[s[2]], m[s[3]])
            blake2bMix(&v2, &v6, &v10, &v14, m[s[4]], m[s[5]])
            blake2bMix(&v3, &v7, &v11, &v15, m[s[6]], m[s[7]])
            blake2bMix(&v0, &v5, &v10, &v15, m[s[8]], m[s[9]])
            blake2bMix(&v1, &v6, &v11, &v12, m[s[10]], m[s[11]])
            blake2bMix(&v2, &v7, &v8, &v13, m[s[12]], m[s[13]])
            blake2bMix(&v3, &v4, &v9, &v14, m[s[14]], m[s[15]])
        }

        h[0] ^= v0 ^ v8
        h[1] ^= v1 ^ v9
        h[2] ^= v2 ^ v10
        h[3] ^= v3 ^ v11
        h[4] ^= v4 ^ v12
        h[5] ^= v5 ^ v13
        h[6] ^= v6 ^ v14
        h[7] ^= v7 ^ v15
    }

    /// BLAKE2b mixing function `G` (RFC 7693 §3.1).
    @inline(__always)
    private static func blake2bMix(
        _ a: inout UInt64, _ b: inout UInt64, _ c: inout UInt64, _ d: inout UInt64,
        _ x: UInt64, _ y: UInt64
    ) {
        a = a &+ b &+ x
        d = rotateRight(d ^ a, by: 32)
        c = c &+ d
        b = rotateRight(b ^ c, by: 24)
        a = a &+ b &+ y
        d = rotateRight(d ^ a, by: 16)
        c = c &+ d
        b = rotateRight(b ^ c, by: 63)
    }

    /// Serializes the first `length` bytes of the BLAKE2b state in little-endian order.
    private static func blake2bOutput(_ state: [UInt64], length: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: length)
        for i in 0..<length {
            out[i] = UInt8(truncatingIfNeeded: state[i / 8] >> ((i % 8) * 8))
        }
        return out
    }

    // MARK: Byte Helpers

    /// Rotates a 64-bit word right by `bits` (`1...63`).
    @inline(__always)
    private static func rotateRight(_ value: UInt64, by bits: UInt64) -> UInt64 {
        (value >> bits) | (value << (64 &- bits))
    }

    /// Stores a 1024-byte block as 128 little-endian 64-bit words in `memory`.
    private static func storeBlock(_ bytes: [UInt8], into memory: inout [UInt64], blockIndex: Int) {
        let base = blockIndex * blockWords
        for i in 0..<blockWords {
            memory[base + i] = readLE64(bytes, at: i * 8)
        }
    }

    /// Reads one little-endian 64-bit word from `bytes` starting at `offset`.
    @inline(__always)
    private static func readLE64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        UInt64(bytes[offset])
            | (UInt64(bytes[offset + 1]) << 8)
            | (UInt64(bytes[offset + 2]) << 16)
            | (UInt64(bytes[offset + 3]) << 24)
            | (UInt64(bytes[offset + 4]) << 32)
            | (UInt64(bytes[offset + 5]) << 40)
            | (UInt64(bytes[offset + 6]) << 48)
            | (UInt64(bytes[offset + 7]) << 56)
    }

    /// Writes `value` as four little-endian bytes at `offset` in `bytes`.
    private static func writeLE32(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8(truncatingIfNeeded: value)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
        bytes[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
        bytes[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
    }

    /// Appends `value` as four little-endian bytes to `bytes`.
    private static func appendLE32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    /// Writes `value` as eight little-endian bytes at `offset` in `bytes`.
    private static func writeLE64(_ value: UInt64, to bytes: inout [UInt8], at offset: Int) {
        for i in 0..<8 {
            bytes[offset + i] = UInt8(truncatingIfNeeded: value >> (i * 8))
        }
    }
}

// MARK: - The Error's Own Text

/// Case text for `SelfDescribingCase`, matching the other decryptor failures.
extension Argon2id.Failure {
    package var description: String {
        switch self {
        case .unsupported: return "unsupported"  // l10n: no (log text)
        }
    }
}
