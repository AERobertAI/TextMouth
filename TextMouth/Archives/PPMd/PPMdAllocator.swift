import Foundation

// PPMd variant H's memory, as RAR 3 and 4 use it. Ported from rardecode
// (github.com/nwaples/rardecode v2.4.6, BSD 2-clause, Nicholas Waples):
// `ppm_model.go`, the `subAllocator` type and the tables its `init` builds.
// The algorithm is Dmitry Shkarin's PPMd var.H.
//
// rardecode models the memory as a slice of 8-byte `state` structs and packs
// the text bytes into their fields. Here the memory is flat bytes with a
// state every 6 bytes (symbol, frequency, 32-bit successor), which is the
// same layout without the packing: byte position `p` of rardecode's text
// area is simply byte `p` here.

// MARK: - The tables

/// The fixed tables of PPMd variant H's sub-allocator (rardecode's package
/// `init` in `ppm_model.go`).
package enum RARPPMdTables {
    /// The bytes in one unit: one context, or two states.
    package static let unitSize = 12
    /// The bytes in one state: a symbol, a frequency, and a successor.
    package static let stateSize = 6
    /// The number of free lists; list `i` holds blocks of `indexToUnits[i]`
    /// units. List 0 is rardecode's unused block of no units.
    package static let indexCount = 39
    /// The largest block, in units, that a free list holds.
    package static let largestBlockUnits = 128

    /// The block size, in units, of each free list.
    package static let indexToUnits: [Int] = tables.indexToUnits
    /// The free list that serves a block of this many units (0...128),
    /// rounding up to the next size a list holds.
    package static let unitsToIndex: [Int] = tables.unitsToIndex

    /// Both allocator tables, built together as rardecode builds them: one
    /// list of no units, four that step by one unit, four by two, four by
    /// three, and twenty-six by four, up to 128 units.
    private static let tables: (indexToUnits: [Int], unitsToIndex: [Int]) = {
        var indexToUnits: [Int] = []
        var unitsToIndex = [Int](repeating: 0, count: largestBlockUnits + 1)
        var units = 0
        var nextUnits = 0
        for (step, count) in [1, 4, 4, 4, 26].enumerated() {
            for _ in 0..<count {
                units += step
                while nextUnits <= units {
                    unitsToIndex[nextUnits] = indexToUnits.count
                    nextUnits += 1
                }
                indexToUnits.append(units)
            }
        }
        return (indexToUnits, unitsToIndex)
    }()
}

// MARK: - The heap

