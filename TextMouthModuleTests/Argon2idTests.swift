import XCTest
@testable import TextMouthBase
@testable import TextMouthParsers

/// BLAKE2b (RFC 7693) and Argon2id (RFC 9106) used to derive keys for
/// LibreOffice's newer OpenDocument protection (FU138): official vectors from
/// both RFCs, ten independent OpenSSL vectors, parameter limits, and
/// cancellation between passes.
final class Argon2idTests: XCTestCase {

    // MARK: - Helpers

    /// Lowercase hexadecimal spelling of `bytes`.
    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Deterministic byte sequence from RFC 7693 Appendix E (`selftest_seq`).
    private func rfc7693Sequence(length: Int, seed: UInt32) -> [UInt8] {
        var a: UInt32 = 0xDEAD4BAD &* seed
        var b: UInt32 = 1
        var out = [UInt8](repeating: 0, count: length)
        for index in 0..<length {
            let next = a &+ b
            a = b
            b = next
            out[index] = UInt8((next >> 24) & 0xFF)
        }
        return out
    }

    // MARK: - BLAKE2b (RFC 7693)

    /// Matches RFC 7693 Appendix A ("abc"), the empty digest, and Appendix E's
    /// 48-case keyed and unkeyed self-test grand hash.
    func testBlake2bMatchesRFC7693Vectors() {
        XCTAssertEqual(
            hex(Argon2id.blake2b(Array("abc".utf8), outputLength: 64)),
            "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923"
        )
        XCTAssertEqual(
            hex(Argon2id.blake2b([], outputLength: 64)),
            "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce"
        )

        var collected: [UInt8] = []
        for outputLength in [20, 32, 48, 64] {
            for inputLength in [0, 3, 128, 129, 255, 1024] {
                let input = rfc7693Sequence(length: inputLength, seed: UInt32(inputLength))
                collected += Argon2id.blake2b(input, outputLength: outputLength)
                let key = rfc7693Sequence(length: outputLength, seed: UInt32(outputLength))
                collected += Argon2id.blake2b(input, key: key, outputLength: outputLength)
            }
        }
        XCTAssertEqual(
            hex(Argon2id.blake2b(collected, outputLength: 32)),
            "c23a7800d98123bd10f506c61e29da5603d763b8bbad2e737f5e765a7bccd475"
        )
    }

    // MARK: - Argon2id (RFC 9106 and OpenSSL)

    /// Matches the official Argon2id v1.3 test vector in RFC 9106 §5.3.
    func testArgon2idMatchesRFC9106Vector() throws {
        let tag = try Argon2id.derive(
            password: [UInt8](repeating: 0x01, count: 32),
            salt: [UInt8](repeating: 0x02, count: 16),
            secret: [UInt8](repeating: 0x03, count: 8),
            associatedData: [UInt8](repeating: 0x04, count: 12),
            iterations: 3,
            memoryKiB: 32,
            lanes: 4,
            outputLength: 32
        )
        XCTAssertEqual(hex(tag), "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659")
    }

    /// Ten cases computed independently by OpenSSL 4.1.1 (`openssl kdf ARGON2ID`),
    /// covering varied passes, lane counts, memory sizes (including non-multiples
    /// of 4*p and 1024 KiB with multiple Argon2i address blocks), output lengths
    /// above and below 64 bytes, an empty password, and UTF-8 bytes.
    func testArgon2idMatchesOpenSSLVectors() throws {
        let cases: [(name: String, password: String, salt: String, iterations: Int, memoryKiB: Int, lanes: Int, length: Int, expected: String)] = [
            ("lo-style-small-64", "password", "somesalt12345678", 3, 64, 4, 32,
             "468dc531814fa156f43b0aa7666f2d97e814842fa6d6367c1ce8f2b94b118c6c"),
            ("single-lane-128", "correct horse battery staple", "0123456789abcdef", 2, 128, 1, 32,
             "e5cc9ffa7140255b3d22914de7b40a1d4b92420a1f2be922e1f7652b9d39e85f"),
            ("multi-addr-block-1024", "hello-argon2id", "saltsaltsaltsalt", 1, 1024, 1, 32,
             "01f35ecead4b2e147faeeab340d7044a8766ff87f7e0a0cffa13c921b632a615"),
            ("non-multiple-4p-100", "non-multiple-memory", "abcdef0123456789", 2, 100, 4, 32,
             "d17f4a6a149bed3e698c951257d75f6e965d2d0fcbf57549fc447eebeefeabff"),
            ("aes128-key-16", "short-key-test", "12345678", 4, 64, 2, 16,
             "ad315c645547825b3edad5e3856d4d2b"),
            ("aes192-key-24", "medium-key-test", "8765432187654321", 3, 96, 3, 24,
             "3ff198a3272ff0371f395bda545fa74256f2d9d0864d2fe5"),
            ("long-tag-64", "long-output-tag", "sixteenbytesalt!", 2, 64, 2, 64,
             "71a94029442cc57618c45a410d934d51958ccada31dddf64456b8c699546e436d9f67407d34101ac5334f8a3056f1732d1c220c44c7551b92188a0d9cfc7e66e"),
            ("long-tag-80", "variable-hash-over-64", "sixteenbytesalt!", 2, 64, 2, 80,
             "5f8c529b928b38acadb8b5d7b89899fcfb114bcc17fa6e195d77964c7526d388758cc363a4a5e0a663e2295c19062a94e8745a6abd4c2278126b778c30c8254d21192dddb85e98f65513a2412f8d799a"),
            ("empty-password", "", "emptypasswordsalt", 3, 64, 4, 32,
             "75fe9d83a1dc3e94bd439e650bd9fc0c92ceb525d5df31edea9723943cafaf00"),
            ("utf8-password", "caf\u{00e9}-\u{2603}", "utf8salt12345678", 2, 128, 4, 32,
             "d459df2823b297a0e6956707ea03902d5393d0f861effed52edac9d9f3d80592")
        ]

        for vector in cases {
            let derived = try Argon2id.derive(
                password: Array(vector.password.utf8),
                salt: Array(vector.salt.utf8),
                iterations: vector.iterations,
                memoryKiB: vector.memoryKiB,
                lanes: vector.lanes,
                outputLength: vector.length
            )
            XCTAssertEqual(hex(derived), vector.expected, vector.name)
        }
    }

