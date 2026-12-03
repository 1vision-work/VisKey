#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# stall_loop.sh <ms> <gap_ms> — runs in the VM: asks VisKey (debugStallHook on) to block its main
# thread for <ms>, then waits <gap_ms>, forever. Stop it with: pkill -f stall_loop.sh
MS=$1; GAP=$2
while true; do
  osascript -l JavaScript -e "ObjC.import('Foundation');\$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('org.viskey.debug.stall','$MS',\$(),true)" >/dev/null
  sleep $(echo "($MS + $GAP) / 1000" | bc -l)
done
