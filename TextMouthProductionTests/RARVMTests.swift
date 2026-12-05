import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The RAR 3 virtual machine (FMT58): reading a program's bits, running its
/// commands, and staying inside its memory and its command limit whatever a
/// program asks.
final class RARVMTests: XCTestCase {
    private typealias Assembler = RARVMAssembler

    // MARK: - Helpers

    /// Assembles the commands `build` adds, reads them back as an archive's
    /// code, and runs them in a machine whose memory starts with `input`.
    private func run(
        input: [UInt8] = [],
        commandLimit: Int = RARVM.commandLimit,
        _ build: (inout Assembler) -> Void
    ) throws -> RARVM {
        var assembler = Assembler()
        build(&assembler)
        let program = try RARVMProgram(code: assembler.code())
        var machine = RARVM(input: input)
        try machine.run(program.commands, commandLimit: commandLimit)
        return machine
    }

    /// A register's value, or nil for a number the machine has no
    /// register for.
    private func register(_ index: Int, of machine: RARVM) -> UInt32? {
        machine.registers.indices.contains(index) ? machine.registers[index] : nil
    }

    // MARK: - Reading a program

    func testAProgramReadsBackAsItsCommands() throws {
        var assembler = Assembler()
        assembler.add(.mov, .register(0), .immediate(5))
        assembler.add(.add, byteMode: true, .registerIndirect(3), .immediate(0x7F))
        assembler.add(.xor, .baseIndexed(register: 2, offset: 0x12345), .direct(0x3C040))
        assembler.add(.jnz, .immediate(Assembler.absolute(1)))
        assembler.add(.ret)
        let program = try RARVMProgram(code: assembler.code(staticData: [9, 8, 7]))

        XCTAssertEqual(program.staticData, [9, 8, 7])
        XCTAssertEqual(program.commands, [
            RARVMCommand(operation: .mov, first: .register(0), second: .immediate(5)),
            RARVMCommand(operation: .add, byteMode: true, first: .registerIndirect(3), second: .immediate(0x7F)),
            RARVMCommand(operation: .xor, first: .baseIndexed(register: 2, offset: 0x12345), second: .direct(0x3C040)),
            RARVMCommand(operation: .jnz, first: .immediate(1)),
            RARVMCommand(operation: .ret)
        ])
    }

    func testAJumpsSmallImmediateIsADistanceFromTheJump() throws {
        // Three packed ranges, as rardecode's fixJumpOp: 0 to 7 forward as
        // they are, 8 to 15 less 16, 16 to 135 less 8, 136 to 255 less 264.
        var assembler = Assembler()
        assembler.add(.print)
        assembler.add(.print)
        for distance: UInt32 in [3, 8, 16, 135, 136, 255] {
            assembler.add(.jmp, .immediate(distance))
        }
        let targets = try RARVMProgram(code: assembler.code()).commands.dropFirst(2).map { command -> Int32 in
            guard case .immediate(let target) = command.first else { return .min }
            return Int32(bitPattern: target)
        }
        // Each jump's own index (2 to 7) plus its distance: 2 + 3, 3 - 8,
        // 4 + 8, 5 + 127, 6 - 128, and 7 - 9.
        let expected: [Int32] = [5, -5, 12, 132, -122, -2]
        XCTAssertEqual(targets, expected)
    }

    func testACommandTheCodeEndsInsideIsDropped() throws {
        var assembler = Assembler()
        assembler.add(.mov, .register(1), .immediate(0x12345))
        let code = assembler.code()
        let whole = try RARVMProgram(code: code)
        XCTAssertEqual(whole.commands.count, 1)
        // Without its last two bytes the command's number is cut short.
        let cut = try RARVMProgram(code: Array(code.dropLast(2)))
        XCTAssertEqual(cut.commands, [])
        // Only the checksum byte: no bits at all, which is no program.
        XCTAssertThrowsError(try RARVMProgram(code: [0])) {
            XCTAssertEqual($0 as? RARError, .damaged(.vmProgram))
        }
    }

