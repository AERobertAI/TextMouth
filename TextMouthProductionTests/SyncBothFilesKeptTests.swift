import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Two devices that change the file of one book before either has the other's change (B161): the later version wins on
/// both, and the file that isn't in use stays beside it as a kept copy, which is told once. A change made after the
/// other's was seen is an ordinary update, and keeps nothing. Every folder is in the test's sandbox.
final class SyncBothFilesKeptTests: XCTestCase {
    /// A made-up book.
    private let bookID = UUID(uuidString: "61616161-6161-6161-6161-616161616161") ?? UUID()
    /// The name its file has at first.
    private let minutes = "minutes.txt"

    /// One device's copy of the book, with its way into the store that all of them share.
    private struct Device {
        let package: URL
        let backup: StoreBackup
        let fetch: StoreFetch
        let drive: SyncTestDrive
    }

    /// `count` devices that hold the first version of the book, each package with the files of `texts`, of which the row
    /// names `source`. The first one sent it, and the others downloaded it into the placeholder made from the book's row.
    private func makeDevices(_ count: Int = 2, texts: [String: String]? = nil, source: String? = nil) async throws -> [Device] {
        let sandbox = try makeSandboxDirectory("both-files-kept"), storeID = UUID()
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let devices = (0..<count).map { index in
            let staging = sandbox.appendingPathComponent("Staging \(index)")
            return Device(
                package: sandbox.appendingPathComponent("Device \(index).tmb", isDirectory: true),
                backup: StoreBackup(folder: folder, storeID: storeID, staging: staging),
                fetch: StoreFetch(folder: folder, storeID: storeID, staging: staging), drive: drive
            )
        }
        for device in devices { try write("{}", as: TextMouthPaths.bookInfoFileName, on: device) }
        for (path, text) in texts ?? [minutes: "The first minutes."] { try write(text, as: path, on: devices[0]) }
        let first = try send(from: devices[0], source: source)
        for device in devices.dropFirst() {
            try StoreFetch.write(StorePointer(formatVersion: 1, storeID: storeID, bookID: bookID, manifest: first, files: []), in: device.package)
            try await device.fetch.fetch(package: device.package)
        }
        return devices
    }

    /// A download that finishes while Put Back holds the package
    /// must leave the files alone until that writer has finished.
    private func expectDeferred(on device: Device, bookFile: String, _ operation: () async throws -> Void) async throws {
        let descriptor = try AudioEditHistoryStore.lockPackage(device.package, bookFile: bookFile)
        defer { close(descriptor) }
        do {
            try await operation()
            XCTFail("The download changed a package in use")
        } catch is StoreFetch.UpdateDeferred {}
    }

