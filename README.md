# ExtSettings (macOS port)

A macOS port of the Windows **ExtSettings** plugin for Notepad++ (v1.3.1, by
Andreas Heim, GPL v3), reimplemented in Objective-C++/C++ for **Nextpad++**.

It configures a set of Scintilla editor settings that Notepad++'s own
Preferences dialog does not expose, applying each one live via `SCI_SET*`
messages to **both** editor views and re-applying on every tab switch so the
overrides persist.

A toolbar button (and the **Plugins ▸ ExtSettings ▸ Extended Settings** menu
item) opens the configuration dialog.

## Settings exposed

**Editor**
- Backspace unindents (`SCI_SETBACKSPACEUNINDENTS`)
- Indentation guide style — Invisible / Real / Python / Standard (`SCI_SETINDENTATIONGUIDES`)
- White space style — Invisible / Always / After indentation / Only indentation (`SCI_SETVIEWWS`)
- White space size, −50…50 (`SCI_SETWHITESPACESIZE`)
- Upper line spacing / extra ascent (`SCI_SETEXTRAASCENT`)
- Lower line spacing / extra descent (`SCI_SETEXTRADESCENT`)

**Line Wrapping**
- Wrap mode — None / Word / Char / Whitespace (`SCI_SETWRAPMODE`)
- Marker type — end / start of subline, line-number margin (`SCI_SETWRAPVISUALFLAGS`)
- Marker location — subline end / start near text (`SCI_SETWRAPVISUALFLAGSLOCATION`)

**Smart Highlighting** (indicator 29)
- Highlighting style (`SCI_INDICSETSTYLE`)
- Filling alpha, 0…255 (`SCI_INDICSETALPHA`)
- Outline alpha, 0…255 (`SCI_INDICSETOUTLINEALPHA`)

**Selection**
- Select full line (`SCI_SETSELEOLFILLED`)
- Selected-text colour (`SCI_SETSELFORE`)
- Selection alpha, 0…256 (256 = off) (`SCI_SETSELALPHA`)

**Caret**
- Caret beyond line endings (`SCI_SETVIRTUALSPACEOPTIONS` / `SCVS_USERACCESSIBLE`)
- Wrap caret at line start (`SCI_SETVIRTUALSPACEOPTIONS` / `SCVS_NOWRAPLINESTART`; Npp 7.7+)
- Sticky caret mode — Off / Always on / On after white space (`SCI_SETCARETSTICKY`)

**Copy & Paste**
- Multi paste (`SCI_SETMULTIPASTE`)
- Convert EOL on paste (`SCI_SETPASTECONVERTENDINGS`)

**Printing**
- Magnification (`SCI_SETPRINTMAGNIFICATION`)

**Code Folding**
- Folding lines (`SCI_SETFOLDFLAGS`)
- Folding text + style — Hidden / Standard / Boxed (`SCI_SETDEFAULTFOLDDISPLAYTEXT`,
  `SCI_FOLDDISPLAYTEXTSETSTYLE`; Npp 7.8+)

All 25 settings persist to `ExtSettings.ini` in the plugin config directory
(`NPPM_GETPLUGINSCONFIGDIR`), using the same `[Header]`/`[Settings]` sections and
key names as the Windows build, so a shared config stays interoperable.

## Difference from the Windows build

After pushing a Scintilla setting, the Windows plugin also replays
`IDM_VIEW_*` menu commands so Notepad++'s own **View** menu checkmarks stay in
sync with the override. On macOS the host honours only a small built-in IDM
whitelist for `NPPM_MENUCOMMAND`, so those arbitrary commands cannot be
replayed. The port instead sets the real Scintilla value directly on both views
(the actual editor effect is identical); only the tick next to e.g.
*View ▸ Show Symbol* may not visually reflect a plugin-driven override. No host
change is made.

## Build

```sh
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j
```

Produces a universal (`arm64;x86_64`) `ExtSettings.dylib`. `cmake --install build`
stages it (plus the toolbar PNGs and `doc/ExtSettings.txt`) into
`~/Library/Application Support/Nextpad++/plugins/ExtSettings/`.

## License

GPL v3 — see [LICENSE](LICENSE). Original plugin © Andreas Heim.
