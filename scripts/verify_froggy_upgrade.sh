#!/usr/bin/env bash
# Exercise real Android Package Manager decisions on a new, isolated device.
set -euo pipefail
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
if [[ ! -w /dev/kvm ]]; then
  if command -v setfacl >/dev/null; then
    sudo setfacl -m "u:$(id -un):rw" /dev/kvm
  else
    sudo chgrp "$(id -gn)" /dev/kvm
    sudo chmod g+rw /dev/kvm
  fi
fi
image='system-images;android-34;google_apis;x86_64'
sdkmanager --install "$image" emulator platform-tools > /tmp/android-setup.log 2>&1 ||
  { tail -c 600 /tmp/android-setup.log; exit 1; }
echo no | avdmanager create avd -n Froggy -k "$image" --device pixel_4 -p "$ANDROID_AVD_HOME/Froggy.avd" --force
emulator -avd Froggy -no-snapshot -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect \
  -memory 4096 -cores 4 -accel on >/tmp/emulator.log 2>&1 &
pid=$!
trap 'timeout 8 adb emu kill || true' EXIT
for i in $(seq 1 85); do
  if timeout 6 adb shell getprop sys.boot_completed 2>/dev/null | grep -q '1'; then break; fi
  if ! kill -0 "$pid" 2>/dev/null; then tail -25 /tmp/emulator.log; exit 1; fi
  sleep 3
done
adb shell getprop sys.boot_completed | grep -q '1' || { tail -20 /tmp/emulator.log; exit 1; }
adb shell getprop ro.product.cpu.abilist | grep 'arm64-v8a'
adb install upgrade-test.apk
info() {
  adb shell dumpsys package com.amangamer.froggy |
    sed -nE 's/^ *(versionCode=[0-9]+|versionName=[^ ]+|userId=[0-9]+|firstInstallTime=.+).*/\1/p'
}
before=$(info)
printf 'Before update:\n%s\n' "$before"
# Confirm that an incompatible runner signature really is rejected.
if adb install -r candidate.apk > /tmp/rejected.txt 2>&1; then
  echo '::error::A different signer was unexpectedly accepted.'
  exit 1
fi
grep -Ei 'INSTALL_FAILED_UPDATE_INCOMPATIBLE|signatures do not match' /tmp/rejected.txt
adb install -r "release_out/Froggy-v$1-arm64-v8a.apk"
after=$(info)
printf 'After update:\n%s\n' "$after"
grep -Fxq "versionName=$1" <<< "$after"
before_time=$(grep '^firstInstallTime=' <<< "$before")
after_time=$(grep '^firstInstallTime=' <<< "$after")
[[ -n "$before_time" && "$before_time" == "$after_time" ]]
echo 'PASS: Android rejected a different certificate and upgraded the same-signed package in place.'
