import Foundation

// PPMd variant H decoding, as RAR 3 and 4 use it for text ("best" method).
// Ported from rardecode (github.com/nwaples/rardecode v2.4.6, BSD 2-clause,
// Nicholas Waples): `ppm_model.go`, the `rangeCoder`, `see2Context`, and
// `model` types. The algorithm is Dmitry Shkarin's PPMd var.H.
//
// Every symbol a stream can hold leads the model through this code, so each
// loop is bounded by a count the model holds, never by what memory says, and
// each division checks its divisor: no stream can trap or hang it.

// MARK: - The input

/// Where the range decoder takes its bytes from.
package protocol PPMdByteSource {
    /// The next whole byte of the packed stream; throws when none is left.
    mutating func readByte() throws -> UInt8
}

/// RAR 3 reads its PPMd blocks' bytes through the bit reader, which is at a
/// byte boundary whenever a block starts.
extension RARBitReader: PPMdByteSource {}

// MARK: - The range decoder

/// The range decoder a PPMd variant H model reads its symbols through. RAR 3
/// and 4, and 7z (FMT60), use the same model and differ only here, as
/// 7-Zip's own `IPpmd7_RangeDec` says (C/Ppmd7.h; Igor Pavlov, public domain).
package protocol PPMdRangeDecoder {
    /// An unprimed decoder for a model whose first block has not arrived.
    init()
    /// Where the code lies within `scale` equal parts of the range.
    mutating func currentCount(scale: UInt32) throws -> UInt32
    /// Narrows the range to the parts `low..<high` of the scale last asked
    /// about, and takes in input.
    mutating func decode<Source: PPMdByteSource>(low: UInt32, high: UInt32, from source: inout Source) throws
    /// Decodes one bit that is 0 in `zeroCount` parts of `scale`.
    /// - Returns: whether the bit is 0.
    mutating func decodeZeroBit<Source: PPMdByteSource>(
        zeroCount: UInt32, scale: UInt32, from source: inout Source
    ) throws -> Bool
}

/// RAR's range decoder (rardecode's `rangeCoder`): it narrows a 32-bit
/// range by each symbol's share of its context's frequencies.
package struct RARRangeDecoder: PPMdRangeDecoder {
    /// The smallest range before more input is shifted in.
    private static let bottom: UInt32 = 1 << 15
    /// Above this, the top byte of the range is settled.
    private static let top: UInt32 = 1 << 24

    private var code: UInt32 = 0
    private var low: UInt32 = 0
    private var range: UInt32 = .max

    /// A decoder with nothing read, for a model no block has started.
    package init() {}

    /// A decoder primed with the stream's first four bytes.
    package init<Source: PPMdByteSource>(from source: inout Source) throws {
        for _ in 0..<4 {
            code = code << 8 | UInt32(try source.readByte())
        }
    }

    /// Where the code lies within `scale` equal parts of the range. A
    /// damaged stream can leave no range to divide, which is refused.
    package mutating func currentCount(scale: UInt32) throws -> UInt32 {
        guard scale > 0 else { throw RARError.damaged(.ppmModel) }
        range /= scale
        guard range > 0 else { throw RARError.damaged(.ppmModel) }
        return (code &- low) / range
    }

    /// Narrows the range to the parts `lowCount..<highCount` and shifts in
    /// input until the range is wide enough again (rardecode's `decode` and
    /// `normalize`). The loop ends when the range is wide or the input does.
    package mutating func decode<Source: PPMdByteSource>(
        low lowCount: UInt32, high highCount: UInt32, from source: inout Source
    ) throws {
        low = low &+ range &* lowCount
        range = range &* (highCount &- lowCount)
        while true {
            if low ^ (low &+ range) >= Self.top {
                if range >= Self.bottom { return }
                range = (0 &- low) & (Self.bottom - 1)
            }
            code = code << 8 | UInt32(try source.readByte())
            range <<= 8
            low <<= 8
        }
    }

    /// A bit, decoded as a symbol of two (rardecode's `decodeBinSymbol`).
    package mutating func decodeZeroBit<Source: PPMdByteSource>(
        zeroCount: UInt32, scale: UInt32, from source: inout Source
    ) throws -> Bool {
        if try currentCount(scale: scale) < zeroCount {
            try decode(low: 0, high: zeroCount, from: &source)
            return true
        }
        try decode(low: zeroCount, high: scale, from: &source)
        return false
    }
}

