import Foundation

// RAR 3 and 4's filters: programs for the RAR virtual machine that undo a
// transform over a stretch of unpacked bytes. Ported from rardecode
// (github.com/nwaples/rardecode v2.4.6, BSD 2-clause, Nicholas Waples):
// `filters.go` (`standardV3Filters`, `itaniumFilterV3`, `filterRGBV3`,
// `filterAudioV3`, `vmFilter`, `getV3Filter`).
//
// RAR itself only ever wrote six programs. Each is known by the checksum
// of its code and is run here as plain Swift; any other program runs in
// the virtual machine.

/// How many machine commands the filter programs of one archive may still
/// run.
///
/// rardecode bounds one run of a program at 25,000,000 commands, but a
/// stream may queue thousands of runs, and an archive may hold thousands of
/// members. One budget for the archive, which every decoder it makes draws
/// on (`RARArchive`), bounds them together: it starts with one run, and the
/// work its members can ask for grows with the bytes they have really
/// unpacked, not with the number of filters their streams name, nor with
/// the sizes their headers declare, nor with the number of members, each of
/// which costs a hostile archive next to nothing. RAR's six standard
/// programs run as Swift and draw nothing.
package final class RARVMBudget {
    /// The commands an archive may run for each byte it unpacks, several
    /// times what the costliest standard program (sound, about 90) takes.
    package static let commandsPerByte = 512

    /// The commands left: one full run before any byte is unpacked.
    package private(set) var commandsLeft = RARVM.commandLimit

    /// Adds what `count` more unpacked bytes earn: `commandsPerByte` each.
    /// The sum stops at `Int.max`.
    package func earn(forBytes count: Int) {
        let earned = max(count, 0).multipliedReportingOverflow(by: Self.commandsPerByte)
        let total = commandsLeft.addingReportingOverflow(earned.overflow ? Int.max : earned.partialValue)
        commandsLeft = total.overflow ? Int.max : total.partialValue
    }

    /// Takes `count` commands off the budget.
    package func spend(_ count: Int) {
        commandsLeft = max(commandsLeft - max(count, 0), 0)
    }
}

/// The rule by which RAR's sound predictors learn, in RAR 2.0's sound mode
/// and in RAR 3's sound filter alike.
package enum RARSoundPredictor {
    /// Makes the one change to a weight that would have predicted the last
    /// 32 samples best, if any change beats none, and starts the count of
    /// errors again. `errors[0]` is the error with no change; after it
    /// come two for each weight, for one less and for one more. A weight
    /// stays within -17...16.
    package static func adapt(_ weights: inout [Int], by errors: inout [Int]) {
        var best = 0
        for candidate in errors.indices.dropFirst() where errors[candidate] < errors[best] { best = candidate }
        for candidate in errors.indices { errors[candidate] = 0 }
        let weight = (best - 1) / 2
        guard best > 0, weight < weights.count else { return }
        if (best - 1) % 2 == 0 {
            if weights[weight] >= -16 { weights[weight] -= 1 }
        } else if weights[weight] < 16 {
            weights[weight] += 1
        }
    }
}

