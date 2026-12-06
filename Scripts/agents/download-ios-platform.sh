#!/bin/bash
# download-ios-platform.sh: downloads the iOS platform on a GitHub Actions runner, for the iPhone jobs and the size job of
# .github/workflows/tests.yml, which both call it (one place says how).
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
# Usage (on a runner only): bash Scripts/agents/download-ios-platform.sh

df -h / | tail -1
for attempt in 1 2 3; do
  xcrun simctl list > /dev/null 2>&1 || true
  if xcodebuild -downloadPlatform iOS; then
    break
  fi
  echo "The download of the iOS platform failed (attempt $attempt of 3)."
  sleep 20
done
xcodebuild -showsdks | grep -i "ios" || true
df -h / | tail -1