// MARK: - Escape estimation

/// One adaptive estimate of how often a masked context escapes (rardecode's
/// `see2Context`).
private struct RARPPMdEscapeEstimate {
    var sum: UInt16
    var shift: UInt8
    var count: UInt8

    /// The estimate every context of one size class starts with.
    init(initial: UInt16) {
        sum = initial << (PPMd.periodBits - 4)
        shift = UInt8(PPMd.periodBits - 4)
        count = 4
    }

    /// The escape frequency to use now, at least 1; takes it off the sum.
    mutating func mean() -> UInt32 {
        let mean = sum >> UInt16(shift)
        guard mean != 0 else { return 1 }
        sum -= mean
        return UInt32(mean)
    }

    /// Counts one symbol found without escaping, and doubles the sum's
    /// precision every few.
    mutating func update() {
        guard shift < PPMd.periodBits else { return }
        count &-= 1
        if count == 0 {
            sum = sum &+ sum
            count = UInt8(truncatingIfNeeded: 3 << Int(shift))
            shift += 1
        }
    }
}

// MARK: - The model

/// Constants and lookup tables shared by both range decoders.
package enum PPMd {
    /// The largest model memory a stream may declare, in megabytes. One
    /// byte declares it, so 256 is also the most the format can say.
    package static let memoryLimitMegabytes = 256
    /// The memory of a model no stream has sized yet (rardecode's
    /// `newPPM29Decoder`).
    package static let defaultMegabytes = 1

    fileprivate static let maxFrequency = 124
    fileprivate static let intBits = 7
    fileprivate static let periodBits = 7
    fileprivate static let binaryScale = 1 << (intBits + periodBits)

    /// How fast a binary context's escape estimate starts, by its value.
    fileprivate static let escapeExponents: [UInt8] = [25, 14, 9, 7, 5, 5, 4, 4, 4, 3, 3, 3, 2, 2, 2, 2]
    /// The starting escape probabilities of the binary contexts.
    fileprivate static let initialBinaryEscapes: [Int] = [
        0x3CDD, 0x1F3F, 0x59BF, 0x48F3, 0x64A1, 0x5ABC, 0x6632, 0x6051
    ]
    /// The escape-estimate row for a count of unmasked states, less one.
    fileprivate static let countToEstimateRow: [Int] = {
        var table = [Int](repeating: 0, count: 256)
        var row = 0
        var left = 0
        for index in table.indices {
            table[index] = row
            if left <= 3 {
                row += 1
                left = row
            } else {
                left -= 1
            }
        }
        return table
    }()
    /// The binary-estimate column offset for the suffix's state count, less
    /// one.
    fileprivate static let countToBinaryColumn: [Int] = (0..<256).map { $0 < 2 ? 2 * $0 : ($0 < 11 ? 4 : 6) }
    fileprivate static let estimateRows = 25, estimateColumns = 16
    fileprivate static let binaryRows = 128, binaryColumns = 64
}

