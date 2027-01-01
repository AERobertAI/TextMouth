import Foundation

/// The iPhone's continued processing task for a conversion that Play asked
/// for (FU81), as a spoken audio export asks for one (`PhoneExportTasking`):
/// it keeps the conversion running with the phone locked or another app in
/// front, and shows how far it is in the Live Activity, where it can be
/// cancelled. Refused, or on an iOS without such tasks, the library's hold
/// alone gives the conversion a moment (`OggConversionProgress.beginHold`),
/// after which it pauses until TextMouth is back, and the book no longer
/// starts by itself.
@MainActor
final class PhoneConversionTask {
    /// How the task is started.
    private let tasking: PhoneExportTasking
    /// Cancels the conversion of the book given, as the system ended the
    /// task or the listener cancelled it from the lock screen.
    private let stop: @MainActor (_ bookID: UUID) -> Void
    /// The task of the conversion under way, while it has one.
    private var handle: (any PhoneExportTaskHandle)?

    init(tasking: PhoneExportTasking, stop: @escaping @MainActor (_ bookID: UUID) -> Void) {
        self.tasking = tasking
        self.stop = stop
    }

    /// Takes `step` of `conversion` to the system.
    func follow(_ step: OggConversionProgress.AskedStep, of conversion: OggConversionProgress) {
        switch step {
        case .began(let bookID):
            let first = update(for: conversion)
            // The end can arrive late, when the listener has cancelled and
            // pressed Play again: it cancels only the conversion under way
            // now, never the next one of the same book (B477).
            let cancel = conversion.cancelAction { [stop] in stop(bookID) }
            handle = tasking.begin(first.title, first.subtitle) {
                Task { @MainActor in cancel() }
            }
        case .moved:
            handle?.update(update(for: conversion))
        case .ended(let isConverted):
            handle?.finish(success: isConverted)
            handle = nil
        }
    }

    /// What the system shows of the book under way.
    private func update(for conversion: OggConversionProgress) -> PhoneExportTaskMirror.Update {
        PhoneExportTaskMirror.update(
            title: OggConversionProgress.title, progressText: conversion.message, fraction: Double(conversion.percent) / 100
        )
    }
}