    func testStaticDataPastItsRoomOrItsCodeIsRefused() throws {
        // The flag bit, then a count of 0x2000 (one more than fits), as
        // RAR 3's 16-bit number form.
        var tooMuch = RARBitWriter()
        tooMuch.write(pattern: "1 10")
        tooMuch.write(0x1FFF, bits: 16)
        var code: [UInt8] = [0]
        code += tooMuch.bytes
        XCTAssertThrowsError(try RARVMProgram(code: code)) {
            XCTAssertEqual($0 as? RARError, .damaged(.vmProgram))
        }
        // A count of 100 with ten bytes behind it.
        var short = RARBitWriter()
        short.write(pattern: "1 10")
        short.write(99, bits: 16)
        for byte in 0..<10 { short.write(byte, bits: 8) }
        code = [0]
        code += short.bytes
        XCTAssertThrowsError(try RARVMProgram(code: code)) {
            XCTAssertEqual($0 as? RARError, .damaged(.vmProgram))
        }
    }

    // MARK: - Running

    func testALoopAddsUpWithFlagsAndAConditionalJump() throws {
        // r0 = 10 + 9 + ... + 1.
        let machine = try run { program in
            program.add(.mov, .register(1), .immediate(10))
            program.add(.add, .register(0), .register(1))
            program.add(.dec, .register(1))
            program.add(.jnz, .immediate(Assembler.absolute(1)))
        }
        XCTAssertEqual(register(0, of: machine), 55)
        XCTAssertEqual(register(1, of: machine), 0)
    }

    func testByteModeChangesOneByteOfARegisterOrOfMemory() throws {
        let machine = try run(input: [0x10, 0x20, 0x30, 0x40]) { program in
            program.add(.mov, .register(0), .immediate(0x1234_56FF))
            program.add(.inc, byteMode: true, .register(0))
            program.add(.mov, .register(1), .immediate(1))
            program.add(.add, byteMode: true, .registerIndirect(1), .immediate(0xF0))
            program.add(.mov, .register(2), .registerIndirect(1))
        }
        XCTAssertEqual(register(0, of: machine), 0x1234_5600, "the byte wraps without a carry into the rest")
        XCTAssertEqual(Array(machine.memory[0..<4]), [0x10, 0x10, 0x30, 0x40])
        XCTAssertEqual(register(2, of: machine), 0x0040_3010, "a word read spans the bytes from the address up")
    }

    func testCallPushesItsReturnAndRetWithAnEmptyStackEndsTheProgram() throws {
        let machine = try run { program in
            program.add(.call, .immediate(Assembler.absolute(3)))
            program.add(.mov, .register(1), .immediate(7))
            program.add(.ret)
            // The subroutine: r0 = 99, back to the command after the call.
            program.add(.mov, .register(0), .immediate(99))
            program.add(.ret)
            program.add(.mov, .register(0), .immediate(1))
        }
        XCTAssertEqual(register(0, of: machine), 99)
        XCTAssertEqual(register(1, of: machine), 7)
        XCTAssertEqual(register(7, of: machine), UInt32(RARVM.memorySize), "the stack is empty again")
    }

    func testPushAndPopKeepEveryRegisterAndTheFlags() throws {
        let machine = try run { program in
            program.add(.mov, .register(0), .immediate(11))
            program.add(.mov, .register(5), .immediate(55))
            program.add(.pusha)
            program.add(.mov, .register(0), .immediate(0))
            program.add(.mov, .register(5), .immediate(0))
            program.add(.popa)
            program.add(.push, .immediate(0x1111))
            program.add(.pop, .register(2))
            // 0 - 1 sets carry and sign, which a push and a pop of the
            // flags carry over a compare that clears them.
            program.add(.cmp, .register(4), .immediate(1))
            program.add(.pushf)
            program.add(.cmp, .register(2), .register(2))
            program.add(.popf)
            program.add(.jb, .immediate(Assembler.absolute(14)))
            program.add(.mov, .register(3), .immediate(1))
            program.add(.ret)
        }
        XCTAssertEqual(register(0, of: machine), 11)
        XCTAssertEqual(register(5, of: machine), 55)
        XCTAssertEqual(register(2, of: machine), 0x1111)
        XCTAssertEqual(register(3, of: machine), 0, "the restored carry flag took the jump")
        XCTAssertEqual(register(7, of: machine), UInt32(RARVM.memorySize))
    }

