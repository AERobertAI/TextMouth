"""Tests of runner_sound_restarts.py (TL103): control rounds, coreaudiod restarts, recovery tries, and refusal off GitHub.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_runner_sound_restarts.py

No real simulator, coreaudiod, killall, system_profiler, or ps command is run: everything uses fakes and a fake clock.
"""
import contextlib
import io
import json
import os
import unittest
from unittest import mock

import remote_case  # noqa: F401  (puts Scripts/agents on sys.path)
import runner_list  # noqa: E402
import runner_sound_restarts as probe  # noqa: E402

DEVICES_JSON = json.dumps({
    "devices": {
        "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
            {"udid": "OLD-UDID", "name": "iPhone 17", "state": "Shutdown", "isAvailable": True},
        ],
        "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
            {"udid": "OTHER-UDID", "name": "iPhone 16", "state": "Shutdown", "isAvailable": True},
            {"udid": "NEW-UDID", "name": "iPhone 17", "state": "Shutdown", "isAvailable": True},
        ],
        "com.apple.CoreSimulator.SimRuntime.watchOS-12-0": [
            {"udid": "WATCH-UDID", "name": "Apple Watch", "state": "Shutdown", "isAvailable": True},
        ],
    }
})

AUDIO_JSON = json.dumps({
    "SPAudioDataType": [
        {"_name": "coreaudio_device", "_items": [{"_name": "Virtual Out"}, {"_name": "Virtual In"}]}
    ]
})

PS_OUTPUT = "\n".join([
    "/sbin/launchd",
    "/usr/sbin/coreaudiod",
    "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/com.apple.CoreSimulator.CoreSimulatorService",
    "/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS.simruntime/Contents/Resources/RuntimeRoot/sbin/launchd_sim",
    "/usr/libexec/audioanalyticsd",
    "/usr/bin/python3",
])


class FakeRunner:
    """Fakes commands and a monotonic clock for runner_sound_restarts.measure."""

    def __init__(self, fail_boots=(), audio_ready=True, devices_json=DEVICES_JSON):
        self.now = 100.0
        self.commands = []  # (command, timeout)
        self.boot_calls = 0
        self.fail_boots = fail_boots if isinstance(fail_boots, dict) else set(fail_boots)
        self.audio_ready = audio_ready
        self.devices_json = devices_json

    def clock(self):
        return self.now

    def run(self, command, timeout):
        assert isinstance(timeout, (int, float)) and timeout > 0, f"missing/invalid timeout {timeout!r} for {command}"
        self.commands.append((list(command), timeout))
        if command[:4] == ["xcrun", "simctl", "list", "devices"]:
            self.now += 0.5
            return 0, self.devices_json, ""
        if command[:3] == ["xcrun", "simctl", "bootstatus"]:
            self.boot_calls += 1
            if isinstance(self.fail_boots, dict) and self.boot_calls in self.fail_boots:
                rc, err = self.fail_boots[self.boot_calls]
                self.now += 180.0 if rc is None else 1.5
                return rc, "", err
            if not isinstance(self.fail_boots, dict) and self.boot_calls in self.fail_boots:
                self.now += 1.5
                return 5, "", "SimAudioProcessorServices failed to create an audio route descriptor"
            self.now += 12.0
            return 0, "Device already booted.\n", ""
        if command[:3] == ["xcrun", "simctl", "shutdown"]:
            self.now += 1.0
            return 0, "", ""
        if command == list(runner_list.AUDIO_OUTPUT_CHECK):
            self.now += 1.0
            return (0 if self.audio_ready else 1), "", ""
        if command[0] == "sleep":
            self.now += float(command[1])
            return 0, "", ""
        if command[:2] == ["system_profiler", "SPAudioDataType"]:
            self.now += 0.5
            return 0, AUDIO_JSON, ""
        if command[:2] == ["ps", "-axo"]:
            self.now += 0.2
            return 0, PS_OUTPUT, ""
        self.now += 0.5
        return 0, "", ""


class RefusalTests(unittest.TestCase):
    """The script restarts coreaudiod and boots simulators, so it must refuse anywhere off GitHub."""

    def test_off_a_github_runner_it_does_nothing(self):
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": ""}), mock.patch.object(probe, "measure") as measure:
            with contextlib.redirect_stderr(io.StringIO()) as said:
                self.assertEqual(probe.main([]), 2)
            self.assertIn("only on a GitHub runner", said.getvalue())
        measure.assert_not_called()


class HelperTests(unittest.TestCase):
    """Simulator selection and audio/process counters."""

    def test_pick_simulator_prefers_iphone_17_on_newest_ios_runtime(self):
        fake = FakeRunner()
        self.assertEqual(probe.pick_simulator(fake.run), ("NEW-UDID", "iPhone 17", "Shutdown"))

    def test_pick_simulator_falls_back_to_any_iphone_and_handles_missing(self):
        no_17 = json.dumps({"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
            {"udid": "U1", "name": "iPhone 16", "state": "Booted", "isAvailable": True}
        ]}})
        self.assertEqual(probe.pick_simulator(FakeRunner(devices_json=no_17).run), ("U1", "iPhone 16", "Booted"))
        self.assertIsNone(probe.pick_simulator(FakeRunner(devices_json="{}").run))
        self.assertIsNone(probe.pick_simulator(FakeRunner(devices_json="not json").run))

    def test_counts_audio_devices_and_sim_or_audio_processes(self):
        fake = FakeRunner()
        self.assertEqual(probe.count_audio_devices(fake.run), 2)
        self.assertEqual(probe.count_sim_audio_procs(fake.run), 4)