/// One filter program of a RAR 3 stream, kept for as long as the stream
/// may use it again.
///
/// It is an object because a program keeps data between its runs (how
/// often it ran, and the global data it left), and the window's queue may
/// hold several runs of one program at once.
package final class RAR3Filter {
    /// The six programs RAR 3 and 4 wrote, run without the machine.
    package enum Standard: CaseIterable {
        /// x86 call addresses.
        case e8
        /// x86 call and jump addresses.
        case e8e9
        /// Itanium branch addresses.
        case itanium
        /// Interleaved channels stored as differences.
        case delta
        /// 24-bit pictures, each byte predicted from its neighbours.
        case rgb
        /// Sound samples, each predicted from the ones before.
        case audio

        /// The CRC32 and the length of the program's code, which name it
        /// (rardecode's `standardV3Filters`).
        package var signature: (checksum: UInt32, length: Int) {
            switch self {
            case .e8: return (0xAD57_6887, 53)
            case .e8e9: return (0x3CD7_E57E, 57)
            case .itanium: return (0x3769_893F, 120)
            case .delta: return (0x0E06_077D, 29)
            case .rgb: return (0x1C2C_5DC8, 149)
            case .audio: return (0xBC85_E701, 216)
            }
        }
    }

    /// What runs: a known program, or the machine.
    private enum Kind {
        case standard(Standard)
        case program(RARVMProgram)
    }

    private let kind: Kind
    /// How many times the program has run; a program may read it.
    private var executionCount: UInt32 = 0
    /// The global data the program's last run asked to keep for its next.
    private var savedGlobal: [UInt8] = []

    /// The standard program this is, or nil for one the machine runs.
    package var standard: Standard? {
        if case .standard(let standard) = kind { return standard }
        return nil
    }

    /// The filter for a program's code (rardecode's `getV3Filter`).
    ///
    /// - Parameter recognizingStandard: false runs even a standard program
    ///   in the machine, which is how the tests check the machine against
    ///   the programs RAR really wrote.
    /// - Throws: `damaged(.vmProgram)` for code the machine cannot run.
    package init(code: [UInt8], recognizingStandard: Bool = true) throws {
        let checksum = ArchiveCRC32.checksum(code[...])
        let known = Standard.allCases.first { $0.signature == (checksum, code.count) }
        if let known, recognizingStandard {
            kind = .standard(known)
        } else {
            kind = .program(try RARVMProgram(code: code))
        }
    }

    /// A filter that runs a standard program, without its code.
    package init(standard: Standard) {
        kind = .standard(standard)
    }

    /// Runs the filter over `bytes`, which start `position` bytes into the
    /// member, and leaves its output in them.
    ///
    /// - Parameters:
    ///   - registers: the values the stream gives the first seven
    ///     registers; nil leaves a register as the machine sets it.
    ///   - global: the global data the stream gives this run.
    ///   - budget: the archive's command budget, which a program in the
    ///     machine draws on.
    /// - Throws: `damaged(.filter)` for a stretch longer than the machine's
    ///   memory holds; `damaged(.vmProgram)` for a program that does not
    ///   end within one run's limit or the budget.
    package func apply(
        registers: [UInt32?], global: [UInt8], to bytes: inout [UInt8], position: Int64, budget: RARVMBudget
    ) throws {
        /// A register the stream set, or 0, as rardecode's map reads.
        func register(_ index: Int) -> UInt32 {
            index < registers.count ? registers[index] ?? 0 : 0
        }
        switch kind {
        case .standard(.e8):
            RARFilters.x86(alsoJumps: false, wrapsPosition: false, &bytes, position: position)
        case .standard(.e8e9):
            RARFilters.x86(alsoJumps: true, wrapsPosition: false, &bytes, position: position)
        case .standard(.itanium):
            Self.itanium(&bytes, position: position)
        case .standard(.delta):
            RARFilters.delta(channels: Int(register(0)), &bytes)
        case .standard(.rgb):
            Self.rgb(&bytes, width: Int(register(0) &- 3), redPosition: Int(register(1)))
        case .standard(.audio):
            Self.audio(&bytes, channels: Int(register(0)))
        case .program(let program):
            try run(program, registers: registers, global: global, on: &bytes, position: position, budget: budget)
        }
    }

    // MARK: The machine's filters

    /// Runs a program in a new machine (rardecode's `vmFilter.execute`).
    private func run(
        _ program: RARVMProgram,
        registers: [UInt32?],
        global: [UInt8],
        on bytes: inout [UInt8],
        position: Int64,
        budget: RARVMBudget
    ) throws {
        guard bytes.count <= RARVM.globalAddress else { throw RARError.damaged(.filter) }
        var machine = RARVM(input: bytes)
        let globalAddress = UInt32(RARVM.globalAddress)
        let length = UInt32(bytes.count)

        machine.registers[3] = globalAddress
        machine.registers[4] = length
        machine.registers[5] = executionCount
        for (index, value) in registers.prefix(7).enumerated() {
            if let value { machine.registers[index] = value }
        }

        // The fixed part of the global block: the registers, the stretch's
        // length and position, and the run count.
        for index in 0..<7 {
            machine.setWord(machine.registers[index], at: globalAddress + UInt32(index * 4))
        }
        let place = UInt64(bitPattern: position)
        machine.setWord(length, at: globalAddress + 0x1C)
        machine.setWord(UInt32(truncatingIfNeeded: place), at: globalAddress + 0x24)
        machine.setWord(UInt32(truncatingIfNeeded: place >> 32), at: globalAddress + 0x28)
        machine.setWord(executionCount, at: globalAddress + 0x2C)
        machine.registers[6] = UInt32(truncatingIfNeeded: place)

        // The program's own global data (what its last run kept, else what
        // the stream gives), then its static data.
        let data = (savedGlobal.isEmpty ? global : savedGlobal) + program.staticData
        machine.store(data, at: RARVM.globalAddress + RARVM.fixedGlobalSize, end: RARVM.globalAddress + RARVM.globalSize)

        budget.spend(try machine.run(program.commands, commandLimit: min(RARVM.commandLimit, budget.commandsLeft)))
        executionCount &+= 1

        // The program may keep global data for its next run.
        let kept = min(Int(machine.word(at: globalAddress + 0x30)), RARVM.globalSize - RARVM.fixedGlobalSize)
        let keptStart = RARVM.globalAddress + RARVM.fixedGlobalSize
        savedGlobal = Array(machine.memory[keptStart..<keptStart + kept])

        // The output is wherever the program says, inside the memory.
        let outputLength = Int(machine.word(at: globalAddress + 0x1C) & RARVM.addressMask)
        let outputStart = Int(machine.word(at: globalAddress + 0x20) & RARVM.addressMask)
        if outputStart + outputLength > RARVM.memorySize {
            bytes = []
        } else {
            bytes = Array(machine.memory[outputStart..<outputStart + outputLength])
        }
    }

    // MARK: The standard filters

    /// Which of an Itanium instruction bundle's three slots hold a branch,
    /// by the bundle's template (rardecode's `byteMask`).
    private static let itaniumSlotMasks = [4, 4, 6, 6, 0, 0, 7, 7, 4, 4, 0, 0, 4, 4, 0, 0]

    /// Undoes the Itanium transform: each branch's 20-bit target was stored
    /// as an absolute bundle number (rardecode's `itaniumFilterV3`).
    /// The loop keeps every word it reads or writes at least four bytes
    /// from the stretch's end.
    private static func itanium(_ bytes: inout [UInt8], position: Int64) {
        var bundle = UInt32(truncatingIfNeeded: position) >> 4
        var start = 0
        // A bundle is 16 bytes; the last 21 bytes are left alone.
        while bytes.count - start > 21 {
            let template = Int(bytes[start] & 0x1F) - 0x10
            if template >= 0 {
                let slots = itaniumSlotMasks[template]
                for slot in 0..<3 where slots & (1 << slot) != 0 {
                    let bit = slot * 41 + 18
                    // The opcode's four bits, 24 above the target, must be 5.
                    let opcodeIndex = start + (bit + 24) / 8
                    guard (bytes.littleEndianWord32(at: opcodeIndex) >> UInt32((bit + 24) & 7)) & 0xF == 5 else { continue }
                    let index = start + bit / 8
                    let shift = UInt32(bit & 7)
                    let mask: UInt32 = 0xFFFFF << shift
                    let old = bytes.littleEndianWord32(at: index)
                    let target = ((old >> shift) &- bundle) << shift
                    bytes.setLittleEndianWord32((old & ~mask) | (target & mask), at: index)
                }
            }
            bundle &+= 1
            start += 16
        }
    }

    /// Undoes the picture transform: three colour planes, each byte stored
    /// as its difference from a prediction by the byte to its left, the
    /// one above, and the one above-left; then red and blue stored less
    /// green (rardecode's `filterRGBV3`).
    private static func rgb(_ bytes: inout [UInt8], width: Int, redPosition: Int) {
        let count = bytes.count
        var result = [UInt8](repeating: 0, count: count)
        var source = 0
        for plane in 0..<3 {
            var previous = 0
            for index in stride(from: plane, to: count, by: 3) {
                var predicted = previous
                let upperIndex = index - width
                if upperIndex >= 3, upperIndex < count {
                    let upper = Int(result[upperIndex])
                    let upperLeft = Int(result[upperIndex - 3])
                    predicted = previous + upper - upperLeft
                    let fromLeft = abs(predicted - previous)
                    let fromUpper = abs(predicted - upper)
                    let fromUpperLeft = abs(predicted - upperLeft)
                    if fromLeft <= fromUpper, fromLeft <= fromUpperLeft {
                        predicted = previous
                    } else if fromUpper <= fromUpperLeft {
                        predicted = upper
                    } else {
                        predicted = upperLeft
                    }
                }
                previous = (predicted - Int(bytes[source])) & 0xFF
                source += 1
                result[index] = UInt8(previous)
            }
        }
        if redPosition >= 0 {
            for index in stride(from: redPosition, to: count - 2, by: 3) {
                let green = result[index + 1]
                result[index] &+= green
                result[index + 2] &+= green
            }
        }
        bytes = result
    }

    /// Undoes the sound transform: interleaved channels, each sample
    /// stored as its difference from a prediction that adapts every 32
    /// samples (rardecode's `filterAudioV3`).
    private static func audio(_ bytes: inout [UInt8], channels: Int) {
        let count = bytes.count
        var result = [UInt8](repeating: 0, count: count)
        var source = 0
        // A channel past the stretch's length would hold no bytes.
        for channel in 0..<max(0, min(channels, count)) {
            var previous = 0
            var sampleCount = 0
            var errors = [Int](repeating: 0, count: 7)
            var deltas = [0, 0, 0]
            var weights = [0, 0, 0]

            for index in stride(from: channel, to: count, by: channels) {
                var predicted = (previous << 3) + weights[0] * deltas[0] + weights[1] * deltas[1] + weights[2] * deltas[2]
                predicted = Int(Int8(truncatingIfNeeded: predicted >> 3))
                let stored = Int(Int8(bitPattern: bytes[source]))
                source += 1
                predicted -= stored
                result[index] = UInt8(truncatingIfNeeded: predicted)

                // How well each change to a weight would have predicted.
                let scaled = stored << 3
                errors[0] += abs(scaled)
                for term in 0..<3 {
                    errors[1 + 2 * term] += abs(scaled - deltas[term])
                    errors[2 + 2 * term] += abs(scaled + deltas[term])
                }

                let delta = Int(Int8(truncatingIfNeeded: predicted - previous))
                previous = predicted
                deltas[2] = deltas[1]
                deltas[1] = delta - deltas[0]
                deltas[0] = delta

                if sampleCount & 0x1F == 0 { RARSoundPredictor.adapt(&weights, by: &errors) }
                sampleCount += 1
            }
        }
        bytes = result
    }
}
