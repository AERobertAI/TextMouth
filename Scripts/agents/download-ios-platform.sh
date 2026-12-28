#!/bin/bash
# download-ios-platform.sh: downloads the iOS platform on a GitHub Actions runner, for the iPhone jobs and the size job of
# .github/workflows/tests.yml and the iPhone parts of a shared list (runner_list.py), which all call it (one place says how).
#
# Xcode keeps the iOS platform (the Simulator SDK's contents and runtime) apart from the app. The macos-26 image's Xcode
# 26.0.1 listed the iOS SDKs but said "iOS 26.0 is not installed. Please download and install the platform" (run
# 42856695469), so it is downloaded here, as `xcodebuild -downloadPlatform iOS` does on a Mac; that took 3.8 minutes in the
# median of 43 jobs. The xcode-27 image lists iOS 27.0 and 27.2 simulator runtimes as installed
# (images/macos/xcode-27-arm64-Readme.md of actions/runner-images), and there the step found nothing to fetch and took 7
# seconds (run 47559886438, December 5, 2026). It stays as the safety net for an image without the platform.
#
# A failed download does not fail this script: the build that follows says what is missing, in the result the Mac reads.
# The download failed once in six runs with "Unable to connect to simulator." (run 42887766443), so it is tried up to three
# times; the simulator service is woken first. The disk's free space is printed before and after, for the log.
#
# Every step has a time limit, since a Mac's simulator can hang: on December 27, 2026 one stood here for a part's whole 65
# minutes (TL118). A step that passes its limit is ended with all it started and tried once more after the simulators' service
# was started anew. A simulator that still doesn't answer ends the script with status 3, which runner_list.py reads as
# NO SIMULATOR. The limits, far above what the logs of finished parts show (all that comes before a build, this script
# included, took 11 to 39 seconds in 14 iPhone parts of December 27):
#   - 120 seconds for `simctl list`, the first call to the service, which may have to start it;
#   - 480 seconds for the download, twice the median of a real one.
#
# Usage (on a runner only): bash Scripts/agents/download-ios-platform.sh
# The environment's TEXTMOUTH_SIMCTL_SECONDS, TEXTMOUTH_DOWNLOAD_SECONDS and TEXTMOUTH_RETRY_SECONDS lower the limits and the
# pause between two downloads, for the tests of this script.

simctl_seconds=${TEXTMOUTH_SIMCTL_SECONDS:-120}
download_seconds=${TEXTMOUTH_DOWNLOAD_SECONDS:-480}
retry_seconds=${TEXTMOUTH_RETRY_SECONDS:-20}
here=$(dirname "$0")

# limited SECONDS COMMAND...: runs the command; status 124 if it was still at work after SECONDS (time_limit.py).
limited() {
  python3 -I -B "$here/time_limit.py" "$@"
}

# patiently SECONDS COMMAND...: as limited, but a command that passes its limit is tried once more, after the simulators'
# service was ended; the next call starts a new one.
patiently() {
  local status
  limited "$@"
  status=$?
  [ "$status" -eq 124 ] || return "$status"
  echo "\"${*:2}\" had not ended after $1 seconds. The simulators' service is started anew."
  limited 30 sudo -n killall -9 com.apple.CoreSimulator.CoreSimulatorService || true
  limited "$@"
}

# Wakes the simulators' service. A service that doesn't answer ends the script; any other failure is left to the next step.
wake_simulator() {
  patiently "$simctl_seconds" sh -c 'xcrun simctl list > /dev/null 2>&1'
  [ $? -ne 124 ] && return
  # The first words are runner_list.NO_SIMULATOR_WORDS.
  echo "the simulator could not be made ready: xcrun simctl list did not answer within $simctl_seconds seconds, twice." \
    "The fault is this Mac's, not the app's or a test's."
  df -h / | tail -1
  exit 3
}

df -h / | tail -1
for attempt in 1 2 3; do
  wake_simulator
  patiently "$download_seconds" xcodebuild -downloadPlatform iOS
  status=$?
  [ "$status" -eq 0 ] && break
  if [ "$status" -eq 124 ]; then
    echo "The download of the iOS platform passed its limit twice, so it isn't tried again."
    wake_simulator
    break
  fi
  echo "The download of the iOS platform failed (attempt $attempt of 3)."
  sleep "$retry_seconds"
done
limited "$simctl_seconds" xcodebuild -showsdks | grep -i "ios" || true
df -h / | tail -1
