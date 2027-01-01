# fix-syncstate on fix/0622-syncstate

Read fix-wave.md beside this file and B415, B418.

1. B415. Ensure a durable change surviving an index or device write failure is reflected in the snapshot or cannot be skipped. Test same-session recovery at the actual failure point.
2. B418. Recover lost registers when old cursors remain, testing with an unchanged peer and no newer snapshot. Preserve deletes, offline behavior and baseline semantics. Own sync engine, sync outbox and sync tests. Use isolated temporary drives only.
3. B487. Reproduce an older sequence than the index on restart, and prevent reuse of that sequence.
   Verify ownership and keep the existing response to real conflicts.
   Use the simulated drive tests.
4. B496. A conflicting device must not promise a change under the old identity before it has verified the shared files.
   Confirm with a fresh Keep before the conflict exchange, checking the original device file as well as the change files.
   Preserve the existing publication order and recovery semantics wherever no conflict exists.
5. B498. Use the simulated drive's read hook to add a different file under a pending sequence during verification.
   Recheck after suspension before publishing or copying and avoid an unbounded retry.
6. B499. A late conflict at copy planning must leave the original writer's advertised sequence intact.
   Keep the sequence from before the first snapshot, respect the existing tests, and verify through retry and a third reader.
   Use this correction to finish the conflict publication path.
