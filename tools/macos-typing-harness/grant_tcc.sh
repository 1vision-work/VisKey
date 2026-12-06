#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Grants Accessibility / Input Monitoring / PostEvent to VisKey and the test driver inside a
# throw-away test VM. Requires SIP disabled (true for the adk-base Tart image) and sudo.
# tccd checks the stored code requirement (csreq), so it is derived from each binary's signature.
DB="/Library/Application Support/com.apple.TCC/TCC.db"
csreq_hex() { # path -> hex of compiled designated requirement
  codesign -d -r- "$1" 2>/dev/null | sed -n 's/^#* *designated => //p' > /tmp/vk_req.txt
  csreq -r /tmp/vk_req.txt -b /tmp/vk_req.bin 2>/dev/null && xxd -p /tmp/vk_req.bin | tr -d '\n'
}
grant() { # service client client_type binary_path
  hex=$(csreq_hex "$4")
  req="NULL"; [ -n "$hex" ] && req="X'$hex'"
  sudo sqlite3 "$DB" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,flags) VALUES ('$1','$2',$3,2,4,1,$req,NULL,0,'UNUSED',0);"
}
AGENT=$(realpath /opt/homebrew/bin/tart-guest-agent)
for svc in kTCCServiceAccessibility kTCCServiceListenEvent kTCCServicePostEvent kTCCServiceScreenCapture; do
  grant $svc org.viskey.inputmethod 0 /Applications/VisKey.app
  grant $svc org.viskey.vkdrive 0 $HOME/vk/VKDrive.app
  [ -d $HOME/vk/VKForeign.app ] && grant $svc org.viskey.vkforeign 0 $HOME/vk/VKForeign.app

done
sudo killall tccd 2>/dev/null; killall tccd 2>/dev/null
sudo sqlite3 "$DB" "select service,client,auth_value,length(csreq) from access"
