import XCTest
@testable import TextMouth

/// RAR 3's filters (FMT58): the programs the virtual machine runs over a
/// stretch of output, what the machine gives each run and keeps between
/// runs, and the standard programs' Swift against a second implementation.
final class RAR3FilterTests: XCTestCase {
    private typealias Assembler = RARVMAssembler

    // MARK: - Helpers

    /// A filter for the program `build` assembles.
    private func makeFilter(_ build: (inout Assembler) -> Void) throws -> RAR3Filter {
        var assembler = Assembler()
        build(&assembler)
        return try RAR3Filter(code: assembler.code())
    }

    /// `bytes` after one run of `filter`, with a budget of its own unless
    /// one is given.
    private func applying(
        _ filter: RAR3Filter,
        to bytes: [UInt8],
        registers: [UInt32?] = [],
        global: [UInt8] = [],
        position: Int64 = 0,
        budget: RARVMBudget = RARVMBudget()
    ) throws -> [UInt8] {
        var stretch = bytes
        try filter.apply(registers: registers, global: global, to: &stretch, position: position, budget: budget)
        return stretch
    }

    /// Adds, to every byte of the stretch, the low byte of register 1:
    /// register 4 holds the stretch's length when a program starts.
    private func addRegisterOneToEveryByte(_ program: inout Assembler) {
        program.add(.cmp, .register(0), .register(4))
        program.add(.jae, .immediate(Assembler.absolute(5)))
        program.add(.add, byteMode: true, .registerIndirect(0), .register(1))
        program.add(.inc, .register(0))
        program.add(.jmp, .immediate(Assembler.absolute(0)))
        program.add(.ret)
    }

    // MARK: - Programs in the machine

    func testAProgramChangesItsStretchWithTheRegistersTheStreamSets() throws {
        let filter = try makeFilter(addRegisterOneToEveryByte)
        XCTAssertNil(filter.standard)
        let output = try applying(filter, to: [1, 2, 3, 250], registers: [nil, 7])
        XCTAssertEqual(output, [8, 9, 10, 1])
        // Without the register the program adds nothing.
        XCTAssertEqual(try applying(filter, to: [1, 2, 3, 250]), [1, 2, 3, 250])
    }

    func testAProgramSeesItsPositionItsRunCountAndTheGlobalData() throws {
        // The output's four bytes: the position (register 6), the run
        // count (register 5), the first byte of the stream's global data,
        // and the length the machine wrote in the global block.
        let globalData = UInt32(RARVM.globalAddress + RARVM.fixedGlobalSize)
        let filter = try makeFilter { program in
            program.add(.mov, byteMode: true, .direct(0), .register(6))
            program.add(.mov, byteMode: true, .direct(1), .register(5))
            program.add(.mov, byteMode: true, .direct(2), .direct(globalData))
            program.add(.mov, byteMode: true, .direct(3), .direct(UInt32(RARVM.globalAddress + 0x1C)))
        }
        XCTAssertEqual(try applying(filter, to: [0, 0, 0, 0], global: [0xAB], position: 0x21), [0x21, 0, 0xAB, 4])
        XCTAssertEqual(try applying(filter, to: [0, 0, 0, 0], global: [0xCD], position: 0x22), [0x22, 1, 0xCD, 4])
    }

    func testAProgramMayNameItsOutputsPlaceAndLength() throws {
        let block = UInt32(RARVM.globalAddress)
        let filter = try makeFilter { program in
            program.add(.mov, .direct(0x100), .immediate(0x4443_4241))
            program.add(.mov, .direct(block + 0x20), .immediate(0x101))
            program.add(.mov, .direct(block + 0x1C), .immediate(3))
        }
        XCTAssertEqual(try applying(filter, to: [9, 9, 9, 9, 9, 9]), [0x42, 0x43, 0x44])
    }