    func testShiftsMultiplyDivideAndTheCarryArithmetic() throws {
        let machine = try run { program in
            program.add(.mov, .register(0), .immediate(0x8000_0001))
            program.add(.shl, .register(0), .immediate(1))
            // The bit shifted out is the carry, which adc adds in.
            program.add(.mov, .register(1), .immediate(5))
            program.add(.adc, .register(1), .immediate(5))
            program.add(.mov, .register(2), .immediate(0xFFFF_FFF0))
            program.add(.sar, .register(2), .immediate(2))
            program.add(.mov, .register(3), .immediate(0xFFFF_FFF0))
            program.add(.shr, .register(3), .immediate(40))
            program.add(.mov, .register(4), .immediate(1000))
            program.add(.mul, .register(4), .immediate(1000))
            program.add(.div, .register(4), .immediate(7))
            program.add(.div, .register(4), .immediate(0))
            program.add(.mov, .register(5), .immediate(0x80))
            program.add(.movsx, .register(6), .register(5))
            program.add(.neg, .register(5))
        }
        XCTAssertEqual(register(0, of: machine), 2)
        XCTAssertEqual(register(1, of: machine), 11)
        XCTAssertEqual(register(2, of: machine), 0xFFFF_FFFC, "sar keeps the sign")
        XCTAssertEqual(register(3, of: machine), 0, "a shift past the width leaves nothing")
        XCTAssertEqual(register(4, of: machine), 142_857, "a division by zero is passed over")
        XCTAssertEqual(register(6, of: machine), 0xFFFF_FF80)
        XCTAssertEqual(register(5, of: machine), 0xFFFF_FF80)
    }

    // MARK: - Hostile programs

    func testEveryAddressWrapsIntoTheMemory() throws {
        // Addresses far outside 256 KB, through each kind of operand, with
        // words at the very last byte.
        let machine = try run { program in
            program.add(.mov, .register(0), .immediate(0xFFFF_FFFF))
            program.add(.mov, .registerIndirect(0), .immediate(0xAABB_CCDD))
            program.add(.mov, .baseIndexed(register: 0, offset: 0xFFFF_0000), .immediate(0x0102_0304))
            program.add(.mov, .register(1), .registerIndirect(0))
            program.add(.mov, .register(7), .immediate(2))
            program.add(.push, .immediate(0x5566_7788))
            program.add(.mov, .register(2), .direct(0x3FFFE))
        }
        XCTAssertEqual(register(1, of: machine), 0xAABB_CCDD)
        XCTAssertEqual(register(2, of: machine), 0x5566_7788, "a push below address 0 wraps to the memory's top")
        XCTAssertEqual(machine.memory.count, RARVM.memorySize + 4)
    }

    func testPopaWithAWildStackPointerStaysInside() throws {
        // rardecode reads past its memory here; the port wraps.
        let machine = try run { program in
            program.add(.mov, .register(7), .immediate(0xFFFF_FFF0))
            program.add(.popa)
        }
        XCTAssertEqual(machine.registers, [UInt32](repeating: 0, count: 8))
    }

    func testAProgramThatLoopsForEverStopsAtTheLimit() throws {
        XCTAssertThrowsError(try run { program in
            program.add(.inc, .register(0))
            program.add(.jmp, .immediate(Assembler.absolute(0)))
        }) {
            XCTAssertEqual($0 as? RARError, .damaged(.vmProgram))
        }
    }

    func testTheLimitCountsCommandsAndAProgramThatEndsOnItPasses() throws {
        // Ten commands in all: the tenth is the last.
        let build: (inout Assembler) -> Void = { program in
            for _ in 0..<10 { program.add(.inc, .register(0)) }
        }
        XCTAssertEqual(register(0, of: try run(commandLimit: 10, build)), 10)
        XCTAssertThrowsError(try run(commandLimit: 9, build)) {
            XCTAssertEqual($0 as? RARError, .damaged(.vmProgram))
        }
    }

    func testAJumpOutsideTheProgramEndsIt() throws {
        let machine = try run { program in
            program.add(.mov, .register(0), .immediate(1))
            program.add(.jmp, .immediate(Assembler.absolute(4_000_000)))
            program.add(.mov, .register(0), .immediate(2))
        }
        XCTAssertEqual(register(0, of: machine), 1)
    }
}
