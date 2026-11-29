import Foundation

// The RAR 3 virtual machine, which runs the filter programs a RAR 3 or 4
// archive carries. Ported from rardecode (github.com/nwaples/rardecode
// v2.4.6, BSD 2-clause, Nicholas Waples): `vm.go`.
//
// A program is hostile data. Every memory address is masked into the
// machine's 256 KB, every register number is three bits, and a program
// that has not ended after 25,000,000 commands is refused.

// MARK: - Commands

/// The machine's operations, numbered as the program's bits number them
/// (rardecode's `ops` table).
enum RARVMOperation: Int {
    case mov, cmp, add, sub, jz, jnz, inc, dec, jmp, xor, and, or, test, js, jns, jb, jbe, ja, jae
    case push, pop, call, ret, not, shl, shr, sar, neg, pusha, popa, pushf, popf
    case movzx, movsx, xchg, mul, div, adc, sbb, print

    /// Whether a program may ask for the operation on bytes, not words.
    var hasByteMode: Bool {
        switch self {
        case .mov, .cmp, .add, .sub, .inc, .dec, .xor, .and, .or, .test, .not, .shl, .shr, .sar, .neg,
             .xchg, .mul, .div, .adc, .sbb:
            return true
        default:
            return false
        }
    }

    /// How many operands the operation takes.
    var operandCount: Int {
        switch self {
        case .ret, .pusha, .popa, .pushf, .popf, .print:
            return 0
        case .jz, .jnz, .inc, .dec, .jmp, .js, .jns, .jb, .jbe, .ja, .jae, .push, .pop, .call, .not, .neg:
            return 1
        default:
            return 2
        }
    }

    /// Whether the operand is a command to jump to.
    var isJump: Bool {
        switch self {
        case .jz, .jnz, .jmp, .js, .jns, .jb, .jbe, .ja, .jae, .call:
            return true
        default:
            return false
        }
    }
}

/// Where a command reads or writes (rardecode's `operand` types).
enum RARVMOperand: Equatable {
    /// A number in the program itself; writing to it does nothing.
    case immediate(UInt32)
    /// One of the eight registers.
    case register(Int)
    /// The memory a register points at.
    case registerIndirect(Int)
    /// The memory at a register plus a fixed offset.
    case baseIndexed(register: Int, offset: UInt32)
    /// The memory at a fixed address.
    case direct(UInt32)
}

/// One command of a program.
struct RARVMCommand: Equatable {
    var operation: RARVMOperation
    /// Whether it works on bytes.
    var byteMode = false
    var first = RARVMOperand.immediate(0)
    var second = RARVMOperand.immediate(0)
}

// MARK: - Programs

/// A parsed filter program: its commands, and the data it starts with.
struct RARVMProgram: Equatable {
    /// The commands, run from the first.
    var commands: [RARVMCommand] = []
    /// Bytes placed after the global data before each run.
    var staticData: [UInt8] = []

    /// Parses a program's code as an archive stores it (the VM half of
    /// rardecode's `getV3Filter`, and `readCommands`). The first byte is a
    /// checksum the caller has verified.
    ///
    /// - Throws: `damaged(.vmProgram)` for an operation the machine lacks,
    ///   or static data past its room or past the code's end.
    init(code: [UInt8]) throws {
        var reader = RARBitReader(Array(code.dropFirst()))
        do {
            if try reader.readBits(1) > 0 {
                let count = Int(try reader.readRAR3UInt32() &+ 1)
                guard count <= RARVM.globalSize - RARVM.fixedGlobalSize else {
                    throw RARError.damaged(.vmProgram)
                }
                staticData = try reader.readBytes(count)
            }
        } catch RARError.endOfInput {
            // Not the member's end, which `endOfInput` would tell the
            // unpacker: the program is cut short.
            throw RARError.damaged(.vmProgram)
        }
        // The commands run to the code's end; each takes at least four
        // bits, so the code's length bounds the loop. A command the code
        // ends inside is dropped, as rardecode drops it.
        do {
            while true {
                commands.append(try Self.readCommand(&reader, index: commands.count))
            }
        } catch RARError.endOfInput {
            // The code's end.
        }
    }

