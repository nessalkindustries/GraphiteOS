#!/bin/bash
# Hyprland 0.57 drops hyprland.conf: add hyprland.lua (+ Lua theme/settings files) when 0.57+ is installed.
# On 0.56 this only writes the Lua theme/settings files, which nothing reads yet.
nessalk-settings init >/dev/null 2>&1 || true
nessalk-theme apply >/dev/null 2>&1 || true
nessalk-hypr-config apply || true
true
