"""quiet_simulator.py: switches off the services of a new iOS simulator that no iPhone test uses (TL93).

A new simulator on the iOS 27.2 runtime spends the minutes after its first boot on iOS's own work: it draws every wallpaper and
widget, looks for photos to analyse, prepares Siri's suggestions, and tries to reach Apple's push service without an account.
On a GitHub runner's three cores that work starves the tests (TL36), so the interface tests wait until it is over
(run-ios-ui-tests.py, wait_until_calm). With these services off there is less of it to wait for.

There are two steps, both called by run-ios-ui-tests.py, on a GitHub runner only:

- `switch_off`, before the boot: launchd inside the simulator reads the services that are switched off from a file on the
  runner, so they never start. Apple doesn't document the file's place and form, so a new iOS may stop reading it.
- `check`, once the wait for a calm simulator is over: asks launchd which of them run, and says so in the log. Right after the
  boot it gave four jobs no answer in 30 seconds; later in the same run it answered another question in 2 (GitHub run
  51537469925, December 24, 2026).

Neither can fail the job: what went wrong is in the words they return, which the log keeps. A check that got no answer says
NOT CHECKED. Services that run in spite of the file cost time, and no test: the wait for a calm simulator is then longer.

**The list is short on purpose.** Each service on it was seen using the processor after a first boot by another project that ran
its tests on the same runner and the same iOS runtime, or by TL36. A service that a test needs must never be on it: the voices
(voiced, sirittsd, axassetsd, mobileassetd), dictation, the keyboard, VoiceOver, the file pickers, iCloud, notifications on
the device, and the on-device language model all stay on. A request with "ios_services": "all" leaves every service on, to find
out whether a failure comes from this.

Sources: github.com/deviantintegral/healthtracker/pull/201 (the services, measured on iOS 27.2),
github.com/callstackincubator/react-native-harness/pull/304 and github.com/MobAI-App/simslim (the file).

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import os
import plistlib
import subprocess
import sys
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# The services that are switched off, by launchd's names for them. The iPhone app has no widget, no photo picker, no health
# data and no push messages, and none of its tests looks at the Lock Screen or searches from the Home Screen. An app that gains
# one of those must take its service off this list. The app has actions in Shortcuts and Siri (FR128), which its interface
# tests run as the system does, so Shortcuts' own service (com.apple.siriactionsd) is no longer on it. Left on, it cost no time
# that shows: on January 2, 2027 three simulators with it were calm 5.8 to 6.0 minutes after their boot, six without it 4.5 to
# 7.8 minutes after. Nobody has tried whether those tests pass with it off.
IDLE_SERVICES = (
    "com.apple.PosterBoard",                    # the Lock and Home Screens' wallpapers, and their shaders (TL36)
    "com.apple.chronod",                        # every system widget's pictures
    "com.apple.apsd",                           # push messages: without an account it tries, and logs, without end
    "com.apple.suggestd",                       # Siri's suggestions
    "com.apple.intelligenceflowd",              # Apple Intelligence's use across apps (not the language model)
    "com.apple.textunderstandingd",             # reading the text of messages and mail for suggestions
    "com.apple.spotlightknowledged",            # suggestions in the Home Screen's search
    "com.apple.spotlightknowledged.updater",
    "com.apple.mediaanalysisd",                 # looking through photos and videos
    "com.apple.photoanalysisd",
    "com.apple.amsengagementd",                 # the App Store's messages
    "com.apple.icloudmailagent",                # iCloud Mail
    "com.apple.healthappd",                     # the Health app
)
# The request key, and its value that leaves every service on.
SERVICES_KEY = "ios_services"
ALL_SERVICES = "all"
# Where the simulator's launchd keeps what is switched off, a folder for each simulator (see overrides_path).
OVERRIDES_ROOT = Path("/private/var/tmp")
# How long a question to the simulator's launchd, or to the runner's `ps`, may take, in seconds.
CALL_SECONDS = 30


def wanted_off(request):
    """Whether `request` lets the idle services be switched off: always, but for "ios_services": "all"."""
    return not isinstance(request, dict) or request.get(SERVICES_KEY) != ALL_SERVICES


def overrides_path(udid, root=None):
    """The file in which the launchd of the simulator `udid` keeps the services that are switched on or off: a property list,
    {service: whether it is off}, read when the simulator boots (iOS 18.5 and later)."""
    return Path(OVERRIDES_ROOT if root is None else root) / f"com.apple.CoreSimulator.SimDevice.{udid}" / "disabled.plist"


def switch_off(udid, root=None):
    """Writes IDLE_SERVICES as switched off for the simulator `udid`, which must not run yet; whatever else its file holds stays.
    Returns the log's words for what it did."""
    path = overrides_path(udid, root)
    try:
        kept = plistlib.loads(path.read_bytes()) if path.exists() else {}
        if not isinstance(kept, dict):
            return f"could not switch the idle services off: {path.name} is not a dictionary"
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        # Written beside the file and moved into its place, so that launchd never reads half of it.
        half = path.with_name(f"{path.name}.{os.getpid()}")
        half.write_bytes(plistlib.dumps({**kept, **dict.fromkeys(IDLE_SERVICES, True)}))
        half.replace(path)
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        return f"could not switch the idle services off: {type(error).__name__}: {error}"
    # What is written is not yet what launchd does: `check` finds that out.
    return f"asked for: {len(IDLE_SERVICES)} idle services off from the boot on"