    /// Reads one command; `index` is its place in the program, which a
    /// relative jump counts from.
    private static func readCommand(_ reader: inout RARBitReader, index: Int) throws -> RARVMCommand {
        var code = try reader.readBits(4)
        if code & 0x08 != 0 {
            code = (code << 2 | (try reader.readBits(2))) - 24
        }
        guard let operation = RARVMOperation(rawValue: code) else {
            throw RARError.damaged(.vmProgram)
        }
        var command = RARVMCommand(operation: operation)
        if operation.hasByteMode {
            command.byteMode = try reader.readBits(1) > 0
        }
        if operation.operandCount > 0 {
            command.first = try readOperand(&reader, byteMode: command.byteMode)
            if operation.operandCount == 2 {
                command.second = try readOperand(&reader, byteMode: command.byteMode)
            } else if operation.isJump, case .immediate(let target) = command.first {
                command.first = .immediate(jumpTarget(target, from: index))
            }
        }
        return command
    }

    /// Reads one operand (rardecode's `decodeArg`).
    private static func readOperand(_ reader: inout RARBitReader, byteMode: Bool) throws -> RARVMOperand {
        if try reader.readBits(1) > 0 {
            return .register(try reader.readBits(3))
        }
        if try reader.readBits(1) == 0 {
            if byteMode { return .immediate(UInt32(try reader.readBits(8))) }
            return .immediate(try reader.readRAR3UInt32())
        }
        if try reader.readBits(1) == 0 {
            return .registerIndirect(try reader.readBits(3))
        }
        if try reader.readBits(1) == 0 {
            let register = try reader.readBits(3)
            return .baseIndexed(register: register, offset: try reader.readRAR3UInt32())
        }
        return .direct(try reader.readRAR3UInt32() & RARVM.addressMask)
    }

    /// The command a jump's immediate operand names (rardecode's
    /// `fixJumpOp`): 256 and up are absolute, and smaller values are
    /// distances from the jump itself, in three packed ranges.
    private static func jumpTarget(_ value: UInt32, from index: Int) -> UInt32 {
        if value >= 256 { return value - 256 }
        var distance = value
        if distance >= 136 {
            distance &-= 264
        } else if distance >= 16 {
            distance &-= 8
        } else if distance >= 8 {
            distance &-= 16
        }
        return distance &+ UInt32(truncatingIfNeeded: index)
    }
}

// MARK: - The machine

/// The machine: eight 32-bit registers, three flags, and 256 KB of memory
/// (rardecode's `vm`).
struct RARVM {
    /// The memory's size; addresses wrap within it.
    static let memorySize = 0x40000
    static let addressMask = UInt32(memorySize - 1)
    /// Where the global data block starts, and its size.
    static let globalAddress = 0x3C000
    static let globalSize = 0x2000
    /// The part of the global block the machine itself fills in.
    static let fixedGlobalSize = 0x40
    /// The most commands one run may execute (rardecode's `maxCommands`).
    static let commandLimit = 25_000_000

    private static let carryFlag: UInt32 = 1
    private static let zeroFlag: UInt32 = 2
    private static let signFlag: UInt32 = 0x8000_0000

    /// The registers; the last is the stack pointer.
    var registers = [UInt32](repeating: 0, count: 8)
    private var flags: UInt32 = 0
    /// The memory, with four spare bytes so a word at the last address
    /// stays inside.
    private(set) var memory: [UInt8]

    /// A machine whose memory starts with `input`, cut to the memory's
    /// size, and is zero after it.
    init(input: [UInt8]) {
        memory = [UInt8](repeating: 0, count: Self.memorySize + 4)
        let count = min(input.count, Self.memorySize)
        memory.replaceSubrange(0..<count, with: input[0..<count])
        registers[7] = UInt32(Self.memorySize)
    }

    // MARK: Memory

    /// The little-endian word at `address`, wrapped into the memory.
    func word(at address: UInt32) -> UInt32 {
        let index = Int(address & Self.addressMask)
        return UInt32(memory[index]) | UInt32(memory[index + 1]) << 8
            | UInt32(memory[index + 2]) << 16 | UInt32(memory[index + 3]) << 24
    }

    /// Stores a little-endian word at `address`, wrapped into the memory.
    mutating func setWord(_ value: UInt32, at address: UInt32) {
        let index = Int(address & Self.addressMask)
        for byte in 0..<4 {
            memory[index + byte] = UInt8(truncatingIfNeeded: value >> UInt32(8 * byte))
        }
    }

    /// Copies `bytes` into the memory from index `start`, stopping at
    /// index `end` or the memory's own end, whichever comes first.
    mutating func store(_ bytes: [UInt8], at start: Int, end: Int) {
        let limit = min(end, Self.memorySize)
        guard start >= 0, start < limit else { return }
        let count = min(bytes.count, limit - start)
        memory.replaceSubrange(start..<start + count, with: bytes[0..<count])
    }