    /// Both an ordinary sync and repair of an interrupted download
    /// can replace a recording another process has just checked.
    func testAnAudioUpdateWaitsForPutBack() async throws {
        let file = "minutes.wav", devices = try await makeDevices(texts: [file: "book"], source: file)
        let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.last)
        let path = AudioEditPackage.takesFolder + "/correction.caf", sound = phone.package.appendingPathComponent(path)
        let original = mac.package.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PowerCut.whole.write(to: original)
        let version = try send(from: mac, source: file)
        try await expectDeferred(on: phone, bookFile: file) { try await self.take(version, on: phone, source: file) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: sound.path))
        try await take(version, on: phone, source: file)
        XCTAssertEqual(try Data(contentsOf: sound), PowerCut.whole)

        try PowerCut.cutShort.strike(sound)
        try await expectDeferred(on: phone, bookFile: file) {
            try await phone.fetch.restoreRemnants(in: phone.package, mayFetch: { _ in true }, mayReplace: { true })
        }
        XCTAssertEqual(try Data(contentsOf: sound), PowerCut.cutShort.left)
        try await phone.fetch.restoreRemnants(in: phone.package, mayFetch: { _ in true }, mayReplace: { true })
        XCTAssertEqual(try Data(contentsOf: sound), PowerCut.whole)
    }

    /// Writes `text` as the file `path` of the book on `device`.
    private func write(_ text: String, as path: String, on device: Device) throws {
        let url = device.package.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Gives the book on `device` a new file that holds `text`, in the place of its file `old`, as Replace Existing does.
    private func replace(_ old: String, with text: String, as path: String, on device: Device) throws {
        if path != old { try deleteInTextMouth([old], replacedBy: path, in: device.package) }
        try write(text, as: path, on: device)
    }

    /// Sends what `device`, whose row names `source`, holds as the book's next version, and records it. The version's name.
    @discardableResult
    private func send(from device: Device, source: String? = nil) throws -> String {
        let result = try device.backup.back(up: device.package, bookID: bookID, source: source)
        try device.backup.markUploaded(package: device.package, bookID: bookID, result: result)
        return result.manifestName
    }

    /// Has `device`, whose row names `source`, take `version` and report any kept copy, as the sync center does.
    @discardableResult
    private func take(_ version: String, on device: Device, source: String? = nil) async throws -> StoreUpdateOutcome {
        let outcome = try await device.fetch.update(package: device.package, to: version, takesDerivedText: false, source: source ?? minutes)
        if outcome.keptBothFiles {
            try StoreFetch.reportedKeptFiles(in: device.package, bookID: bookID, storeID: device.backup.storeID, manifest: version)
        }
        return outcome
    }

    /// The manifest of `version`, from the store.
    private func stored(_ version: String, _ device: Device) throws -> StoreManifest {
        try SyncFormats.decodeManifest(Data(contentsOf: device.backup.folder.bookFolder(bookID).appendingPathComponent(version)), named: version)
    }

    /// The version and pointer as 0.6.10 or 0.6.17 would write them. Only the latter knows the book's history,
    /// and neither knows the separate history of a carried file. Returns the new version's name.
    private func asOlderTextMouthWrites(_ version: String, on device: Device, knowsBookHistory: Bool = false) throws -> String {
        var manifest = try stored(version, device)
        manifest.carriedFrom = nil
        if !knowsBookHistory { manifest.madeFrom = nil }
        let data = try SyncFormats.encode(manifest), name = StoreBackup.manifestName(for: data)
        try data.write(to: device.backup.folder.bookFolder(bookID).appendingPathComponent(name))
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: device.package))
        pointer.manifest = name
        pointer.uploaded = name
        pointer.carriedFrom = nil
        if !knowsBookHistory {
            pointer.madeFrom = nil
            pointer.madeHere = nil
        }
        try StoreFetch.write(pointer, in: device.package)
        return name
    }

    /// The book's own files on `device`, by path, without the copies kept beside them.
    private func files(on device: Device) throws -> [String: String] {
        var found: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: device.package.path) where StoreBackup.role(of: path) == "content" {
            guard !PackageFileNames.isKeptCopy(path) else { continue }
            found[path] = try? String(contentsOf: device.package.appendingPathComponent(path), encoding: .utf8)
        }
        return found
    }

    /// What the file at `path` of the package on `device` says, or nil where there is none.
    private func text(of path: String, on device: Device) -> String? {
        try? String(contentsOf: device.package.appendingPathComponent(path), encoding: .utf8)
    }

    /// Whether `device`, which holds `version`, has anything to send.
    private func hasChange(_ device: Device, since version: String) -> Bool {
        StoreBackup.look(at: device.package, bookID: bookID, storeID: device.backup.storeID, recorded: version, held: version) == .changed
    }

    // MARK: - Both changes were sent

    /// A name reused for another recording can reach an ordinary
    /// download, a device with an unsent change, or a resumed fetch.
    /// In each case the other bytes must be exportable from Kept Copies.
    func testASecondSoundUnderTheSameNamePreservesBothRecordings() async throws {
        let file = "minutes.wav", path = AudioEditPackage.setAsideTakesFolder + "/voice.caf"
        let devices = try await makeDevices(4, texts: [file: "book", path: "first"], source: file)
        let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.dropFirst().first)
        let edited = try XCTUnwrap(devices.dropFirst(2).first), stopped = try XCTUnwrap(devices.last)
        try write("unsent recording", as: path, on: edited)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: stopped.package))
        let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == path })
        pointer.files[index].onThisDevice = false
        try StoreFetch.write(pointer, in: stopped.package)

        try write("second recording", as: path, on: mac)
        let next = try send(from: mac, source: file)
        for device in [phone, edited, stopped] {
            try await take(next, on: device, source: file)
            if device.package == stopped.package { try await device.fetch.fetch(package: device.package) }
            let keepsEdit = device.package == edited.package
            XCTAssertEqual(text(of: path, on: device), keepsEdit ? "unsent recording" : "second recording")
            XCTAssertEqual(try keptFiles(in: device.package), [keepsEdit ? "second recording" : "first"])
        }
    }

    /// One device has a damaged history the sync never sees. The other
    /// takes the very same deletions because no local edit depends on them.
    func testADeviceOnlyHistoryKeepsItsSoundsWhenADeletionArrives() async throws {
        let file = "minutes.wav", live = AudioEditPackage.takesFolder + "/live.caf"
        let kept = AudioEditPackage.setAsideTakesFolder + "/stored.caf", original = AudioEditPackage.originalFile(forAudioFile: file)
        let nested = AudioEditPackage.takesFolder + "/earlier/live.caf"
        let texts = [file: "book", live: "live", kept: "stored", original: "original", nested: "earlier"]
        let devices = try await makeDevices(3, texts: texts, source: file)
        let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.dropFirst().first), other = try XCTUnwrap(devices.last)
        let local = AudioEditPackage.historyPath + LibraryIndexQuarantine.nameMarker + "20261220T121100Z"
        try write("damaged", as: local, on: phone)
        let removed = [kept, live, original, nested]
        try deleteInTextMouth(removed, in: mac.package)
        let version = try send(from: mac, source: file)
        let held = try await take(version, on: phone, source: file)
        let accepted = try await take(version, on: other, source: file)
        XCTAssertTrue(held.keptLocalChanges)
        for path in removed {
            XCTAssertEqual(try Data(contentsOf: phone.package.appendingPathComponent(path)), Data(try XCTUnwrap(texts[path]).utf8))
            XCTAssertFalse(held.changedPaths.contains(path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: other.package.appendingPathComponent(path).path))
            XCTAssertTrue(accepted.changedPaths.contains(path))
        }
    }

    /// Before the first edit, the recording's origin record alone
    /// identifies its take. It can be private to this device so far.
    func testAnUnsentOriginKeepsTheOriginalRecording() async throws {
        let book = "minutes.m4a", take = BookOrigin.originalTakeFileName
        let devices = try await makeDevices(3, texts: [book: "rendered", take: "original"], source: book)
        let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.dropFirst().first), other = try XCTUnwrap(devices.last)
        let origin = BookOrigin(kind: .recording, recordedAt: Date(), duration: 1, inputDeviceName: "Test",
                                originalTake: .init(fileName: take, lastEditedAt: Date(), policyOverride: .keep))
        try origin.save(toPackage: phone.package)
        try write("unreadable", as: BookOrigin.fileName, on: other)
        try deleteInTextMouth([take], in: mac.package)
        let version = try send(from: mac, source: book)
        for device in [phone, other] {
            let held = try await self.take(version, on: device, source: book)
            XCTAssertTrue(held.keptLocalChanges)
            XCTAssertEqual(try Data(contentsOf: device.package.appendingPathComponent(take)), Data("original".utf8))
        }
    }

    #if DEBUG
    /// An older app can add a history without taking the package lock.
    /// Test both sides of sync's move to a private name (B350).
    func testAHistoryArrivingDuringRemovalGetsItsSoundBack() async throws {
        let file = "minutes.wav", sound = AudioEditPackage.setAsideTakesFolder + "/voice.caf"
        for step in [StoreFetch.Step.lookedAt, .setAside] {
            let devices = try await makeDevices(texts: [file: "book", sound: "recording"], source: file)
            let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.last)
            try deleteInTextMouth([sound], in: mac.package)
            let version = try send(from: mac, source: file)
            let path = phone.package.appendingPathComponent(sound)
            let copy = LibraryIndexQuarantine.copyURL(for: AudioEditPackage.historyURL(in: phone.package), at: Date())
            let incoming = Data("a list this device cannot read".utf8)
            var fetch = phone.fetch
            fetch.atStep = { reached, place in
                if reached == step, place == path { try? incoming.write(to: copy) }
            }
            do {
                _ = try await fetch.update(package: phone.package, to: version, takesDerivedText: false, source: file)
                XCTFail("A late edit went unnoticed at \(step)")
            } catch is StoreFetch.UpdateDeferred {}
            XCTAssertEqual(try Data(contentsOf: copy), incoming)
            XCTAssertEqual(try Data(contentsOf: path), Data("recording".utf8))
            let retry = try await take(version, on: phone, source: file)
            XCTAssertTrue(retry.keptLocalChanges)
            XCTAssertEqual(try Data(contentsOf: path), Data("recording".utf8))
        }
    }
    #endif

    /// Start Over puts the sound aside on one device. An unsent edit on
    /// the second still needs the take at its old path. A third device
    /// with no local change takes the new empty history normally. The
    /// fourth has unsent edits from a newer TextMouth (FU108).
    func testStartingOverElsewhereKeepsTheTakeOfAnUnsentEdit() async throws {
        let file = "minutes.wav"
        let devices = try await makeDevices(4, texts: [file: "the book"], source: file)
        let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.dropFirst().first)
        let other = try XCTUnwrap(devices.dropFirst(2).first), newer = try XCTUnwrap(devices.last)
        let name = UUID().uuidString + ".caf"
        let path = AudioEditPackage.takesFolder + "/" + name
        let sound = "one spoken correction"
        try write(sound, as: path, on: mac)
        let range = AudioTimeRange(start: 0, end: 1)
        try AudioEditHistoryStore.update(package: mac.package, bookFile: file) { history in
            var list = history.listOrNew(for: file)
            list.record(.replace(range, with: .init(file: path, range: range)), at: Date())
            history.setList(list)
        }
        let first = try send(from: mac, source: file)
        for device in devices.dropFirst() {
            _ = try await device.fetch.update(package: device.package, to: first, takesDerivedText: true, source: file)
        }
        // A version this app cannot decode can still refer to the take.
        let future = #"{"version":99,"correction":"\#(path)"}"#
        try write(future, as: AudioEditPackage.historyPath, on: newer)
        try AudioEditHistoryStore.update(package: phone.package, bookFile: file) { history in
            var list = try XCTUnwrap(history.list(for: file))
            list.record(.trimEnd(at: 3), at: Date())
            history.setList(list)
        }
        try AudioEditHistoryStore.update(package: mac.package, bookFile: file) { history in
            _ = try AudioEditPackage.keepSetAside(XCTUnwrap(history.list(for: file)), inPackage: mac.package)
            history.removeList(for: file)
        }
        let reset = try send(from: mac, source: file)
        for device in devices.dropFirst() {
            _ = try await device.fetch.update(package: device.package, to: reset, takesDerivedText: true, source: file)
            let kept = device.package.appendingPathComponent("audioEdits/takes-set-aside/" + name)
            XCTAssertEqual(try Data(contentsOf: kept), Data(sound.utf8))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.package.appendingPathComponent(path).path))
        XCTAssertFalse(hasChange(other, since: reset))
        XCTAssertEqual(try Data(contentsOf: newer.package.appendingPathComponent(AudioEditPackage.historyPath)), Data(future.utf8))
        XCTAssertEqual(try Data(contentsOf: newer.package.appendingPathComponent(path)), Data(sound.utf8))
        XCTAssertTrue(hasChange(newer, since: reset))
        XCTAssertEqual(try Data(contentsOf: phone.package.appendingPathComponent(path)), Data(sound.utf8))
        XCTAssertTrue(hasChange(phone, since: reset))
        let next = try send(from: phone, source: file)
        _ = try await mac.fetch.update(package: mac.package, to: next, takesDerivedText: true, source: file)
        XCTAssertEqual(try Data(contentsOf: mac.package.appendingPathComponent(path)), Data(sound.utf8))
        guard case .found(let history, .editsFile) = AudioEditHistoryStore.read(fromPackage: mac.package, bookFile: file) else {
            return XCTFail("The unsent history did not come back")
        }
        XCTAssertEqual(history.takesInUse, [path])
        XCTAssertEqual(history.list(for: file)?.entries.count, 2)
    }

    /// The two versions were recorded before either device had the other's: the later one is the book on both, and the
    /// device that made the other keeps its file, whichever names the two files have.
    func testTheFileOfTheVersionThatLostIsKept() async throws {
        for other in [minutes, "report.txt"] {
            let devices = try await makeDevices()
            try replace(minutes, with: "The minutes, from the Mac.", as: other, on: devices[0])
            try send(from: devices[0])
            try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
            let later = try send(from: devices[1])

            let outcome = try await take(later, on: devices[0], source: other)
            XCTAssertTrue(outcome.keptBothFiles)
            XCTAssertFalse(outcome.usesOwnFile)
            XCTAssertTrue(outcome.changedContent)
            XCTAssertEqual(outcome.contentPath, minutes)
            XCTAssertEqual(try files(on: devices[0]), [minutes: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
            XCTAssertEqual(try keptNames(on: devices[0]), [other])
            // The copy stays on this device, and the same version says nothing twice.
            XCTAssertFalse(hasChange(devices[0], since: later))
            let again = try await take(later, on: devices[0])
            XCTAssertFalse(again.keptBothFiles)
            XCTAssertEqual(try send(from: devices[0]), later)
            XCTAssertEqual(try files(on: devices[1]), [minutes: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[1].package), [])
        }
    }

    /// What one device changed, added, or deleted in the version that lost, the later version was made without, and left as
    /// it was. It stays on each device that has it, no older file comes back, and the next version brings it to all, with
    /// what the later one changed (FU20).
    func testWhatTheLaterVersionLeftAloneIsNotTakenBack() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName, words = TextMouthPaths.transcriptFileName
        let extra = TextMouthPaths.podcastChaptersFileName
        let changes: [(path: String, text: String?, opens: String, make: (Device) throws -> Void)] = [
            (minutes, "The minutes, mended.", minutes, { try self.write("The minutes, mended.", as: self.minutes, on: $0) }),
            ("report.txt", "Another edition.", "report.txt", { try self.replace(self.minutes, with: "Another edition.", as: "report.txt", on: $0) }),
            (pictures, "{\"pictures\":2}", minutes, { try self.write("{\"pictures\":2}", as: pictures, on: $0) }),
            (words, "{\"segments\":[]}", minutes, { try self.write("{\"segments\":[]}", as: words, on: $0) }),
            (pictures, nil, minutes, { try deleteInTextMouth([pictures], in: $0.package) }),
        ]
        for change in changes {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", pictures: "{\"pictures\":1}"])
            /// Every file of the book on `device`, by path.
            func book(on device: Device) -> [String: String] {
                [minutes, "report.txt", pictures, words, extra].reduce(into: [:]) { found, path in
                    found[path] = try? String(contentsOf: device.package.appendingPathComponent(path), encoding: .utf8)
                }
            }
            try change.make(devices[0])
            try await take(try send(from: devices[0], source: change.opens), on: devices[2])
            try write("From the iPhone.", as: extra, on: devices[1])
            let later = try send(from: devices[1])
            for device in [devices[0], devices[2]] {
                let outcome = try await take(later, on: device, source: change.opens)
                XCTAssertFalse(outcome.keptBothFiles, change.path)
                XCTAssertFalse(outcome.changedContent, change.path)
                XCTAssertEqual(outcome.contentPath, change.opens)
                XCTAssertFalse(StoreFetch.isMissingFiles(device.package), change.path)
                XCTAssertEqual(book(on: device)[change.path], change.text)
                XCTAssertTrue(hasChange(device, since: later), change.path)
            }
            let next = try send(from: devices[0], source: change.opens)
            for device in devices.dropFirst() { try await take(next, on: device, source: device.package == devices[1].package ? minutes : change.opens) }
            for device in devices {
                XCTAssertEqual(book(on: device), book(on: devices[0]), change.path)
                XCTAssertEqual(book(on: device)[extra], "From the iPhone.")
                XCTAssertEqual(book(on: device)[change.path], change.text)
                XCTAssertEqual(book(on: device)[minutes] == nil, change.opens != minutes, "the package holds one book")
                XCTAssertEqual(try keptFiles(in: device.package), [], change.path)
                XCTAssertFalse(hasChange(device, since: next), change.path)
            }
        }
    }

    // Only a Debug build tells a test of these moments (`StoreFetch.atStep`).
    #if DEBUG
    /// `device` as an update to `version` leaves it that is stopped when it first reaches `step`, for the file `path` where one
    /// is named, or, without a step, is put off before the files come. It goes on with a copy of the package.
    private func left(
        _ device: Device, by version: String, at step: StoreFetch.Step?, of path: String? = nil, source: String? = nil
    ) async throws -> Device {
        let whole = device.package, copy = whole.deletingLastPathComponent().appendingPathComponent("Left.tmb", isDirectory: true)
        var fetch = device.fetch
        fetch.atStep = { reached, place in
            if reached == step, path == nil || path == place.lastPathComponent { try? FileManager.default.copyItem(at: whole, to: copy) }
        }
        do {
            _ = try await fetch.update(
                package: whole, to: version, takesDerivedText: false, source: source ?? minutes, mayFetch: { _ in step != nil }
            )
        } catch is StoreFetch.UpdateDeferred { try FileManager.default.copyItem(at: whole, to: copy) }
        return Device(package: copy, backup: device.backup, fetch: device.fetch, drive: device.drive)
    }

    /// The update to the version that won is put off here, as where there is no room for its files, or is stopped as they
    /// move in. Then the next version comes, from a device that went on from the one that lost. That is an ordinary
    /// change. What was sent from here still counted as unsent, so it came back into use everywhere, and the newer file was
    /// a kept copy (FU20, B369).
    func testAnUpdateThatDidNotEndLeavesWhatWasSentAsSent() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName, extra = TextMouthPaths.podcastChaptersFileName
        for (path, step) in [(minutes, nil), (pictures, nil), (minutes, .lookedAt), (pictures, .lookedAt)] as [(String, StoreFetch.Step?)] {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", pictures: "{}", extra: "{}"])
            let told = "\(path), \(step == nil ? "put off" : "stopped")"
            try write("Sent from the iPhone.", as: path, on: devices[0])
            try await take(try send(from: devices[0]), on: devices[1])
            try write("From a third device.", as: extra, on: devices[2])
            let phone = try await left(devices[0], by: try send(from: devices[2]), at: step)
            XCTAssertEqual(text(of: extra, on: phone), "{}", told)

            try write("Changed on the Mac.", as: path, on: devices[1])
            let next = try send(from: devices[1])
            let outcome = try await take(next, on: phone)
            XCTAssertFalse(outcome.keptBothFiles, told)
            XCTAssertEqual(text(of: path, on: phone), "Changed on the Mac.", told)
            XCTAssertEqual(try keptFiles(in: phone.package), [], told)
            XCTAssertFalse(hasChange(phone, since: next), told)
        }
    }

    /// The version that won dropped a track that was edited here, and the update is stopped once that one has gone. It counts
    /// as away then, but nothing comes back for it. So a track converted here stays in use, as without the stop (FU20).
    func testAStopAsADroppedTrackGoesLeavesTheOtherTracks() async throws {
        let devices = try await makeDevices(texts: ["Tapes/1.mp3": "Track 1.", "Tapes/2.mp3": "Track 2.", "Tapes/3.mp3": "Track 3."])
        try replace("Tapes/1.mp3", with: "Track 1, converted.", as: "Tapes/1.m4a", on: devices[0])
        try write("Track 3, edited.", as: "Tapes/3.mp3", on: devices[0])
        try send(from: devices[0], source: "Tapes")
        try deleteInTextMouth(["Tapes/3.mp3"], in: devices[1].package)
        let later = try send(from: devices[1], source: "Tapes")
        let phone = try await left(devices[0], by: later, at: .setAside, source: "Tapes")
        XCTAssertNil(text(of: "Tapes/3.mp3", on: phone))
        try await take(later, on: phone, source: "Tapes")
        XCTAssertEqual(text(of: "Tapes/1.m4a", on: phone), "Track 1, converted.")
        XCTAssertNil(text(of: "Tapes/1.mp3", on: phone), "the track it was made from came back")
        XCTAssertEqual(try keptFiles(in: phone.package), ["Track 3, edited."])
    }
    #endif

    /// A sends a change and B corrects it. C has seen neither when it sends a new book file. Whoever syncs with C
    /// first, every device must end up with B's correction and C's book, with nothing left to send (B366).
    func testACorrectionSurvivesEitherOrderAfterAThirdDeviceChangesTheBook() async throws {
        let changes = [
            (TextMouthPaths.pictureDescriptionsFileName, #"{"pictures":["Two doors."]}"#, #"{"pictures":["Three doors."]}"#),
            (TextMouthPaths.transcriptFileName, #"{"segments":["at four"]}"#, #"{"segments":["at a quarter to four"]}"#),
        ]
        for (path, draft, corrected) in changes {
            for (aFirst, delayed) in [(true, false), (false, false), (true, true), (false, true)] {
                let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "{}"])
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
                let order = "\(path), \(aFirst ? "A" : "B")'s version arrives first, delayed delivery \(delayed)"
                try write(draft, as: path, on: a)
                try await take(try send(from: a), on: b)
                try write(corrected, as: path, on: b)
                try send(from: b)
                try write("The minutes with an appendix.", as: minutes, on: c)
                var latest = try send(from: c)

                // Both devices can take C and send their own combinations before either learns of the other's.
                // Let the earlier send reach the other device only after it has sent the version that wins.
                if delayed {
                    let device = aFirst ? b : a
                    try await take(latest, on: device)
                    try send(from: device)
                }
                // Each takes the latest version and sends what only it changed, just as the next backup does.
                for device in aFirst ? [a, b] : [b, a] {
                    try await take(latest, on: device)
                    if hasChange(device, since: latest) { latest = try send(from: device) }
                }
                for device in devices {
                    try await take(latest, on: device)
                    XCTAssertEqual(try String(contentsOf: device.package.appendingPathComponent(path), encoding: .utf8), corrected, order)
                    XCTAssertEqual(try files(on: device), [minutes: "The minutes with an appendix."], order)
                    XCTAssertEqual(try keptFiles(in: device.package), [], order)
                    XCTAssertFalse(StoreFetch.isMissingFiles(device.package), order)
                    XCTAssertFalse(hasChange(device, since: latest), order)
                }
            }
        }
    }

    /// Two devices went on from the draft before the other book arrived. Even after mending a pointer, the newest
    /// correction must survive without passing the change of book off as one made with the first writer's book seen.
    func testAnEarlierDraftDoesNotMakeTheBooksOwnFileAnAncestor() async throws {
        let words = TextMouthPaths.transcriptFileName
        let devices = try await makeDevices(4)
        let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first)
        let c = try XCTUnwrap(devices.dropFirst(2).first), d = try XCTUnwrap(devices.last)
        try write("First edition.", as: minutes, on: a)
        try write("Draft.", as: words, on: a)
        try await take(try send(from: a), on: b)
        try write("First correction.", as: words, on: b)
        try await take(try send(from: b), on: d)
        try write("Second correction.", as: words, on: d)
        try send(from: d)

        // C and A have each changed the book. A sends C's book with A's draft while B and D are away.
        try write("The other edition.", as: minutes, on: c)
        try await take(try send(from: c), on: a)
        let combined = try send(from: a)
        try write("{", as: StorePointer.fileName, on: d)
        try await d.fetch.mendPointer(in: d.package, of: bookID, newest: combined)
        let change = try await take(combined, on: d)
        XCTAssertTrue(change.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: d.package), ["First edition."])
        let latest = try send(from: d)
        for device in devices {
            try await take(latest, on: device)
            XCTAssertEqual(try String(contentsOf: device.package.appendingPathComponent(words), encoding: .utf8), "Second correction.")
            XCTAssertEqual(try files(on: device), [minutes: "The other edition."])
            XCTAssertFalse(hasChange(device, since: latest))
        }
    }

    /// B and A both take C. D learns of B's correction from that combination alone. Even if D goes on editing
    /// while B is away, the delayed combination with A's draft must leave the correction in use (B366).
    func testACorrectionTravelsWithTheFileThatWasCarriedOver() async throws {
        let words = TextMouthPaths.transcriptFileName
        let devices = try await makeDevices(4)
        let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first)
        let c = try XCTUnwrap(devices.dropFirst(2).first), d = try XCTUnwrap(devices.last)
        try write("At four.", as: words, on: a)
        let draft = try send(from: a)
        try await take(draft, on: b)
        try write("At a quarter to four.", as: words, on: b)
        let correction = try send(from: b)
        try write("The minutes with an appendix.", as: minutes, on: c)
        let book = try send(from: c)
        try await take(book, on: b)
        let withCorrection = try send(from: b)
        try await take(withCorrection, on: d)
        // A later save by an older TextMouth drops the optional key but leaves the transcript untouched.
        try await take(withCorrection, on: c)
        try write("Two open doors.", as: TextMouthPaths.pictureDescriptionsFileName, on: c)
        let relayed = try asOlderTextMouthWrites(try send(from: c), on: c, knowsBookHistory: true)
        try await take(relayed, on: d)
        XCTAssertEqual(StoreFetch.pointer(in: d.package)?.carriedFrom?[words]?.versions, [correction, draft])
        try write("At a quarter to four on Tuesday.", as: words, on: d)
        try send(from: d)

        try await take(book, on: a)
        let withDraft = try send(from: a)
        try await take(withDraft, on: d)
        XCTAssertTrue(hasChange(d, since: withDraft))
        let latest = try send(from: d)
        for device in devices {
            try await take(latest, on: device)
            XCTAssertEqual(try String(contentsOf: device.package.appendingPathComponent(words), encoding: .utf8), "At a quarter to four on Tuesday.")
            XCTAssertEqual(try files(on: device), [minutes: "The minutes with an appendix."])
            XCTAssertFalse(hasChange(device, since: latest))
        }
    }

    /// A and B wrote independently. B's version names A's because it took A's book before it could send,
    /// although B had already written its words. The two texts are not a draft and its correction (order 875).
    func testAChangeMadeBeforeTheOtherWritersVersionCameKeepsBothTexts() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName
        let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", pictures: "Two doors."])
        let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
        try write("Two open doors.", as: pictures, on: a)
        try write("Two doors and a ramp.", as: pictures, on: b)
        let first = try await take(try send(from: a), on: b)
        XCTAssertTrue(first.usesOwnFile)
        XCTAssertEqual(try keptFiles(in: b.package), ["Two open doors."])
        try send(from: b)
        try write("The minutes with an appendix.", as: minutes, on: c)
        try await take(try send(from: c), on: a)
        let combined = try send(from: a)
        let change = try await take(combined, on: b)
        XCTAssertTrue(change.keptBothFiles)
        XCTAssertEqual(try String(contentsOf: b.package.appendingPathComponent(pictures), encoding: .utf8), "Two open doors.")
        XCTAssertEqual(try keptFiles(in: b.package), ["Two doors and a ramp.", "Two open doors."])
        XCTAssertFalse(hasChange(b, since: combined))
    }

    /// The shared version is still there, but the version of the draft is gone or damaged. The update can finish
    /// without guessing that the correction may be discarded.
    func testACorrectionIsKeptWhenItsDraftCannotBeRead() async throws {
        let path = TextMouthPaths.pictureDescriptionsFileName
        for damaged in [false, true] {
            let devices = try await makeDevices(3)
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
            try write("Two doors.", as: path, on: a)
            let draft = try send(from: a)
            try await take(draft, on: b)
            try write("Three doors.", as: path, on: b)
            try send(from: b)
            try write("The minutes with an appendix.", as: minutes, on: c)
            try await take(try send(from: c), on: a)
            let combined = try send(from: a)
            let file = a.backup.folder.bookFolder(bookID).appendingPathComponent(draft)
            if damaged { try Data("{".utf8).write(to: file) } else { try FileManager.default.removeItem(at: file) }

            let change = try await take(combined, on: b)
            XCTAssertTrue(change.keptBothFiles)
            XCTAssertEqual(try keptFiles(in: b.package), ["Three doors."])
            XCTAssertEqual(try keptNames(on: b), [path])
            XCTAssertEqual(try files(on: b), [minutes: "The minutes with an appendix."])
            let again = try await take(combined, on: b)
            XCTAssertFalse(again.keptBothFiles)
            XCTAssertFalse(hasChange(b, since: combined))
        }
    }

    /// The restored words were in both devices' history before the fork. Only a draft on the correcting device's
    /// own branch counts, or the restoration on the other device could never reach it.
    func testAWordingFromBeforeTheForkCanBeRestored() async throws {
        let words = TextMouthPaths.transcriptFileName
        let devices = try await makeDevices(texts: [minutes: "The first minutes.", words: "At four."])
        let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last)
        try write("At five.", as: words, on: a)
        try await take(try send(from: a), on: b)
        try write("More details.", as: TextMouthPaths.pictureDescriptionsFileName, on: b)
        try send(from: b)
        try write("At four.", as: words, on: a)
        try await take(try send(from: a), on: b)
        XCTAssertEqual(try String(contentsOf: b.package.appendingPathComponent(words), encoding: .utf8), "At four.")
        XCTAssertEqual(try keptFiles(in: b.package), [])
    }

    /// A change stays even on a device that has the book's own file away: it was freed, or lost, or the update that
    /// set it aside was stopped and its pointer then damaged (FU80). The transcript corrected here gave way to the older one on
    /// every device, and nobody was told.
    func testWhatTheLaterVersionLeftAloneStaysWhereTheBookIsAway() async throws {
        let words = TextMouthPaths.transcriptFileName, old = "{\"segments\":[]}", corrected = "{\"segments\":[\"corrected\"]}"
        for (own, replacesThere) in [(minutes, false), (minutes, true), ("report.txt", true)] {
            let devices = try await makeDevices(texts: [minutes: "The first minutes.", words: old]), told = "\(own), \(replacesThere)"
            try write(corrected, as: words, on: devices[0])
            if own != minutes { try replace(minutes, with: "The minutes, from the Mac.", as: own, on: devices[0]) }
            try send(from: devices[0], source: own)
            try write("From the iPhone.", as: replacesThere ? minutes : TextMouthPaths.podcastChaptersFileName, on: devices[1])
            let later = try send(from: devices[1])
            try FileManager.default.removeItem(at: devices[0].package.appendingPathComponent(own))

            let outcome = try await take(later, on: devices[0], source: own)
            XCTAssertEqual(outcome.keptBothFiles, own != minutes, told)
            XCTAssertEqual(try keptFiles(in: devices[0].package), own == minutes ? [] : ["The minutes, from the Mac."], told)
            try await devices[0].fetch.fetch(package: devices[0].package)
            XCTAssertTrue(hasChange(devices[0], since: later), told)
            let next = try send(from: devices[0])
            try await take(next, on: devices[1])
            for device in devices {
                XCTAssertEqual(try String(contentsOf: device.package.appendingPathComponent(words), encoding: .utf8), corrected, told)
                XCTAssertEqual(try files(on: device), [minutes: replacesThere ? "From the iPhone." : "The first minutes."], told)
            }
        }
    }

    /// The version that wins is the very one that this device's was made from, recorded late. What this device has changed
    /// since stays (FU20).
    func testAVersionAlreadyLeftDoesNotComeBack() async throws {
        let devices = try await makeDevices()
        try write("The second minutes.", as: minutes, on: devices[0])
        let second = try send(from: devices[0])
        try write("The third minutes.", as: minutes, on: devices[0])
        try send(from: devices[0])
        let outcome = try await take(second, on: devices[0])
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "The third minutes."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), [])
        XCTAssertTrue(hasChange(devices[0], since: second))
    }

    /// A recording took the place of the text here, sent or not, while the other device only added a file to the text. The
    /// row stays a recording's (B250).
    func testARecordingKeepsItsKindWhenATextsVersionComes() async throws {
        for isSent in [false, true] {
            let devices = try await makeDevices()
            try replace(minutes, with: "The minutes, read aloud.", as: "minutes.m4b", on: devices[0])
            if isSent { try send(from: devices[0], source: "minutes.m4b") }
            try write("{}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[1])
            let outcome = try await devices[0].fetch.update(
                package: devices[0].package, to: send(from: devices[1]), takesDerivedText: true, changesKind: true, source: "minutes.m4b"
            )
            XCTAssertFalse(outcome.changedContent)
            XCTAssertEqual(outcome.contentPath, "minutes.m4b")
            XCTAssertEqual(try files(on: devices[0]), ["minutes.m4b": "The minutes, read aloud."])
        }
    }

    // MARK: - An earlier file of the book in another device's version (B370)

    /// The first device replaces the book's file at `path` by a second edition, which the second one takes, and then by a
    /// third, as `name`, if one is given. The third device has seen neither, and sends a transcript last. The second takes
    /// that, goes on with the second edition (FU20) and whatever `edit` makes of it, and sends the two together.
    /// - Returns: the devices, the version with the second edition, and the last one, which the first device is to take.
    private func comeBack(
        at path: String, of texts: [String: String]? = nil, third name: String?, after edit: (Device) throws -> Void = { _ in }
    ) async throws -> (devices: [Device], second: String, latest: String) {
        let source = PackageFileNames.topLevelName(path), devices = try await makeDevices(3, texts: texts, source: texts == nil ? nil : source)
        try write("Second edition.", as: path, on: devices[0])
        let second = try send(from: devices[0], source: source)
        try await take(second, on: devices[1], source: source)
        if let name {
            try replace(path, with: "Third edition.", as: name, on: devices[0])
            try send(from: devices[0], source: PackageFileNames.topLevelName(name))
        }
        try write("At four.", as: TextMouthPaths.transcriptFileName, on: devices[2])
        try await take(try send(from: devices[2], source: source), on: devices[1], source: source)
        try edit(devices[1])
        return (devices, second, try send(from: devices[1], source: source))
    }

    /// Has `device`, whose row names `source`, send what it holds, and the others take that. Then the only file of the book
    /// anywhere is `name` with the third edition, with the transcript beside it, and nothing is left to send.
    private func expectThirdEdition(as name: String, from device: Device, on devices: [Device], rows: [String]) async throws {
        let next = try send(from: device, source: name)
        for (other, row) in zip(devices, rows) {
            if other.package != device.package {
                let outcome = try await take(next, on: other, source: row)
                XCTAssertEqual(outcome.contentPath, name)
            }
            XCTAssertEqual(try files(on: other), [name: "Third edition."])
            XCTAssertEqual(text(of: TextMouthPaths.transcriptFileName, on: other), "At four.")
            XCTAssertFalse(hasChange(other, since: next))
        }
    }

    /// The third edition went on from the second, which nobody has changed on the way back. It stays in use, whatever its
    /// name, and goes up again, and nobody hears of two changes. A copy of the second stays where it was passed over.
    func testAnEarlierEditionDoesNotComeBackWithAThirdDevicesTranscript() async throws {
        for name in [minutes, "third.txt"] {
            let (devices, _, latest) = try await comeBack(at: minutes, third: name)
            let outcome = try await take(latest, on: devices[0], source: name)
            XCTAssertFalse(outcome.keptBothFiles, name)
            XCTAssertFalse(outcome.changedContent, name)
            XCTAssertEqual(outcome.contentPath, name)
            XCTAssertEqual(try files(on: devices[0]), [name: "Third edition."])
            let names = try FileManager.default.contentsOfDirectory(atPath: devices[0].package.path)
            let copy = devices[0].package.appendingPathComponent(try XCTUnwrap(names.first(where: PackageFileNames.isKeptDownload)))
            XCTAssertEqual(KeptCopyNote(on: copy), KeptCopyNote(path: minutes, version: latest), name)
            try await expectThirdEdition(as: name, from: devices[0], on: devices, rows: [name, minutes, minutes])
            XCTAssertEqual(try devices.map { try keptFiles(in: $0.package) }, [["Second edition."], [], []], name)
        }
    }

    /// The first device has left its second edition alone, and that comes back as the same file. There is nothing to keep.
    func testTheSameEditionIsNoEarlierOne() async throws {
        let (devices, _, latest) = try await comeBack(at: minutes, third: nil)
        let outcome = try await take(latest, on: devices[0])
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "Second edition."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), [])
        XCTAssertFalse(hasChange(devices[0], since: latest))
    }

    /// The device with the third edition has taken a version in between that knows nothing of the second. So the book's own
    /// versions no longer name the one it went on from, and only the file's do (order 3663).
    func testAnEditionStillTellsWhatItWentOnFrom() async throws {
        let devices = try await makeDevices(3)
        try replace(minutes, with: "Second edition.", as: "second.txt", on: devices[0])
        let second = try send(from: devices[0], source: "second.txt")
        try await take(second, on: devices[1])
        try replace("second.txt", with: "Third edition.", as: "third.txt", on: devices[1])
        try write("An edition from the iPhone.", as: minutes, on: devices[2])
        let between = try await take(try send(from: devices[2]), on: devices[1], source: "third.txt")
        XCTAssertTrue(between.usesOwnFile, "both changed the file they began with")
        let third = try stored(try send(from: devices[1], source: "third.txt"), devices[1])
        XCTAssertEqual(third.madeFrom?.contains(second), false)
        XCTAssertEqual(third.carriedFrom?["third.txt"]?.versions.first, second)

        // The first device has heard of none of this, and sends the second edition with a transcript.
        try write("At four.", as: TextMouthPaths.transcriptFileName, on: devices[0])
        let outcome = try await take(try send(from: devices[0], source: "second.txt"), on: devices[1], source: "third.txt")
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[1]), ["third.txt": "Third edition."])
        try await expectThirdEdition(as: "third.txt", from: devices[1], on: devices, rows: ["second.txt", "third.txt", minutes])
    }

    /// The second device goes back to the first edition once it has seen the second, and before it hears of a third device's
    /// change. That one never saw the second edition, and either left the first one alone or replaced it. The device that
    /// still has the second edition takes the one put back, and keeps its own: only the file's line tells that somebody
    /// chose the first one again. The second edition had come back, and the choice was undone on every device without a word.
    func testAnEditionPutBackOnPurposeStays() async throws {
        let first = "The first minutes."
        for (path, new) in [(TextMouthPaths.transcriptFileName, "At four."), (minutes, "An edition from the iPhone.")] {
            let devices = try await makeDevices(3)
            try write("Second edition.", as: minutes, on: devices[0])
            try await take(try send(from: devices[0]), on: devices[1])
            try write(first, as: minutes, on: devices[1])
            try write(new, as: path, on: devices[2])
            let between = try send(from: devices[2])
            let met = try await take(between, on: devices[1])
            XCTAssertEqual(met.usesOwnFile, path == minutes, path)
            XCTAssertTrue(hasChange(devices[1], since: between), path)
            let back = try send(from: devices[1])
            XCTAssertNotEqual(back, between, path)

            let outcome = try await take(back, on: devices[0])
            XCTAssertTrue(outcome.keptBothFiles, path)
            XCTAssertFalse(outcome.usesOwnFile, path)
            XCTAssertEqual(try keptFiles(in: devices[0].package), ["Second edition."], path)
            try await take(back, on: devices[2])
            for device in devices {
                XCTAssertEqual(try files(on: device), [minutes: first], path)
                XCTAssertFalse(hasChange(device, since: back), path)
                XCTAssertEqual(try send(from: device), back, path)
            }
        }
    }

    /// The second device keeps a change of its own as the second edition comes, and never sends it: its listener goes back to
    /// the first edition. Only a changed file stays in the place of another's, so this one was chosen over the second edition,
    /// though it is the very file of the first version. A device with the second edition takes it, and keeps its own. So it
    /// is where an older TextMouth made that version, where the second device had sent the first edition with chapters of its
    /// own before, and with each later version that brings the file.
    func testAnEditionChosenOverAnothersIsNoEarlierOne() async throws {
        let first = "The first minutes.", pictures = TextMouthPaths.pictureDescriptionsFileName
        for number in 0..<16 {
            let (isOlder, hasSent, way) = (number & 1 != 0, number & 2 != 0, number / 4)
            let devices = try await makeDevices(4), told = "older \(isOlder), sent \(hasSent), way \(way)"
            let start = try XCTUnwrap(StoreFetch.pointer(in: devices[0].package)).manifest
            if hasSent {
                try write("{}", as: TextMouthPaths.podcastChaptersFileName, on: devices[1])
                try send(from: devices[1])
            }
            try write("Second edition.", as: minutes, on: devices[0])
            let second = try send(from: devices[0])
            try await take(second, on: devices[2])
            try write("At four.", as: TextMouthPaths.transcriptFileName, on: devices[2])
            try send(from: devices[2])

            try write("From the iPad.", as: minutes, on: devices[1])
            let met = try await take(second, on: devices[1])
            XCTAssertTrue(met.usesOwnFile, told)
            try write(first, as: minutes, on: devices[1])
            var back = try send(from: devices[1])
            if isOlder { back = try asOlderTextMouthWrites(back, on: devices[1], knowsBookHistory: true) }
            if way > 0 {
                // A fourth device sends it with picture descriptions, its own or those that the first one sent meanwhile.
                try await take(back, on: devices[3])
                try write("{}", as: pictures, on: devices[way == 2 ? 0 : 3])
                if way == 2 { try await take(try send(from: devices[0]), on: devices[3]) }
                back = try send(from: devices[3])
            }
            if way == 3 {
                // An older TextMouth did, and drops the line, which the second device still has as it goes on.
                back = try asOlderTextMouthWrites(back, on: devices[3], knowsBookHistory: true)
                try await take(back, on: devices[1])
                try write("{ }", as: pictures, on: devices[1])
                back = try send(from: devices[1])
            }
            XCTAssertTrue(try stored(back, devices[2]).bookLine.contains(start), told)

            let outcome = try await take(back, on: devices[2])
            XCTAssertTrue(outcome.keptBothFiles, told)
            XCTAssertFalse(outcome.usesOwnFile, told)
            XCTAssertEqual(try files(on: devices[2]), [minutes: first], told)
            XCTAssertEqual(try keptFiles(in: devices[2].package), ["Second edition."], told)
        }
    }

    /// Gives the book on `device` two more files, so that no other version is as near to the one it makes next, even without
    /// its transcript.
    private func addFiles(on device: Device) throws {
        for path in [TextMouthPaths.pictureDescriptionsFileName, TextMouthPaths.podcastChaptersFileName] { try write("{}", as: path, on: device) }
    }

    /// A power cut took the pointer on a device whose file nobody else has. Nothing tells any more what that went on from, so
    /// it doesn't take over the line of the second edition, which the version in the mended pointer has (FU80), and neither
    /// from another version with that edition that comes before it goes up.
    func testAnEditionOfUnknownOriginTakesOverNoLine() async throws {
        for isBetween in [false, true] {
            let made = try await comeBack(at: minutes, third: minutes, after: addFiles), device = made.devices[1]
            var latest = made.latest
            XCTAssertEqual(try stored(latest, device).bookLine.first, made.second)
            try write("Fourth edition.", as: minutes, on: device)
            try await losePointer(on: device, newest: latest)
            if isBetween {
                try await take(latest, on: made.devices[2])
                try write("At five.", as: TextMouthPaths.transcriptFileName, on: made.devices[2])
                latest = try send(from: made.devices[2])
                XCTAssertEqual(try stored(latest, device).carriedFrom?[minutes]?.versions.prefix(2), [made.latest, made.second])
                try await take(latest, on: device)
            }
            let next = try stored(try send(from: device), device)
            XCTAssertEqual(next.files.first(where: \.isBookFile)?.sha256, try FileDigest.sha256(of: device.package.appendingPathComponent(minutes)))
            XCTAssertEqual(next.madeWithout?.first, latest, "\(isBetween)")
            XCTAssertEqual(next.bookLine, [], "\(isBetween)")
        }
    }

    /// It came in the middle of an update, with the third edition in place and the version's transcript still to come. The
    /// pointer then names the version of before, whose line isn't the third edition's. The update brings that.
    func testAnEditionThatCameBeforeAStopTakesOverNoLine() async throws {
        let words = TextMouthPaths.transcriptFileName
        let (devices, _, held) = try await comeBack(at: minutes, third: minutes, after: addFiles), device = devices[1]
        try await take(held, on: devices[0])
        try write("At five.", as: words, on: devices[0])
        let newest = try send(from: devices[0])
        try write("Third edition.", as: minutes, on: device)
        try await losePointer(on: device, newest: newest)
        let mended = try XCTUnwrap(StoreFetch.pointer(in: device.package))
        XCTAssertEqual(mended.manifest, held)
        XCTAssertNil(mended.carriedFrom?[minutes])

        let outcome = try await take(newest, on: device)
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: device), [minutes: "Third edition."])
        XCTAssertEqual(text(of: words, on: device), "At five.")
        XCTAssertEqual(StoreFetch.pointer(in: device.package)?.carriedFrom, try stored(newest, device).carriedFrom)
        XCTAssertFalse(hasChange(device, since: newest))
    }

    /// Both devices changed the book's file, whether or not the two have one name. The one that stays here went on from this
    /// device's versions alone, and says so also once another version with the other's has come before it went up. The
    /// transcript that came with that and was corrected here did go on from it.
    func testAFileKeptInThePlaceOfAnotherIsNotTakenForOneMadeFromIt() async throws {
        let words = TextMouthPaths.transcriptFileName, extra = TextMouthPaths.podcastChaptersFileName
        for (name, isBetween) in [(minutes, false), (minutes, true), ("other.txt", false), ("other.txt", true)] {
            let devices = try await makeDevices(3), told = "\(name), \(isBetween)"
            // The transcript has a line of its own, since a third device's version came before it went up again.
            try write("At four.", as: words, on: devices[1])
            try send(from: devices[1])
            try write("{}", as: extra, on: devices[2])
            try await take(try send(from: devices[2]), on: devices[1])
            try write("Second edition.", as: minutes, on: devices[0])
            let second = try send(from: devices[0]), first = try XCTUnwrap(stored(second, devices[0]).madeFrom?.first)
            try write("Third edition.", as: minutes, on: devices[0])
            try replace(minutes, with: "An edition from the iPhone.", as: name, on: devices[1])
            let theirs = try send(from: devices[1], source: name)
            let met = try await take(theirs, on: devices[0])
            XCTAssertTrue(met.usesOwnFile, told)
            var latest = theirs
            if isBetween {
                try write("{ }", as: extra, on: devices[1])
                latest = try send(from: devices[1], source: name)
                try await take(latest, on: devices[0])
            }
            try write("At five.", as: words, on: devices[0])
            let next = try send(from: devices[0]), third = try stored(next, devices[0])
            XCTAssertTrue(Set(third.madeWithout ?? []).isSuperset(of: [theirs, latest]), told)
            XCTAssertEqual(third.bookLine, [second, first], told)
            XCTAssertEqual(third.carriedFrom?[words]?.versions.first, latest, told)

            let outcome = try await take(next, on: devices[1], source: name)
            XCTAssertTrue(outcome.keptBothFiles, told)
            XCTAssertEqual(try files(on: devices[1]), [minutes: "Third edition."], told)
            XCTAssertEqual(try keptFiles(in: devices[1].package), ["An edition from the iPhone."], told)
        }
    }

    #if DEBUG
    /// The update that brings a file is stopped as the next one's turn comes. The file is in place then, and the line that the
    /// version of before has for its own isn't this one's. Taken for one that waits, it went up with a version that nobody
    /// had asked for.
    func testAFileInPlaceBeforeAStopHasTheLineOfItsOwnVersion() async throws {
        let words = TextMouthPaths.transcriptFileName, pictures = TextMouthPaths.pictureDescriptionsFileName
        for (path, next) in [(minutes, words), (pictures, words)] {
            // Both versions have a line for the file, since a third device's version came in between.
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", pictures: "{}"])
            try write("Second.", as: path, on: devices[0])
            try send(from: devices[0])
            try write("At four.", as: words, on: devices[2])
            try await take(try send(from: devices[2]), on: devices[0])
            let held = try send(from: devices[0])
            XCTAssertNotNil(try stored(held, devices[0]).carriedFrom?[path], path)
            for device in devices.dropFirst() { try await take(held, on: device) }
            try write("Third.", as: path, on: devices[0])
            try write("At five.", as: next, on: devices[0])
            let newest = try send(from: devices[0])

            let phone = try await left(devices[1], by: newest, at: .lookedAt, of: next)
            XCTAssertEqual(text(of: path, on: phone), "Third.", path)
            XCTAssertEqual(text(of: next, on: phone), "At four.", path)
            try await take(newest, on: phone)
            XCTAssertEqual(text(of: next, on: phone), "At five.", path)
            XCTAssertEqual(StoreFetch.pointer(in: phone.package)?.carriedFrom, try stored(newest, phone).carriedFrom, path)
            XCTAssertEqual(try send(from: phone), newest, path)
        }
    }
    #endif

    /// A second wording waits to go up again when a third comes that is in place here already: TextMouth was stopped before the
    /// pointer followed it, or somebody wrote the same on both devices. Nothing waits any more, and nothing goes up.
    func testNothingWaitsBehindAFileThatIsInPlaceAlready() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName
        for path in [minutes, pictures] {
            let devices = try await makeDevices(3, texts: [minutes: "First.", pictures: "First."])
            try write("Second.", as: path, on: devices[0])
            try send(from: devices[0])
            try write("At four.", as: TextMouthPaths.transcriptFileName, on: devices[2])
            try await take(try send(from: devices[2]), on: devices[0])
            for device in [devices[2], devices[0]] { try write("Third.", as: path, on: device) }
            let latest = try send(from: devices[2])
            let outcome = try await take(latest, on: devices[0])
            XCTAssertFalse(outcome.keptBothFiles, path)
            XCTAssertEqual(StoreFetch.pointer(in: devices[0].package)?.carriedFrom ?? [:], try stored(latest, devices[0]).carriedFrom, path)
            XCTAssertEqual(try send(from: devices[0]), latest, path)
        }
    }

    /// A second wording, of the book or of a file beside it, waits to go up again when it is lost here, and a download brings
    /// the first one, which the version has. Nobody has put that back, so the device that still has the second goes on with it.
    func testADownloadInThePlaceOfALostFilePutsNothingBack() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName
        for path in [minutes, pictures] {
            let devices = try await makeDevices(3, texts: [minutes: "First.", pictures: "First."])
            try write("Second.", as: path, on: devices[0])
            try await take(try send(from: devices[0]), on: devices[1])
            try write("At four.", as: TextMouthPaths.transcriptFileName, on: devices[2])
            let latest = try send(from: devices[2])
            try await take(latest, on: devices[0])
            try FileManager.default.removeItem(at: devices[0].package.appendingPathComponent(path))
            try await devices[0].fetch.fetch(package: devices[0].package)
            XCTAssertEqual(text(of: path, on: devices[0]), "First.", path)
            XCTAssertEqual(try send(from: devices[0]), latest, path)

            try await take(latest, on: devices[1])
            let next = try send(from: devices[1])
            for device in devices {
                try await take(next, on: device)
                XCTAssertEqual(text(of: path, on: device), "Second.", path)
                XCTAssertEqual(try keptFiles(in: device.package), [], path)
            }
        }
    }

    /// The same as for `testAnEditionOfUnknownOriginTakesOverNoLine`, where a file is missing as well, which a download brings
    /// before the edition goes up. The line of the version's own edition doesn't come with it.
    func testADownloadBringsAnEditionOfUnknownOriginNoLine() async throws {
        let (devices, _, latest) = try await comeBack(at: minutes, third: minutes, after: addFiles), device = devices[1]
        try write("Fourth edition.", as: minutes, on: device)
        try FileManager.default.removeItem(at: device.package.appendingPathComponent(TextMouthPaths.transcriptFileName))
        try await losePointer(on: device, newest: latest)
        try await device.fetch.fetch(package: device.package)
        XCTAssertEqual(try files(on: device), [minutes: "Fourth edition."])
        XCTAssertEqual(text(of: TextMouthPaths.transcriptFileName, on: device), "At four.")
        let next = try stored(try send(from: device), device)
        XCTAssertEqual(next.madeWithout?.first, latest)
        XCTAssertEqual(next.bookLine, [])
    }

    /// Wherever something else can have happened to the second edition, the later version wins as ever, and the third
    /// edition becomes the kept copy that its listener hears of (B161): one kept file too many rather than one too few.
    func testInDoubtTheLaterVersionStillWins() async throws {
        let track = "Tracks/1.mp3", tracks = [track: "First edition.", "Tracks/2.mp3": "Second track."]
        /// The folder in the store with the book's versions.
        func folder(_ device: Device) -> URL { device.backup.folder.bookFolder(bookID) }
        let cases: [(
            told: String, path: String, texts: [String: String]?, wins: String, edit: (Device) throws -> Void,
            before: (_ devices: [Device], _ second: String, _ latest: String) async throws -> String
        )] = [
            ("both changed it", minutes, nil, "From the iPad.", { try self.write("From the iPad.", as: self.minutes, on: $0) }, { $2 }),
            ("put back on purpose", minutes, nil, "Second edition.", { device in
                try self.write("From the iPad.", as: self.minutes, on: device)
                try self.send(from: device)
                try self.write("Second edition.", as: self.minutes, on: device)
            }, { $2 }),
            ("a version that is gone", minutes, nil, "Second edition.", { _ in }, { devices, second, latest in
                try FileManager.default.removeItem(at: folder(devices[0]).appendingPathComponent(second))
                return latest
            }),
            ("a damaged version", minutes, nil, "Second edition.", { _ in }, { devices, second, latest in
                try Data("{".utf8).write(to: folder(devices[0]).appendingPathComponent(second))
                return latest
            }),
            ("an older TextMouth", minutes, nil, "Second edition.", { _ in }, { devices, _, latest in
                try self.asOlderTextMouthWrites(latest, on: devices[1], knowsBookHistory: true)
            }),
            ("a freed book", minutes, nil, "Second edition.", { _ in }, { devices, _, latest in
                let mac = devices[0]
                let removal = StoreRemoval(folder: mac.backup.folder, storeID: mac.backup.storeID, staging: mac.backup.staging)
                _ = try await removal.removeDownload(of: mac.package, bookID: self.bookID, mayDownload: true)
                for item in try mac.drive.list(folder(mac)) { mac.drive.setNotDownloaded(item.name, false) }
                return latest
            }),
            ("a book of several tracks", track, tracks, "Second edition.", { _ in }, { $2 }),
        ]
        for (told, path, texts, wins, edit, before) in cases {
            let (devices, second, latest) = try await comeBack(at: path, of: texts, third: path, after: edit)
            let version = try await before(devices, second, latest)
            let outcome = try await take(version, on: devices[0], source: PackageFileNames.topLevelName(path))
            XCTAssertTrue(outcome.keptBothFiles, told)
            XCTAssertFalse(outcome.usesOwnFile, told)
            XCTAssertEqual(try keptFiles(in: devices[0].package), ["Third edition."], told)
            if StoreFetch.isMissingFiles(devices[0].package) { try await devices[0].fetch.fetch(package: devices[0].package) }
            XCTAssertEqual(text(of: path, on: devices[0]), wins, told)
            XCTAssertFalse(hasChange(devices[0], since: version), told)
        }
    }

    /// The third edition has a name of TextMouth's own, for which other rules hold (B141). So the later version wins.
    func testInDoubtAboutAReservedNameTheLaterVersionStillWins() async throws {
        let reserved = "content.md.txt", (devices, _, latest) = try await comeBack(at: minutes, third: reserved)
        let outcome = try await take(latest, on: devices[0], source: reserved)
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertFalse(outcome.usesOwnFile)
        XCTAssertEqual(outcome.contentPath, minutes)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "Second edition."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["Third edition."])
    }

    /// The book gets a second track on one device, which had changed the first as well, and another device's change of that
    /// comes. Nothing says then which track went on from the one that both had, so the next version has no line for either.
    func testABookThatIsOfSeveralTracksNowHasNoLine() async throws {
        let devices = try await makeDevices(texts: ["Tapes/1.mp3": "Track 1."], source: "Tapes")
        try write("Track 1, from the Mac.", as: "Tapes/1.mp3", on: devices[0])
        let first = try send(from: devices[0], source: "Tapes")
        for number in 1...2 { try write("Track \(number), from the iPhone.", as: "Tapes/\(number).mp3", on: devices[1]) }
        let own = try await take(first, on: devices[1], source: "Tapes")
        XCTAssertTrue(own.usesOwnFile)
        let next = try stored(try send(from: devices[1], source: "Tapes"), devices[1])
        XCTAssertEqual(next.files.filter(\.isBookFile).count, 2)
        XCTAssertEqual(next.carriedFrom, [:])
    }

    /// Both devices wrote a transcript as well, which the listener hears of. That says nothing of the edition passed over, so
    /// the device that still has it takes the third one as an ordinary change.
    func testWordsWrittenApartDoNotSetAnEarlierEditionAside() async throws {
        let (devices, _, latest) = try await comeBack(at: minutes, third: minutes)
        try write("At five.", as: TextMouthPaths.transcriptFileName, on: devices[0])
        let outcome = try await take(latest, on: devices[0])
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["At four.", "Second edition."])
        let next = try send(from: devices[0])
        XCTAssertNil(try stored(next, devices[0]).madeWithout)
        let ordinary = try await take(next, on: devices[1])
        XCTAssertFalse(ordinary.keptBothFiles)
        XCTAssertEqual(try files(on: devices[1]), [minutes: "Third edition."])
        XCTAssertEqual(try keptFiles(in: devices[1].package), [])
    }

    /// The fourth edition stays here in the place of a third device's, so the version named here isn't its own. That is doubt
    /// enough: the second edition is kept and told of, as for any two changes, though the fourth did go on from it.
    func testInDoubtBesideAFileSetAsideTheOtherIsToldOf() async throws {
        let (devices, _, latest) = try await comeBack(at: minutes, third: minutes)
        try write("Fourth edition.", as: minutes, on: devices[0])
        try write("From the iPad.", as: minutes, on: devices[2])
        let met = try await take(try send(from: devices[2]), on: devices[0])
        XCTAssertTrue(met.usesOwnFile)
        let outcome = try await take(latest, on: devices[0])
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertTrue(outcome.usesOwnFile)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "Fourth edition."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["From the iPad.", "Second edition."])
    }

    #if DEBUG
    /// The third edition is another device's, and has only landed here in an update that was stopped. The version named here
    /// isn't its own then, so that is doubt enough.
    func testInDoubtAfterAStopTheLaterVersionStillWins() async throws {
        let words = TextMouthPaths.transcriptFileName
        let devices = try await makeDevices(4, texts: [minutes: "First edition.", words: "At four."])
        try write("Second edition.", as: minutes, on: devices[0])
        let second = try send(from: devices[0])
        for device in [devices[1], devices[3]] { try await take(second, on: device) }
        try write("Third edition.", as: minutes, on: devices[0])
        try write("At five.", as: words, on: devices[0])
        let phone = try await left(devices[3], by: try send(from: devices[0]), at: .lookedAt, of: words)
        XCTAssertEqual(try files(on: phone), [minutes: "Third edition."])

        try write("{}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[2])
        try await take(try send(from: devices[2]), on: devices[1])
        let latest = try send(from: devices[1])
        let outcome = try await take(latest, on: phone)
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertFalse(outcome.usesOwnFile)
        XCTAssertEqual(try files(on: phone), [minutes: "Second edition."])
        XCTAssertEqual(try keptFiles(in: phone.package), ["Third edition."])
    }
    #endif

    /// Of three devices that each changed the file, each that lost keeps its own, and none keeps a copy of a file that
    /// only went for the next change on the same device.
    func testEachOfThreeDevicesKeepsWhatItMade() async throws {
        let devices = try await makeDevices(3)
        for (index, device) in devices.enumerated() {
            try replace(minutes, with: "A draft from device \(index).", as: minutes, on: device)
            try send(from: device)
            try replace(minutes, with: "The minutes from device \(index).", as: minutes, on: device)
        }
        let versions = try devices.map { try send(from: $0) }
        for (index, device) in devices.dropLast().enumerated() {
            let outcome = try await take(versions[2], on: device)
            XCTAssertTrue(outcome.keptBothFiles)
            XCTAssertEqual(try files(on: device), [minutes: "The minutes from device 2."])
            XCTAssertEqual(try keptFiles(in: device.package), ["The minutes from device \(index)."])
        }
    }

    /// Once Remove Download has freed the file, only the sync folder has it. The device that made it brings a copy back, as
    /// no device lists that file otherwise; one that only took it from there doesn't, though it made the version before.
    func testAFreedFileComesBackAsACopyWhereItWasMade() async throws {
        let devices = try await makeDevices(3)
        try replace(minutes, with: "A draft.", as: minutes, on: devices[1])
        try await take(try send(from: devices[1]), on: devices[0])
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try await take(first, on: devices[1])
        for device in devices.prefix(2) {
            let removal = StoreRemoval(folder: device.backup.folder, storeID: device.backup.storeID, staging: device.backup.staging)
            _ = try await removal.removeDownload(of: device.package, bookID: bookID, mayDownload: true)
            // The removal has the drive let go of its own copies too.
            for item in try device.drive.list(device.backup.folder.bookFolder(bookID)) { device.drive.setNotDownloaded(item.name, false) }
        }
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[2])
        let later = try send(from: devices[2])

        let made = try await take(later, on: devices[0]), taken = try await take(later, on: devices[1])
        XCTAssertTrue(made.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
        XCTAssertFalse(taken.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[1].package), [])
        XCTAssertTrue(devices.prefix(2).allSatisfy { StoreFetch.isMissingFiles($0.package) }, "the book itself stays freed")
    }

    /// A power cut emptied the file that lost (B174). The store still has its bytes, so the copy comes from there.
    func testAFileThatAPowerCutEmptiedIsKeptAsItWasSent() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        try send(from: devices[0])
        try write("", as: minutes, on: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        let outcome = try await take(try send(from: devices[1]), on: devices[0])
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "The minutes, from the iPhone."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
    }

    /// The version both devices started from is damaged in the store, or not there at all. Nothing tells then that the file
    /// going was in both, so it is kept, and the update goes on rather than wait for a version that may never come.
    func testAFileIsKeptWhereTheVersionBothStartedFromCannotBeRead() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName, words = TextMouthPaths.transcriptFileName
        for isDamaged in [false, true] {
            let devices = try await makeDevices(texts: [minutes: "The first minutes.", pictures: "Two doors."])
            let mac = try XCTUnwrap(devices.first), phone = try XCTUnwrap(devices.last)
            let version = try XCTUnwrap(StoreFetch.pointer(in: mac.package)).manifest
            let first = mac.backup.folder.bookFolder(bookID).appendingPathComponent(version)
            try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: mac)
            // One file gives way to the other version's descriptions and one to the lack of a transcript (B366).
            try write("Three doors.", as: pictures, on: mac)
            try write("At a quarter to four.", as: words, on: mac)
            try send(from: mac)
            try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: phone)
            let later = try send(from: phone)
            if isDamaged { try Data("{".utf8).write(to: first) } else { try FileManager.default.removeItem(at: first) }

            let outcome = try await take(later, on: mac)
            XCTAssertTrue(outcome.keptBothFiles)
            XCTAssertEqual(try files(on: mac), [minutes: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: mac.package), ["At a quarter to four.", "The minutes, from the Mac.", "Three doors."])
            XCTAssertEqual(try keptNames(on: mac), [pictures, minutes, words].sorted())
        }
    }

    // MARK: - Descriptions and transcripts written on two devices (B369)

    /// The two files beside the book whose words a listener can correct.
    private let corrected = [TextMouthPaths.pictureDescriptionsFileName, TextMouthPaths.transcriptFileName]

    /// Both devices sent their words before either had the other's. The later ones are in use everywhere. Every device that
    /// had the others keeps those and says so once, whether or not the book had such a file before.
    func testWordsSentFromTwoDevicesAreBothKept() async throws {
        for path in corrected {
            for before in ["Two doors.", nil] {
                let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: before].compactMapValues(\.self))
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
                try write("Two open doors.", as: path, on: a)
                try await take(try send(from: a), on: c)
                try write("Two doors and a ramp.", as: path, on: b)
                let later = try send(from: b)
                for device in [a, c] {
                    let outcome = try await take(later, on: device)
                    XCTAssertTrue(outcome.keptBothFiles, path)
                    XCTAssertFalse(outcome.usesOwnFile)
                    XCTAssertFalse(outcome.changedContent)
                    XCTAssertEqual(outcome.changedPaths, [path])
                    XCTAssertEqual(text(of: path, on: device), "Two doors and a ramp.")
                    XCTAssertEqual(try keptFiles(in: device.package), ["Two open doors."])
                    XCTAssertEqual(try keptNames(on: device), [path])
                    XCTAssertFalse(hasChange(device, since: later))
                    let again = try await take(later, on: device)
                    XCTAssertFalse(again.keptBothFiles)
                }
                XCTAssertEqual(try keptFiles(in: b.package), [])
            }
        }
    }

    /// Another device's words come before this one has sent its own, with or without an earlier version of its own on the
    /// way: those here stay in use, and the others are kept beside them and told of once. The first device then takes these
    /// as an ordinary change, since its own are kept already. The book itself was made with everything seen.
    func testWordsNotSentYetStayAndTheOthersAreKept() async throws {
        for path in corrected {
            for isSentBefore in [false, true] {
                let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: "Two doors."])
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last)
                if isSentBefore {
                    try write("Two doors and steps.", as: path, on: b)
                    try send(from: b)
                }
                try write("Two open doors.", as: path, on: a)
                let first = try send(from: a)
                try write("Two doors and a ramp.", as: path, on: b)

                let outcome = try await take(first, on: b)
                XCTAssertTrue(outcome.keptBothFiles, path)
                XCTAssertTrue(outcome.usesOwnFile)
                XCTAssertTrue(outcome.keptLocalChanges)
                XCTAssertFalse(outcome.changedContent)
                XCTAssertEqual(outcome.changedPaths, [])
                XCTAssertEqual(text(of: path, on: b), "Two doors and a ramp.")
                XCTAssertEqual(try keptFiles(in: b.package), ["Two open doors."])
                XCTAssertEqual(try keptNames(on: b), [path])

                // The same words with a new book say nothing more.
                try write("The minutes, approved.", as: minutes, on: a)
                let silent = try await take(try send(from: a), on: b)
                XCTAssertFalse(silent.keptBothFiles)
                let next = try send(from: b)
                XCTAssertNil(try stored(next, b).madeWithout)
                let update = try await take(next, on: a)
                XCTAssertFalse(update.keptBothFiles)
                for device in devices {
                    XCTAssertEqual(text(of: path, on: device), "Two doors and a ramp.")
                    XCTAssertEqual(try files(on: device), [minutes: "The minutes, approved."])
                    XCTAssertFalse(hasChange(device, since: next))
                }
                XCTAssertEqual(try keptFiles(in: a.package), [])
                XCTAssertEqual(try keptFiles(in: b.package), ["Two open doors."])
            }
        }
    }

    /// The other device deleted the file at the same time. Words sent before that are kept as they go. Words not sent yet
    /// stay, and bring the file back everywhere.
    func testWordsOutliveADeletionElsewhere() async throws {
        for path in corrected {
            for isSent in [true, false] {
                let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: "Two doors."])
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last)
                try write("Two open doors.", as: path, on: a)
                if isSent { try send(from: a) }
                try deleteInTextMouth([path], in: b.package)
                let later = try send(from: b)

                let outcome = try await take(later, on: a)
                XCTAssertEqual(outcome.keptBothFiles, isSent, path)
                XCTAssertFalse(outcome.usesOwnFile)
                XCTAssertEqual(text(of: path, on: a), isSent ? nil : "Two open doors.")
                XCTAssertEqual(try keptFiles(in: a.package), isSent ? ["Two open doors."] : [])
                XCTAssertEqual(hasChange(a, since: later), !isSent)
            }
        }
    }

    /// A third device has the words that this one sent. They are corrected once more here, and then another device's version
    /// comes that deleted the file. The correction stays and says what it went on from, so the third keeps no copy of that.
    func testWordsThatStayOverADeletionTellWhatTheyWentOnFrom() async throws {
        for path in corrected {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
            try write("Two open doors.", as: path, on: a)
            try await take(try send(from: a), on: c)
            try write("Three open doors.", as: path, on: a)
            try deleteInTextMouth([path], in: b.package)
            try write("The minutes with an appendix.", as: minutes, on: b)
            try await take(try send(from: b), on: a)
            try await expectOnly("Three open doors.", at: path, sentFrom: a, on: devices)
        }
    }

    /// The words sent from here are lost outside TextMouth, and only the sync folder has them. This device brings a copy
    /// back, as it does of the book's own file (B161). One that only took them doesn't.
    func testLostWordsComeBackAsACopyWhereTheyWereMade() async throws {
        for path in corrected {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
            try write("Two open doors.", as: path, on: a)
            try await take(try send(from: a), on: c)
            for device in [a, c] { try FileManager.default.removeItem(at: device.package.appendingPathComponent(path)) }
            try write("Two doors and a ramp.", as: path, on: b)
            let later = try send(from: b)

            let made = try await take(later, on: a), taken = try await take(later, on: c)
            XCTAssertTrue(made.keptBothFiles)
            XCTAssertFalse(made.usesOwnFile)
            XCTAssertEqual(try keptFiles(in: a.package), ["Two open doors."])
            XCTAssertFalse(taken.keptBothFiles)
            XCTAssertEqual(try keptFiles(in: c.package), [])
        }
    }

    /// A's words reach D only with C's book, and D goes on from them. A, which never saw that book, takes D's as the
    /// ordinary change they are. Once A has gone on with words of its own, both were written apart.
    func testWordsThatTheOthersWentOnFromAreNoKeptCopy() async throws {
        for path in corrected {
            for goesOn in [false, true] {
                let devices = try await makeDevices(4, texts: [minutes: "The first minutes.", path: "Two doors."])
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first)
                let c = try XCTUnwrap(devices.dropFirst(2).first), d = try XCTUnwrap(devices.last)
                try write("Two open doors.", as: path, on: a)
                try await take(try send(from: a), on: b)
                try write("The minutes with an appendix.", as: minutes, on: c)
                try await take(try send(from: c), on: b)
                try await take(try send(from: b), on: d)
                try write("Two open doors and a ramp.", as: path, on: d)
                let later = try send(from: d)
                try write(goesOn ? "Two locked doors." : "Two more voices.", as: goesOn ? path : TextMouthPaths.podcastChaptersFileName, on: a)
                try send(from: a)

                let outcome = try await take(later, on: a)
                XCTAssertEqual(outcome.keptBothFiles, goesOn, path)
                XCTAssertEqual(text(of: path, on: a), "Two open doors and a ramp.")
                XCTAssertEqual(try keptFiles(in: a.package), goesOn ? ["Two locked doors."] : [])
            }
        }
    }

    /// A correction and its draft meet while one of them still waits here to go up with another device's book. The
    /// correction is in use in the end, whichever of the two waited, and neither device keeps a copy or says a word.
    func testAWaitingDraftAndItsCorrectionAreNoTwoTexts() async throws {
        for path in corrected {
            for draftWaits in [false, true] {
                let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
                try write("Two open doors.", as: path, on: a)
                try await take(try send(from: a), on: b)
                try write("Three open doors.", as: path, on: b)
                try send(from: b)
                try write("The minutes with an appendix.", as: minutes, on: c)
                let book = try send(from: c)
                for device in [a, b] { try await take(book, on: device) }

                let (sender, waiting) = draftWaits ? (b, a) : (a, b)
                let sent = try send(from: sender)
                let outcome = try await take(sent, on: waiting)
                XCTAssertFalse(outcome.keptBothFiles, "\(path), the draft waits: \(draftWaits)")
                XCTAssertEqual(hasChange(waiting, since: sent), !draftWaits)
                try await expectOnly("Three open doors.", at: path, sentFrom: waiting, on: devices)
            }
        }
    }

    /// Two devices have the same words waiting to go up with another device's book. One sends them, and the listener has
    /// corrected them once more on the other before they come. The newest wording stays and goes to all, without a copy.
    func testWaitingWordsCorrectedOnceMoreAreNoTwoTexts() async throws {
        for path in corrected {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
            try write("Two open doors.", as: path, on: a)
            try await take(try send(from: a), on: b)
            try write("The minutes with an appendix.", as: minutes, on: c)
            let book = try send(from: c)
            for device in [a, b] { try await take(book, on: device) }

            let sent = try send(from: b)
            try write("Three open doors.", as: path, on: a)
            let outcome = try await take(sent, on: a)
            XCTAssertFalse(outcome.keptBothFiles, path)
            XCTAssertTrue(hasChange(a, since: sent))
            try await expectOnly("Three open doors.", at: path, sentFrom: a, on: devices)
        }
    }

    /// Two devices have the same correction waiting to go up with another device's book, and the listener puts its draft
    /// back on one of them. That is the newest wording, and is in use everywhere: the correction was seen and given up.
    func testADraftPutBackOnPurposeStays() async throws {
        for path in corrected {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
            for words in ["Two open doors.", "Three open doors."] {
                try write(words, as: path, on: a)
                try await take(try send(from: a), on: b)
            }
            try write("The minutes with an appendix.", as: minutes, on: c)
            let book = try send(from: c)
            for device in [a, b] { try await take(book, on: device) }

            try write("Two open doors.", as: path, on: b)
            try await expectOnly("Two open doors.", at: path, sentFrom: b, on: devices)
        }
    }

    /// A corrects words and C takes the correction. B, which has seen nothing of it, sends a new book. Then the listener puts
    /// the words of before back on A, as Undo Cleanup does with a transcript, and those are the very words that B has. They
    /// are the newest all the same: C doesn't send the correction again as one that B left alone (FU20). That holds whoever
    /// syncs first, also where both sync before either has the other's version, and where A had sent the old words by then.
    func testWordsPutBackAreNotTakenForWordsLeftAlone() async throws {
        for path in corrected {
            for order in 0..<8 {
                let isSentBefore = order & 4 != 0, aFirst = order & 2 != 0, atOnce = order & 1 != 0
                let name = "\(path), \(aFirst ? "A" : "C") first, at once \(atOnce), sent before \(isSentBefore)"
                let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
                let a = devices[0], b = devices[1], c = devices[2]
                try write("Two open doors.", as: path, on: a)
                try await take(try send(from: a), on: c)
                try write("The minutes with an appendix.", as: minutes, on: b)
                let book = try send(from: b)
                try write("Two doors.", as: path, on: a)
                if isSentBefore { try send(from: a) }

                let (first, second) = aFirst ? (a, c) : (c, a)
                var outcomes = [try await take(book, on: first)]
                let early = try send(from: first)
                outcomes.append(try await take(atOnce ? book : early, on: second))
                outcomes.append(try await take(try send(from: second), on: first))
                XCTAssertFalse(outcomes.contains(where: \.keptBothFiles), name)
                try await expectOnly("Two doors.", at: path, sentFrom: a, on: devices, name)
            }
        }
    }

    /// A correction that comes before words put back here have gone up takes their place, and is the newest wording then. So
    /// is an earlier one that somebody puts in its place on purpose, though this device had replaced that once itself.
    func testACorrectionThatComesOverWordsPutBackIsAnOrdinaryOne() async throws {
        for path in corrected {
            let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: "Two doors."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last)
            try write("Two open doors.", as: path, on: a)
            try send(from: a)
            try write("Two doors.", as: path, on: a)
            try write("The minutes with an appendix.", as: minutes, on: b)
            try await take(try send(from: b), on: a)
            for words in ["Three doors.", "Two open doors."] {
                try write(words, as: path, on: b)
                try await expectOnly(words, at: path, sentFrom: b, on: devices, "\(path), \(words)")
            }
        }
    }

    /// Sends what `sender` has, and has all of `devices` take it. They then have `words` in use at `path` beside the book
    /// with its appendix. Nobody has kept a copy or says a word, and nothing is left to send. `order` names what came before.
    private func expectOnly(
        _ words: String, at path: String, sentFrom sender: Device, on devices: [Device], _ order: String = ""
    ) async throws {
        let latest = try send(from: sender)
        for device in devices {
            let last = try await take(latest, on: device)
            XCTAssertFalse(last.keptBothFiles, order)
            XCTAssertEqual(text(of: path, on: device), words, order)
            XCTAssertEqual(try files(on: device), [minutes: "The minutes with an appendix."], order)
            XCTAssertEqual(try keptFiles(in: device.package), [], order)
            XCTAssertFalse(hasChange(device, since: latest), order)
        }
    }

    /// Words that go back to an earlier wording on purpose are a change like any other: they too are kept where they give
    /// way, though the words that stay were made from a version that had them.
    func testARestoredWordingIsKeptToo() async throws {
        for path in corrected {
            let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: "Two doors."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last)
            try write("Two open doors.", as: path, on: a)
            try await take(try send(from: a), on: b)
            try write("Two open doors and a ramp.", as: path, on: b)
            try write("Two doors.", as: path, on: a)
            let outcome = try await take(try send(from: a), on: b)
            XCTAssertTrue(outcome.usesOwnFile)
            XCTAssertEqual(text(of: path, on: b), "Two open doors and a ramp.")
            XCTAssertEqual(try keptFiles(in: b.package), ["Two doors."])
        }
    }

    /// The bytes of the picture descriptions, or the transcript, that TextMouth writes on a device by itself at `time`.
    /// Two devices that do the same work never write the same bytes, since each says when it was done.
    private func computersWords(at path: String, time: TimeInterval) throws -> String {
        let made = Date(timeIntervalSince1970: time)
        let bytes = if path == TextMouthPaths.transcriptFileName {
            try TranscriptStore.encoded(transcript(at: made))
        } else {
            try PictureDescriptionStore.encoded(.init(pictures: [picture("a", "Two doors.", at: made)]))
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The description of the picture that `letter` stands for, by the computer unless `source` says otherwise.
    private func picture(
        _ letter: Character, _ text: String, source: PictureDescriptionSource = .machine, at time: Date = Date(timeIntervalSince1970: 1)
    ) -> PictureDescription {
        PictureDescription(digest: String(repeating: letter, count: 64), source: source, text: text, createdAt: time)
    }

    /// A transcript as Transcribe Audio writes it at `time`.
    private func transcript(at time: Date = Date(timeIntervalSince1970: 1)) -> Transcript {
        Transcript(
            version: Transcript.currentVersion, locale: "en-US", model: .init(engine: "", assetStatus: "", systemVersion: ""),
            app: .current, createdAt: time, files: []
        )
    }

    /// Describe Pictures or Transcribe Audio ran on both devices before either had the other's result, as in a library that
    /// both sent for the first time. Nobody changed a word. So the later ones are in use on both, without a copy, and the
    /// listener hears of no change made twice.
    func testWordsThatOnlyTheComputerWroteAreNoChangeMadeTwice() async throws {
        for path in corrected {
            for isSent in [true, false] {
                let devices = try await makeDevices()
                let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last)
                let first = try computersWords(at: path, time: 1), second = try computersWords(at: path, time: 2)
                try write(first, as: path, on: a)
                if isSent { try send(from: a) }
                try write(second, as: path, on: b)
                var latest = try send(from: b)

                let outcome = try await take(latest, on: a)
                XCTAssertFalse(outcome.keptBothFiles, "\(path), sent: \(isSent)")
                XCTAssertEqual(hasChange(a, since: latest), !isSent)
                if !isSent { latest = try send(from: a) }
                let last = try await take(latest, on: b)
                XCTAssertFalse(last.keptBothFiles)
                for device in devices {
                    XCTAssertEqual(text(of: path, on: device), isSent ? second : first)
                    XCTAssertEqual(try keptFiles(in: device.package), [])
                }
            }
        }
    }

    /// One description of two that the computer wrote was corrected, and the words that give way hold it. They are kept,
    /// and the listener is told, whether they had been sent or were on their way in.
    func testACorrectedDescriptionAmongTheComputersIsKept() async throws {
        let path = TextMouthPaths.pictureDescriptionsFileName
        let record = PictureDescriptionRecord(pictures: [picture("a", "Two doors."), picture("b", "The harbor in Ghent.", source: .edited)])
        let byHand = String(decoding: try PictureDescriptionStore.encoded(record), as: UTF8.self)
        for isSent in [true, false] {
            let devices = try await makeDevices()
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.last), others = try computersWords(at: path, time: 2)
            try write(isSent ? byHand : others, as: path, on: a)
            if isSent { try send(from: a) }
            try write(isSent ? others : byHand, as: path, on: b)
            let outcome = try await take(try send(from: b), on: a)
            XCTAssertTrue(outcome.keptBothFiles)
            XCTAssertEqual(outcome.usesOwnFile, !isSent)
            XCTAssertEqual(text(of: path, on: a), others)
            XCTAssertEqual(try keptFiles(in: a.package), [byHand])
        }
    }

    /// Which words a person had a hand in, of those that give way.
    func testWhatTellsAPersonsWordsFromTheComputers() throws {
        /// Whether a person's words go with the descriptions `going`, where `staying` are in use.
        func isByHand(_ going: [PictureDescription], besides staying: [PictureDescription]?) throws -> Bool {
            StoreUpdatePlan.isByHand(
                try PictureDescriptionStore.encoded(.init(pictures: going)), at: TextMouthPaths.pictureDescriptionsFileName,
                missingFrom: try staying.map { try PictureDescriptionStore.encoded(.init(pictures: $0)) }
            )
        }
        let machine = picture("a", "Two doors."), edited = picture("a", "The harbor in Ghent.", source: .edited)
        XCTAssertFalse(try isByHand([machine], besides: [edited]))
        XCTAssertFalse(try isByHand([machine], besides: nil), "deleted on the other device")
        XCTAssertTrue(try isByHand([edited], besides: [machine]))
        XCTAssertTrue(try isByHand([edited], besides: nil))
        XCTAssertTrue(try isByHand([picture("b", "", source: .edited)], besides: [machine]), "a description that the listener emptied")
        XCTAssertFalse(try isByHand([edited, machine], besides: [picture("a", edited.text, source: .edited, at: .distantPast)]), "the same words")

        /// Whether a person had a hand in the transcript of the recognizer once `change` was made to it.
        func isByHand(_ change: (inout Transcript) -> Void) throws -> Bool {
            var going = transcript()
            change(&going)
            return StoreUpdatePlan.isByHand(try TranscriptStore.encoded(going), at: TextMouthPaths.transcriptFileName, missingFrom: nil)
        }
        XCTAssertFalse(try isByHand { _ in })
        XCTAssertTrue(try isByHand { $0.editedAt = Date(timeIntervalSince1970: 2) })
        XCTAssertTrue(try isByHand {
            $0.cleanedUp = .init(cleanedAt: Date(timeIntervalSince1970: 2), rulesVersion: 1, rulesDate: "", rules: "user", corrections: 1)
        })
        XCTAssertTrue(try isByHand { $0.source = .init(origin: .attached, format: .webVTT) })
        XCTAssertFalse(try isByHand { $0.source = .init(origin: .podcast, format: .webVTT) })
        XCTAssertTrue(try isByHand { $0.version = Transcript.currentVersion + 1 }, "a later TextMouth's")
        for path in corrected {
            XCTAssertTrue(StoreUpdatePlan.isByHand(Data("no such file".utf8), at: path, missingFrom: nil), "what can't be read")
        }
    }

    // MARK: - Nothing tells which words those here went on from

    /// Takes the pointer of the book on `device`, as a power cut can, and has it written anew as a sync does, which looks for
    /// the version `newest`.
    private func losePointer(on device: Device, newest: String, mayFetch: Bool = true) async throws {
        try write("{", as: StorePointer.fileName, on: device)
        try await device.fetch.mendPointer(in: device.package, of: bookID, newest: newest, mayFetch: { _ in mayFetch })
    }

    /// Words were written here, and a power cut took the pointer, while another device sent its own. The files alone don't
    /// tell that nobody here has seen those, and they went on every device, without a copy. Now what a person wrote there
    /// stays beside the words here. Nobody is told, since the files are the same where a person corrected words that they had.
    func testWordsBesideADamagedPointerLoseNobodysWords() async throws {
        let ours = "Words from here.", first = "The first words."
        for path in corrected {
            let cases = [
                (whose: "a person's", theirs: "Words from there.", kept: ["Words from there."]),
                ("the computer's", try computersWords(at: path, time: 2), []), ("none", nil, [first]),
            ]
            for (whose, theirs, kept) in cases {
                let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: first])
                let here = try XCTUnwrap(devices.first), there = try XCTUnwrap(devices.last), told = "\(path), \(whose)"
                var newest = try XCTUnwrap(StoreFetch.pointer(in: here.package)).manifest
                if let theirs {
                    try write(theirs, as: path, on: there)
                    newest = try send(from: there)
                }
                try write(ours, as: path, on: here)

                // While these may not be fetched, the pointer waits.
                do {
                    try await losePointer(on: here, newest: newest, mayFetch: false)
                    XCTFail("the words are in the sync folder alone: \(told)")
                } catch is StoreFetch.UpdateDeferred {}
                XCTAssertTrue(StoreFetch.isPointerDamaged(in: here.package), told)
                try await losePointer(on: here, newest: newest)
                let outcome = try await take(newest, on: here)
                XCTAssertFalse(outcome.keptBothFiles, told)
                XCTAssertEqual(text(of: path, on: here), ours, told)
                XCTAssertEqual(try keptFiles(in: here.package), kept, told)

                try await take(try send(from: here), on: there)
                XCTAssertEqual(text(of: path, on: there), ours, told)
            }
        }
    }

    /// The power cut that damaged the pointer cut short the copy of the words, too, that had just gone up. That leaves nothing
    /// to keep, and no later sync finds it whole. So the book syncs again without it, and comes down again where the words
    /// count as away.
    func testADamagedCopyOfTheWordsHoldsNothingUp() async throws {
        for path in corrected {
            for isAway in [false, true] {
                let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: "The first words."])
                let here = try XCTUnwrap(devices.first), there = try XCTUnwrap(devices.last), told = "\(path), away: \(isAway)"
                let version = try XCTUnwrap(StoreFetch.pointer(in: here.package)).manifest
                if isAway {
                    try FileManager.default.removeItem(at: here.package.appendingPathComponent(path))
                    try await losePointer(on: here, newest: version)
                }
                let blob = try XCTUnwrap(stored(version, here).files.first { $0.path == path }?.blob)
                try here.drive.write(Data("The".utf8), to: here.fetch.folder.bookFolder(bookID).appendingPathComponent(blob), replacing: true)
                try write("Corrected words.", as: path, on: here)

                if isAway { try await here.fetch.fetch(package: here.package) } else { try await losePointer(on: here, newest: version) }
                try await take(try send(from: here), on: there)
                XCTAssertEqual(text(of: path, on: there), "Corrected words.", told)
                XCTAssertEqual(try keptFiles(in: here.package), [], told)
            }
        }
    }

    /// The words here are gone, and nothing tells why, so they count as away. A person writes new ones, before or after
    /// another device's come. Both stay, though those were never here: the new ones went up in their place without a copy.
    /// They did so after a Remove Download too, which took the new words for the ones that are away.
    func testWordsWrittenWhileTheOthersAreAwayLoseNobodysWords() async throws {
        let ours = "Words from here.", theirs = "Words from there."
        for path in corrected {
            for (isWrittenFirst, isFreed) in [(true, false), (false, false), (true, true), (false, true)] {
                let devices = try await makeDevices(texts: [minutes: "The first minutes.", path: "The first words."])
                let here = try XCTUnwrap(devices.first), there = try XCTUnwrap(devices.last)
                let told = "\(path), written first: \(isWrittenFirst), freed: \(isFreed)"
                try FileManager.default.removeItem(at: here.package.appendingPathComponent(path))
                try await losePointer(on: here, newest: XCTUnwrap(StoreFetch.pointer(in: here.package)).manifest)
                XCTAssertTrue(StoreFetch.isMissingFiles(here.package), told)

                if isWrittenFirst { try write(ours, as: path, on: here) }
                try write(theirs, as: path, on: there)
                try await take(try send(from: there), on: here)
                if !isWrittenFirst { try write(ours, as: path, on: here) }
                if isFreed {
                    here.drive.setArrivesWhenRead(true)
                    let removal = StoreRemoval(folder: here.fetch.folder, storeID: here.fetch.storeID, staging: here.fetch.staging)
                    _ = try await removal.removeDownload(of: here.package, bookID: bookID, mayDownload: true)
                }
                try await here.fetch.fetch(package: here.package)
                XCTAssertEqual(text(of: path, on: here), ours, told)
                XCTAssertEqual(try keptFiles(in: here.package), [theirs], told)

                try await take(try send(from: here), on: there)
                XCTAssertEqual(text(of: path, on: there), ours, told)
            }
        }
    }

    // MARK: - One change was not sent yet

    /// The other device's version comes before this one sent its own change: the file here stays the book, and the other's
    /// is kept beside it. What goes up next takes that one's place on the other device too, which keeps its own file and
    /// is told once (FU104). The package never holds two books, whichever names the files have.
    func testAChangeNotSentYetStaysAndTheOthersFileIsKept() async throws {
        for (here, there) in [(minutes, minutes), ("report.txt", minutes), (minutes, "agenda.txt"), ("report.txt", "agenda.txt")] {
            let devices = try await makeDevices()
            try replace(minutes, with: "The minutes, from the Mac.", as: there, on: devices[0])
            let first = try send(from: devices[0])
            try replace(minutes, with: "The minutes, from the iPhone.", as: here, on: devices[1])

            let outcome = try await take(first, on: devices[1], source: here)
            XCTAssertTrue(outcome.keptBothFiles, "\(here), \(there)")
            XCTAssertTrue(outcome.usesOwnFile)
            XCTAssertTrue(outcome.keptLocalChanges)
            XCTAssertFalse(outcome.changedContent, "the row stays as it is")
            XCTAssertEqual(outcome.contentPath, here)
            XCTAssertEqual(try files(on: devices[1]), [here: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[1].package), ["The minutes, from the Mac."])
            XCTAssertEqual(try keptNames(on: devices[1]), [there])

            XCTAssertTrue(hasChange(devices[1], since: first))
            let next = try send(from: devices[1])
            XCTAssertEqual(try stored(next, devices[1]).madeWithout, [first])
            let update = try await take(next, on: devices[0], source: there)
            XCTAssertTrue(update.keptBothFiles, "\(here), \(there)")
            XCTAssertFalse(update.usesOwnFile)
            XCTAssertEqual(update.contentPath, here)
            XCTAssertEqual(try files(on: devices[0]), [here: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
            XCTAssertEqual(try keptNames(on: devices[0]), [there])
            XCTAssertFalse(hasChange(devices[0], since: next))
            XCTAssertFalse(hasChange(devices[1], since: next))

            // The next change on either device was made with everything seen, and says nothing.
            try replace(here, with: "The minutes, approved.", as: here, on: devices[0])
            let last = try send(from: devices[0], source: here)
            let silent = try await take(last, on: devices[1], source: here)
            XCTAssertFalse(silent.keptBothFiles)
            XCTAssertEqual(try keptFiles(in: devices[1].package), ["The minutes, from the Mac."])
        }
    }

    /// The names that the kept copies on `device` had, in order.
    private func keptNames(on device: Device) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: device.package.path).filter(PackageFileNames.isKeptDownload)
            .compactMap { KeptCopyNote(on: device.package.appendingPathComponent($0))?.path }.sorted()
    }

    /// A device that was away hears of it from a later version as well: from the next one made on the device whose file is
    /// in use, and from one that a third device made of that. What the third device had replaced itself, it isn't told.
    func testADeviceThatWasAwayIsToldByALaterVersion() async throws {
        let devices = try await makeDevices(3)
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        try await take(first, on: devices[1])
        // The third device takes the version made without the first one's file, and then an ordinary next one.
        for text in ["The minutes, from the iPhone.", "The minutes, from the iPhone, corrected."] {
            try replace(minutes, with: text, as: minutes, on: devices[1])
            let taken = try await take(try send(from: devices[1]), on: devices[2])
            XCTAssertFalse(taken.keptBothFiles, "it held the version that both began with")
        }
        XCTAssertEqual(try keptFiles(in: devices[2].package), [])
        try replace(minutes, with: "The minutes, from the iPad.", as: minutes, on: devices[2])
        let third = try send(from: devices[2])
        XCTAssertEqual(try stored(third, devices[2]).madeWithout, [first])

        let told = try await take(third, on: devices[0])
        XCTAssertTrue(told.keptBothFiles)
        XCTAssertFalse(told.usesOwnFile)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "The minutes, from the iPad."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
        let silent = try await take(third, on: devices[1])
        XCTAssertFalse(silent.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[1].package), ["The minutes, from the Mac."])
    }

    /// The Mac sent its file, and then a version with new picture descriptions alone. The iPhone took the second without ever
    /// having had the first, and went on with a file of its own. The iPad, still at the first, keeps the Mac's file as well.
    func testADeviceBehindTheVersionSetAsideKeepsItsFileToo() async throws {
        let devices = try await makeDevices(3)
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try await take(first, on: devices[2])
        try write("{\"pictures\":2}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[0])
        let second = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        try await take(second, on: devices[1])
        let later = try send(from: devices[1])
        XCTAssertEqual(try stored(later, devices[1]).madeWithout, [second, first])

        let told = try await take(later, on: devices[2])
        XCTAssertTrue(told.keptBothFiles)
        XCTAssertFalse(told.usesOwnFile)
        XCTAssertEqual(try files(on: devices[2]), [minutes: "The minutes, from the iPhone."])
        XCTAssertEqual(try keptFiles(in: devices[2].package), ["The minutes, from the Mac."])
    }

    /// The device whose file was set aside has changed it again and not sent that: its new file stays, and now the other
    /// device is the one that keeps its own and is told.
    func testEachDeviceIsToldWhereItsOwnFileIsNotInUse() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        try await take(first, on: devices[1])
        let second = try send(from: devices[1])
        try replace(minutes, with: "The minutes, from the Mac, corrected.", as: minutes, on: devices[0])

        let stays = try await take(second, on: devices[0])
        XCTAssertTrue(stays.keptBothFiles)
        XCTAssertTrue(stays.usesOwnFile)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "The minutes, from the Mac, corrected."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the iPhone."])
        let goes = try await take(try send(from: devices[0]), on: devices[1])
        XCTAssertTrue(goes.keptBothFiles)
        XCTAssertFalse(goes.usesOwnFile)
        XCTAssertEqual(try files(on: devices[1]), [minutes: "The minutes, from the Mac, corrected."])
        XCTAssertEqual(try keptFiles(in: devices[1].package), ["The minutes, from the Mac.", "The minutes, from the iPhone."])
    }

    /// Before this device could send its own file, as in an iCloud that was full, it took two versions: the other device's
    /// file, and then what that one added beside it. The second changes nothing about the two files. The word came with the
    /// first, and the other device still keeps its own and is told (FU104).
    func testASecondVersionTakenBeforeTheOwnFileWentUpSaysNothingAgain() async throws {
        for (here, there) in [(minutes, minutes), ("report.txt", minutes), (minutes, "agenda.txt"), ("report.txt", "agenda.txt")] {
            let devices = try await makeDevices(), names = "\(here), \(there)"
            try replace(minutes, with: "The minutes, from the Mac.", as: there, on: devices[0])
            let first = try send(from: devices[0])
            try replace(minutes, with: "The minutes, from the iPhone.", as: here, on: devices[1])
            let told = try await take(first, on: devices[1], source: here)
            XCTAssertTrue(told.keptBothFiles, names)

            try write("{\"pictures\":2}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[0])
            let second = try send(from: devices[0])
            let silent = try await take(second, on: devices[1], source: here)
            XCTAssertFalse(silent.keptBothFiles, names)
            XCTAssertEqual(try files(on: devices[1]), [here: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[1].package), ["The minutes, from the Mac."])

            let next = try send(from: devices[1], source: here)
            XCTAssertEqual(try stored(next, devices[1]).madeWithout, [second, first], names)
            let update = try await take(next, on: devices[0], source: there)
            XCTAssertTrue(update.keptBothFiles, names)
            XCTAssertFalse(update.usesOwnFile)
            XCTAssertEqual(try files(on: devices[0]), [here: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
        }
    }

    /// The version that set the Mac's file aside lost against one that the iPad made of the Mac's, with new picture
    /// descriptions alone. The iPhone's file is in use there still, and goes up again (FU20). The two devices with the
    /// Mac's file hear of it from that version as they would have from the one that lost (FU104).
    func testAFileSetAsideByAVersionThatLostIsStillKept() async throws {
        let devices = try await makeDevices(3)
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        for device in devices.dropFirst() { try await take(first, on: device) }
        try send(from: devices[1])
        try write("{\"pictures\":2}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[2])
        let later = try send(from: devices[2])

        let silent = try await take(later, on: devices[1])
        XCTAssertFalse(silent.keptBothFiles)
        XCTAssertEqual(try files(on: devices[1]), [minutes: "The minutes, from the iPhone."])
        let next = try send(from: devices[1])
        XCTAssertEqual(try stored(next, devices[1]).madeWithout, [later, first])
        for device in [devices[0], devices[2]] {
            let told = try await take(next, on: device)
            XCTAssertTrue(told.keptBothFiles)
            XCTAssertFalse(told.usesOwnFile)
            XCTAssertEqual(try files(on: device), [minutes: "The minutes, from the iPhone."])
            XCTAssertEqual(try keptFiles(in: device.package), ["The minutes, from the Mac."])
        }
    }

    /// The Mac sent its file, and then new picture descriptions. The iPhone had seen the first of the two versions alone as it
    /// went on with a file of its own, and its version wins. Both were made from the one with the Mac's file, but the iPhone's
    /// without it: the Mac still keeps its file and is told (FU104), and its descriptions go up again (FU20).
    func testAFileSetAsideIsKeptWhereItsDeviceHasGoneOn() async throws {
        for name in [minutes, "report.txt"] {
            let devices = try await makeDevices(3)
            try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
            let first = try send(from: devices[0])
            try replace(minutes, with: "The minutes, from the iPhone.", as: name, on: devices[1])
            try await take(first, on: devices[1], source: name)
            try write("{\"pictures\":2}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[0])
            let second = try send(from: devices[0])
            // The iPad had the Mac's file with it.
            try await take(second, on: devices[2])
            let later = try send(from: devices[1], source: name)
            XCTAssertEqual(try stored(later, devices[1]).madeWithout, [first])

            for device in [devices[0], devices[2]] {
                let told = try await take(later, on: device)
                XCTAssertTrue(told.keptBothFiles, name)
                XCTAssertFalse(told.usesOwnFile)
                XCTAssertEqual(try files(on: device), [name: "The minutes, from the iPhone."])
                XCTAssertEqual(try keptFiles(in: device.package), ["The minutes, from the Mac."])
            }
            let next = try send(from: devices[0], source: name)
            XCTAssertTrue(try stored(next, devices[0]).files.contains { $0.path == TextMouthPaths.pictureDescriptionsFileName })
            let silent = try await take(next, on: devices[1], source: name)
            XCTAssertFalse(silent.keptBothFiles)
        }
    }

    /// The iPhone's track stayed in the place of the Mac's while another track had yet to be downloaded. That one's download
    /// changes nothing about the two, and the Mac still keeps its track and is told (FU104).
    func testADownloadOfTheMissingTrackForgetsNoFileSetAside() async throws {
        let devices = try await makeDevices(texts: ["Tapes/1.mp3": "Track 1.", "Tapes/2.mp3": "Track 2."], source: "Tapes")
        var stopped = try XCTUnwrap(StoreFetch.pointer(in: devices[1].package))
        let missing = try XCTUnwrap(stopped.files.firstIndex { $0.path == "Tapes/1.mp3" })
        stopped.files[missing].onThisDevice = false
        try StoreFetch.write(stopped, in: devices[1].package)
        try FileManager.default.removeItem(at: devices[1].package.appendingPathComponent("Tapes/1.mp3"))
        for (device, name) in zip(devices, ["the Mac", "the iPhone"]) { try write("Track 2, from \(name).", as: "Tapes/2.mp3", on: device) }

        let first = try send(from: devices[0], source: "Tapes")
        let own = try await take(first, on: devices[1], source: "Tapes")
        XCTAssertTrue(own.keptBothFiles)
        try await devices[1].fetch.fetch(package: devices[1].package)
        let whole = ["Tapes/1.mp3": "Track 1.", "Tapes/2.mp3": "Track 2, from the iPhone."]
        XCTAssertEqual(try files(on: devices[1]), whole)

        let next = try send(from: devices[1], source: "Tapes"), version = try stored(next, devices[1])
        XCTAssertEqual(version.madeWithout, [first])
        // Nothing says what one file of several went on from (B370).
        XCTAssertEqual(version.carriedFrom, [:])
        XCTAssertEqual(version.bookLine, [])
        let told = try await take(next, on: devices[0], source: "Tapes")
        XCTAssertTrue(told.keptBothFiles)
        XCTAssertFalse(told.usesOwnFile)
        XCTAssertEqual(try files(on: devices[0]), whole)
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["Track 2, from the Mac."])
    }

    /// The iPhone's new file, which has another name, stayed in the place of the Mac's while the picture descriptions were
    /// away. Their download doesn't bring the Mac's file into the package, where the row would then open it, nor its text.
    /// Those come only once the iPhone's own is lost.
    func testADownloadLeavesThisDevicesNewFileInUse() async throws {
        let pictures = TextMouthPaths.pictureDescriptionsFileName, text = TextMouthPaths.contentMarkdownFileName, here = "report.txt"
        for there in [minutes, "agenda.txt"] {
            for isOwnLost in [false, true] {
                let devices = try await makeDevices(texts: [minutes: "The first minutes.", pictures: "{\"pictures\":1}", text: "The first text."])
                try replace(minutes, with: "The minutes, from the Mac.", as: there, on: devices[0])
                try write("The Mac's text.", as: text, on: devices[0])
                let first = try send(from: devices[0])
                try replace(minutes, with: "The minutes, from the iPhone.", as: here, on: devices[1])
                try FileManager.default.removeItem(at: devices[1].package.appendingPathComponent(pictures))
                let own = try await take(first, on: devices[1], source: here)
                XCTAssertTrue(own.usesOwnFile, there)
                if isOwnLost { try FileManager.default.removeItem(at: devices[1].package.appendingPathComponent(here)) }

                XCTAssertTrue(StoreFetch.isMissingFiles(devices[1].package))
                let opened = try await devices[1].fetch.fetch(package: devices[1].package)
                XCTAssertFalse(StoreFetch.isMissingFiles(devices[1].package))
                let read = try String(contentsOf: devices[1].package.appendingPathComponent(text), encoding: .utf8)
                XCTAssertEqual(read, isOwnLost ? "The Mac's text." : "The first text.")
                guard !isOwnLost else {
                    XCTAssertEqual(opened, there)
                    XCTAssertEqual(try files(on: devices[1]), [there: "The minutes, from the Mac."])
                    continue
                }
                XCTAssertNil(opened, "the row goes on naming \(here), not \(there)")
                XCTAssertEqual(try files(on: devices[1]), [here: "The minutes, from the iPhone."])

                let next = try send(from: devices[1], source: here), version = try stored(next, devices[1])
                XCTAssertEqual(version.madeWithout, [first])
                XCTAssertTrue(version.files.contains { $0.path == pictures })
                let told = try await take(next, on: devices[0], source: there)
                XCTAssertTrue(told.keptBothFiles)
                XCTAssertEqual(try files(on: devices[0]), [here: "The minutes, from the iPhone."])
            }
        }
    }

    /// Both devices edited the tracks of an audiobook, and the iPhone's stay in use there. One of them that is then lost comes
    /// back with the next download. None of the Mac's comes in its place, nor the index that names them.
    func testADownloadBringsALostTrackOfTheBookInUse() async throws {
        let index = TextMouthPaths.contentIndexFileName
        let devices = try await makeDevices(texts: ["Tapes/1.mp3": "Track 1.", "Tapes/2.mp3": "Track 2.", index: "The index."], source: "Tapes")
        for number in 1...2 { try replace("Tapes/\(number).mp3", with: "Track \(number), from the Mac.", as: "Tapes/\(number).m4a", on: devices[0]) }
        try write("The Mac's index.", as: index, on: devices[0])
        let first = try send(from: devices[0], source: "Tapes")
        try replace("Tapes/2.mp3", with: "Track 2, from the iPhone.", as: "Tapes/2.m4a", on: devices[1])
        let own = try await take(first, on: devices[1], source: "Tapes")
        XCTAssertTrue(own.usesOwnFile)
        let whole = ["Tapes/1.mp3": "Track 1.", "Tapes/2.m4a": "Track 2, from the iPhone."]
        XCTAssertEqual(try files(on: devices[1]), whole)

        try FileManager.default.removeItem(at: devices[1].package.appendingPathComponent("Tapes/1.mp3"))
        XCTAssertTrue(StoreFetch.isMissingFiles(devices[1].package))
        try await devices[1].fetch.fetch(package: devices[1].package)
        XCTAssertEqual(try files(on: devices[1]), whole)
        XCTAssertEqual(try String(contentsOf: devices[1].package.appendingPathComponent(index), encoding: .utf8), "The index.")
        let next = try send(from: devices[1], source: "Tapes")
        XCTAssertEqual(try stored(next, devices[1]).madeWithout, [first])
        try await take(next, on: devices[0], source: "Tapes")
        XCTAssertEqual(try files(on: devices[0]), whole)
    }

    /// Of a book's two tracks, the Mac's first goes from use for the iPhone's, and its second, changed since and not sent,
    /// stays in the place of the iPhone's. The Mac is told where its own track is.
    func testATrackOfEachDeviceGoesFromUse() async throws {
        let devices = try await makeDevices(texts: ["Tapes/1.mp3": "Track 1.", "Tapes/2.mp3": "Track 2."], source: "Tapes")
        try write("Track 1, from the Mac.", as: "Tapes/1.mp3", on: devices[0])
        let first = try send(from: devices[0], source: "Tapes")
        for number in 1...2 { try write("Track \(number), from the iPhone.", as: "Tapes/\(number).mp3", on: devices[1]) }
        try await take(first, on: devices[1], source: "Tapes")
        let next = try send(from: devices[1], source: "Tapes")
        try write("Track 2, from the Mac.", as: "Tapes/2.mp3", on: devices[0])

        let told = try await take(next, on: devices[0], source: "Tapes")
        XCTAssertTrue(told.keptBothFiles)
        XCTAssertFalse(told.usesOwnFile)
        XCTAssertEqual(try files(on: devices[0]), ["Tapes/1.mp3": "Track 1, from the iPhone.", "Tapes/2.mp3": "Track 2, from the Mac."])
        XCTAssertEqual(try keptFiles(in: devices[0].package).sorted(), ["Track 1, from the Mac.", "Track 2, from the iPhone."])
    }

    /// This device changed the file, and the version it then takes left the file as both had it. Nothing is set aside, and
    /// nobody is told of two files.
    func testAVersionThatLeftTheFileAloneIsNotSetAside() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        for pictures in 2...3 {
            try write("{\"pictures\":\(pictures)}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[0])
            let outcome = try await take(try send(from: devices[0]), on: devices[1])
            XCTAssertFalse(outcome.keptBothFiles)
        }
        let next = try send(from: devices[1])
        XCTAssertNil(try stored(next, devices[1]).madeWithout)
        let outcome = try await take(next, on: devices[0])
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[0].package), [])
    }

    /// After all, the device whose file was in use took the other's. Its version is the other device's then, and a change
    /// made from there replaces that file knowingly.
    func testAFileTakenAfterAllWasNotMadeWithoutTheOther() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        try await take(first, on: devices[1])
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[1])
        // Nothing is new then, and nothing is recorded (`SyncCenter`). Nor does the file that is gone wait any more (B370).
        for _ in 1...2 { XCTAssertEqual(try devices[1].backup.back(up: devices[1].package, bookID: bookID).manifestName, first) }
        try replace(minutes, with: "The minutes, approved.", as: minutes, on: devices[1])
        let next = try send(from: devices[1])
        XCTAssertNil(try stored(next, devices[1]).madeWithout)
        let outcome = try await take(next, on: devices[0])
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[0].package), [])
    }

    /// TextMouth 0.6.12 passes over what a version says it was made without. As before, it takes the version, and what it
    /// makes of it says nothing: the device that comes to that one loses its file from use without a word, and the copy
    /// on the device whose file is in use is still there.
    func testAVersionThatPassedThroughAnOlderTextMouthSaysNothing() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        try await take(first, on: devices[1])
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: devices[1].package))
        XCTAssertEqual(pointer.madeWithout, [first])
        pointer.madeWithout = nil
        try StoreFetch.write(pointer, in: devices[1].package)
        let outcome = try await take(try send(from: devices[1]), on: devices[0])
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "The minutes, from the iPhone."])
        XCTAssertEqual(try keptFiles(in: devices[1].package), ["The minutes, from the Mac."])
    }

    /// A copy that TextMouth 0.6.12 kept has no name. Where the same file is to be kept again, it gets the one it has.
    func testACopyKeptWithoutANameGetsItWithTheSameFile() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        let later = try send(from: devices[1])
        let own = devices[0].package.appendingPathComponent(minutes)
        let copy = devices[0].package.appendingPathComponent(PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: own)))
        try FileManager.default.copyItem(at: own, to: copy)
        XCTAssertEqual(try keptNames(on: devices[0]), [])
        try await take(later, on: devices[0])
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
        XCTAssertEqual(try keptNames(on: devices[0]), [minutes])
    }

    /// The other device's file is a download like any other, even where it is only to be a copy: on a connection that
    /// costs, the update waits, and the change made here stays as it is.
    func testTheOthersFileIsNotFetchedUnasked() async throws {
        let devices = try await makeDevices()
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let first = try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        let before = StoreFetch.pointer(in: devices[1].package)
        do {
            _ = try await devices[1].fetch.update(package: devices[1].package, to: first, takesDerivedText: false, source: minutes, mayFetch: { _ in false })
            XCTFail("a copy was fetched unasked")
        } catch is StoreFetch.UpdateDeferred {}
        XCTAssertEqual(try files(on: devices[1]), [minutes: "The minutes, from the iPhone."])
        XCTAssertEqual(try keptFiles(in: devices[1].package), [])
        XCTAssertEqual(StoreFetch.pointer(in: devices[1].package), before)
    }

    /// Two devices that replaced the file by the very same one have nothing to keep.
    func testTheSameNewFileOnBothDevicesIsNoConflict() async throws {
        for isSent in [false, true] {
            let devices = try await makeDevices()
            try replace(minutes, with: "The approved minutes.", as: "approved.txt", on: devices[0])
            let first = try send(from: devices[0])
            try replace(minutes, with: "The approved minutes.", as: "report.txt", on: devices[1])
            if isSent { try send(from: devices[1]) }
            let outcome = try await take(first, on: devices[1], source: "report.txt")
            XCTAssertFalse(outcome.keptBothFiles)
            XCTAssertEqual(try files(on: devices[1]).values.sorted(), ["The approved minutes."])
            XCTAssertEqual(try keptFiles(in: devices[1].package), [])
        }
    }

    /// The other device's version came of new picture descriptions alone, made before it had the file sent here, and this
    /// device has replaced that one again. The file both had at first went knowingly, so it is no second answer.
    func testTheFileBothStartedFromIsNoKeptCopy() async throws {
        for other in [minutes, "report.txt"] {
            let devices = try await makeDevices()
            try replace(minutes, with: "The second minutes.", as: "second.txt", on: devices[0])
            try send(from: devices[0])
            try write("{\"pictures\":2}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[1])
            let later = try send(from: devices[1])
            try replace("second.txt", with: "The third minutes.", as: other, on: devices[0])
            let outcome = try await take(later, on: devices[0], source: other)
            XCTAssertFalse(outcome.keptBothFiles)
            XCTAssertEqual(try files(on: devices[0]), [other: "The third minutes."])
            XCTAssertEqual(try keptFiles(in: devices[0].package), [])
        }
    }

    /// Of two versions made at the same time, the one that lost only had new picture descriptions. The other device
    /// replaced the file it still had, so nothing of the book goes that wasn't replaced knowingly.
    func testALosingVersionWithNoFileOfItsOwnKeepsNone() async throws {
        let devices = try await makeDevices()
        try write("{\"pictures\":2}", as: TextMouthPaths.pictureDescriptionsFileName, on: devices[0])
        try send(from: devices[0])
        try replace(minutes, with: "The second minutes.", as: minutes, on: devices[1])
        let outcome = try await take(try send(from: devices[1]), on: devices[0])
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[0]), [minutes: "The second minutes."])
        XCTAssertEqual(try keptFiles(in: devices[0].package), [])
    }

    /// Of an audiobook's tracks, each device's new and changed ones are in the book, as before. Only the tracks that both
    /// changed have a kept copy, whether this device's has the old name or another.
    func testOnlyTheTracksBothChangedAreKept() async throws {
        let tracks = Dictionary(uniqueKeysWithValues: (1...4).map { ("Tapes/\($0).mp3", "Track \($0).") })
        let devices = try await makeDevices(texts: tracks)
        try write("Track 1, from the Mac.", as: "Tapes/1.mp3", on: devices[0])
        try write("Track 2, from the Mac.", as: "Tapes/2.mp3", on: devices[0])
        try write("Track 3, from the Mac.", as: "Tapes/3.mp3", on: devices[0])
        try write("Track 5, from the Mac.", as: "Tapes/5.mp3", on: devices[0])
        let first = try send(from: devices[0])
        try write("Track 2, from the iPhone.", as: "Tapes/2.mp3", on: devices[1])
        try replace("Tapes/3.mp3", with: "Track 3, from the iPhone.", as: "Tapes/3.m4a", on: devices[1])
        let outcome = try await take(first, on: devices[1], source: "Tapes")
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertEqual(try files(on: devices[1]), [
            "Tapes/1.mp3": "Track 1, from the Mac.", "Tapes/2.mp3": "Track 2, from the iPhone.", "Tapes/3.m4a": "Track 3, from the iPhone.",
            "Tapes/4.mp3": "Track 4.", "Tapes/5.mp3": "Track 5, from the Mac.",
        ])
        XCTAssertEqual(try keptFiles(in: devices[1].package), ["Track 2, from the Mac.", "Track 3, from the Mac."])
        XCTAssertEqual(try keptNames(on: devices[1]), ["Tapes/2.mp3", "Tapes/3.mp3"])

        // The Mac keeps the same two and no other, as one row of its list (FU104).
        let update = try await take(try send(from: devices[1], source: "Tapes"), on: devices[0], source: "Tapes")
        XCTAssertTrue(update.keptBothFiles)
        XCTAssertFalse(update.usesOwnFile)
        XCTAssertEqual(try files(on: devices[0]), try files(on: devices[1]))
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["Track 2, from the Mac.", "Track 3, from the Mac."])
        XCTAssertEqual(try PhoneKeptCopy.list(in: devices[0].package).count, 1)
    }

    /// A talking book of two tracks: how long each is and what it sounds like, and the name of its chapters.
    private struct TalkingBook {
        var seconds = [10, 20], sound = ["as read", "as read"], name = "Chapter"

        /// Its files. As for a DAISY book, manifest.json gives each section's times in the tracks.
        func files() throws -> [String: String] {
            let sections = seconds.enumerated().map { index, end in
                AudioSegment(title: "\(name) \(index + 1)", file: "0\(index + 1).mp3", startTime: 0, endTime: Double(end))
            }
            // The same book is always the same bytes.
            let manifest = try StoredJSON.encoder(.sortedKeys).encode(AudioManifest(segments: sections))
            var files = ["audio/manifest.json": String(decoding: manifest, as: UTF8.self)]
            for (index, end) in seconds.enumerated() { files["audio/0\(index + 1).mp3"] = "\(end) seconds, \(sound[index])" }
            return files
        }

        /// Whether the times in the manifest of `files` are those of the tracks beside it.
        static func isWhole(_ files: [String: String]) throws -> Bool {
            let manifest = try AudioManifest.decoded(from: Data((files["audio/manifest.json"] ?? "").utf8))
            return try XCTUnwrap(manifest.segments).allSatisfy { section in
                files["audio/" + section.file]?.hasPrefix("\(Int(section.endTime)) seconds") == true
            }
        }
    }

    /// What two devices change in a talking book before either has the other's change, in every combination, sent or not: the
    /// names of its chapters, or the sound of a track, with the length it had or a shorter one, or all of it, for the same
    /// new files. Both devices end with the same book, whose times are those of its tracks. New names never put an edited
    /// track aside, and what isn't in use is a kept copy. Before, one device's manifest could come to lie beside the other's
    /// tracks.
    func testTheTimesOfATalkingBookStayWithItsSound() async throws {
        let changes: [(told: String, make: (inout TalkingBook, _ device: String) -> Void)] = [
            ("names", { $0.name = $1 }),
            ("cuts track 1", { $0.seconds[0] -= $1.count; $0.sound[0] = $1 }), ("cuts track 2", { $0.seconds[1] -= $1.count; $0.sound[1] = $1 }),
            ("filters track 1", { $0.sound[0] = $1 }), ("filters track 2", { $0.sound[1] = $1 }),
            ("replaces all", { book, _ in book = TalkingBook(seconds: [5, 6], sound: ["new", "new"], name: "Part") }),
        ]
        let before = try TalkingBook().files()
        for first in changes {
            for second in changes {
                for isSent in [true, false] {
                    let told = "the Mac \(first.told), the iPhone \(second.told), \(isSent ? "sent" : "not sent")"
                    let devices = try await makeDevices(texts: before, source: "audio")
                    var made: [[String: String]] = []
                    for (device, (change, name)) in zip(devices, [(first, "Mac"), (second, "iPhone")]) {
                        var book = TalkingBook()
                        change.make(&book, name)
                        made.append(try book.files())
                        for (path, text) in try book.files() where text != self.text(of: path, on: device) { try write(text, as: path, on: device) }
                    }
                    let mine = try send(from: devices[0], source: "audio")
                    if isSent {
                        try await take(try send(from: devices[1], source: "audio"), on: devices[0], source: "audio")
                    } else {
                        try await take(mine, on: devices[1], source: "audio")
                    }
                    // Each sends what it still has to, and the other takes it.
                    for (from, to) in [(0, 1), (1, 0)] {
                        try await take(try send(from: devices[from], source: "audio"), on: devices[to], source: "audio")
                    }
                    let book = try files(on: devices[0])
                    XCTAssertEqual(book, try files(on: devices[1]), told)
                    XCTAssertTrue(try TalkingBook.isWhole(book), told)
                    // The same files, or changes to different ones that go together, are all in the book.
                    let goTogether = made[0] == made[1] || before.allSatisfy { made[0][$0] == $1 || made[1][$0] == $1 }
                    for (device, files) in zip(devices, made) {
                        let kept = try keptFiles(in: device.package)
                        if goTogether { XCTAssertEqual(kept, [], told) }
                        for (path, text) in files where before[path] != text && book[path] != text {
                            XCTAssertTrue(kept.contains(text), "\(told): \(path)")
                            XCTAssertFalse(path.hasSuffix("mp3") && first.told != second.told && [first.told, second.told].contains("names"), told)
                        }
                    }
                }
            }
        }
    }

    #if DEBUG
    /// The update that brings another device's edit of a talking book is stopped as any of its files moves in, and goes on
    /// later. The names changed here must not stay beside the sound that came first.
    func testATalkingBookIsWholeAfterAStop() async throws {
        let edited = TalkingBook(seconds: [7, 14], sound: ["cut", "cut"])
        for (own, isSent) in [(TalkingBook(name: "Part"), false), (TalkingBook(name: "Part"), true), (TalkingBook(seconds: [10, 19]), true)] {
            for path in try edited.files().keys.sorted() {
                for step in [StoreFetch.Step.lookedAt, .setAside] {
                    let devices = try await makeDevices(texts: TalkingBook().files(), source: "audio")
                    for (device, book) in zip(devices, [own, edited]) {
                        for (path, text) in try book.files() where text != self.text(of: path, on: device) { try write(text, as: path, on: device) }
                    }
                    if isSent { try send(from: devices[0], source: "audio") }
                    let version = try send(from: devices[1], source: "audio"), told = "\(own), \(isSent), \(step) \(path)"
                    let name = (path as NSString).lastPathComponent
                    let stopped = try await left(devices[0], by: version, at: step, of: name, source: "audio")
                    try await take(version, on: stopped, source: "audio")
                    for (path, text) in try edited.files() { XCTAssertEqual(self.text(of: path, on: stopped), text, told) }
                    XCTAssertTrue(try keptFiles(in: stopped.package).contains(XCTUnwrap(own.files()["audio/manifest.json"])), told)
                }
            }
        }
    }
    #endif

    /// Replace Existing gave a whole audiobook other tracks here, while the other device gave one of its tracks a new name
    /// and left the rest as they were. The two have no track in common then: the audiobook here stays, and the package never
    /// holds both.
    func testAnAudiobookReplacedHereTakesNoTrackOfTheOldOne() async throws {
        let tracks = Dictionary(uniqueKeysWithValues: (1...3).map { ("Tapes/\($0).mp3", "Track \($0).") })
        let devices = try await makeDevices(texts: tracks)
        try replace("Tapes/1.mp3", with: "Track 1, from the Mac.", as: "Tapes/1.m4a", on: devices[0])
        let first = try send(from: devices[0])
        try deleteInTextMouth(tracks.keys.sorted(), replacedBy: "Reels/1.mp3", in: devices[1].package)
        try write("Another reading.", as: "Reels/1.mp3", on: devices[1])

        let outcome = try await take(first, on: devices[1], source: "Reels")
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertEqual(outcome.contentPath, "Reels")
        XCTAssertEqual(try files(on: devices[1]), ["Reels/1.mp3": "Another reading."])
        XCTAssertEqual(try keptFiles(in: devices[1].package), ["Track 1, from the Mac."])
        let next = try send(from: devices[1])
        try await take(next, on: devices[0], source: "Tapes")
        XCTAssertEqual(try files(on: devices[0]), ["Reels/1.mp3": "Another reading."])
        XCTAssertFalse(hasChange(devices[0], since: next))
        XCTAssertFalse(hasChange(devices[1], since: next))
    }

    /// One device replaced a whole audiobook by another, while the other one gave a track of the old audiobook new sound,
    /// under its old name or another. Whichever version a device takes, and whether or not its own has gone up, its row names
    /// the audiobook that the package then holds, and that alone: once it could name an old track that was gone (FU80).
    func testTheRowNamesTheAudiobookThatThePackageHolds() async throws {
        let tracks = Dictionary(uniqueKeysWithValues: (1...3).map { ("Tapes/\($0).mp3", "Track \($0).") })
        for track in ["Tapes/1.mp3", "Tapes/1.m4a"] {
            for (takesReplacement, isSent) in [(false, false), (false, true), (true, false), (true, true)] {
                let devices = try await makeDevices(texts: tracks), told = "\(track), \(takesReplacement), \(isSent)"
                try replace("Tapes/1.mp3", with: "Track 1, from the Mac.", as: track, on: devices[0])
                try deleteInTextMouth(tracks.keys.sorted(), replacedBy: "Reels/1.mp3", in: devices[1].package)
                try write("Another reading.", as: "Reels/1.mp3", on: devices[1])
                let giver = devices[takesReplacement ? 1 : 0], taker = devices[takesReplacement ? 0 : 1]
                let version = try send(from: giver)
                if isSent { try send(from: taker) }

                let outcome = try await take(version, on: taker, source: takesReplacement ? "Tapes" : "Reels")
                XCTAssertTrue(outcome.keptBothFiles, told)
                // Of two that were sent the later one wins, and one that wasn't sent stays.
                XCTAssertEqual(outcome.contentPath, takesReplacement == isSent ? "Reels" : "Tapes", told)
                XCTAssertEqual(Set(try files(on: taker).keys.map(PackageFileNames.topLevelName)), [outcome.contentPath], told)
            }
        }
    }

    // MARK: - No conflict

    /// Changes made one after the other, each with the last one seen, keep no copy: not one version at a time, and not on a
    /// device that was away for several of them.
    func testChangesMadeInTurnKeepNoCopy() async throws {
        let devices = try await makeDevices(3)
        /// What `device` knows of the versions before the one it holds.
        func line(of device: Device) -> [String]? { StoreFetch.pointer(in: device.package)?.madeFrom }
        XCTAssertEqual(devices.map(line(of:)), Array(repeating: [StoreManifest.beginning], count: 3))
        var last = ""
        for turn in 1...4 {
            let writer = devices[turn % 2], reader = devices[(turn + 1) % 2]
            try replace(minutes, with: "The minutes, version \(turn).", as: minutes, on: writer)
            last = try send(from: writer)
            let outcome = try await take(last, on: reader)
            XCTAssertFalse(outcome.keptBothFiles)
        }
        let outcome = try await take(last, on: devices[2])
        XCTAssertFalse(outcome.keptBothFiles)
        for device in devices {
            XCTAssertEqual(line(of: device)?.count, 5, "the first version, three more, and the beginning")
            XCTAssertEqual(line(of: device), try stored(last, device).madeFrom)
            XCTAssertEqual(try files(on: device), [minutes: "The minutes, version 4."])
            XCTAssertEqual(try keptFiles(in: device.package), [])
        }
    }

    /// Which versions count as made at the same time. What a version doesn't name proves nothing unless its list reaches
    /// back past the other one.
    func testWhatTellsThatTwoVersionsWereMadeAtTheSameTime() {
        /// The fork of the version "new", made from `madeFrom`, and the version "held", made from `held`.
        func fork(_ madeFrom: [String]?, held: [String]?) -> [String]? {
            StoreManifest(formatVersion: 1, bookID: bookID, files: [], madeFrom: madeFrom).fork(
                named: "new", from: StorePointer(formatVersion: 1, storeID: bookID, bookID: bookID, manifest: "held", files: [], madeFrom: held)
            )
        }
        let beginning = StoreManifest.beginning
        XCTAssertNil(fork(["held", "first", beginning], held: ["first", beginning]), "an ordinary next version")
        XCTAssertNil(fork(["other", "held"], held: nil), "two versions on")
        XCTAssertNil(fork(nil, held: ["first"]), "made by TextMouth 0.6.10")
        XCTAssertNil(fork(["other"], held: nil), "nothing tells")
        XCTAssertNil(fork(["later", "other"], held: ["first", beginning]), "the list doesn't reach back so far")
        XCTAssertEqual(fork(["other", "second", "first", beginning], held: ["second", "first", beginning]), ["second"])
        XCTAssertEqual(fork(["first"], held: ["first"]), ["first"], "a book synced since before versions said it")
        XCTAssertEqual(fork([beginning], held: [beginning]), [], "both sent as the book's first version")
        XCTAssertEqual(fork(["second", "first", beginning], held: nil), ["second", "first"], "made by 0.6.10 from one of these")
        XCTAssertEqual(fork(["first", beginning], held: ["new", "first", beginning]), ["new"], "a copy recorded late, of a version already left")
    }

    /// A book edited for years names the last versions alone.
    func testAManifestNamesOnlySoManyVersions() {
        let old = (1...StoreManifest.mostVersionsNamed).map { "version \($0)" }
        var pointer = StorePointer(formatVersion: 1, storeID: bookID, bookID: bookID, manifest: "last", files: [], madeFrom: old)
        XCTAssertEqual(pointer.versionsSoFar, ["last"] + old.dropLast())
        // Nor do those a file made here is without grow for ever, while it can't be sent (FU104).
        pointer.madeWithout = old
        let next = StoreManifest(formatVersion: 1, bookID: bookID, files: [], madeFrom: ["last"])
        XCTAssertEqual(pointer.versionsSetAside(taking: next, named: "next"), ["next"] + old.dropLast())
        // Only a further edit adds an ancestor to a carried transcript, up to the same limit (B366).
        let words = TextMouthPaths.transcriptFileName
        pointer.files = [.init(path: words, sha256: "a", size: 1, modified: 1, onThisDevice: true)]
        pointer.carriedFrom = [words: .init(sha256: "a", versions: old)]
        XCTAssertEqual(pointer.textChanged(at: words, to: "a").versions, old)
        XCTAssertEqual(pointer.textChanged(at: words, to: "b").versions, ["last"] + old.dropLast())
    }

    /// Both devices sent words of their own, and one of the two lines of versions is longer than a list names. The versions
    /// before the list still say where the two parted: the words that go are kept, what only this device changed stays, and
    /// a device that changed nothing keeps nothing.
    func testALineLongerThanItsListStillTellsWhereTheTwoParted() async throws {
        let path = TextMouthPaths.pictureDescriptionsFileName, spoken = TextMouthPaths.transcriptFileName
        let many = StoreManifest.mostVersionsNamed + 5
        for (here, there) in [(1, many), (many, 1)] {
            let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors.", spoken: "Good evening."])
            let a = try XCTUnwrap(devices.first), b = try XCTUnwrap(devices.dropFirst().first), c = try XCTUnwrap(devices.last)
            try write("Good evening, all.", as: spoken, on: a)
            for turn in 1...here {
                try write("Two open doors, \(turn).", as: path, on: a)
                try send(from: a)
            }
            var later = ""
            for turn in 1...there {
                try write("Two doors and a ramp, \(turn).", as: path, on: b)
                later = try send(from: b)
            }

            let outcome = try await take(later, on: a), unchanged = try await take(later, on: c)
            XCTAssertTrue(outcome.keptBothFiles, "\(here) versions here, \(there) there")
            XCTAssertEqual(try keptFiles(in: a.package), ["Two open doors, \(here)."])
            XCTAssertEqual(text(of: spoken, on: a), "Good evening, all.")
            XCTAssertTrue(hasChange(a, since: later))
            XCTAssertFalse(unchanged.keptBothFiles)
            XCTAssertEqual(try keptFiles(in: c.package), [])
            for device in [a, c] { XCTAssertEqual(text(of: path, on: device), "Two doors and a ramp, \(there).") }
        }
    }

    /// A placeholder, which holds none of the book's files, goes on to a later version with that version's list, so a change
    /// made on it after its download names every version before it.
    func testAPlaceholderTakesTheLaterVersionsList() async throws {
        let devices = try await makeDevices()
        let first = try XCTUnwrap(StoreFetch.pointer(in: devices[0].package)).manifest
        try StoreFetch.write(StorePointer(formatVersion: 1, storeID: devices[1].fetch.storeID, bookID: bookID, manifest: first, files: []), in: devices[1].package)
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        let second = try send(from: devices[0])
        try await take(second, on: devices[1])
        XCTAssertEqual(StoreFetch.pointer(in: devices[1].package)?.versionsSoFar, [second, first, StoreManifest.beginning])
    }

    /// TextMouth 0.6.17 has words here that it hasn't sent as another device's come. It keeps its own and drops the others,
    /// without a copy and without a trace in the version it sends next. The device that made those keeps them then, silently,
    /// since they may as well have been corrected there with everything seen. So it does where a third device, on this
    /// TextMouth, corrected the old one's words before. It does so once, and not for words that only the computer wrote.
    func testWordsThatAnOlderTextMouthPassedOverStayWhereTheyWereMade() async throws {
        for path in corrected {
            for (isByHand, isCorrectedAgain) in [(true, false), (true, true), (false, false)] {
                let devices = try await makeDevices(3, texts: [minutes: "The first minutes.", path: "Two doors."])
                let a = devices[0], old = devices[1], third = devices[2]
                let words = isByHand ? "Two open doors." : try computersWords(at: path, time: 1)
                try write(words, as: path, on: a)
                let first = try send(from: a)
                XCTAssertEqual(try stored(first, a).carriedFrom, [:], "it says that it carries nothing")
                try write("Two doors and a ramp.", as: path, on: old)
                try await take(first, on: old)
                var next = try asOlderTextMouthWrites(try send(from: old), on: old, knowsBookHistory: true)
                if isCorrectedAgain {
                    try await take(next, on: third)
                    try write("Two doors and a long ramp.", as: path, on: third)
                    next = try send(from: third)
                }

                let outcome = try await take(next, on: a)
                XCTAssertFalse(outcome.keptBothFiles, path)
                XCTAssertEqual(text(of: path, on: a), isCorrectedAgain ? "Two doors and a long ramp." : "Two doors and a ramp.")
                XCTAssertEqual(try keptFiles(in: a.package), isByHand ? [words] : [])

                if isCorrectedAgain { try await take(next, on: old) }
                try write("Two doors, a ramp and a bell.", as: path, on: old)
                try await take(try asOlderTextMouthWrites(try send(from: old), on: old, knowsBookHistory: true), on: a)
                XCTAssertEqual(text(of: path, on: a), "Two doors, a ramp and a bell.")
                XCTAssertEqual(try keptFiles(in: a.package), isByHand ? [words] : [])
            }
        }
    }

    /// Words that somebody saw and corrected are no such words, and the device that sent them last keeps no copy: where every
    /// device has this TextMouth, however many versions came between, and where the older one corrects its own, though this
    /// device has sent them again with a change to the book.
    func testWordsCorrectedElsewhereAreNotKept() async throws {
        for path in corrected {
            for isOlder in [false, true] {
                let devices = try await makeDevices(3)
                let a = devices[0], b = devices[1], c = devices[2]
                /// Sends what `device` holds, as 0.6.17 does where it is that one.
                func sent(_ device: Device) throws -> String {
                    let version = try send(from: device)
                    return isOlder && device.package == b.package ? try asOlderTextMouthWrites(version, on: device, knowsBookHistory: true) : version
                }
                try write("Two open doors.", as: path, on: isOlder ? b : a)
                if isOlder {
                    try await take(try sent(b), on: a)
                    try write("The first minutes, corrected.", as: minutes, on: a)
                }
                try await take(try sent(a), on: b)
                try write("Two open doors and a ramp.", as: path, on: b)
                try await take(try sent(b), on: c)
                try write("Two open doors, a ramp and a bell.", as: path, on: c)
                let outcome = try await take(try sent(c), on: a)
                XCTAssertFalse(outcome.keptBothFiles, path)
                XCTAssertEqual(text(of: path, on: a), "Two open doors, a ramp and a bell.")
                XCTAssertEqual(try keptFiles(in: a.package), [], "\(path), older: \(isOlder)")
            }
        }
    }

    // MARK: - With TextMouth 0.6.10 and earlier

    /// A library synced before versions said what they were made from: the first two changes made at the same time already
    /// name the version both started from.
    func testABookSyncedByAnOlderTextMouthIsCoveredAtOnce() async throws {
        let devices = try await makeDevices()
        let first = try asOlderTextMouthWrites(try XCTUnwrap(StoreFetch.pointer(in: devices[0].package)).manifest, on: devices[0])
        XCTAssertEqual(try asOlderTextMouthWrites(try XCTUnwrap(StoreFetch.pointer(in: devices[1].package)).manifest, on: devices[1]), first)
        try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[0])
        try send(from: devices[0])
        try replace(minutes, with: "The minutes, from the iPhone.", as: minutes, on: devices[1])
        let later = try send(from: devices[1])
        XCTAssertEqual(try stored(later, devices[1]).madeFrom, [first])
        let outcome = try await take(later, on: devices[0])
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: devices[0].package), ["The minutes, from the Mac."])
    }

    /// A version from 0.6.10 doesn't say what it was made from. An ordinary one keeps no copy, and against a change not sent
    /// yet its file is kept all the same.
    func testAVersionFromAnOlderTextMouth() async throws {
        for isChangedHere in [false, true] {
            let devices = try await makeDevices()
            try replace(minutes, with: "The minutes, from the old iPhone.", as: "report.txt", on: devices[0])
            let old = try asOlderTextMouthWrites(try send(from: devices[0]), on: devices[0])
            if isChangedHere { try replace(minutes, with: "The minutes, from the Mac.", as: minutes, on: devices[1]) }
            let outcome = try await take(old, on: devices[1])
            XCTAssertEqual(outcome.keptBothFiles, isChangedHere)
            XCTAssertEqual(try files(on: devices[1]), isChangedHere ? [minutes: "The minutes, from the Mac."] : ["report.txt": "The minutes, from the old iPhone."])
            XCTAssertEqual(try keptFiles(in: devices[1].package), isChangedHere ? ["The minutes, from the old iPhone."] : [])
        }
    }

    /// A file named like the text cache, changed on a device whose pointer 0.6.10 wrote, can also be an older download. It
    /// is kept, whether it stays or goes, but nobody is told of two devices, and the update ends at once.
    func testWhatAnOlderTextMouthLeftUnclearIsKeptWithoutAWord() async throws {
        let cached = "content.md.notes.txt"
        for other in [cached, "report.txt"] {
            let devices = try await makeDevices(texts: [cached: "The first notes."], source: cached)
            try replace(cached, with: "The notes, from the Mac.", as: other, on: devices[0])
            let later = try send(from: devices[0], source: other)
            try write("The notes, from the iPhone.", as: cached, on: devices[1])
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: devices[1].package))
            for index in pointer.files.indices { pointer.files[index].cacheNamedSource = nil }
            try StoreFetch.write(pointer, in: devices[1].package)

            let outcome = try await take(later, on: devices[1], source: cached)
            XCTAssertFalse(outcome.keptBothFiles)
            let here = try files(on: devices[1]), kept = try keptFiles(in: devices[1].package)
            XCTAssertEqual(Set(here.values).union(kept), ["The notes, from the Mac.", "The notes, from the iPhone."])
            XCTAssertEqual(here.count, 1)
            let again = try await take(later, on: devices[1], source: outcome.contentPath)
            XCTAssertEqual(again.changedPaths, [])
            XCTAssertFalse(again.keptLocalChanges)
        }
    }

    /// 0.6.10 reads what this version writes: every key it asks for is there, and it passes over the others.
    func testAnOlderTextMouthReadsTheNewFiles() async throws {
        /// What 0.6.10 reads of a manifest and of a pointer.
        struct OlderManifest: Decodable { var formatVersion: Int, bookID: UUID, files: [StoreManifest.File] }
        struct OlderPointer: Decodable { var formatVersion: Int, storeID: UUID, bookID: UUID, manifest: String, uploaded: String?, files: [StorePointer.File] }
        let device = try await makeDevices(1)[0]
        let pointer = try JSONDecoder().decode(OlderPointer.self, from: Data(contentsOf: device.package.appendingPathComponent(StorePointer.fileName)))
        XCTAssertEqual(pointer.formatVersion, 1)
        let data = try Data(contentsOf: device.backup.folder.bookFolder(bookID).appendingPathComponent(pointer.manifest))
        XCTAssertEqual(try JSONDecoder().decode(OlderManifest.self, from: data).files.map(\.path).sorted(), pointer.files.map(\.path).sorted())
        XCTAssertEqual(pointer.manifest, StoreBackup.manifestName(for: data))
    }
}
