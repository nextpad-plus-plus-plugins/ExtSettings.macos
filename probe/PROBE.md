# ExtProbe — in-app test package for ExtSettings.macos

## Run (orchestrator only)

1. Install the plugin: `cmake --install build-rel` (dylib + toolbar png pair
   + doc/ExtSettings.txt).
2. Seed `plugins/Config/ExtSettings.ini`:
   ```ini
   [Settings]
   WhiteSpaceSize=4
   UpperLineSpacing=3
   LowerLineSpacing=2
   LineWrappingMode=1
   BackspaceUnindents=true
   ```
3. Install `probe/ExtProbe.dylib` to `plugins/ExtProbe/ExtProbe.dylib`.
4. Launch with a keeper tab; wait for
   `/tmp/claude-502/g08f-probe/ext-probe-done` (~8 s), read `ext-probe.log`.

Verifies the ini overrides are applied to the startup tab's editor at
NPPN_READY AND re-applied to a fresh FILE_NEW tab's view on
NPPN_BUFFERACTIVATED (per-tab editor views on this host).

## Expected PASS list (10) — validated 2026-12-28, ALL PASS

- startup tab: whitespace size 4 / extra ascent 3 / extra descent 2 /
  wrap mode WORD / backspace unindents on   (5 checks)
- fresh FILE_NEW tab: the same five re-applied on activation   (5 checks)

RESULT: ALL PASS

## Cleanup

⚠ ExtSettings SAVES its ini at NPPN_SHUTDOWN — after the slot's quit, remove
`plugins/Config/ExtSettings.ini` (it now holds the probe values), remove
`plugins/ExtProbe/`, `/tmp/claude-502/g08f-probe/ext-*`, and relaunch so the
editor views return to host defaults.

## Manual checks for the visual pass

The Extended Settings dialog itself (tabs, live apply, Save/Cancel), toolbar
icon light/dark, smart-highlight indicator style/alpha options (indicator 29
— deliberately the host's own smart-highlight indicator), About with
homepage button.