/// The zeroed bytes a PPMd model lives in, with every read and write checked.
///
/// The bytes come from `calloc`, so a large heap costs only the pages the
/// model touches; a book that declares 256 MB and decodes a kilobyte uses a
/// few pages. No offset from the file reaches memory unchecked: an access
/// outside the heap reads zero, writes nothing, and sets `isDamaged`, which
/// the model turns into a refusal after the symbol in hand.
package final class RARPPMdHeap {
    /// The heap's size in bytes.
    package let byteCount: Int
    /// The heap's first byte.
    private let base: UnsafeMutableRawPointer
    /// Whether any access fell outside the heap, which only damaged or
    /// hostile data can cause.
    package var isDamaged: Bool { foundDamage }
    /// What `isDamaged` says. It is read twice for each byte decoded:
    /// private, so that the compiler sees every access and proves that no
    /// two overlap, where it would check for that each time.
    private var foundDamage = false

    /// A zeroed heap of `byteCount` bytes, or nil when the count is not
    /// positive or the memory is not to be had.
    package init?(byteCount: Int) {
        guard byteCount > 0, let memory = calloc(byteCount, 1) else { return nil }
        self.byteCount = byteCount
        base = memory
    }

    deinit {
        free(base)
    }

    /// Whether `count` bytes at `offset` lie inside the heap; marks the heap
    /// damaged when they don't.
    @inline(__always)
    private func holds(_ offset: Int, _ count: Int) -> Bool {
        if offset >= 0, count >= 0, offset <= byteCount - count { return true }
        foundDamage = true
        return false
    }

    /// The byte at `offset`, or 0 outside the heap.
    @inline(__always)
    package func byte(at offset: Int) -> UInt8 {
        guard holds(offset, 1) else { return 0 }
        return base.load(fromByteOffset: offset, as: UInt8.self)
    }

    /// Stores `value` at `offset`.
    @inline(__always)
    package func setByte(_ value: UInt8, at offset: Int) {
        guard holds(offset, 1) else { return }
        base.storeBytes(of: value, toByteOffset: offset, as: UInt8.self)
    }

    /// The little-endian 16-bit number at `offset`, or 0 outside the heap.
    @inline(__always)
    package func word(at offset: Int) -> UInt16 {
        guard holds(offset, 2) else { return 0 }
        return UInt16(littleEndian: base.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
    }

    /// Stores `value` at `offset`, little-endian.
    @inline(__always)
    package func setWord(_ value: UInt16, at offset: Int) {
        guard holds(offset, 2) else { return }
        base.storeBytes(of: value.littleEndian, toByteOffset: offset, as: UInt16.self)
    }

    /// The little-endian signed 32-bit number at `offset`, or 0 outside the
    /// heap.
    @inline(__always)
    package func long(at offset: Int) -> Int {
        guard holds(offset, 4) else { return 0 }
        return Int(Int32(littleEndian: base.loadUnaligned(fromByteOffset: offset, as: Int32.self)))
    }

    /// Stores the low 32 bits of `value` at `offset`, little-endian.
    @inline(__always)
    package func setLong(_ value: Int, at offset: Int) {
        guard holds(offset, 4) else { return }
        base.storeBytes(of: Int32(truncatingIfNeeded: value).littleEndian, toByteOffset: offset, as: Int32.self)
    }

    /// Copies `count` bytes from `source` to `destination`; the ranges may
    /// overlap.
    package func move(from source: Int, to destination: Int, count: Int) {
        guard holds(source, count), holds(destination, count) else { return }
        memmove(base + destination, base + source, count)
    }

    /// Zeroes `count` bytes at `offset`.
    package func clear(at offset: Int, count: Int) {
        guard holds(offset, count) else { return }
        memset(base + offset, 0, count)
    }
}

// MARK: - A state

/// One PPMd state as a value: a symbol, how often it followed its context,
/// and its successor (a context when positive, a text position when
/// negative, nothing when 0).
package struct RARPPMdState {
    package var symbol: UInt8 = 0
    package var frequency: UInt8 = 0
    package var successor = 0
}

// MARK: - The sub-allocator

/// PPMd's own allocator inside the heap (rardecode's `subAllocator`).
///
/// A "state index" counts 6-byte states from the heap's start, and a context
/// is the index of the first of the two states it is stored in, as in
/// rardecode. The first unit is never handed out, so index 0 means "none".
/// The text the model has decoded grows up from the bottom, single contexts
/// grow down from the top, and blocks of states are cut from between.
package struct PPMdAllocator {
    /// The memory.
    package let heap: RARPPMdHeap
    /// The bytes the text area may hold (rardecode's `heap1MaxBytes`).
    private let textCapacity: Int
    /// The heap's size in states.
    private let stateCount: Int

    /// The next free byte of the text area, and the byte where it ends.
    private var textLow = 0
    private var textHigh = 0
    /// The free middle of the units area, in state indexes.
    private var unitsLow = 0
    private var unitsHigh = 0
    /// Allocations left before the free lists are next merged.
    private var glueCount = 0
    /// The first free block of each size, as a state index; 0 for none.
    private var freeList = [Int](repeating: 0, count: RARPPMdTables.indexCount)

    /// The least memory a model works in, and the most this allocator's
    /// 32-bit offsets reach: RAR declares 1 to 256 MB, and 7z (FMT60) any
    /// number of bytes from 2 KB up (7-Zip's `PPMD7_MIN_MEM_SIZE`).
    package static let byteRange = (1 << 11)...(1 << 30)

    /// An allocator for a model of `megabytes` MB (1...256), as RAR
    /// declares its memory; nil outside that range.
    package init?(megabytes: Int) {
        guard megabytes >= 1, megabytes <= 256 else { return nil }
        self.init(bytes: megabytes << 20)
    }

    /// An allocator over a new heap for a model of `bytes` bytes, sized as
    /// rardecode's `subAllocator.init`; nil when the size is out of
    /// `byteRange` or the memory is not to be had.
    package init?(bytes: Int) {
        guard Self.byteRange.contains(bytes) else { return nil }
        let unitSize = RARPPMdTables.unitSize
        // Seven eighths of the memory is units, the rest is text.
        let unitsAreaUnits = bytes / 8 / unitSize * 7
        textCapacity = bytes - unitsAreaUnits * unitSize
        // One more text unit for a size that is no multiple of a unit, and
        // one reserved unit at the start so index 0 can mean "none".
        let textUnits = textCapacity / unitSize + 1
        stateCount = (1 + textUnits + unitsAreaUnits) * 2
        guard let heap = RARPPMdHeap(byteCount: stateCount * RARPPMdTables.stateSize) else { return nil }
        self.heap = heap
        restart()
    }

    /// Empties the allocator (rardecode's `subAllocator.restart`). The
    /// heap's old bytes stay; nothing reads them before writing them.
    package mutating func restart() {
        let unitSize = RARPPMdTables.unitSize
        // Pad the text's start so no gap lies between its end and the units.
        textLow = unitSize + (unitSize - textCapacity % unitSize)
        textHigh = unitSize + (textCapacity / unitSize + 1) * unitSize
        unitsLow = textHigh / unitSize * 2
        unitsHigh = stateCount
        glueCount = 0
        for index in freeList.indices { freeList[index] = 0 }
    }

    // MARK: States

    /// The symbol of the state at index `state`.
    @inline(__always)
    package func symbol(_ state: Int) -> UInt8 { heap.byte(at: state * 6) }

    /// Sets the symbol of the state at index `state`.
    @inline(__always)
    package func setSymbol(_ state: Int, _ value: UInt8) { heap.setByte(value, at: state * 6) }

    /// The frequency of the state at index `state`.
    @inline(__always)
    package func frequency(_ state: Int) -> UInt8 { heap.byte(at: state * 6 + 1) }

    /// Sets the frequency of the state at index `state`.
    @inline(__always)
    package func setFrequency(_ state: Int, _ value: UInt8) { heap.setByte(value, at: state * 6 + 1) }

    /// The successor of the state at index `state`.
    @inline(__always)
    package func successor(_ state: Int) -> Int { heap.long(at: state * 6 + 2) }

    /// Sets the successor of the state at index `state`.
    @inline(__always)
    package func setSuccessor(_ state: Int, _ value: Int) { heap.setLong(value, at: state * 6 + 2) }

    /// The 16-bit number a state's symbol and frequency bytes hold together.
    @inline(__always)
    private func pair(_ state: Int) -> UInt16 { heap.word(at: state * 6) }

    /// Stores a 16-bit number in a state's symbol and frequency bytes.
    @inline(__always)
    private func setPair(_ state: Int, _ value: UInt16) { heap.setWord(value, at: state * 6) }

    /// The whole state at index `state`.
    package func state(_ state: Int) -> RARPPMdState {
        RARPPMdState(symbol: symbol(state), frequency: frequency(state), successor: successor(state))
    }

    /// Stores a whole state at index `state`.
    package func setState(_ state: Int, _ value: RARPPMdState) {
        setSymbol(state, value.symbol)
        setFrequency(state, value.frequency)
        setSuccessor(state, value.successor)
    }

    /// Swaps the states at two indexes.
    package func swapStates(_ first: Int, _ second: Int) {
        let held = state(first)
        setState(first, state(second))
        setState(second, held)
    }

    /// Copies `count` states from index `source` to index `destination`.
    package func moveStates(from source: Int, to destination: Int, count: Int) {
        heap.move(from: source * 6, to: destination * 6, count: count * 6)
    }

    // MARK: Text

    /// Appends a decoded byte to the text and returns the successor that
    /// points just past it, or 0 when the text area is full (rardecode's
    /// `pushByte`).
    package mutating func pushByte(_ byte: UInt8) -> Int {
        heap.setByte(byte, at: textLow)
        textLow += 1
        return textLow >= textHigh ? 0 : -textLow
    }

    /// Takes back the last `pushByte`.
    package mutating func popByte() { textLow -= 1 }

    /// The text byte a negative successor points at (rardecode's
    /// `succByte`); a successor that is no text position reads as damage.
    package func textByte(_ successor: Int) -> UInt8 { heap.byte(at: -successor) }

    // MARK: Free lists

    /// Takes the first block off free list `index` and returns its state
    /// index, or 0 when the list is empty.
    private mutating func removeFreeBlock(_ index: Int) -> Int {
        let block = freeList[index]
        if block != 0 {
            freeList[index] = successor(block)
            heap.clear(at: block * 6, count: 6)
        }
        return block
    }

    /// Puts the block at state index `block` on free list `index`.
    private mutating func addFreeBlock(_ block: Int, _ index: Int) {
        setSuccessor(block, freeList[index])
        freeList[index] = block
    }

    /// Frees `units` units at state index `block`, as one block when a list
    /// holds that size and as two when it falls between sizes.
    private mutating func freeUnits(_ block: Int, _ units: Int) {
        guard units >= 0, units <= RARPPMdTables.largestBlockUnits else { return }
        var block = block
        var units = units
        var index = RARPPMdTables.unitsToIndex[units]
        if units != RARPPMdTables.indexToUnits[index], index > 0 {
            index -= 1
            addFreeBlock(block, index)
            units -= RARPPMdTables.indexToUnits[index]
            block += RARPPMdTables.indexToUnits[index] * 2
            index = RARPPMdTables.unitsToIndex[units]
        }
        addFreeBlock(block, index)
    }

    /// Merges neighbouring free blocks and sorts them back into the lists
    /// (rardecode's `glueFreeBlocks`). Every walk is bounded by the number
    /// of states, so a damaged list cannot loop for ever.
    private mutating func glueFreeBlocks() {
        let freeMark = -1
        var budget = stateCount
        var firstFree = 0

        // Chain every free block through its second state, and mark its
        // first state with the mark and its size in units.
        for index in freeList.indices {
            var block = freeList[index]
            while block != 0, budget > 0 {
                budget -= 1
                let next = successor(block)
                setSuccessor(block + 1, firstFree)
                firstFree = block
                setPair(block, UInt16(RARPPMdTables.indexToUnits[index]))
                setSuccessor(block, freeMark)
                block = next
            }
            freeList[index] = 0
        }

        // Join each marked block with the marked blocks that follow it.
        var block = firstFree
        while block != 0, budget > 0 {
            budget -= 1
            if successor(block) == freeMark {
                var units = Int(pair(block))
                var next = block + units * 2
                while next < stateCount, successor(next) == freeMark, budget > 0 {
                    budget -= 1
                    units += Int(pair(next))
                    if units > Int(UInt16.max) { break }
                    setSuccessor(next, 0)
                    setPair(block, UInt16(units))
                    next = block + units * 2
                }
            }
            block = successor(block + 1)
        }

        // Hand the joined blocks back to the lists, the largest size first.
        block = firstFree
        while block != 0, budget > 0 {
            budget -= 1
            let following = successor(block + 1)
            if successor(block) == freeMark {
                setSuccessor(block, 0)
                var units = Int(pair(block))
                var part = block
                while units > RARPPMdTables.largestBlockUnits {
                    addFreeBlock(part, RARPPMdTables.indexCount - 1)
                    units -= RARPPMdTables.largestBlockUnits
                    part += RARPPMdTables.largestBlockUnits * 2
                }
                freeUnits(part, units)
            }
            block = following
        }
    }

    /// A block for free list `index` when the list and the units area are
    /// both spent: merge the free blocks, split a larger one, or cut from
    /// the top of the text area. 0 when nothing is left.
    private mutating func allocateUnitsRare(_ index: Int) -> Int {
        if glueCount == 0 {
            glueCount = 255
            glueFreeBlocks()
            let block = removeFreeBlock(index)
            if block > 0 { return block }
        }
        // Split the smallest larger free block.
        var larger = index + 1
        while larger < RARPPMdTables.indexCount {
            let block = removeFreeBlock(larger)
            if block > 0 {
                let spare = RARPPMdTables.indexToUnits[larger] - RARPPMdTables.indexToUnits[index]
                freeUnits(block + RARPPMdTables.indexToUnits[index] * 2, spare)
                return block
            }
            larger += 1
        }
        glueCount -= 1

        // Cut units from the top of the text area.
        let newHigh = textHigh - RARPPMdTables.indexToUnits[index] * RARPPMdTables.unitSize
        if newHigh > textLow {
            textHigh = newHigh
            return textHigh / RARPPMdTables.unitSize * 2
        }
        return 0
    }

    /// A block for free list `index`, as a state index; 0 when the memory
    /// is spent (rardecode's `allocUnits`).
    private mutating func allocateUnits(_ index: Int) -> Int {
        let block = removeFreeBlock(index)
        if block > 0 { return block }
        let states = RARPPMdTables.indexToUnits[index] * 2
        if unitsLow + states <= unitsHigh {
            let low = unitsLow
            unitsLow += states
            return low
        }
        return allocateUnitsRare(index)
    }

    // MARK: Contexts

    /// A new context holding the one state `state`, with the suffix context
    /// `suffix`; 0 when the memory is spent (rardecode's `newContext`).
    package mutating func newContext(_ state: RARPPMdState, suffix: Int) -> Int {
        var context = 0
        if unitsLow < unitsHigh {
            unitsHigh -= 2
            context = unitsHigh
        } else {
            context = removeFreeBlock(1)
            if context == 0 { context = allocateUnitsRare(1) }
            if context == 0 { return 0 }
        }
        // A symbol byte of 0 here is a state count of 1.
        setState(context, RARPPMdState(symbol: 0, frequency: 0, successor: suffix))
        setState(context + 1, state)
        return context
    }

    /// A new context with room for `count` states and no suffix; 0 when the
    /// memory is spent (rardecode's `newContextSize`).
    package mutating func newContext(stateCount count: Int) -> Int {
        let context = newContext(RARPPMdState(), suffix: 0)
        guard context != 0 else { return 0 }
        let block = allocateUnits(RARPPMdTables.unitsToIndex[(count + 1) >> 1])
        guard block != 0 else { return 0 }
        setStateCount(context, count)
        setStatesIndex(context, block)
        return context
    }

    /// The number of states in a context, 1...256.
    @inline(__always)
    package func stateCount(_ context: Int) -> Int { Int(symbol(context)) + 1 }

    /// Sets the number of states in a context.
    @inline(__always)
    package func setStateCount(_ context: Int, _ count: Int) { setSymbol(context, UInt8(truncatingIfNeeded: count - 1)) }

    /// The sum of a context's frequencies and its escape frequency.
    @inline(__always)
    package func summedFrequency(_ context: Int) -> UInt16 { pair(context + 1) }

    /// Sets the sum of a context's frequencies.
    @inline(__always)
    package func setSummedFrequency(_ context: Int, _ value: UInt16) { setPair(context + 1, value) }

    /// Adds to the sum of a context's frequencies, wrapping as 16 bits.
    @inline(__always)
    package func addToSummedFrequency(_ context: Int, _ value: UInt16) {
        setPair(context + 1, pair(context + 1) &+ value)
    }

    /// A context's suffix (the context one symbol shorter), or 0 for none.
    @inline(__always)
    package func suffix(_ context: Int) -> Int { max(successor(context), 0) }

    /// The state index of a context's block of states.
    @inline(__always)
    private func statesIndex(_ context: Int) -> Int { successor(context + 1) }

    /// Sets the state index of a context's block of states.
    @inline(__always)
    private func setStatesIndex(_ context: Int, _ index: Int) { setSuccessor(context + 1, index) }

    /// Where a context's states are: the index of the first, and how many.
    /// A context of one state holds it in its own second state.
    package func states(_ context: Int) -> (first: Int, count: Int) {
        let count = stateCount(context)
        return count == 1 ? (context + 1, 1) : (statesIndex(context), count)
    }

    /// Shrinks a context's `count` states at `first` to `newCount`, and
    /// returns where they now are (rardecode's `shrinkStates`).
    package mutating func shrinkStates(_ context: Int, first: Int, count: Int, to newCount: Int) -> Int {
        let oldIndex = RARPPMdTables.unitsToIndex[min((count + 1) >> 1, RARPPMdTables.largestBlockUnits)]
        let newIndex = RARPPMdTables.unitsToIndex[min((newCount + 1) >> 1, RARPPMdTables.largestBlockUnits)]
        var first = first

        if newCount == 1 {
            // The one state moves into the context, and its block is freed.
            let block = statesIndex(context)
            setState(context + 1, state(first))
            first = context + 1
            addFreeBlock(block, oldIndex)
        } else if oldIndex != newIndex {
            let block = removeFreeBlock(newIndex)
            if block > 0 {
                // Move to a smaller block and free the old one.
                moveStates(from: first, to: block, count: newCount)
                first = block
                addFreeBlock(statesIndex(context), oldIndex)
                setStatesIndex(context, block)
            } else {
                // Keep the block's start and free its tail.
                let tail = statesIndex(context) + RARPPMdTables.indexToUnits[newIndex] * 2
                freeUnits(tail, RARPPMdTables.indexToUnits[oldIndex] - RARPPMdTables.indexToUnits[newIndex])
            }
        }
        setStateCount(context, newCount)
        return first
    }

    /// Makes room for one more state in a context and returns where its
    /// states now are, the new last one unwritten; nil when the memory is
    /// spent (rardecode's `expandStates`).
    package mutating func expandStates(_ context: Int) -> (first: Int, count: Int)? {
        var (first, count) = states(context)
        guard count < 256 else {
            // No context holds more than 256 symbols.
            return nil
        }
        if count == 1 {
            let held = state(first)
            let block = allocateUnits(1)
            guard block != 0 else { return nil }
            setStatesIndex(context, block)
            first = block
            setState(first, held)
        } else if count & 1 == 0 {
            let units = count >> 1
            let oldIndex = RARPPMdTables.unitsToIndex[units]
            let newIndex = RARPPMdTables.unitsToIndex[units + 1]
            if oldIndex != newIndex {
                let block = allocateUnits(newIndex)
                guard block != 0 else { return nil }
                moveStates(from: first, to: block, count: count)
                addFreeBlock(statesIndex(context), oldIndex)
                setStatesIndex(context, block)
                first = block
            }
        }
        setStateCount(context, count + 1)
        return (first, count + 1)
    }

    /// The index of the state for `symbol` in a context, or of the
    /// context's last state when it has none (rardecode's `findState`).
    package func findState(_ context: Int, symbol wanted: UInt8) -> Int {
        let (first, count) = states(context)
        var index = first
        let last = first + count - 1
        while index < last, symbol(index) != wanted { index += 1 }
        return index
    }
}
