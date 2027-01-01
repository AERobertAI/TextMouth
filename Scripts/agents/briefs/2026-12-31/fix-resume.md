# fix-resume on fix/0622-resume

Read fix-wave.md beside this file and B481.

1. B481. Prevent a call ending from starting a newly opened book. Retain same-book automatic resume when permitted. Test switches and explicit user actions using simulated events and existing policy tests. Own phone audio event policy, minimal reader/session hooks and tests. Coordinate if another phone hook is needed.
2. B489. Test a deferred Pause accepted before the interruption ends, including stale routing for other readers.
3. B493. Opening the text or audio editor must cancel automatic playback over the editor even when the reader is already paused for a call.
   Keep both fixes isolated and retain the same simulated interfaces.
   Use the latest draft branch for comparison when checking editor wiring.
4. B497. Preserve the advertised sleep timer gesture when its completing command is Pause.
   Keep the real deferred Pause tests and avoid running the command itself in the synchronous callback.
5. Q105. Give the policy response a name distinct from calling an audio player.
   Leave the sound rules and the assertions in place.