def launchd_list(listing):
    """{service: its process id, or None when it is loaded and doesn't run} by `listing`, the text of `launchctl list` inside
    the simulator. A line has the process id (or "-"), a status, and the name; the heading and any odd line are left out."""
    rows = [line.split(None, 2) for line in listing.splitlines()]
    return {row[2].strip(): None if row[0] == "-" else int(row[0])
            for row in rows if len(row) == 3 and (row[0] == "-" or row[0].isdigit())}


def check(udid, simctl, quiet=True):
    """Asks launchd in the booted simulator `udid` which of IDLE_SERVICES run, and returns the log's words for the answer:

    - "OFF" when launchd has loaded none of them, which is how it treats a service that is switched off;
    - "NOT OFF", with their names, when some run though they were switched off;
    - "NOT PROVEN" when none runs just now, but some are loaded, as they are in a simulator that never read the file;
    - "NOT CHECKED" when launchd gave no answer to judge by.

    With `quiet` false they were left on, and the words say how many run: such a job shows that the check can see them.
    `simctl` is run-ios-ui-tests.py's."""
    try:
        listed = simctl("spawn", udid, "launchctl", "list", timeout=CALL_SECONDS, tolerate_timeout=True)
    except Exception as failure:  # the caller's SimulatorFailure, a class this module cannot name
        return f"NOT CHECKED: {failure}"
    if listed.returncode != 0:
        return f"NOT CHECKED: {' '.join((listed.stderr or listed.stdout).split())[-200:]}"
    services = launchd_list(listed.stdout)
    everything = sum(pid is not None for pid in services.values())
    if not everything:
        return "NOT CHECKED: launchd's list names no service that runs"
    loaded = [name for name in IDLE_SERVICES if name in services]
    running = [name for name in loaded if services[name] is not None]
    if not quiet:
        verdict = "left on, as the request asks"
    else:
        verdict = "NOT OFF" if running else "NOT PROVEN" if loaded else "OFF"
    named = f": {', '.join(running or loaded)}" if loaded else ""
    return (f"{verdict}: of the {len(IDLE_SERVICES)} idle services {len(running)} run and {len(loaded)} are loaded, "
            f"of {everything} running and {len(services)} loaded in all{named}")


def busiest(count=6, run=subprocess.run):
    """The `count` busiest programs of the runner, the simulator's own among them, as "name 98 %, name 40 %" (a program with
    several processes counts once, their shares added up), or why they could not be read. The log says with it what a simulator
    that is not calm yet is doing."""
    try:
        listed = run(["ps", "-Ao", "pcpu=,comm="], capture_output=True, text=True, timeout=CALL_SECONDS)
    except (OSError, subprocess.TimeoutExpired) as error:
        return f"not known ({type(error).__name__})"
    shares = {}
    for line in listed.stdout.splitlines():
        share, _, program = line.strip().partition(" ")
        try:
            # The decimal mark follows the machine's language.
            used = float(share.replace(",", "."))
        except ValueError:
            continue
        name = program.strip().rsplit("/", 1)[-1]
        shares[name] = shares.get(name, 0.0) + used
    ordered = sorted(shares.items(), key=lambda item: (-item[1], item[0]))[:count]
    return ", ".join(f"{name} {used:.0f} %" for name, used in ordered) or "not known (ps listed nothing)"
