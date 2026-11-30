#!/usr/bin/env bash
# scanner.sh -- Scanner functions for plugin: {{PLUGIN_NAME}}
#
# This file is sourced by plugin_load. Define your scanner functions here.
# Follow the naming convention: _{{PLUGIN_NAME}}_scan_<aspect>
#
# Example:
#   _{{PLUGIN_NAME}}_scan_example() {
#     echo "[{{PLUGIN_NAME}}] Running example scan..."
#     # Your scan logic here
#   }

# Uncomment and customize:
# _{{PLUGIN_NAME}}_scan_example() {
#   local root="${DIDIO_PROJECT_ROOT:-$PWD}"
#   echo "[{{PLUGIN_NAME}}] Scanning from $root"
# }