/// The PPMd variant H model: it predicts each byte from the bytes before it
/// and decodes it with the range decoder (rardecode's `model`).
///
/// A context is a run of preceding bytes; its states are the bytes seen
/// after it, with frequencies. Decoding tries the longest context and falls
/// back ("escapes") to shorter ones, then teaches every context it passed.
package struct PPMdModel<Coder: PPMdRangeDecoder> {
    /// Store the concrete coder so each symbol can be decoded without a protocol lookup.
    private var coder = Coder()
    /// The memory; nil until a block sizes it or the first byte is asked for.
    private var allocator: PPMdAllocator?
    /// The bytes of memory the model holds now; 0 before any.
    package private(set) var memoryBytes = 0
    /// The megabytes of memory the model holds now; 0 before any.
    package var megabytes: Int { memoryBytes >> 20 }
    /// The most megabytes this model accepts.
    private let memoryLimit: Int

    /// The longest context, in bytes.
    private var maxOrder = 2
    /// How many orders below `maxOrder` the current context is.
    private var orderFall = 0
    private var initialRunLength = 0
    /// Grows with each run of well-predicted symbols.
    private var runLength = 0
    private var previousSuccess = 0
    /// The value in `symbolMask` that means "masked in this symbol".
    private var escapeCount: UInt8 = 1
    private var previousSymbol: UInt8 = 0
    private var initialEscape: UInt8 = 0
    /// The current context; 0 when the model must restart.
    private var context = 0
    /// Which symbols the contexts already tried have ruled out.
    private var symbolMask = [UInt8](repeating: 0, count: 256)
    /// Escape probabilities of the binary contexts, 128 rows of 64.
    private var binaryEstimates = [UInt16](repeating: 0, count: PPMd.binaryRows * PPMd.binaryColumns)
    /// Escape estimates of the masked contexts, 25 rows of 16.
    private var escapeEstimates = [RARPPMdEscapeEstimate](
        repeating: RARPPMdEscapeEstimate(initial: 0), count: PPMd.estimateRows * PPMd.estimateColumns
    )
    /// Scratch: the unmasked states of the context being decoded.
    private var unmasked = [Int](repeating: 0, count: 256)

    /// A model that accepts streams declaring up to `memoryLimit` megabytes.
    package init(memoryLimitMegabytes memoryLimit: Int = PPMd.memoryLimitMegabytes) {
        self.memoryLimit = memoryLimit
    }

    // MARK: Starting a block

    /// Starts a PPMd block: primes the range decoder from `source`, and for
    /// a block that resets the model, sizes its memory (rardecode's
    /// `model.init`). A declared memory over the limit is refused before
    /// anything is allocated.
    package mutating func start<Source: PPMdByteSource>(
        from source: inout Source, reset: Bool, maxOrder order: Int, megabytes declared: Int
    ) throws where Coder == RARRangeDecoder {
        coder = try RARRangeDecoder(from: &source)
        guard reset else { return }
        guard declared >= 1, declared <= memoryLimit else {
            throw RARError.tooLarge(.dictionary)
        }
        try prepare(maxOrder: order, memoryBytes: declared << 20)
    }

    /// Starts a 7z PPMd stream (FMT60), whose model is this one read
    /// through `coder`, 7z's own range decoder, already primed: sizes the
    /// memory in bytes, as 7z declares it. The caller bounds `memoryBytes`.
    package mutating func start(coder: Coder, maxOrder order: Int, memoryBytes: Int) throws {
        self.coder = coder
        try prepare(maxOrder: order, memoryBytes: memoryBytes)
    }

    /// Sizes the memory and readies the model to restart with contexts of
    /// up to `order` bytes.
    private mutating func prepare(maxOrder order: Int, memoryBytes wanted: Int) throws {
        guard order >= 2 else { throw RARError.damaged(.ppmModel) }
        try allocate(bytes: wanted)
        maxOrder = order
        previousSymbol = 0
        context = 0
    }

    /// Makes the allocator for `wanted` bytes, keeping the one in hand when
    /// it is already that size.
    private mutating func allocate(bytes wanted: Int) throws {
        if allocator != nil, memoryBytes == wanted { return }
        allocator = nil
        guard let made = PPMdAllocator(bytes: wanted) else {
            throw RARError.tooLarge(.dictionary)
        }
        allocator = made
        memoryBytes = wanted
    }

    /// Empties the model back to one context that holds every byte once
    /// (rardecode's `model.restart`).
    private mutating func restart(_ memory: inout PPMdAllocator) throws {
        for index in symbolMask.indices { symbolMask[index] = 0 }
        escapeCount = 1
        initialRunLength = -min(maxOrder, 12) - 1
        orderFall = maxOrder
        runLength = initialRunLength
        previousSuccess = 0

        memory.restart()
        context = memory.newContext(stateCount: 256)
        guard context != 0 else { throw RARError.damaged(.ppmModel) }
        memory.setSummedFrequency(context, 257)
        let first = memory.states(context).first
        for symbol in 0..<256 {
            memory.setState(first + symbol, RARPPMdState(symbol: UInt8(symbol), frequency: 1, successor: 0))
        }

        for row in 0..<PPMd.binaryRows {
            for (column, escape) in PPMd.initialBinaryEscapes.enumerated() {
                let value = UInt16(PPMd.binaryScale - escape / (row + 2))
                for index in stride(from: column, to: PPMd.binaryColumns, by: PPMd.initialBinaryEscapes.count) {
                    binaryEstimates[row * PPMd.binaryColumns + index] = value
                }
            }
        }
        for row in 0..<PPMd.estimateRows {
            let estimate = RARPPMdEscapeEstimate(initial: UInt16(5 * row + 10))
            for column in 0..<PPMd.estimateColumns {
                escapeEstimates[row * PPMd.estimateColumns + column] = estimate
            }
        }
    }

    // MARK: Decoding a byte

    /// Decodes the next byte (rardecode's `model.ReadByte`). Throws when
    /// the stream ends or cannot be a PPMd stream.
    package mutating func decodeByte<Source: PPMdByteSource>(from source: inout Source) throws -> UInt8 {
        if allocator == nil { try allocate(bytes: PPMd.defaultMegabytes << 20) }
        // The allocator leaves the model while a byte is decoded, so its
        // heap is never copied; it comes back whatever happens.
        guard var memory = allocator else { throw RARError.damaged(.ppmModel) }
        allocator = nil
        defer { allocator = memory }

        if context == 0 { try restart(&memory) }
        var minContext = context
        let maxContext = context
        var found: Int?
        if memory.stateCount(minContext) == 1 {
            found = try decodeBinarySymbol(minContext, &memory, from: &source)
        } else {
            found = try decodeFirstSymbol(minContext, &memory, from: &source)
        }
        // Each escape moves to a shorter context with more states, so this
        // loop ends within the model's order.
        while found == nil {
            let masked = memory.stateCount(minContext)
            var steps = 0
            repeat {
                orderFall += 1
                minContext = memory.suffix(minContext)
                steps += 1
                guard minContext > 0, steps <= 256 else { throw RARError.damaged(.ppmModel) }
            } while memory.stateCount(minContext) == masked
            found = try decodeMaskedSymbol(minContext, masked: masked, &memory, from: &source)
        }
        guard let state = found, !memory.heap.isDamaged else { throw RARError.damaged(.ppmModel) }

        let symbol = memory.symbol(state)
        context = try update(minContext: minContext, maxContext: maxContext, state: state, &memory)
        previousSymbol = symbol
        guard !memory.heap.isDamaged else { throw RARError.damaged(.ppmModel) }
        return symbol
    }

    /// Decodes in a context of one state: its symbol, or an escape
    /// (rardecode's `decodeBinSymbol`). Returns the state, or nil.
    private mutating func decodeBinarySymbol<Source: PPMdByteSource>(
        _ context: Int, _ memory: inout PPMdAllocator, from source: inout Source
    ) throws -> Int? {
        let state = context + 1
        let symbol = memory.symbol(state)
        let frequency = Int(memory.frequency(state))
        guard frequency >= 1, frequency <= PPMd.binaryRows else { throw RARError.damaged(.ppmModel) }

        let suffixCount = memory.stateCount(memory.suffix(context))
        var column = previousSuccess + PPMd.countToBinaryColumn[suffixCount - 1] + ((runLength >> 26) & 0x20)
        if previousSymbol >= 64 { column += 8 }
        if symbol >= 64 { column += 16 }
        let index = (frequency - 1) * PPMd.binaryColumns + column
        let estimate = Int(binaryEstimates[index])
        let mean = (estimate + (1 << (PPMd.periodBits - 2))) >> PPMd.periodBits

        if try coder.decodeZeroBit(zeroCount: UInt32(estimate), scale: UInt32(PPMd.binaryScale), from: &source) {
            if frequency < 128 { memory.setFrequency(state, UInt8(frequency + 1)) }
            binaryEstimates[index] = UInt16(truncatingIfNeeded: estimate + (1 << PPMd.intBits) - mean)
            previousSuccess = 1
            runLength += 1
            return state
        }
        let lowered = max(estimate - mean, 0)
        binaryEstimates[index] = UInt16(lowered)
        initialEscape = PPMd.escapeExponents[min(lowered >> 10, PPMd.escapeExponents.count - 1)]
        symbolMask[Int(symbol)] = escapeCount
        previousSuccess = 0
        return nil
    }

    /// Decodes in a context of several states with none masked (rardecode's
    /// `decodeSymbol1`). Returns the state, or nil for an escape.
    private mutating func decodeFirstSymbol<Source: PPMdByteSource>(
        _ context: Int, _ memory: inout PPMdAllocator, from source: inout Source
    ) throws -> Int? {
        let (first, stateCount) = memory.states(context)
        let scale = UInt32(memory.summedFrequency(context))
        let count = try coder.currentCount(scale: scale)
        previousSuccess = 0

        var high: UInt32 = 0
        for offset in 0..<stateCount {
            var state = first + offset
            let frequency = memory.frequency(state)
            high += UInt32(frequency)
            if high <= count { continue }

            try coder.decode(low: high - UInt32(frequency), high: high, from: &source)
            memory.setFrequency(state, frequency &+ 4)
            memory.setSummedFrequency(context, UInt16(truncatingIfNeeded: scale + 4))
            if offset == 0 {
                if 2 * high > scale {
                    previousSuccess = 1
                    runLength += 1
                }
            } else {
                // Keep the states sorted by frequency, one step at a time.
                if memory.frequency(state) <= memory.frequency(state - 1) { return state }
                memory.swapStates(state - 1, state)
                state -= 1
            }
            return try rescale(context, state, &memory)
        }

        // An escape: no state here is the symbol, so mask them all.
        for offset in 0..<stateCount {
            symbolMask[Int(memory.symbol(first + offset))] = escapeCount
        }
        try coder.decode(low: high, high: scale, from: &source)
        return nil
    }

    /// The escape estimate for a context with `masked` of its states ruled
    /// out, as an index into `escapeEstimates`; nil for the context of all
    /// 256 symbols, which never escapes (rardecode's `makeEscFreq`).
    private func escapeEstimateIndex(_ context: Int, masked: Int, _ memory: PPMdAllocator) throws -> Int? {
        let stateCount = memory.stateCount(context)
        if stateCount == 256 { return nil }
        let unmaskedCount = stateCount - masked
        guard unmaskedCount >= 1 else { throw RARError.damaged(.ppmModel) }

        var column = previousSymbol >= 64 ? 8 : 0
        if unmaskedCount < memory.stateCount(memory.suffix(context)) - stateCount { column += 1 }
        if Int(memory.summedFrequency(context)) < 11 * stateCount { column += 2 }
        if masked > unmaskedCount { column += 4 }
        return PPMd.countToEstimateRow[unmaskedCount - 1] * PPMd.estimateColumns + column
    }

    /// Decodes in a shorter context after an escape, among the states the
    /// longer contexts did not rule out (rardecode's `decodeSymbol2`).
    /// Returns the state, or nil for another escape.
    private mutating func decodeMaskedSymbol<Source: PPMdByteSource>(
        _ context: Int, masked: Int, _ memory: inout PPMdAllocator, from source: inout Source
    ) throws -> Int? {
        let estimateIndex = try escapeEstimateIndex(context, masked: masked, memory)
        var scale: UInt32 = 1
        if let estimateIndex { scale = escapeEstimates[estimateIndex].mean() }

        // List the unmasked states and add up their frequencies.
        let (first, stateCount) = memory.states(context)
        let unmaskedCount = stateCount - masked
        guard unmaskedCount >= 1 else { throw RARError.damaged(.ppmModel) }
        var offset = 0
        var high: UInt32 = 0
        for slot in 0..<unmaskedCount {
            while offset < stateCount, symbolMask[Int(memory.symbol(first + offset))] == escapeCount {
                offset += 1
            }
            guard offset < stateCount else { throw RARError.damaged(.ppmModel) }
            high += UInt32(memory.frequency(first + offset))
            unmasked[slot] = first + offset
            offset += 1
        }

        scale += high
        let count = try coder.currentCount(scale: scale)
        guard count < scale else { throw RARError.damaged(.ppmModel) }

        if count >= high {
            // Another escape: these states are ruled out too.
            try coder.decode(low: high, high: scale, from: &source)
            if let estimateIndex {
                escapeEstimates[estimateIndex].sum &+= UInt16(truncatingIfNeeded: scale)
            }
            for slot in 0..<unmaskedCount {
                symbolMask[Int(memory.symbol(unmasked[slot]))] = escapeCount
            }
            return nil
        }

        var slot = 0
        high = UInt32(memory.frequency(unmasked[0]))
        while high <= count {
            slot += 1
            guard slot < unmaskedCount else { throw RARError.damaged(.ppmModel) }
            high += UInt32(memory.frequency(unmasked[slot]))
        }
        let state = unmasked[slot]
        let frequency = memory.frequency(state)
        try coder.decode(low: high - UInt32(frequency), high: high, from: &source)
        if let estimateIndex { escapeEstimates[estimateIndex].update() }

        escapeCount &+= 1
        runLength = initialRunLength
        memory.setFrequency(state, frequency &+ 4)
        memory.addToSummedFrequency(context, 4)
        return try rescale(context, state, &memory)
    }

    // MARK: Teaching the model

    /// Halves a context's frequencies once the state just decoded passes
    /// the limit, drops the states that reach zero, and returns where that
    /// state now is (rardecode's `rescale`).
    private mutating func rescale(_ context: Int, _ state: Int, _ memory: inout PPMdAllocator) throws -> Int {
        guard Int(memory.frequency(state)) > PPMd.maxFrequency else { return state }
        memory.setFrequency(state, memory.frequency(state) &+ 4)
        var (first, stateCount) = memory.states(context)
        var escapeFrequency = memory.summedFrequency(context) &+ 4
        var summed: UInt16 = 0

        for offset in 0..<stateCount {
            var frequency = memory.frequency(first + offset)
            escapeFrequency &-= UInt16(frequency)
            if orderFall != 0 { frequency &+= 1 }
            frequency >>= 1
            summed &+= UInt16(frequency)
            memory.setFrequency(first + offset, frequency)

            // Insert the state among the ones before it, largest first.
            if offset == 0 || frequency <= memory.frequency(first + offset - 1) { continue }
            var slot = offset - 1
            while slot > 0, frequency > memory.frequency(first + slot - 1) { slot -= 1 }
            let moved = memory.state(first + offset)
            memory.moveStates(from: first + slot, to: first + slot + 1, count: offset - slot)
            memory.setState(first + slot, moved)
        }

        // Drop the states at the end whose frequency fell to zero.
        var last = stateCount - 1
        while last > 0, memory.frequency(first + last) == 0 {
            last -= 1
            escapeFrequency &+= 1
        }
        guard memory.frequency(first + last) != 0 else { throw RARError.damaged(.ppmModel) }
        if last != stateCount - 1 {
            first = memory.shrinkStates(context, first: first, count: stateCount, to: last + 1)
            stateCount = last + 1
        }
        if last == 0 {
            // One state is left: fold the escape frequency into it.
            var frequency = memory.frequency(first)
            repeat {
                frequency -= frequency >> 1
                escapeFrequency >>= 1
            } while escapeFrequency > 1
            memory.setFrequency(first, frequency)
            return first
        }
        summed &+= escapeFrequency &- (escapeFrequency >> 1)
        memory.setSummedFrequency(context, summed)
        return first
    }

    /// Makes the contexts that `state`'s successor must pass through, from
    /// `context` down its suffixes, and returns the longest; 0 when the
    /// memory is spent (rardecode's `createSuccessors`). `suffixState` is
    /// the matching state in `context`'s suffix when the caller found it.
    private mutating func createSuccessors(
        _ context: Int, state: Int, suffixState: Int?, _ memory: inout PPMdAllocator
    ) throws -> Int {
        var context = context
        var suffixState = suffixState
        let symbol = memory.symbol(state)
        let successor = memory.successor(state)
        // The states whose successors the new contexts will become.
        var pending: [Int] = []
        if orderFall != 0 { pending.append(state) }

        var suffix = memory.suffix(context)
        while suffix > 0 {
            context = suffix
            let matching = suffixState ?? memory.findState(context, symbol: symbol)
            suffixState = nil
            if memory.successor(matching) != successor {
                context = max(memory.successor(matching), 0)
                break
            }
            pending.append(matching)
            // A chain of suffixes is never longer than the model's order.
            guard pending.count <= 256 else { throw RARError.damaged(.ppmModel) }
            suffix = memory.suffix(context)
        }
        if pending.isEmpty { return context }

        // The first state of every new context: the byte that followed.
        var up = RARPPMdState(symbol: memory.textByte(successor), frequency: 0, successor: successor - 1)
        let (first, stateCount) = memory.states(context)
        if stateCount > 1 {
            let known = memory.findState(context, symbol: up.symbol)
            let frequency = (Int(memory.frequency(known)) - 1) & 0xFFFF
            let others = (Int(memory.summedFrequency(context)) - stateCount - frequency) & 0xFFFF
            if 2 * frequency <= others {
                up.frequency = 5 * frequency > others ? 2 : 1
            } else {
                guard others > 0 else { throw RARError.damaged(.ppmModel) }
                up.frequency = UInt8(truncatingIfNeeded: 1 + (2 * frequency + 3 * others - 1) / (2 * others))
            }
        } else {
            up.frequency = memory.frequency(first)
        }

        for waiting in pending.reversed() {
            context = memory.newContext(up, suffix: context)
            if context == 0 { return 0 }
            memory.setSuccessor(waiting, context)
        }
        return context
    }

    /// Teaches the model the symbol just decoded: raises its frequency in
    /// the suffix, adds it to every context that escaped, and returns the
    /// context for the next byte, or 0 when the memory is spent and the
    /// model must restart (rardecode's `model.update`).
    private mutating func update(
        minContext: Int, maxContext: Int, state: Int, _ memory: inout PPMdAllocator
    ) throws -> Int {
        if orderFall == 0, memory.successor(state) > 0 { return memory.successor(state) }
        if escapeCount == 0 {
            escapeCount = 1
            for index in symbolMask.indices { symbolMask[index] = 0 }
        }
        let symbol = memory.symbol(state)

        // The same symbol's state in the suffix context grows too.
        var suffixState: Int?
        let suffix = memory.suffix(minContext)
        if Int(memory.frequency(state)) < PPMd.maxFrequency / 4, suffix > 0 {
            let (first, stateCount) = memory.states(suffix)
            var found = first
            if stateCount > 1 {
                let last = first + stateCount - 1
                while found < last, memory.symbol(found) != symbol { found += 1 }
                guard memory.symbol(found) == symbol else { throw RARError.damaged(.ppmModel) }
                if found > first, memory.frequency(found) >= memory.frequency(found - 1) {
                    memory.swapStates(found - 1, found)
                    found -= 1
                }
                if Int(memory.frequency(found)) < PPMd.maxFrequency - 9 {
                    memory.setFrequency(found, memory.frequency(found) + 2)
                    memory.addToSummedFrequency(suffix, 2)
                }
            } else if memory.frequency(found) < 32 {
                memory.setFrequency(found, memory.frequency(found) + 1)
            }
            suffixState = found
        }

        if orderFall == 0 {
            let next = try createSuccessors(minContext, state: state, suffixState: suffixState, &memory)
            memory.setSuccessor(state, next)
            return next
        }

        var successor = memory.pushByte(symbol)
        if successor == 0 { return 0 }

        var next = 0
        if memory.successor(state) == 0 {
            memory.setSuccessor(state, successor)
            next = minContext
        } else {
            if memory.successor(state) > 0 {
                next = memory.successor(state)
            } else {
                next = try createSuccessors(minContext, state: state, suffixState: suffixState, &memory)
                if next == 0 { return 0 }
            }
            orderFall -= 1
            if orderFall == 0 {
                successor = next
                if maxContext != minContext { memory.popByte() }
            }
        }

        // Add the symbol to each context that escaped on the way down.
        let minCount = memory.stateCount(minContext)
        let stateFrequency = Int(memory.frequency(state))
        let others = Int(memory.summedFrequency(minContext)) - minCount - ((stateFrequency - 1) & 0xFF)
        var context = maxContext
        var steps = 0
        while context != minContext {
            steps += 1
            guard context > 0, steps <= 256 else { throw RARError.damaged(.ppmModel) }
            guard let (first, stateCount) = memory.expandStates(context) else { return 0 }
            let oldCount = stateCount - 1
            var summed: UInt16 = 0
            if oldCount != 1 {
                summed = memory.summedFrequency(context)
                if 4 * oldCount <= minCount, Int(summed) <= 8 * oldCount { summed &+= 2 }
                if 2 * oldCount < minCount { summed &+= 1 }
            } else {
                // The context's one state leaves it for a block of two.
                var frequency = Int(memory.frequency(first))
                frequency = frequency < PPMd.maxFrequency / 4 - 1 ? frequency * 2 : PPMd.maxFrequency - 4
                memory.setFrequency(first, UInt8(frequency))
                summed = UInt16(frequency + Int(initialEscape) + (minCount > 3 ? 1 : 0))
            }

            // The new state's frequency, by how sure the shorter context was.
            let weight = 2 * stateFrequency * Int(summed &+ 6)
            let total = others + Int(summed)
            var frequency: UInt8 = 0
            if weight >= 6 * total {
                frequency = weight >= 15 * total ? 7 : (weight >= 12 * total ? 6 : (weight >= 9 * total ? 5 : 4))
                summed &+= UInt16(frequency)
            } else {
                frequency = weight >= 4 * total ? 3 : (weight > total ? 2 : 1)
                summed &+= 3
            }
            memory.setState(
                first + stateCount - 1, RARPPMdState(symbol: symbol, frequency: frequency, successor: successor)
            )
            memory.setSummedFrequency(context, summed)
            context = memory.suffix(context)
        }
        return next
    }
}