class MeasureTests(unittest.TestCase):
    """End-to-end measurement flows using fakes only."""

    def run_measure(self, fake):
        lines = []
        status = probe.measure(run=fake.run, clock=fake.clock, say=lambda text, **_: lines.append(text))
        return status, lines

    def test_control_then_twenty_restarts_with_no_failure(self):
        fake = FakeRunner()
        status, lines = self.run_measure(fake)
        self.assertEqual(status, 0)
        control_lines = [line for line in lines if line.startswith("control ")]
        round_lines = [line for line in lines if line.startswith("round ")]
        self.assertEqual(len(control_lines), probe.CONTROL_ROUNDS)
        self.assertEqual(len(round_lines), probe.RESTART_ROUNDS)
        # Control rounds do zero coreaudiod restarts.
        for line in control_lines:
            self.assertIn("restarts=0 ", line)
            self.assertIn("result=ok ", line)
            self.assertIn("audio_devices=2 sim_audio_procs=4", line)
        # Restart rounds increment restarts 1..20 and call sudo killall coreaudiod 20 times.
        self.assertEqual(sum(1 for cmd, _ in fake.commands if cmd == ["sudo", "killall", "coreaudiod"]), probe.RESTART_ROUNDS)
        self.assertIn("restarts=20 boot=12.0s result=ok audio_devices=2 sim_audio_procs=4", round_lines[-1])
        self.assertEqual(lines[-1], "RESULT: 20 restarts, no failure; control: 8/8 ok")

    def test_first_failure_triggers_all_four_recovery_tries_and_still_exits_zero(self):
        # 8 control boots pass (1..8); restart rounds 1..10 pass (9..18); restart round 11 fails (19).
        # Recovery tries: retry-no-restart (20) fails, after-60s (21) fails,
        # end-CoreSimulatorService (22) succeeds, restart-coreaudiod (23) succeeds.
        fake = FakeRunner(fail_boots={19, 20, 21})
        status, lines = self.run_measure(fake)
        self.assertEqual(status, 0)
        round_lines = [line for line in lines if line.startswith("round ")]
        self.assertEqual(len(round_lines), 11)
        self.assertIn("SimAudioProcessorServices", round_lines[-1])
        recovery_lines = [line for line in lines if line.startswith("recovery ")]
        self.assertEqual(len(recovery_lines), 4)
        self.assertTrue(recovery_lines[0].startswith("recovery retry-no-restart: restarts=11 "))
        self.assertTrue(recovery_lines[1].startswith("recovery after-60s: restarts=11 "))
        self.assertTrue(recovery_lines[2].startswith("recovery end-CoreSimulatorService: restarts=11 "))
        self.assertTrue(recovery_lines[3].startswith("recovery restart-coreaudiod: restarts=12 "))
        # Verify the recovery commands actually ran in order.
        cmds = [cmd for cmd, _ in fake.commands]
        sleep_60 = cmds.index(["sleep", "60"])
        kill_sim = cmds.index(["sudo", "killall", "-9", runner_list.SIMULATOR_SERVICE])
        last_audio_kill = len(cmds) - 1 - cmds[::-1].index(["sudo", "killall", "coreaudiod"])
        self.assertTrue(sleep_60 < kill_sim < last_audio_kill)
        self.assertEqual(
            lines[-1],
            "RESULT: failed first after 11 restarts; control: 8/8 ok; "
            "recovery helped: end-CoreSimulatorService, restart-coreaudiod",
        )

    def test_timeout_counts_as_failure_and_no_recovery_helping_is_reported(self):
        # Fail at restart round 1 (boot call 9) with timeout, and all 4 recovery boots fail.
        fake = FakeRunner(fail_boots={9: (None, "timed out"), 10: (5, "err"), 11: (5, "err"), 12: (5, "err"), 13: (5, "err")})
        status, lines = self.run_measure(fake)
        self.assertEqual(status, 0)
        self.assertTrue(any("round 1/20: restarts=1 boot=180.0s result=timeout " in line for line in lines), lines)
        self.assertEqual(lines[-1], "RESULT: failed first after 1 restarts; control: 8/8 ok; recovery helped: none")

    def test_audio_never_ready_is_noted_and_measurement_continues(self):
        # Fail at restart round 1 (boot 9) when audio never reports an output device within AUDIO_WAIT_SECONDS.
        fake = FakeRunner(fail_boots={9, 10, 11, 12, 13}, audio_ready=False)
        status, lines = self.run_measure(fake)
        self.assertEqual(status, 0)
        round_1 = next(line for line in lines if line.startswith("round 1/20:"))
        self.assertTrue(round_1.endswith("audio_ready=no"))

    def test_shuts_down_already_booted_simulator_before_control(self):
        booted = json.dumps({"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
            {"udid": "B-UDID", "name": "iPhone 17", "state": "Booted", "isAvailable": True}
        ]}})
        fake = FakeRunner(devices_json=booted)
        status, _ = self.run_measure(fake)
        self.assertEqual(status, 0)
        cmds = [cmd for cmd, _ in fake.commands]
        first_boot = cmds.index(["xcrun", "simctl", "bootstatus", "B-UDID", "-b"])
        first_shutdown = cmds.index(["xcrun", "simctl", "shutdown", "B-UDID"])
        self.assertLess(first_shutdown, first_boot)


if __name__ == "__main__":
    unittest.main()
