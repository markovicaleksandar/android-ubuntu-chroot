#!/bin/bash

# Go to directory of script
cd "$(dirname "$0")"

# Push to sdcard
adb push 10-setup-network.sh /sdcard/
adb push 20-setup-adb-network.sh /sdcard/
adb push 99-launch-chroot.sh /sdcard/

# Copy files
adb shell su -c "cp /sdcard/10-setup-network.sh /data/adb/service.d/"
adb shell su -c "cp /sdcard/20-setup-adb-network.sh /data/adb/service.d/"
adb shell su -c "cp /sdcard/99-launch-chroot.sh /data/adb/service.d/"

# Set permissions
adb shell su -c "chmod 700 /data/adb/service.d/10-setup-network.sh"
adb shell su -c "chmod 700 /data/adb/service.d/20-setup-adb-network.sh"
adb shell su -c "chmod 700 /data/adb/service.d/99-launch-chroot.sh"

# Set ownership
adb shell su -c "chown root:root /data/adb/service.d/10-setup-network.sh"
adb shell su -c "chown root:root /data/adb/service.d/20-setup-adb-network.sh"
adb shell su -c "chown root:root /data/adb/service.d/99-launch-chroot.sh"

# Create log directory
adb shell su -c "mkdir -p /data/local/tmp"

# Clean up
adb shell su -c "rm /sdcard/10-setup-network.sh"
adb shell su -c "rm /sdcard/20-setup-adb-network.sh"
adb shell su -c "rm /sdcard/99-launch-chroot.sh"

# Verify
adb shell su -c "ls -la /data/adb/service.d/"