    /// The byte or word at `address`.
    private func load(at address: UInt32, byteMode: Bool) -> UInt32 {
        byteMode ? UInt32(memory[Int(address & Self.addressMask)]) : word(at: address)
    }

    /// Stores a byte or word at `address`.
    private mutating func store(_ value: UInt32, at address: UInt32, byteMode: Bool) {
        if byteMode {
            memory[Int(address & Self.addressMask)] = UInt8(truncatingIfNeeded: value)
        } else {
            setWord(value, at: address)
        }
    }

    /// The memory address an operand names, or nil for a register or an
    /// immediate.
    private func address(of operand: RARVMOperand) -> UInt32? {
        switch operand {
        case .immediate, .register:
            return nil
        case .registerIndirect(let register):
            return registers[register & 7]
        case .baseIndexed(let register, let offset):
            return registers[register & 7] &+ offset
        case .direct(let address):
            return address
        }
    }

    /// An operand's value.
    private func value(_ operand: RARVMOperand, byteMode: Bool) -> UInt32 {
        switch operand {
        case .immediate(let value):
            return value
        case .register(let register):
            return byteMode ? registers[register & 7] & 0xFF : registers[register & 7]
        default:
            guard let address = address(of: operand) else { return 0 }
            return load(at: address, byteMode: byteMode)
        }
    }

    /// Stores a value where an operand names.
    private mutating func set(_ operand: RARVMOperand, _ value: UInt32, byteMode: Bool) {
        switch operand {
        case .immediate:
            return
        case .register(let register):
            let index = register & 7
            registers[index] = byteMode ? (registers[index] & 0xFFFF_FF00) | (value & 0xFF) : value
        default:
            guard let address = address(of: operand) else { return }
            store(value, at: address, byteMode: byteMode)
        }
    }

    /// Pushes a word on the stack.
    private mutating func push(_ value: UInt32) {
        registers[7] &-= 4
        setWord(value, at: registers[7])
    }

    /// Pops a word off the stack.
    private mutating func pop() -> UInt32 {
        defer { registers[7] &+= 4 }
        return word(at: registers[7])
    }

    /// Sets the zero and sign flags from a result, clearing carry.
    private mutating func setFlags(from result: UInt32) {
        flags = result == 0 ? Self.zeroFlag : result & Self.signFlag
    }

    // MARK: Running

    /// Runs `commands` from the first until the program counter leaves
    /// them (rardecode's `execute`), and returns how many commands ran.
    ///
    /// - Throws: `damaged(.vmProgram)` when `commandLimit` commands have
    ///   run and the program has not ended.
    @discardableResult
    mutating func run(_ commands: [RARVMCommand], commandLimit: Int = RARVM.commandLimit) throws -> Int {
        var counter: UInt32 = 0
        for ran in 0..<max(commandLimit, 0) {
            guard Int(counter) < commands.count else { return ran }
            counter = step(commands[Int(counter)], at: counter)
        }
        guard Int(counter) >= commands.count else { throw RARError.damaged(.vmProgram) }
        return max(commandLimit, 0)
    }