    func testAnOutputPastTheMemoryIsEmpty() throws {
        let block = UInt32(RARVM.globalAddress)
        let filter = try makeFilter { program in
            program.add(.mov, .direct(block + 0x20), .immediate(0x3FFF0))
            program.add(.mov, .direct(block + 0x1C), .immediate(0x100))
        }
        XCTAssertEqual(try applying(filter, to: [1, 2, 3]), [])
    }

    func testAProgramKeepsGlobalDataBetweenItsRuns() throws {
        // Counts its own runs in the first byte of its global data, and
        // asks the machine to keep one byte of it.
        let block = UInt32(RARVM.globalAddress)
        let counter = block + UInt32(RARVM.fixedGlobalSize)
        let keeping = try makeFilter { program in
            program.add(.inc, byteMode: true, .direct(counter))
            program.add(.mov, byteMode: true, .direct(0), .direct(counter))
            program.add(.mov, .direct(block + 0x30), .immediate(1))
        }
        var outputs: [[UInt8]] = []
        for _ in 0..<3 { outputs.append(try applying(keeping, to: [0])) }
        XCTAssertEqual(outputs, [[1], [2], [3]])

        // The same without the request starts from nothing every time.
        let forgetting = try makeFilter { program in
            program.add(.inc, byteMode: true, .direct(counter))
            program.add(.mov, byteMode: true, .direct(0), .direct(counter))
        }
        outputs = []
        for _ in 0..<3 { outputs.append(try applying(forgetting, to: [0])) }
        XCTAssertEqual(outputs, [[1], [1], [1]])
    }

    func testStaticDataFollowsTheGlobalDataInTheMachine() throws {
        var assembler = Assembler()
        let globalData = UInt32(RARVM.globalAddress + RARVM.fixedGlobalSize)
        assembler.add(.mov, .direct(0), .direct(globalData))
        let filter = try RAR3Filter(code: assembler.code(staticData: [0x33, 0x44]))
        XCTAssertEqual(try applying(filter, to: [0, 0, 0, 0], global: [0x11, 0x22]), [0x11, 0x22, 0x33, 0x44])
    }

    func testAStretchLongerThanTheMachinesRoomIsRefused() throws {
        let filter = try makeFilter(addRegisterOneToEveryByte)
        let fits = [UInt8](repeating: 1, count: RARVM.globalAddress)
        XCTAssertEqual(try applying(filter, to: fits, registers: [nil, 1]).count, fits.count)
        var tooLong = fits
        tooLong.append(1)
        XCTAssertThrowsError(try applying(filter, to: tooLong)) {
            XCTAssertEqual($0 as? RARError, .damaged(.filter))
        }
    }

    func testAMembersProgramsShareOneBudgetOfCommands() throws {
        // Each run over 1,000 bytes takes 5,003 commands: five for each
        // byte, and three to leave. A member of 1,000 bytes may run
        // 25,000,000 in all.
        let filter = try makeFilter(addRegisterOneToEveryByte)
        let budget = RARVMBudget()
        budget.refill()
        XCTAssertEqual(budget.commandsLeft, RARVM.commandLimit)
        let bytes = [UInt8](repeating: 0, count: 1_000)
        _ = try applying(filter, to: bytes, budget: budget)
        XCTAssertEqual(budget.commandsLeft, RARVM.commandLimit - 5_003)

        budget.spend(RARVM.commandLimit - 5_003 - 5_002)
        XCTAssertThrowsError(try applying(filter, to: bytes, budget: budget), "one command short") {
            XCTAssertEqual($0 as? RARError, .damaged(.vmProgram))
        }
        // The standard programs draw nothing, even from a spent budget.
        budget.spend(.max)
        XCTAssertEqual(budget.commandsLeft, 0)
        XCTAssertEqual(try applying(RAR3Filter(standard: .delta), to: [255, 255], registers: [1], budget: budget), [1, 2])
        XCTAssertThrowsError(try applying(filter, to: [1], budget: budget))
    }