    // MARK: - Limits and Cancellation

    /// Refuses parameters below RFC 9106's minimums or above TextMouth's safety
    /// bounds before allocating memory or running any work.
    func testParameterLimitsAreEnforcedBeforeWork() {
        let salt = [UInt8](repeating: 1, count: 16)
        let badParameters: [(label: String, iterations: Int, memoryKiB: Int, lanes: Int, length: Int, salt: [UInt8])] = [
            ("zero iterations", 0, 64, 4, 32, salt),
            ("too many iterations", Argon2id.maxIterations + 1, 64, 4, 32, salt),
            ("zero lanes", 1, 64, 0, 32, salt),
            ("too many lanes", 1, 256, Argon2id.maxLanes + 1, 32, salt),
            ("memory below 8*p", 1, 31, 4, 32, salt),
            ("memory over 256 MiB", 1, Argon2id.maxMemoryKiB + 1, 4, 32, salt),
            ("tag below 4 bytes", 1, 64, 4, 3, salt),
            ("tag over limit", 1, 64, 4, Argon2id.maxOutputLength + 1, salt),
            ("salt over limit", 1, 64, 4, 32, [UInt8](repeating: 2, count: Argon2id.maxSaltLength + 1))
        ]

        for entry in badParameters {
            var checked = false
            XCTAssertThrowsError(
                try Argon2id.derive(
                    password: [1], salt: entry.salt,
                    iterations: entry.iterations, memoryKiB: entry.memoryKiB,
                    lanes: entry.lanes, outputLength: entry.length,
                    checkCancellation: { checked = true }
                ),
                entry.label
            ) { error in
                XCTAssertEqual(error as? Argon2id.Failure, .unsupported, entry.label)
            }
            XCTAssertFalse(checked, "limits must refuse before work: \(entry.label)")
        }
    }

    /// Stops promptly when `ImportCancellation`, Swift `Task` cancellation, or a
    /// pass-boundary check signals cancellation.
    func testCancellationStopsDerivation() async throws {
        let salt = [UInt8](repeating: 0x02, count: 16)

        // 1. ImportCancellation
        let importCancellation = ImportCancellation()
        importCancellation.cancel()
        ImportCancellation.$current.withValue(importCancellation) {
            XCTAssertThrowsError(
                try Argon2id.derive(password: [1], salt: salt, iterations: 3, memoryKiB: 64, lanes: 4, outputLength: 32)
            ) { error in
                XCTAssertTrue(error is ImportCancelled, "expected ImportCancelled, got \(error)")
            }
        }

        // 2. Swift Task cancellation
        let task = Task<Void, any Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try Argon2id.derive(password: [1], salt: salt, iterations: 3, memoryKiB: 64, lanes: 4, outputLength: 32)
        }
        do {
            try await task.value
            XCTFail("cancelled Task must stop Argon2id")
        } catch is CancellationError {
            // Expected.
        }

        // 3. Cancellation triggered between passes/slices stops before finishing.
        var checks = 0
        XCTAssertThrowsError(
            try Argon2id.derive(
                password: [1], salt: salt, iterations: 3, memoryKiB: 64, lanes: 4, outputLength: 32,
                checkCancellation: {
                    checks += 1
                    if checks >= 3 { throw ImportCancelled() }
                }
            )
        ) { error in
            XCTAssertTrue(error is ImportCancelled)
        }
        XCTAssertEqual(checks, 3)
    }
}