    /// Runs one command, found at `counter`, and returns the counter of
    /// the next. The arithmetic and the flags follow rardecode's functions
    /// of the same names.
    private mutating func step(_ command: RARVMCommand, at counter: UInt32) -> UInt32 {
        let byteMode = command.byteMode
        let first = command.first
        let second = command.second
        let next = counter &+ 1
        // A jump's target is always read as a word.
        var target: UInt32 { value(first, byteMode: false) }

        switch command.operation {
        case .mov:
            set(first, value(second, byteMode: byteMode), byteMode: byteMode)
        case .cmp, .sub:
            let left = value(first, byteMode: byteMode)
            let result = left &- value(second, byteMode: byteMode)
            setFlags(from: result)
            if result != 0, result > left { flags |= Self.carryFlag }
            if command.operation == .sub { set(first, result, byteMode: byteMode) }
        case .add:
            let left = value(first, byteMode: byteMode)
            var result = left &+ value(second, byteMode: byteMode)
            if byteMode { result &= 0xFF }
            flags = result < left ? Self.carryFlag : 0
            if result == 0 {
                flags |= Self.zeroFlag
            } else if result & (byteMode ? 0x80 : Self.signFlag) != 0 {
                flags |= Self.signFlag
            }
            set(first, result, byteMode: byteMode)
        case .jz:
            if flags & Self.zeroFlag != 0 { return target }
        case .jnz:
            if flags & Self.zeroFlag == 0 { return target }
        case .inc:
            var result = value(first, byteMode: byteMode) &+ 1
            if byteMode { result &= 0xFF }
            set(first, result, byteMode: byteMode)
            setFlags(from: result)
        case .dec:
            let result = value(first, byteMode: byteMode) &- 1
            set(first, result, byteMode: byteMode)
            setFlags(from: result)
        case .jmp:
            return target
        case .xor, .and, .or, .test:
            let left = value(first, byteMode: byteMode)
            let right = value(second, byteMode: byteMode)
            let result = command.operation == .xor ? left ^ right : (command.operation == .or ? left | right : left & right)
            if command.operation != .test { set(first, result, byteMode: byteMode) }
            setFlags(from: result)
        case .js:
            if flags & Self.signFlag != 0 { return target }
        case .jns:
            if flags & Self.signFlag == 0 { return target }
        case .jb:
            if flags & Self.carryFlag != 0 { return target }
        case .jbe:
            if flags & (Self.carryFlag | Self.zeroFlag) != 0 { return target }
        case .ja:
            if flags & (Self.carryFlag | Self.zeroFlag) == 0 { return target }
        case .jae:
            if flags & Self.carryFlag == 0 { return target }
        case .push:
            push(value(first, byteMode: false))
        case .pop:
            set(first, pop(), byteMode: false)
        case .call:
            push(next)
            return target
        case .ret:
            // An empty stack ends the program.
            if registers[7] >= UInt32(Self.memorySize) { return .max }
            return pop()
        case .not:
            set(first, ~value(first, byteMode: byteMode), byteMode: byteMode)
        case .shl, .shr, .sar:
            // Swift's shifts give 0 (or the sign) for a count past the
            // width, as Go's do.
            let left = value(first, byteMode: byteMode)
            let count = value(second, byteMode: byteMode)
            var result: UInt32 = 0
            var carry = false
            switch command.operation {
            case .shl:
                result = left << count
                carry = (left << (count &- 1)) & Self.signFlag != 0
            case .shr:
                result = left >> count
                carry = (left >> (count &- 1)) & 1 != 0
            default:
                result = UInt32(bitPattern: Int32(bitPattern: left) >> count)
                carry = (left >> (count &- 1)) & 1 != 0
            }
            set(first, result, byteMode: byteMode)
            setFlags(from: result)
            if carry { flags |= Self.carryFlag }
        case .neg:
            let result = 0 &- value(first, byteMode: byteMode)
            set(first, result, byteMode: byteMode)
            flags = result == 0 ? Self.zeroFlag : (result & Self.signFlag) | Self.carryFlag
        case .pusha:
            // All eight registers, the stack pointer's own old value last.
            var pointer = registers[7]
            for register in registers {
                pointer = (pointer &- 4) & Self.addressMask
                setWord(register, at: pointer)
            }
            registers[7] = pointer
        case .popa:
            var pointer = registers[7]
            for index in (0..<8).reversed() {
                registers[index] = word(at: pointer)
                pointer = (pointer &+ 4) & Self.addressMask
            }
        case .pushf:
            push(flags)
        case .popf:
            flags = pop()
        case .movzx:
            set(first, value(second, byteMode: true), byteMode: false)
        case .movsx:
            let byte = Int8(truncatingIfNeeded: value(second, byteMode: true))
            set(first, UInt32(bitPattern: Int32(byte)), byteMode: false)
        case .xchg:
            let left = value(first, byteMode: byteMode)
            set(first, value(second, byteMode: byteMode), byteMode: byteMode)
            set(second, left, byteMode: byteMode)
        case .mul:
            set(first, value(first, byteMode: byteMode) &* value(second, byteMode: byteMode), byteMode: byteMode)
        case .div:
            let divisor = value(second, byteMode: byteMode)
            if divisor != 0 {
                set(first, value(first, byteMode: byteMode) / divisor, byteMode: byteMode)
            }
        case .adc, .sbb:
            let left = value(first, byteMode: byteMode)
            let right = value(second, byteMode: byteMode)
            let carryIn = flags & Self.carryFlag
            let isAdd = command.operation == .adc
            var result = isAdd ? left &+ right &+ carryIn : left &- right &- carryIn
            if byteMode { result &= 0xFF }
            set(first, result, byteMode: byteMode)
            setFlags(from: result)
            let carried = isAdd ? result < left : result > left
            if carried || (result == left && carryIn != 0) { flags |= Self.carryFlag }
        case .print:
            break
        }
        return next
    }
}