    func testAMembersBudgetGrowsWithTheBytesItUnpacks() {
        let budget = RARVMBudget()
        budget.spend(1_000)
        budget.refill()
        XCTAssertEqual(budget.commandsLeft, RARVM.commandLimit, "a member starts with one run's worth")
        budget.earn(forBytes: 1_000_000)
        XCTAssertEqual(budget.commandsLeft, RARVM.commandLimit + 512_000_000)
        budget.earn(forBytes: -5)
        XCTAssertEqual(budget.commandsLeft, RARVM.commandLimit + 512_000_000, "no bytes earn nothing")
        budget.earn(forBytes: .max)
        XCTAssertEqual(budget.commandsLeft, .max, "the sum stops at the largest number")
        budget.earn(forBytes: 1)
        XCTAssertEqual(budget.commandsLeft, .max)
    }

    // MARK: - The standard programs

    func testTheSixStandardProgramsAreKnownByTheirCodesChecksumAndLength() {
        let lengths = RAR3Filter.Standard.allCases.map(\.signature.length)
        XCTAssertEqual(lengths, [53, 57, 120, 29, 149, 216])
        XCTAssertEqual(Set(RAR3Filter.Standard.allCases.map(\.signature.checksum)).count, 6)
        // Code of the right length and another checksum goes to the machine.
        XCTAssertNil(try RAR3Filter(code: [UInt8](repeating: 0, count: 29)).standard)
    }

    func testTheDeltaProgramTakesItsChannelsFromRegisterZero() throws {
        // Two channels, each stored as differences: 10, 9, 8 and 20, 22, 24.
        let filter = RAR3Filter(standard: .delta)
        let stored: [UInt8] = [246, 1, 1, 236, 254, 254]
        XCTAssertEqual(try applying(filter, to: stored, registers: [2]), [10, 20, 9, 22, 8, 24])
    }

    func testTheItaniumProgramRebasesEachBranchByItsBundlesNumber() throws {
        let filter = RAR3Filter(standard: .itanium)
        let output = try applying(filter, to: RAR3FilterVectors.itaniumInput, position: 0x1230)
        XCTAssertEqual(output, RAR3FilterVectors.itaniumOutput)
        XCTAssertNotEqual(output, RAR3FilterVectors.itaniumInput)
        // 21 bytes or fewer hold no whole bundle to change.
        let short = Array(RAR3FilterVectors.itaniumInput.prefix(21))
        XCTAssertEqual(try applying(filter, to: short, position: 0x1230), short)
    }

    func testThePictureProgramPredictsFromTheLeftAndTheRowAbove() throws {
        let filter = RAR3Filter(standard: .rgb)
        // Register 0 is the row's bytes plus 3; register 1 is where red is.
        XCTAssertEqual(
            try applying(filter, to: RAR3FilterVectors.rgbInput, registers: [15, 0]), RAR3FilterVectors.rgbOutput
        )
        XCTAssertEqual(
            try applying(filter, to: RAR3FilterVectors.rgbInput, registers: [15, 3]), RAR3FilterVectors.rgbOutputRedAt3
        )
    }

    func testTheSoundProgramAdaptsItsPredictionForEachChannel() throws {
        let filter = RAR3Filter(standard: .audio)
        let input = RARScript.noise(150, seed: 5)
        XCTAssertEqual(try applying(filter, to: input, registers: [1]), RAR3FilterVectors.audioOutputMono)
        XCTAssertEqual(try applying(filter, to: input, registers: [3]), RAR3FilterVectors.audioOutputThree)
    }

    func testAStandardProgramWithWildRegistersEndsAtOnce() throws {
        // Channel counts and widths near 4,000,000,000 must not loop that
        // long, or reach outside the stretch.
        let bytes = RARScript.noise(64)
        for standard in RAR3Filter.Standard.allCases {
            let filter = RAR3Filter(standard: standard)
            for registers: [UInt32?] in [[], [0, 0], [.max, .max], [2, .max], [.max, 2]] {
                let output = try applying(filter, to: bytes, registers: registers, position: .max)
                XCTAssertEqual(output.count, bytes.count, "\(standard) with \(registers)")
            }
            XCTAssertEqual(try applying(filter, to: []), [], "\(standard) on nothing")
        }
    }
}
