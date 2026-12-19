import Foundation
@testable import TextMouth

// The test doubles of the app's sound effects, which both bundles hosted in an app compile: the Mac's, which takes
// every file in this folder, and the iPhone's, which project.yml lists this file for (PreferenceStoreTests uses it).
// They have a file of their own because they name the app's types: a shared support file that a bundle without the
// app compiles too, as HostedTestIsolationSupport.swift is, cannot (train 1207-1856 failed to compile there).

// MARK: - Sound Effects Nobody Hears

/// A sound effects player that plays nothing, for every `SoundEffectService` a test makes whose sounds it does not
/// check (FU41): the service's own player is the system's, its sounds are on by default, and a service handed to a
/// view or a reader plays for any button a test presses. `trap-lint.py`'s `real-sound-effects` rule checks that each
/// service a test makes is given a player. A test that checks which sounds were asked for uses
/// `HeldSoundEffectPlayer`, which records them.
actor SilentSoundEffectPlayer: SoundEffectPlaying {
    /// Plays nothing.
    func play(contentsOf url: URL, volume: Float, allowed: @Sendable () -> Bool) {}
}
