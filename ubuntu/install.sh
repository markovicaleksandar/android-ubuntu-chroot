#!/bin/bash

# Go to directory of script
cd "$(dirname "$0")"

# Create Ubuntu folder
adb shell su -c 'mkdir /data/ubuntu'

declare -a files=(
    mount-ubuntu.sh
    start-ubuntu.sh 
)

# Install files on phone
for f in "${files[@]}" ; do
adb push $f /sdcard/
adb shell su -c "mv /sdcard/$f /data/ubuntu/$f"
adb shell su -c "chown root:root /data/ubuntu/$f"
adb shell su -c "chmod +x /data/ubuntu/$f"
done