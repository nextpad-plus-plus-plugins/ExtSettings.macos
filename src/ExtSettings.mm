// ExtSettings — macOS port
// Original Windows plugin: "ExtSettings" v1.3.1 by Andreas Heim (2019-2023), GPL v3.
// https://github.com/Ekopalypse/... (Delphi/Object-Pascal source).
//
// Configures extra Scintilla editor settings that Notepad++'s own Preferences
// do not expose (whitespace indicator style/size, indentation-guide style,
// extra upper/lower line spacing, line-wrapping mode + markers, smart-
// highlighting style/alpha, full-line selection, selection text colour + alpha,
// caret-beyond-line-endings / wrap-at-line-start / sticky-caret, multi-paste,
// EOL-convert-on-paste, print magnification, code-folding line + display text +
// style). Everything is applied live via SCI_SET* messages.
//
// The settings model, value ranges/defaults, the per-setting Scintilla messages
// and the "apply to BOTH views + re-apply on buffer activate" behaviour are
// ported verbatim from the Delphi source (DataModule.pas, Main.pas,
// dialog_TfrmExtSettings.pas). Only the platform layer changes:
//   ::SendMessage(scintilla, SCI_*, …)  → nppData._sendMessage(sci, …) on BOTH
//                                          _scintillaMainHandle and _scintillaSecondHandle
//   ::SendMessage(npp, NPPM_*, …)        → nppData._sendMessage(nppHandle, …)
//   TIniFile (ExtSettings.ini)           → a hand-rolled INI reader/writer over
//                                          the SAME file name / [Header]+[Settings]
//                                          sections / key names in
//                                          NPPM_GETPLUGINSCONFIGDIR (config stays
//                                          interoperable with the Windows build).
//   Win32 VCL TfrmExtSettings DIALOG     → a programmatic AppKit modal NSWindow
//                                          with the same control groups.
//   Win32 VCL TfrmAbout                  → an NSAlert "About" box.
//
// ── HOST LIMITATION (documented, not patched) ────────────────────────────────
// The Windows build, after pushing a Scintilla setting, also calls
// PerformMenuCommand(IDM_VIEW_TAB_SPACE / IDM_VIEW_ALL_CHARACTERS / IDM_VIEW_WRAP
// / IDM_VIEW_WRAP_SYMBOL / IDM_VIEW_INDENT_GUIDE / IDM_VIEW_EOL) so the host's
// own View-menu checkmarks stay in sync with the override. On macOS the host
// honours only a tiny built-in IDM whitelist for NPPM_MENUCOMMAND (porting
// playbook: "NPPM_MENUCOMMAND honors only a small built-in IDM whitelist"), so
// those arbitrary IDM_VIEW_* commands cannot be replayed. We therefore set the
// real effect directly with SCI_SET* on both views (which is what actually
// changes the editor) and skip the cosmetic View-menu checkmark toggle. The
// editor behaves identically; only the tick next to e.g. "View ▸ Show Symbol"
// may not visually reflect a plugin-driven override. No host change is made.

#include "NppPluginInterfaceMac.h"
#include "Scintilla.h"
#import <Cocoa/Cocoa.h>

#include <cstring>
#include <string>
#include <vector>
#include <algorithm>

// ─────────────────────────────────────────────────────────────────────────────
// Plugin-wide state
// ─────────────────────────────────────────────────────────────────────────────
static const char *PLUGIN_NAME = "ExtSettings";
static const int   nbFunc      = 2;

enum { MENU_EXTSETTINGS = 0, MENU_ABOUT = 1 };

NppData  nppData;            // global so helpers resolve the views
FuncItem funcItem[nbFunc];

static bool gReady = false;  // NPPN_READY seen (host menu/views exist)

// ── Smart-highlighting indicator number Notepad++ uses (SCE_UNIVERSAL_FOUND_STYLE_SMART = 29) ──
static const int SMART_HIGHLIGHT_INDIC = 29;

// ── value ranges / defaults (verbatim from DataModule.pas) ───────────────────
static const bool DEF_BACKSPACE_UNINDENTS = false;

static const int  MIN_INDENTATIONGUIDE_STYLE = SC_IV_NONE;     // 0
static const int  MAX_INDENTATIONGUIDE_STYLE = SC_IV_LOOKBOTH; // 3
static const int  DEF_INDENTATIONGUIDE_STYLE = SC_IV_LOOKBOTH; // 3

static const int  MIN_WHITESPACE_STYLE = SCWS_INVISIBLE;          // 0
static const int  DEF_WHITESPACE_STYLE = SCWS_INVISIBLE;          // 0
// MAX_WHITESPACE_STYLE depends on Npp version: <7.7 → SCWS_VISIBLEAFTERINDENT(2),
// otherwise SCWS_VISIBLEONLYININDENT(3). Resolved at runtime (gMaxWhiteSpaceStyle).

static const int  MIN_WHITESPACE_SIZE = -50;
static const int  MAX_WHITESPACE_SIZE =  50;
static const int  DEF_WHITESPACE_SIZE =   2;

static const int  MIN_UPPER_LINESPACING = -10;
static const int  DEF_UPPER_LINESPACING =   0;
static const int  MIN_LOWER_LINESPACING = -10;
static const int  DEF_LOWER_LINESPACING =   0;

static const int  MIN_LINE_WRAP_MODE = SC_WRAP_NONE;        // 0
static const int  MAX_LINE_WRAP_MODE = SC_WRAP_WHITESPACE;  // 3
static const int  DEF_LINE_WRAP_MODE = SC_WRAP_NONE;        // 0

static const unsigned MAX_LINE_WRAP_MARKERTYPE =
    (SC_WRAPVISUALFLAG_NONE | SC_WRAPVISUALFLAG_END |
     SC_WRAPVISUALFLAG_START | SC_WRAPVISUALFLAG_MARGIN);   // 0x7
static const unsigned DEF_LINE_WRAP_MARKERTYPE = SC_WRAPVISUALFLAG_END; // 1

static const unsigned MAX_LINE_WRAP_LOCATION =
    (SC_WRAPVISUALFLAGLOC_DEFAULT | SC_WRAPVISUALFLAGLOC_END_BY_TEXT |
     SC_WRAPVISUALFLAGLOC_START_BY_TEXT);                   // 0x3
static const unsigned DEF_LINE_WRAP_LOCATION = SC_WRAPVISUALFLAGLOC_DEFAULT; // 0

static const int  MIN_MATCH_HIGHLIGHTING_STYLE = INDIC_PLAIN;          // 0
static const int  DEF_MATCH_HIGHLIGHTING_STYLE = INDIC_ROUNDBOX;       // 7
// MAX_MATCH_HIGHLIGHTING_STYLE depends on version: <7.7 → INDIC_TEXTFORE(17),
// otherwise INDIC_POINTCHARACTER(19). Resolved at runtime (gMaxMatchStyle).

static const int  MIN_MATCH_HIGHLIGHTING_FILLALPHA = 0;
static const int  MAX_MATCH_HIGHLIGHTING_FILLALPHA = 255;
static const int  DEF_MATCH_HIGHLIGHTING_FILLALPHA = 100;

static const int  MIN_MATCH_HIGHLIGHTING_OUTLINEALPHA = 0;
static const int  MAX_MATCH_HIGHLIGHTING_OUTLINEALPHA = 255;
static const int  DEF_MATCH_HIGHLIGHTING_OUTLINEALPHA = 50;

static const bool DEF_SELECT_FULL_LINE = false;

static const bool     DEF_USE_SELECTION_FONT_COLOR = false;
static const uint32_t DEF_SELECTION_FONT_COLOR     = 0x00FFFF00; // Win TColor/COLORREF (0x00BBGGRR)

static const int  MIN_SELECTION_ALPHA = 0;
static const int  MAX_SELECTION_ALPHA = 256;  // 256 = SC_ALPHA_NOALPHA → feature off
static const int  DEF_SELECTION_ALPHA = 256;

static const bool DEF_CURSOR_BEYOND_LINEENDINGS = false;
static const bool DEF_WRAP_CURSOR_AT_LINESTART  = true;

static const int  MIN_STICKY_CURSOR_MODE = 0;
static const int  MAX_STICKY_CURSOR_MODE = 2;
static const int  DEF_STICKY_CURSOR_MODE = 0;

static const bool DEF_MULTI_PASTE          = true;
static const bool DEF_CONVERT_EOL_ON_PASTE = true;

static const int  MIN_PRINTING_MAGNIFICATION = -10;
static const int  DEF_PRINTING_MAGNIFICATION =   0;

static const bool DEF_FOLDING_LINES = true;

static const int  MIN_FOLDING_TEXT_STYLE = 0;
static const int  MAX_FOLDING_TEXT_STYLE = 2;
static const int  DEF_FOLDING_TEXT_STYLE = 0;

// ── live settings model (mirrors TSettings) ──────────────────────────────────
struct Settings {
    bool        backspaceUnindents          = DEF_BACKSPACE_UNINDENTS;
    int         indentationGuideStyle       = DEF_INDENTATIONGUIDE_STYLE;
    int         whiteSpaceStyle             = DEF_WHITESPACE_STYLE;
    int         whiteSpaceSize              = DEF_WHITESPACE_SIZE;
    int         upperLineSpacing            = DEF_UPPER_LINESPACING;
    int         lowerLineSpacing            = DEF_LOWER_LINESPACING;

    int         lineWrappingMode            = DEF_LINE_WRAP_MODE;
    unsigned    lineWrappingMarkerType      = DEF_LINE_WRAP_MARKERTYPE;
    unsigned    lineWrappingMarkerLocation  = DEF_LINE_WRAP_LOCATION;

    int         matchHighlightingStyle      = DEF_MATCH_HIGHLIGHTING_STYLE;
    int         matchHighlightingFillAlpha  = DEF_MATCH_HIGHLIGHTING_FILLALPHA;
    int         matchHighlightingOutAlpha   = DEF_MATCH_HIGHLIGHTING_OUTLINEALPHA;

    bool        selectFullLine              = DEF_SELECT_FULL_LINE;
    bool        useSelectionFontColor       = DEF_USE_SELECTION_FONT_COLOR;
    uint32_t    selectionFontColor          = DEF_SELECTION_FONT_COLOR; // COLORREF 0x00BBGGRR
    int         selectionAlpha              = DEF_SELECTION_ALPHA;

    bool        cursorBeyondLineEndings     = DEF_CURSOR_BEYOND_LINEENDINGS;
    bool        wrapCursorAtLineStart       = DEF_WRAP_CURSOR_AT_LINESTART;
    int         stickyCursorMode            = DEF_STICKY_CURSOR_MODE;

    bool        multiPaste                  = DEF_MULTI_PASTE;
    bool        convertEolOnPaste           = DEF_CONVERT_EOL_ON_PASTE;

    int         printingMagnification       = DEF_PRINTING_MAGNIFICATION;

    bool        foldingLines                = DEF_FOLDING_LINES;
    std::string foldingText                 = "";
    int         foldingTextStyle            = DEF_FOLDING_TEXT_STYLE;
};

static Settings gS;

// Version-dependent maxima (set in resolveVersionLimits()).
static int  gMaxWhiteSpaceStyle = SCWS_VISIBLEONLYININDENT; // 3
static int  gMaxMatchStyle      = INDIC_POINTCHARACTER;     // 19
static int  gNppMajor = 8, gNppMinor = 0, gNppRelease = 0;

// ─────────────────────────────────────────────────────────────────────────────
// small helpers
// ─────────────────────────────────────────────────────────────────────────────
static inline int clampi(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }

static intptr_t sci(NppHandle h, uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return nppData._sendMessage(h, msg, w, l);
}

// True NPP version comparison. NPPM_GETNPPVERSION returns HIWORD=major,
// LOWORD=minor-digits; the Windows NppPlugin.GetNppVersion normalizes the LOWORD
// the same way (LoWord<10 → ×100, LoWord<100 → ×10) so thresholds like 7.700 /
// 7.800 compare correctly. We replicate that normalization verbatim so the
// version gates behave identically to the original on any host version.
static void resolveVersionLimits() {
    intptr_t v = sci(nppData._nppHandle, NPPM_GETNPPVERSION, 0, 0);
    gNppMajor = (int)((v >> 16) & 0xFFFF);
    int low   = (int)(v & 0xFFFF);
    if      (low < 10)  low *= 100;   // e.g. 7.8 → LOWORD 8 → 800
    else if (low < 100) low *= 10;    // e.g. 8.6.6 → LOWORD 66 → 660
    gNppMinor   = low;                // normalized "minor*100(+release)" form
    gNppRelease = 0;

    // Pre-7.7: older Scintilla → fewer whitespace styles + fewer indicator styles.
    bool min77 = (gNppMajor > 7) || (gNppMajor == 7 && gNppMinor >= 700);
    if (!min77) {
        gMaxWhiteSpaceStyle = SCWS_VISIBLEAFTERINDENT; // 2
        gMaxMatchStyle      = INDIC_TEXTFORE;          // 17
    } else {
        gMaxWhiteSpaceStyle = SCWS_VISIBLEONLYININDENT; // 3
        gMaxMatchStyle      = INDIC_POINTCHARACTER;     // 19
    }
}
static bool nppMin(int major, int low) {
    if (gNppMajor != major) return gNppMajor > major;
    return gNppMinor >= low;
}

// ─────────────────────────────────────────────────────────────────────────────
// INI persistence — same file/sections/keys as the Windows build (ExtSettings.ini)
// ─────────────────────────────────────────────────────────────────────────────
static NSString *configPath() {
    @autoreleasepool {
        char buf[2048] = {0};
        sci(nppData._nppHandle, NPPM_GETPLUGINSCONFIGDIR, (uintptr_t)sizeof(buf), (intptr_t)buf);
        NSString *cfgRoot = (buf[0] != '\0')
            ? [NSString stringWithUTF8String:buf]
            : [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,
                  NSUserDomainMask, YES).firstObject
                  stringByAppendingPathComponent:@"Nextpad++/plugins/Config"] copy];
        [[NSFileManager defaultManager] createDirectoryAtPath:cfgRoot
                                  withIntermediateDirectories:YES
                                                   attributes:nil error:nil];
        return [cfgRoot stringByAppendingPathComponent:@"ExtSettings.ini"];
    }
}

static std::string trimStr(const std::string &s) {
    size_t a = s.find_first_not_of(" \t\r\n");
    if (a == std::string::npos) return "";
    size_t b = s.find_last_not_of(" \t\r\n");
    return s.substr(a, b - a + 1);
}

// Parse the whole INI once into (section,key)->value pairs in memory.
struct IniData {
    std::vector<std::pair<std::string, std::string>> kv; // "Section/Key" -> value
    bool has(const std::string &skey) const {
        for (auto &p : kv) if (p.first == skey) return true;
        return false;
    }
    std::string get(const std::string &skey, const std::string &def = "") const {
        for (auto &p : kv) if (p.first == skey) return p.second;
        return def;
    }
};

static IniData iniRead() {
    IniData d;
    @autoreleasepool {
        NSString *content = [NSString stringWithContentsOfFile:configPath()
                                                      encoding:NSUTF8StringEncoding error:nil];
        if (!content) return d;
        std::string cur;
        for (NSString *raw in [content componentsSeparatedByCharactersInSet:
                                   [NSCharacterSet newlineCharacterSet]]) {
            std::string line = trimStr(raw.UTF8String);
            if (line.empty() || line[0] == ';' || line[0] == '#') continue;
            if (line.front() == '[' && line.back() == ']') { cur = line.substr(1, line.size() - 2); continue; }
            size_t eq = line.find('=');
            if (eq == std::string::npos) continue;
            std::string key = trimStr(line.substr(0, eq));
            std::string val = trimStr(line.substr(eq + 1));
            d.kv.push_back({cur + "/" + key, val});
        }
    }
    return d;
}

// Parse a Delphi-style integer that may be hex ("$001234AB") or decimal.
static long parseIntDef(const std::string &s, long def) {
    std::string t = trimStr(s);
    if (t.empty()) return def;
    try {
        if (t[0] == '$')          return std::stol(t.substr(1), nullptr, 16);
        if (t.size() > 2 && t[0] == '0' && (t[1] == 'x' || t[1] == 'X'))
                                  return std::stol(t.substr(2), nullptr, 16);
        return std::stol(t, nullptr, 10);
    } catch (...) { return def; }
}
static bool parseBoolDef(const std::string &s, bool def) {
    std::string t = trimStr(s);
    if (t.empty()) return def;
    if (t == "1" || t == "true"  || t == "True"  || t == "TRUE")  return true;
    if (t == "0" || t == "false" || t == "False" || t == "FALSE") return false;
    return def;
}

// Load settings from disk into gS (mirrors TSettings.LoadSettings; missing keys
// keep the in-memory current/default value).
static void loadSettings() {
    resolveVersionLimits();
    IniData d = iniRead();

    // Header version gate (Windows: if version mismatches, abort the load).
    // We use "1.0" like the Windows VALUE_VERSION; if header present and != 1.0
    // we still keep defaults (do not import).
    if (d.has("Header/Version")) {
        std::string ver = d.get("Header/Version");
        if (trimStr(ver) != "1.0") return;
    }

    const std::string SEC = "Settings/";
    auto gi = [&](const char *k, int def, int lo, int hi) -> int {
        if (!d.has(SEC + k)) return def;
        return clampi((int)parseIntDef(d.get(SEC + k), def), lo, hi);
    };
    auto gu = [&](const char *k, unsigned def, unsigned mask) -> unsigned {
        if (!d.has(SEC + k)) return def;
        return (unsigned)parseIntDef(d.get(SEC + k), (long)def) & mask;
    };
    auto gb = [&](const char *k, bool def) -> bool {
        if (!d.has(SEC + k)) return def;
        return parseBoolDef(d.get(SEC + k), def);
    };

    gS.backspaceUnindents         = gb("BackspaceUnindents", DEF_BACKSPACE_UNINDENTS);
    gS.indentationGuideStyle      = gi("IndentationGuideStyle", DEF_INDENTATIONGUIDE_STYLE, MIN_INDENTATIONGUIDE_STYLE, MAX_INDENTATIONGUIDE_STYLE);
    gS.whiteSpaceStyle            = gi("WhiteSpaceStyle", DEF_WHITESPACE_STYLE, MIN_WHITESPACE_STYLE, gMaxWhiteSpaceStyle);
    gS.whiteSpaceSize             = gi("WhiteSpaceSize", DEF_WHITESPACE_SIZE, MIN_WHITESPACE_SIZE, MAX_WHITESPACE_SIZE);
    gS.upperLineSpacing           = gi("UpperLineSpacing", DEF_UPPER_LINESPACING, MIN_UPPER_LINESPACING, INT32_MAX);
    gS.lowerLineSpacing           = gi("LowerLineSpacing", DEF_LOWER_LINESPACING, MIN_LOWER_LINESPACING, INT32_MAX);

    gS.lineWrappingMode           = gi("LineWrappingMode", DEF_LINE_WRAP_MODE, MIN_LINE_WRAP_MODE, MAX_LINE_WRAP_MODE);
    gS.lineWrappingMarkerType     = gu("LineWrappingMarkerType", DEF_LINE_WRAP_MARKERTYPE, MAX_LINE_WRAP_MARKERTYPE);
    gS.lineWrappingMarkerLocation = gu("LineWrappingMarkerLocation", DEF_LINE_WRAP_LOCATION, MAX_LINE_WRAP_LOCATION);

    gS.matchHighlightingStyle     = gi("MatchHighlightingStyle", DEF_MATCH_HIGHLIGHTING_STYLE, MIN_MATCH_HIGHLIGHTING_STYLE, gMaxMatchStyle);
    gS.matchHighlightingFillAlpha = gi("MatchHighlightingFillAlpha", DEF_MATCH_HIGHLIGHTING_FILLALPHA, MIN_MATCH_HIGHLIGHTING_FILLALPHA, MAX_MATCH_HIGHLIGHTING_FILLALPHA);
    gS.matchHighlightingOutAlpha  = gi("MatchHighlightingOutlineAlpha", DEF_MATCH_HIGHLIGHTING_OUTLINEALPHA, MIN_MATCH_HIGHLIGHTING_OUTLINEALPHA, MAX_MATCH_HIGHLIGHTING_OUTLINEALPHA);

    gS.selectFullLine             = gb("SelectFullLine", DEF_SELECT_FULL_LINE);
    gS.useSelectionFontColor      = gb("UseSelectionFontColor", DEF_USE_SELECTION_FONT_COLOR);
    gS.selectionFontColor         = (uint32_t)parseIntDef(d.get(SEC + "SelectionFontColor", ""), (long)DEF_SELECTION_FONT_COLOR);
    if (!d.has(SEC + "SelectionFontColor")) gS.selectionFontColor = DEF_SELECTION_FONT_COLOR;
    gS.selectionAlpha             = gi("SelectionAlpha", DEF_SELECTION_ALPHA, MIN_SELECTION_ALPHA, MAX_SELECTION_ALPHA);

    gS.cursorBeyondLineEndings    = gb("CursorBeyondLineEndings", DEF_CURSOR_BEYOND_LINEENDINGS);
    gS.wrapCursorAtLineStart      = gb("WrapCursorAtLineStart", DEF_WRAP_CURSOR_AT_LINESTART);
    gS.stickyCursorMode           = gi("StickyCursorMode", DEF_STICKY_CURSOR_MODE, MIN_STICKY_CURSOR_MODE, MAX_STICKY_CURSOR_MODE);

    gS.multiPaste                 = gb("MultiPaste", DEF_MULTI_PASTE);
    gS.convertEolOnPaste          = gb("ConvertEolOnPaste", DEF_CONVERT_EOL_ON_PASTE);

    gS.printingMagnification      = gi("PrintingMagnification", DEF_PRINTING_MAGNIFICATION, MIN_PRINTING_MAGNIFICATION, INT32_MAX);

    gS.foldingLines               = gb("FoldingLines", DEF_FOLDING_LINES);
    gS.foldingText                = d.has(SEC + "FoldingText") ? d.get(SEC + "FoldingText") : std::string("");
    gS.foldingTextStyle           = gi("FoldingTextStyle", DEF_FOLDING_TEXT_STYLE, MIN_FOLDING_TEXT_STYLE, MAX_FOLDING_TEXT_STYLE);
}

// Save gS to disk (mirrors TSettings.SaveSettings — clears the file, writes
// [Header] then [Settings] with the same keys; flags written as Delphi-style
// "$%.8x" hex so a shared config round-trips with Windows).
static void saveSettings() {
    @autoreleasepool {
        char hexT[16]; snprintf(hexT, sizeof(hexT), "$%.8X", gS.lineWrappingMarkerType);
        char hexL[16]; snprintf(hexL, sizeof(hexL), "$%.8X", gS.lineWrappingMarkerLocation);
        char hexC[16]; snprintf(hexC, sizeof(hexC), "$%.8X", (gS.selectionFontColor & 0x00FFFFFF));

        std::string s;
        s += "[Header]\n";
        s += "Version=1.0\n\n";
        s += "[Settings]\n";
        auto B = [](bool v) { return v ? "1" : "0"; };
        s += std::string("BackspaceUnindents=")            + B(gS.backspaceUnindents) + "\n";
        s += "IndentationGuideStyle="                      + std::to_string(gS.indentationGuideStyle) + "\n";
        s += "WhiteSpaceStyle="                            + std::to_string(gS.whiteSpaceStyle) + "\n";
        s += "WhiteSpaceSize="                             + std::to_string(gS.whiteSpaceSize) + "\n";
        s += "UpperLineSpacing="                           + std::to_string(gS.upperLineSpacing) + "\n";
        s += "LowerLineSpacing="                           + std::to_string(gS.lowerLineSpacing) + "\n";
        s += std::string("LineWrappingMode=")              + std::to_string(gS.lineWrappingMode) + "\n";
        s += std::string("LineWrappingMarkerType=")        + hexT + "\n";
        s += std::string("LineWrappingMarkerLocation=")    + hexL + "\n";
        s += "MatchHighlightingStyle="                     + std::to_string(gS.matchHighlightingStyle) + "\n";
        s += "MatchHighlightingFillAlpha="                 + std::to_string(gS.matchHighlightingFillAlpha) + "\n";
        s += "MatchHighlightingOutlineAlpha="              + std::to_string(gS.matchHighlightingOutAlpha) + "\n";
        s += std::string("SelectFullLine=")                + B(gS.selectFullLine) + "\n";
        s += std::string("UseSelectionFontColor=")         + B(gS.useSelectionFontColor) + "\n";
        s += std::string("SelectionFontColor=")            + hexC + "\n";
        s += "SelectionAlpha="                             + std::to_string(gS.selectionAlpha) + "\n";
        s += std::string("CursorBeyondLineEndings=")       + B(gS.cursorBeyondLineEndings) + "\n";
        s += std::string("WrapCursorAtLineStart=")         + B(gS.wrapCursorAtLineStart) + "\n";
        s += "StickyCursorMode="                           + std::to_string(gS.stickyCursorMode) + "\n";
        s += std::string("MultiPaste=")                    + B(gS.multiPaste) + "\n";
        s += std::string("ConvertEolOnPaste=")             + B(gS.convertEolOnPaste) + "\n";
        s += "PrintingMagnification="                      + std::to_string(gS.printingMagnification) + "\n";
        s += std::string("FoldingLines=")                  + B(gS.foldingLines) + "\n";
        s += std::string("FoldingText=")                   + gS.foldingText + "\n";
        s += "FoldingTextStyle="                           + std::to_string(gS.foldingTextStyle) + "\n";

        NSString *str = [NSString stringWithUTF8String:s.c_str()];
        [str writeToFile:configPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// Applying settings to a Scintilla view (ports Main.pas Apply* methods)
// ─────────────────────────────────────────────────────────────────────────────

// Per-buffer plain settings (ApplyPerBufferSettings).
static void applyPerBufferSettings(NppHandle h) {
    sci(h, SCI_SETBACKSPACEUNINDENTS, (uintptr_t)(gS.backspaceUnindents ? 1 : 0));
}

// Per-buffer "special" settings (ApplyPerBufferSpecialSettings) — indentation guides.
// Windows additionally toggled the host View▸Indent-Guide menu via PerformMenuCommand
// when flipping between NONE and a visible style; on macOS that IDM cannot be
// replayed (see file-header note), so we set the real SCI value directly.
static void applyPerBufferSpecialSettings(NppHandle h) {
    if (gS.indentationGuideStyle >= SC_IV_REAL && gS.indentationGuideStyle <= SC_IV_LOOKBOTH)
        sci(h, SCI_SETINDENTATIONGUIDES, (uintptr_t)gS.indentationGuideStyle);
    else
        sci(h, SCI_SETINDENTATIONGUIDES, (uintptr_t)SC_IV_NONE);
}

// "Tricky" settings (ApplySpecialSettings) — virtual-space flags (caret beyond
// line endings + wrap caret at line start), preserving the other VS bits.
static void applySpecialSettings(NppHandle h) {
    uintptr_t vso = SCVS_NONE;
    if (gS.cursorBeyondLineEndings)  vso |= SCVS_USERACCESSIBLE;
    if (!gS.wrapCursorAtLineStart)   vso |= SCVS_NOWRAPLINESTART;

    uintptr_t mask = (SCVS_USERACCESSIBLE | SCVS_NOWRAPLINESTART);
    uintptr_t cur  = (uintptr_t)sci(h, SCI_GETVIRTUALSPACEOPTIONS);
    vso |= (cur & ~mask);
    sci(h, SCI_SETVIRTUALSPACEOPTIONS, vso);
}

// Settings that some host actions reset and must be re-pushed (ApplyVolatileSettings).
static void applyVolatileSettings(NppHandle h) {
    sci(h, SCI_SETWHITESPACESIZE, (uintptr_t)gS.whiteSpaceSize);
}

// Apply the full set of overrides to one view (the body of ApplySettings' loop).
static void applyAllToView(NppHandle h) {
    if (!h) return;

    applyPerBufferSettings(h);
    applyPerBufferSpecialSettings(h);
    applySpecialSettings(h);
    applyVolatileSettings(h);

    // White space style. (Windows synced the View menu when toggling on/off; we
    // set the real SCI value directly — see file-header host-limitation note.)
    if (gS.whiteSpaceStyle >= SCWS_VISIBLEALWAYS && gS.whiteSpaceStyle <= gMaxWhiteSpaceStyle)
        sci(h, SCI_SETVIEWWS, (uintptr_t)gS.whiteSpaceStyle);
    else
        sci(h, SCI_SETVIEWWS, (uintptr_t)SCWS_INVISIBLE);

    // Upper / lower line spacing.
    sci(h, SCI_SETEXTRAASCENT,  (uintptr_t)gS.upperLineSpacing);
    sci(h, SCI_SETEXTRADESCENT, (uintptr_t)gS.lowerLineSpacing);

    // Line wrapping mode.
    if (gS.lineWrappingMode >= SC_WRAP_WORD && gS.lineWrappingMode <= SC_WRAP_WHITESPACE)
        sci(h, SCI_SETWRAPMODE, (uintptr_t)gS.lineWrappingMode);
    else
        sci(h, SCI_SETWRAPMODE, (uintptr_t)SC_WRAP_NONE);

    // Line wrapping marker type / location.
    sci(h, SCI_SETWRAPVISUALFLAGS,         (uintptr_t)gS.lineWrappingMarkerType);
    sci(h, SCI_SETWRAPVISUALFLAGSLOCATION, (uintptr_t)gS.lineWrappingMarkerLocation);

    // Smart-highlighting style / fill alpha / outline alpha (indicator 29).
    sci(h, SCI_INDICSETSTYLE,        (uintptr_t)SMART_HIGHLIGHT_INDIC, (intptr_t)gS.matchHighlightingStyle);
    sci(h, SCI_INDICSETALPHA,        (uintptr_t)SMART_HIGHLIGHT_INDIC, (intptr_t)gS.matchHighlightingFillAlpha);
    sci(h, SCI_INDICSETOUTLINEALPHA, (uintptr_t)SMART_HIGHLIGHT_INDIC, (intptr_t)gS.matchHighlightingOutAlpha);

    // Select full line.
    sci(h, SCI_SETSELEOLFILLED, (uintptr_t)(gS.selectFullLine ? 1 : 0));

    // Selection text colour.
    if (gS.useSelectionFontColor)
        sci(h, SCI_SETSELFORE, 1, (intptr_t)(gS.selectionFontColor & 0x00FFFFFF));
    else
        sci(h, SCI_SETSELFORE, 0, 0);

    // Selection alpha.
    sci(h, SCI_SETSELALPHA, (uintptr_t)gS.selectionAlpha);

    // Sticky caret mode.
    sci(h, SCI_SETCARETSTICKY, (uintptr_t)gS.stickyCursorMode);

    // Multi paste.
    sci(h, SCI_SETMULTIPASTE, (uintptr_t)(gS.multiPaste ? SC_MULTIPASTE_EACH : SC_MULTIPASTE_ONCE));

    // Convert EOL on paste.
    sci(h, SCI_SETPASTECONVERTENDINGS, (uintptr_t)(gS.convertEolOnPaste ? 1 : 0));

    // Printing magnification.
    sci(h, SCI_SETPRINTMAGNIFICATION, (uintptr_t)gS.printingMagnification);

    // Folding: under-line, display text, display-text style (Npp 7.8+ for text/style).
    sci(h, SCI_SETFOLDFLAGS, (uintptr_t)(gS.foldingLines ? SC_FOLDFLAG_LINEAFTER_CONTRACTED : 0));
    if (nppMin(7, 800)) {
        sci(h, SCI_SETDEFAULTFOLDDISPLAYTEXT, 0, (intptr_t)gS.foldingText.c_str());
        sci(h, SCI_FOLDDISPLAYTEXTSETSTYLE,   (uintptr_t)gS.foldingTextStyle);
    }
}

// Apply to BOTH views (ApplySettings).
static void applySettingsAllViews() {
    applyAllToView(nppData._scintillaMainHandle);
    applyAllToView(nppData._scintillaSecondHandle);
}

// Re-apply the per-buffer / special / volatile slice to both views on a tab
// switch (CheckBufferChanges path). Cheap and idempotent, so we just do all.
static void reapplyOnBufferActivated() {
    applyAllToView(nppData._scintillaMainHandle);
    applyAllToView(nppData._scintillaSecondHandle);
}

// Resolve the current Scintilla view handle (NPPM_GETCURRENTSCINTILLA).
static NppHandle currentScintilla() {
    int which = -1;
    sci(nppData._nppHandle, NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&which);
    return (which == 0) ? nppData._scintillaMainHandle
         : (which == 1) ? nppData._scintillaSecondHandle
         : nppData._scintillaMainHandle;
}

// Snapshot the GET-able live Scintilla state of the current view into gS before
// opening the dialog (ports Main.pas UpdateSettings/GetSettingCurValue). The
// settings the original deliberately skips (whitespace size, selection colour
// flags, folding-lines — no reliable GET) keep their persisted values.
static void snapshotFromCurrentView() {
    NppHandle h = currentScintilla();
    if (!h) return;

    gS.backspaceUnindents = sci(h, SCI_GETBACKSPACEUNINDENTS) != 0;

    int ig = (int)sci(h, SCI_GETINDENTATIONGUIDES);
    gS.indentationGuideStyle = (ig >= MIN_INDENTATIONGUIDE_STYLE && ig <= MAX_INDENTATIONGUIDE_STYLE)
                             ? ig : DEF_INDENTATIONGUIDE_STYLE;

    int ws = (int)sci(h, SCI_GETVIEWWS);
    gS.whiteSpaceStyle = (ws >= MIN_WHITESPACE_STYLE && ws <= gMaxWhiteSpaceStyle) ? ws : DEF_WHITESPACE_STYLE;

    int ua = (int)sci(h, SCI_GETEXTRAASCENT);
    if (ua >= MIN_UPPER_LINESPACING) gS.upperLineSpacing = ua; else gS.upperLineSpacing = DEF_UPPER_LINESPACING;
    int la = (int)sci(h, SCI_GETEXTRADESCENT);
    if (la >= MIN_LOWER_LINESPACING) gS.lowerLineSpacing = la; else gS.lowerLineSpacing = DEF_LOWER_LINESPACING;

    int wm = (int)sci(h, SCI_GETWRAPMODE);
    gS.lineWrappingMode = (wm >= MIN_LINE_WRAP_MODE && wm <= MAX_LINE_WRAP_MODE) ? wm : DEF_LINE_WRAP_MODE;

    unsigned wt = (unsigned)sci(h, SCI_GETWRAPVISUALFLAGS) & MAX_LINE_WRAP_MARKERTYPE;
    gS.lineWrappingMarkerType = wt;
    unsigned wl = (unsigned)sci(h, SCI_GETWRAPVISUALFLAGSLOCATION) & MAX_LINE_WRAP_LOCATION;
    gS.lineWrappingMarkerLocation = wl;

    int ms = (int)sci(h, SCI_INDICGETSTYLE, (uintptr_t)SMART_HIGHLIGHT_INDIC);
    gS.matchHighlightingStyle = (ms >= MIN_MATCH_HIGHLIGHTING_STYLE && ms <= gMaxMatchStyle) ? ms : DEF_MATCH_HIGHLIGHTING_STYLE;
    int mf = (int)sci(h, SCI_INDICGETALPHA, (uintptr_t)SMART_HIGHLIGHT_INDIC);
    gS.matchHighlightingFillAlpha = (mf >= MIN_MATCH_HIGHLIGHTING_FILLALPHA && mf <= MAX_MATCH_HIGHLIGHTING_FILLALPHA) ? mf : DEF_MATCH_HIGHLIGHTING_FILLALPHA;
    int mo = (int)sci(h, SCI_INDICGETOUTLINEALPHA, (uintptr_t)SMART_HIGHLIGHT_INDIC);
    gS.matchHighlightingOutAlpha = (mo >= MIN_MATCH_HIGHLIGHTING_OUTLINEALPHA && mo <= MAX_MATCH_HIGHLIGHTING_OUTLINEALPHA) ? mo : DEF_MATCH_HIGHLIGHTING_OUTLINEALPHA;

    gS.selectFullLine = sci(h, SCI_GETSELEOLFILLED) != 0;

    int sa = (int)sci(h, SCI_GETSELALPHA);
    gS.selectionAlpha = (sa >= MIN_SELECTION_ALPHA && sa < MAX_SELECTION_ALPHA) ? sa : DEF_SELECTION_ALPHA;

    uintptr_t vso = (uintptr_t)sci(h, SCI_GETVIRTUALSPACEOPTIONS);
    gS.cursorBeyondLineEndings = (vso & SCVS_USERACCESSIBLE) != 0;
    gS.wrapCursorAtLineStart   = (vso & SCVS_NOWRAPLINESTART) == 0;

    int sc = (int)sci(h, SCI_GETCARETSTICKY);
    gS.stickyCursorMode = (sc >= MIN_STICKY_CURSOR_MODE && sc <= MAX_STICKY_CURSOR_MODE) ? sc : DEF_STICKY_CURSOR_MODE;

    gS.multiPaste        = sci(h, SCI_GETMULTIPASTE) == SC_MULTIPASTE_EACH;
    gS.convertEolOnPaste = sci(h, SCI_GETPASTECONVERTENDINGS) != 0;

    int pm = (int)sci(h, SCI_GETPRINTMAGNIFICATION);
    if (pm >= MIN_PRINTING_MAGNIFICATION) gS.printingMagnification = pm; else gS.printingMagnification = DEF_PRINTING_MAGNIFICATION;

    if (nppMin(7, 800)) {
        int fts = (int)sci(h, SCI_FOLDDISPLAYTEXTGETSTYLE);
        gS.foldingTextStyle = (fts >= MIN_FOLDING_TEXT_STYLE && fts <= MAX_FOLDING_TEXT_STYLE) ? fts : DEF_FOLDING_TEXT_STYLE;
        intptr_t flen = sci(h, SCI_GETDEFAULTFOLDDISPLAYTEXT, 0, 0);
        if (flen > 0) {
            std::vector<char> buf((size_t)flen + 1, 0);
            sci(h, SCI_GETDEFAULTFOLDDISPLAYTEXT, 0, (intptr_t)buf.data());
            gS.foldingText.assign(buf.data());
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// Settings dialog (programmatic AppKit modal; port of TfrmExtSettings)
// ─────────────────────────────────────────────────────────────────────────────
@interface ESStepperField : NSObject
@property(nonatomic, strong) NSTextField *field;
@property(nonatomic, strong) NSStepper   *stepper;
@end
@implementation ESStepperField
@end

@interface ESController : NSObject <NSWindowDelegate, NSTextFieldDelegate>
{
    NSWindow *_window;

    NSButton    *_chkBackspace;
    NSPopUpButton *_popIndentGuide;
    NSPopUpButton *_popWhiteSpaceStyle;
    ESStepperField *_wsSize;
    ESStepperField *_upper;
    ESStepperField *_lower;

    NSPopUpButton *_popWrapMode;
    NSButton    *_chkMtEnd, *_chkMtStart, *_chkMtMargin;
    NSButton    *_chkMlEnd, *_chkMlStart;

    NSPopUpButton *_popMatchStyle;
    ESStepperField *_fillAlpha;
    ESStepperField *_outAlpha;

    NSButton    *_chkSelectFull;
    NSButton    *_chkUseSelColor;
    NSColorWell *_selColorWell;
    ESStepperField *_selAlpha;

    NSButton    *_chkBeyond;
    NSButton    *_chkWrapAtStart;
    NSPopUpButton *_popSticky;

    NSButton    *_chkMultiPaste;
    NSButton    *_chkConvEol;

    NSTextField *_printMag;

    NSButton    *_chkFoldLines;
    NSTextField *_foldText;
    NSPopUpButton *_popFoldStyle;
}
@end

@implementation ESController

// Convert a Win COLORREF (0x00BBGGRR) → NSColor.
static NSColor *colorFromRef(uint32_t ref) {
    CGFloat r = ( ref        & 0xFF) / 255.0;
    CGFloat g = ((ref >> 8)  & 0xFF) / 255.0;
    CGFloat b = ((ref >> 16) & 0xFF) / 255.0;
    return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1.0];
}
// NSColor → Win COLORREF (0x00BBGGRR).
static uint32_t refFromColor(NSColor *c) {
    NSColor *rgb = [c colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!rgb) rgb = c;
    int r = (int)lround([rgb redComponent]   * 255.0);
    int g = (int)lround([rgb greenComponent] * 255.0);
    int b = (int)lround([rgb blueComponent]  * 255.0);
    r = clampi(r,0,255); g = clampi(g,0,255); b = clampi(b,0,255);
    return (uint32_t)((b << 16) | (g << 8) | r);
}

- (NSBox *)groupAt:(NSRect)f title:(NSString *)t {
    NSBox *box = [[NSBox alloc] initWithFrame:f];
    box.title = t;
    box.titlePosition = NSAtTop;
    [_window.contentView addSubview:box];
    return box;
}

- (NSButton *)checkboxOn:(NSView *)parent at:(NSRect)f title:(NSString *)t on:(BOOL)on
                  action:(SEL)sel {
    NSButton *b = [NSButton checkboxWithTitle:t target:self action:sel];
    b.frame = f;
    b.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    [parent addSubview:b];
    return b;
}

- (NSPopUpButton *)popupOn:(NSView *)parent at:(NSRect)f items:(NSArray<NSString *> *)items
                  selected:(NSInteger)idx action:(SEL)sel {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:f pullsDown:NO];
    [p addItemsWithTitles:items];
    if (idx >= 0 && idx < (NSInteger)items.count) [p selectItemAtIndex:idx];
    p.target = self; p.action = sel;
    [parent addSubview:p];
    return p;
}

// A text field + up/down stepper bound together over an integer range.
- (ESStepperField *)stepperOn:(NSView *)parent at:(NSRect)f value:(int)v
                          min:(int)mn max:(int)mx action:(SEL)sel {
    ESStepperField *sf = [[ESStepperField alloc] init];
    NSRect ff = NSMakeRect(f.origin.x, f.origin.y, f.size.width - 20, f.size.height);
    NSRect sr = NSMakeRect(NSMaxX(ff) + 1, f.origin.y - 1, 19, f.size.height + 2);

    sf.field = [[NSTextField alloc] initWithFrame:ff];
    sf.field.stringValue = [NSString stringWithFormat:@"%d", v];
    sf.field.alignment = NSTextAlignmentRight;
    sf.field.delegate = self;
    sf.field.target = self; sf.field.action = sel;
    [parent addSubview:sf.field];

    sf.stepper = [[NSStepper alloc] initWithFrame:sr];
    sf.stepper.minValue = mn; sf.stepper.maxValue = mx;
    sf.stepper.increment = 1; sf.stepper.integerValue = v;
    sf.stepper.valueWraps = NO;
    sf.stepper.target = self; sf.stepper.action = sel;
    [parent addSubview:sf.stepper];
    return sf;
}

// All controls are placed with ABSOLUTE coordinates on the window content view;
// the NSBoxes are pure visual frames drawn behind them. This sidesteps NSBox
// content-view inset math (which clips controls placed near a box's top/bottom)
// and gives precise, verifiable positions.
- (void)run {
    // 3 columns. Column widths/edges:
    const CGFloat COLW = 244;
    const CGFloat C1 = 12, C2 = 268, C3 = 524;   // column-box left edges
    const CGFloat W = C3 + COLW + 12;             // 780
    const CGFloat H = 506;

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, W, H)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
          backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"ExtSettings";
    _window.delegate = self;
    _window.releasedWhenClosed = NO;
    NSView *root = _window.contentView;

    BOOL min77 = nppMin(7, 700);
    BOOL min78 = nppMin(7, 800);

    const CGFloat IN = 14;     // box inner left padding
    const CGFloat ROW = 28;    // vertical pitch between rows
    const CGFloat GAP = 12;    // vertical gap between stacked boxes
    // Box heights, sized to hold N rows clear of the title (38 + (N-1)*ROW + pad).
    CGFloat (^boxH)(int) = ^CGFloat(int rows) { return 38 + (rows - 1) * ROW + 24; };
    const CGFloat hEditor   = boxH(6), hSelection = boxH(3);   // column 1
    const CGFloat hWrap     = boxH(8), hCaret     = boxH(3);   // column 2 (wrap rows incl. sub-checks)
    const CGFloat hSmart    = boxH(3), hPaste = boxH(2), hPrint = boxH(1), hFold = boxH(3); // column 3

    // Helper block: draw a titled box at (x, topY) of width COLW and height h.
    // Returns the absolute y of the first interior row (clear of the box title).
    __block CGFloat curTop;
    CGFloat (^box)(CGFloat, CGFloat, CGFloat, NSString *) =
        ^CGFloat(CGFloat x, CGFloat topY, CGFloat h, NSString *title) {
            [self groupAt:NSMakeRect(x, topY - h, COLW, h) title:title];
            curTop = topY - 38;     // clear of the box title row
            return curTop;
        };

    // ── Column 1 : Editor (8 rows) ────────────────────────────────────────────
    {
        CGFloat L = C1 + IN, FX = C1 + 132;   // label x, field x
        CGFloat y = box(C1, H - 12, hEditor, @"Editor");
        _chkBackspace = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 20)
                                   title:@"Backspace unindents" on:gS.backspaceUnindents action:@selector(onBackspace:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 130, 16) text:@"Indentation guide style"];
        _popIndentGuide = [self popupOn:root at:NSMakeRect(FX, y - 2, COLW - 132 - IN, 25)
            items:@[@"Invisible", @"Real", @"Python", @"Standard"]
            selected:gS.indentationGuideStyle action:@selector(onIndentGuide:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 130, 16) text:@"White space style"];
        _popWhiteSpaceStyle = [self popupOn:root at:NSMakeRect(FX, y - 2, COLW - 132 - IN, 25)
            items:(min77 ? @[@"Invisible", @"Always", @"After indent", @"Only indent"]
                         : @[@"Invisible", @"Always", @"After indent"])
            selected:clampi(gS.whiteSpaceStyle, 0, gMaxWhiteSpaceStyle) action:@selector(onWhiteSpaceStyle:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 130, 16) text:@"White space size"];
        _wsSize = [self stepperOn:root at:NSMakeRect(FX, y, 96, 21) value:gS.whiteSpaceSize
                              min:MIN_WHITESPACE_SIZE max:MAX_WHITESPACE_SIZE action:@selector(onWsSize:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 130, 16) text:@"Upper line spacing"];
        _upper = [self stepperOn:root at:NSMakeRect(FX, y, 96, 21) value:gS.upperLineSpacing
                             min:MIN_UPPER_LINESPACING max:9999 action:@selector(onUpper:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 130, 16) text:@"Lower line spacing"];
        _lower = [self stepperOn:root at:NSMakeRect(FX, y, 96, 21) value:gS.lowerLineSpacing
                             min:MIN_LOWER_LINESPACING max:9999 action:@selector(onLower:)];
    }

    // ── Column 1 (lower) : Selection (3 rows) ─────────────────────────────────
    {
        CGFloat L = C1 + IN, FX = C1 + 132;
        CGFloat boxTop = H - 12 - hEditor - GAP;
        CGFloat y = box(C1, boxTop, hSelection, @"Selection");
        _chkSelectFull = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 20)
                                    title:@"Select full line" on:gS.selectFullLine action:@selector(onSelectFull:)];
        y -= ROW;
        _chkUseSelColor = [self checkboxOn:root at:NSMakeRect(L, y, 110, 20)
                                     title:@"Text color" on:gS.useSelectionFontColor action:@selector(onUseSelColor:)];
        _selColorWell = [[NSColorWell alloc] initWithFrame:NSMakeRect(FX, y - 2, 60, 24)];
        _selColorWell.color = colorFromRef(gS.selectionFontColor);
        _selColorWell.target = self; _selColorWell.action = @selector(onSelColor:);
        [root addSubview:_selColorWell];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 130, 16) text:@"Selection alpha"];
        _selAlpha = [self stepperOn:root at:NSMakeRect(FX, y, 96, 21) value:gS.selectionAlpha
                                min:MIN_SELECTION_ALPHA max:MAX_SELECTION_ALPHA action:@selector(onSelAlpha:)];
    }

    // ── Column 2 : Line Wrapping (8 rows) ─────────────────────────────────────
    {
        CGFloat L = C2 + IN;
        CGFloat y = box(C2, H - 12, hWrap, @"Line Wrapping");
        [self labelOn:root at:NSMakeRect(L, y + 2, 80, 16) text:@"Wrap mode"];
        _popWrapMode = [self popupOn:root at:NSMakeRect(L + 88, y - 2, COLW - 88 - 2*IN, 25)
            items:@[@"None", @"Word", @"Character", @"Whitespace"]
            selected:gS.lineWrappingMode action:@selector(onWrapMode:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 200, 16) text:@"Marker type:"];
        y -= 22;
        _chkMtEnd = [self checkboxOn:root at:NSMakeRect(L + 6, y, 200, 18) title:@"End of subline"
            on:(gS.lineWrappingMarkerType & SC_WRAPVISUALFLAG_END) action:@selector(onMt:)];
        y -= 22;
        _chkMtStart = [self checkboxOn:root at:NSMakeRect(L + 6, y, 200, 18) title:@"Start of subline"
            on:(gS.lineWrappingMarkerType & SC_WRAPVISUALFLAG_START) action:@selector(onMt:)];
        y -= 22;
        _chkMtMargin = [self checkboxOn:root at:NSMakeRect(L + 6, y, 200, 18) title:@"Line number margin"
            on:(gS.lineWrappingMarkerType & SC_WRAPVISUALFLAG_MARGIN) action:@selector(onMt:)];
        y -= 26;
        [self labelOn:root at:NSMakeRect(L, y + 2, 200, 16) text:@"Marker location:"];
        y -= 22;
        _chkMlEnd = [self checkboxOn:root at:NSMakeRect(L + 6, y, 200, 18) title:@"Subline end near text"
            on:(gS.lineWrappingMarkerLocation & SC_WRAPVISUALFLAGLOC_END_BY_TEXT) action:@selector(onMl:)];
        y -= 22;
        _chkMlStart = [self checkboxOn:root at:NSMakeRect(L + 6, y, 200, 18) title:@"Subline start near text"
            on:(gS.lineWrappingMarkerLocation & SC_WRAPVISUALFLAGLOC_START_BY_TEXT) action:@selector(onMl:)];
    }

    // ── Column 2 (lower) : Caret (3 rows) ─────────────────────────────────────
    {
        CGFloat L = C2 + IN;
        CGFloat boxTop = H - 12 - hWrap - GAP;
        CGFloat y = box(C2, boxTop, hCaret, @"Caret");
        _chkBeyond = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 20)
                                title:@"Caret beyond line endings" on:gS.cursorBeyondLineEndings action:@selector(onBeyond:)];
        y -= ROW;
        _chkWrapAtStart = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 20)
                                     title:@"Wrap caret at line start"
                                        on:(min77 ? gS.wrapCursorAtLineStart : YES) action:@selector(onWrapAtStart:)];
        if (!min77) _chkWrapAtStart.enabled = NO;   // not available before Npp 7.7
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 120, 16) text:@"Sticky caret mode"];
        _popSticky = [self popupOn:root at:NSMakeRect(L + 122, y - 2, COLW - 122 - 2*IN, 25)
            items:@[@"Off", @"Always on", @"On after WS"]
            selected:gS.stickyCursorMode action:@selector(onSticky:)];
    }

    // ── Column 3 : Smart Highlighting (3 rows) ────────────────────────────────
    {
        CGFloat L = C3 + IN, FX = C3 + 110;
        CGFloat y = box(C3, H - 12, hSmart, @"Smart Highlighting");
        [self labelOn:root at:NSMakeRect(L, y + 2, 90, 16) text:@"Style"];
        NSArray *styleItems = @[@"Underlined (straight line)", @"Underlined (squiggly)",
            @"Underlined (T shapes)", @"Underlined (diag. hatches)", @"Strike out", @"Invisible",
            @"Straight box", @"Filled rounded box", @"Filled straight box (distinct)",
            @"Underlined (dashed)", @"Underlined (dotted)", @"Underlined (squiggly small)",
            @"Dotted box", @"Underlined (squiggly, fast)", @"Underlined (2px, inset)",
            @"Underlined (1px, inset)", @"Filled straight box (full)", @"Colorized text",
            @"Triangle at start", @"Triangle at first character"];
        NSUInteger maxCount = (NSUInteger)(gMaxMatchStyle + 1);   // INDIC index == item index
        if (maxCount < styleItems.count)
            styleItems = [styleItems subarrayWithRange:NSMakeRange(0, maxCount)];
        _popMatchStyle = [self popupOn:root at:NSMakeRect(L + 48, y - 2, COLW - 48 - 2*IN, 25)
            items:styleItems
            selected:clampi(gS.matchHighlightingStyle, 0, gMaxMatchStyle) action:@selector(onMatchStyle:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 90, 16) text:@"Filling alpha"];
        _fillAlpha = [self stepperOn:root at:NSMakeRect(FX, y, 96, 21) value:gS.matchHighlightingFillAlpha
                                 min:MIN_MATCH_HIGHLIGHTING_FILLALPHA max:MAX_MATCH_HIGHLIGHTING_FILLALPHA action:@selector(onFillAlpha:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 90, 16) text:@"Outline alpha"];
        _outAlpha = [self stepperOn:root at:NSMakeRect(FX, y, 96, 21) value:gS.matchHighlightingOutAlpha
                                min:MIN_MATCH_HIGHLIGHTING_OUTLINEALPHA max:MAX_MATCH_HIGHLIGHTING_OUTLINEALPHA action:@selector(onOutAlpha:)];
    }

    // ── Column 3 (mid) : Copy & Paste (2 rows) ────────────────────────────────
    {
        CGFloat L = C3 + IN;
        CGFloat boxTop = H - 12 - hSmart - GAP;
        CGFloat y = box(C3, boxTop, hPaste, @"Copy & Paste");
        _chkMultiPaste = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 18) title:@"Multi paste"
                                       on:gS.multiPaste action:@selector(onMultiPaste:)];
        y -= ROW;
        _chkConvEol = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 18) title:@"Convert EOL on paste"
                                    on:gS.convertEolOnPaste action:@selector(onConvEol:)];
    }

    // ── Column 3 (lower) : Printing (1 row) ───────────────────────────────────
    {
        CGFloat L = C3 + IN;
        CGFloat boxTop = H - 12 - hSmart - GAP - hPaste - GAP;
        CGFloat y = box(C3, boxTop, hPrint, @"Printing");
        [self labelOn:root at:NSMakeRect(L, y + 2, 100, 16) text:@"Magnification"];
        _printMag = [[NSTextField alloc] initWithFrame:NSMakeRect(L + 110, y, 96, 21)];
        _printMag.stringValue = [NSString stringWithFormat:@"%d", gS.printingMagnification];
        _printMag.alignment = NSTextAlignmentRight;
        _printMag.delegate = self;
        _printMag.target = self; _printMag.action = @selector(onPrintMag:);
        [root addSubview:_printMag];
    }

    // ── Column 3 (bottom) : Code Folding (3 rows) ─────────────────────────────
    {
        CGFloat L = C3 + IN;
        CGFloat boxTop = H - 12 - hSmart - GAP - hPaste - GAP - hPrint - GAP;
        CGFloat y = box(C3, boxTop, hFold, @"Code Folding");
        _chkFoldLines = [self checkboxOn:root at:NSMakeRect(L, y, COLW - 2*IN, 18) title:@"Folding lines"
                                      on:gS.foldingLines action:@selector(onFoldLines:)];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 80, 16) text:@"Folding text"];
        _foldText = [[NSTextField alloc] initWithFrame:NSMakeRect(L + 86, y, COLW - 86 - 2*IN, 21)];
        _foldText.stringValue = [NSString stringWithUTF8String:gS.foldingText.c_str()];
        _foldText.delegate = self;
        _foldText.target = self; _foldText.action = @selector(onFoldText:);
        _foldText.enabled = min78;
        [root addSubview:_foldText];
        y -= ROW;
        [self labelOn:root at:NSMakeRect(L, y + 2, 80, 16) text:@"Text style"];
        _popFoldStyle = [self popupOn:root at:NSMakeRect(L + 86, y - 2, COLW - 86 - 2*IN, 25)
            items:@[@"Hidden", @"Standard", @"Boxed"]
            selected:(min78 ? gS.foldingTextStyle : -1) action:@selector(onFoldStyle:)];
        _popFoldStyle.enabled = min78;
    }

    // ── Close button (bottom-left free strip, columns 1-2) ─────────────────────
    NSButton *close = [NSButton buttonWithTitle:@"Close" target:self action:@selector(onClose:)];
    close.frame = NSMakeRect(C2 + COLW - 100, 18, 100, 32);
    close.keyEquivalent = @"\033";   // ESC closes (matches Windows v1.3.1)
    [root addSubview:close];

    [_window center];
    [NSApp runModalForWindow:_window];
    [_window orderOut:nil];
}

- (NSTextField *)labelOn:(NSView *)parent at:(NSRect)f text:(NSString *)t {
    NSTextField *l = [NSTextField labelWithString:t];
    l.frame = f;
    l.font = [NSFont systemFontOfSize:11];
    [parent addSubview:l];
    return l;
}

// ── live actions (each writes gS then re-applies to BOTH views, like the
//    Windows dialog which committed to FSettings; the host applied on close.
//    Applying live gives immediate visual feedback and is harmless/idempotent) ──
- (void)apply { applySettingsAllViews(); }

- (void)onBackspace:(id)s { gS.backspaceUnindents = (_chkBackspace.state == NSControlStateValueOn); [self apply]; }
- (void)onIndentGuide:(id)s { gS.indentationGuideStyle = clampi((int)_popIndentGuide.indexOfSelectedItem, MIN_INDENTATIONGUIDE_STYLE, MAX_INDENTATIONGUIDE_STYLE); [self apply]; }
- (void)onWhiteSpaceStyle:(id)s { gS.whiteSpaceStyle = clampi((int)_popWhiteSpaceStyle.indexOfSelectedItem, MIN_WHITESPACE_STYLE, gMaxWhiteSpaceStyle); [self apply]; }

- (void)onWsSize:(id)s {
    int v = clampi([self _readInt:s field:_wsSize.field stepper:_wsSize.stepper def:DEF_WHITESPACE_SIZE],
                   MIN_WHITESPACE_SIZE, MAX_WHITESPACE_SIZE);
    gS.whiteSpaceSize = v; [self _syncStepper:_wsSize value:v]; [self apply];
}
- (void)onUpper:(id)s {
    int v = [self _readInt:s field:_upper.field stepper:_upper.stepper def:DEF_UPPER_LINESPACING];
    if (v < MIN_UPPER_LINESPACING) v = MIN_UPPER_LINESPACING;
    gS.upperLineSpacing = v; [self _syncStepper:_upper value:v]; [self apply];
}
- (void)onLower:(id)s {
    int v = [self _readInt:s field:_lower.field stepper:_lower.stepper def:DEF_LOWER_LINESPACING];
    if (v < MIN_LOWER_LINESPACING) v = MIN_LOWER_LINESPACING;
    gS.lowerLineSpacing = v; [self _syncStepper:_lower value:v]; [self apply];
}

- (void)onWrapMode:(id)s { gS.lineWrappingMode = clampi((int)_popWrapMode.indexOfSelectedItem, MIN_LINE_WRAP_MODE, MAX_LINE_WRAP_MODE); [self apply]; }
- (void)onMt:(id)s {
    unsigned t = 0;
    if (_chkMtEnd.state    == NSControlStateValueOn) t |= SC_WRAPVISUALFLAG_END;
    if (_chkMtStart.state  == NSControlStateValueOn) t |= SC_WRAPVISUALFLAG_START;
    if (_chkMtMargin.state == NSControlStateValueOn) t |= SC_WRAPVISUALFLAG_MARGIN;
    gS.lineWrappingMarkerType = t; [self apply];
}
- (void)onMl:(id)s {
    unsigned t = 0;
    if (_chkMlEnd.state   == NSControlStateValueOn) t |= SC_WRAPVISUALFLAGLOC_END_BY_TEXT;
    if (_chkMlStart.state == NSControlStateValueOn) t |= SC_WRAPVISUALFLAGLOC_START_BY_TEXT;
    gS.lineWrappingMarkerLocation = t; [self apply];
}

- (void)onMatchStyle:(id)s { gS.matchHighlightingStyle = clampi((int)_popMatchStyle.indexOfSelectedItem, MIN_MATCH_HIGHLIGHTING_STYLE, gMaxMatchStyle); [self apply]; }
- (void)onFillAlpha:(id)s {
    int v = clampi([self _readInt:s field:_fillAlpha.field stepper:_fillAlpha.stepper def:DEF_MATCH_HIGHLIGHTING_FILLALPHA],
                   MIN_MATCH_HIGHLIGHTING_FILLALPHA, MAX_MATCH_HIGHLIGHTING_FILLALPHA);
    gS.matchHighlightingFillAlpha = v; [self _syncStepper:_fillAlpha value:v]; [self apply];
}
- (void)onOutAlpha:(id)s {
    int v = clampi([self _readInt:s field:_outAlpha.field stepper:_outAlpha.stepper def:DEF_MATCH_HIGHLIGHTING_OUTLINEALPHA],
                   MIN_MATCH_HIGHLIGHTING_OUTLINEALPHA, MAX_MATCH_HIGHLIGHTING_OUTLINEALPHA);
    gS.matchHighlightingOutAlpha = v; [self _syncStepper:_outAlpha value:v]; [self apply];
}

- (void)onSelectFull:(id)s { gS.selectFullLine = (_chkSelectFull.state == NSControlStateValueOn); [self apply]; }
- (void)onUseSelColor:(id)s { gS.useSelectionFontColor = (_chkUseSelColor.state == NSControlStateValueOn); [self apply]; }
- (void)onSelColor:(id)s { gS.selectionFontColor = refFromColor(_selColorWell.color); [self apply]; }
- (void)onSelAlpha:(id)s {
    int v = clampi([self _readInt:s field:_selAlpha.field stepper:_selAlpha.stepper def:DEF_SELECTION_ALPHA],
                   MIN_SELECTION_ALPHA, MAX_SELECTION_ALPHA);
    gS.selectionAlpha = v; [self _syncStepper:_selAlpha value:v]; [self apply];
}

- (void)onBeyond:(id)s { gS.cursorBeyondLineEndings = (_chkBeyond.state == NSControlStateValueOn); [self apply]; }
- (void)onWrapAtStart:(id)s { gS.wrapCursorAtLineStart = (_chkWrapAtStart.state == NSControlStateValueOn); [self apply]; }
- (void)onSticky:(id)s { gS.stickyCursorMode = clampi((int)_popSticky.indexOfSelectedItem, MIN_STICKY_CURSOR_MODE, MAX_STICKY_CURSOR_MODE); [self apply]; }

- (void)onMultiPaste:(id)s { gS.multiPaste = (_chkMultiPaste.state == NSControlStateValueOn); [self apply]; }
- (void)onConvEol:(id)s { gS.convertEolOnPaste = (_chkConvEol.state == NSControlStateValueOn); [self apply]; }

- (void)onPrintMag:(id)s {
    int v = (int)parseIntDef(_printMag.stringValue.UTF8String, DEF_PRINTING_MAGNIFICATION);
    if (v < MIN_PRINTING_MAGNIFICATION) v = MIN_PRINTING_MAGNIFICATION;
    gS.printingMagnification = v;
    _printMag.stringValue = [NSString stringWithFormat:@"%d", v];
    [self apply];
}

- (void)onFoldLines:(id)s { gS.foldingLines = (_chkFoldLines.state == NSControlStateValueOn); [self apply]; }
- (void)onFoldText:(id)s { gS.foldingText = _foldText.stringValue.UTF8String ?: ""; [self apply]; }
- (void)onFoldStyle:(id)s { gS.foldingTextStyle = clampi((int)_popFoldStyle.indexOfSelectedItem, MIN_FOLDING_TEXT_STYLE, MAX_FOLDING_TEXT_STYLE); [self apply]; }

- (void)onClose:(id)s { [self _teardown]; [NSApp stopModal]; }

// Deactivate the colour well so the shared NSColorPanel doesn't linger after close.
- (void)_teardown {
    [_selColorWell deactivate];
    if ([NSColorPanel sharedColorPanelExists])
        [[NSColorPanel sharedColorPanel] orderOut:nil];
}

// Read an int from whichever of (field, stepper) sent the action and keep both in sync.
- (int)_readInt:(id)sender field:(NSTextField *)f stepper:(NSStepper *)st def:(int)def {
    if (sender == st) return (int)st.integerValue;
    return (int)parseIntDef(f.stringValue.UTF8String, def);
}
- (void)_syncStepper:(ESStepperField *)sf value:(int)v {
    sf.field.stringValue = [NSString stringWithFormat:@"%d", v];
    sf.stepper.integerValue = v;
}

// live commit while typing in a text field
- (void)controlTextDidChange:(NSNotification *)note {
    id obj = note.object;
    if (obj == _wsSize.field)    { [self onWsSize:obj]; }
    else if (obj == _upper.field){ [self onUpper:obj]; }
    else if (obj == _lower.field){ [self onLower:obj]; }
    else if (obj == _fillAlpha.field) { [self onFillAlpha:obj]; }
    else if (obj == _outAlpha.field)  { [self onOutAlpha:obj]; }
    else if (obj == _selAlpha.field)  { [self onSelAlpha:obj]; }
    else if (obj == _printMag)        { gS.printingMagnification = (int)parseIntDef(_printMag.stringValue.UTF8String, DEF_PRINTING_MAGNIFICATION); [self apply]; }
    else if (obj == _foldText)        { [self onFoldText:obj]; }
}

- (void)windowWillClose:(NSNotification *)n { [self _teardown]; [NSApp stopModal]; }
@end

// ─────────────────────────────────────────────────────────────────────────────
// Commands
// ─────────────────────────────────────────────────────────────────────────────
static void showExtSettings() {
    @autoreleasepool {
        // Mirror the Windows flow (ShowExtSettings): refresh the model from the
        // current view's live Scintilla state so the dialog reflects what the
        // editor is actually doing, show the dialog (which edits + applies live),
        // then persist and re-apply to both views.
        snapshotFromCurrentView();
        ESController *c = [[ESController alloc] init];
        [c run];
        saveSettings();
        applySettingsAllViews();
    }
}

static void showAbout() {
    @autoreleasepool {
        NSAlert *a = [[NSAlert alloc] init];
        a.alertStyle = NSAlertStyleInformational;
        a.messageText = @"ExtSettings (macOS)";
        a.informativeText =
            @"Configure extra Scintilla editor settings that Notepad++'s "
             "Preferences don't expose — whitespace, line spacing, line wrapping, "
             "smart highlighting, selection, caret, paste and code folding.\n\n"
             "Original Windows plugin by Andreas Heim (GPL v3).\n"
             "macOS port for Nextpad++.";
        [a addButtonWithTitle:@"OK"];
        [a addButtonWithTitle:@"Project homepage"];
        NSModalResponse r = [a runModal];
        if (r == NSAlertSecondButtonReturn)
            [[NSWorkspace sharedWorkspace] openURL:
                [NSURL URLWithString:@"https://github.com/Ekopalypse/NppPluginGuidesAndExamples"]];
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// Plugin exports
// ─────────────────────────────────────────────────────────────────────────────
extern "C" NPP_EXPORT void setInfo(NppData data) {
    nppData = data;

    memset(funcItem, 0, sizeof(funcItem));
    strncpy(funcItem[MENU_EXTSETTINGS]._itemName, "Extended Settings", NPP_MENU_ITEM_SIZE - 1);
    funcItem[MENU_EXTSETTINGS]._pFunc  = showExtSettings;
    funcItem[MENU_EXTSETTINGS]._pShKey = nullptr;

    strncpy(funcItem[MENU_ABOUT]._itemName, "About", NPP_MENU_ITEM_SIZE - 1);
    funcItem[MENU_ABOUT]._pFunc  = showAbout;
    funcItem[MENU_ABOUT]._pShKey = nullptr;
}

extern "C" NPP_EXPORT const char *getName() { return PLUGIN_NAME; }

extern "C" NPP_EXPORT FuncItem *getFuncsArray(int *nbF) { *nbF = nbFunc; return funcItem; }

extern "C" NPP_EXPORT void beNotified(SCNotification *n) {
    if (!n) return;
    switch (n->nmhdr.code) {
        case NPPN_TBMODIFICATION:
            // lParam 0 → host loads toolbar.png / toolbar_dark.png from the plugin dir.
            sci(nppData._nppHandle, NPPM_ADDTOOLBARICON_FORDARKMODE,
                (uintptr_t)funcItem[MENU_EXTSETTINGS]._cmdID, 0);
            break;

        case NPPN_READY:
            gReady = true;
            loadSettings();              // resolves version + reads ExtSettings.ini
            applySettingsAllViews();     // push every override to BOTH views
            break;

        case NPPN_BUFFERACTIVATED:
            // Re-apply on every tab switch so overrides persist across tabs/views
            // (mirrors DoNppnBufferActivated → CheckBufferChanges).
            if (gReady) reapplyOnBufferActivated();
            break;

        case NPPN_SHUTDOWN:
            if (gReady) saveSettings();
            break;

        default:
            break;
    }
}

extern "C" NPP_EXPORT intptr_t messageProc(uint32_t m, uintptr_t w, intptr_t l) {
    (void)m; (void)w; (void)l;
    return 1;
}

// ─────────────────────────────────────────────────────────────────────────────
// Optional layout-preview harness (NOT compiled into the dylib). Build with:
//   clang++ -std=c++17 -fobjc-arc -DEXTSETTINGS_TEST_MAIN -framework Cocoa \
//       -I<host>/src -I<host>/scintilla/include src/ExtSettings.mm -o /tmp/es_preview
// It stubs _sendMessage, shows the dialog, snapshots it to a PNG, and exits.
// ─────────────────────────────────────────────────────────────────────────────
#ifdef EXTSETTINGS_TEST_MAIN
static intptr_t stubSend(uintptr_t, uint32_t, uintptr_t, intptr_t) { return 0; }
int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        nppData._sendMessage = stubSend;
        nppData._nppHandle = 1;
        gNppMajor = 8; gNppMinor = 700;            // pretend 8.7 → all features on
        gMaxWhiteSpaceStyle = SCWS_VISIBLEONLYININDENT;
        gMaxMatchStyle = INDIC_POINTCHARACTER;
        gReady = true;
        gS.useSelectionFontColor = true;            // exercise the colour well
        gS.foldingText = "...";

        ESController *c = [[ESController alloc] init];
        // Build the window but don't block on runModal: show, snapshot, quit.
        // We piggy-back on -run via a background dispatch that captures + stops.
        const char *out = (argc > 1) ? argv[1] : "/tmp/es_preview.png";
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            for (NSWindow *w in [NSApp windows]) {
                if (![w.title isEqualToString:@"ExtSettings"]) continue;
                NSView *cv = w.contentView;
                NSRect r = cv.bounds;
                NSBitmapImageRep *rep = [cv bitmapImageRepForCachingDisplayInRect:r];
                [cv cacheDisplayInRect:r toBitmapImageRep:rep];
                NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                [png writeToFile:[NSString stringWithUTF8String:out] atomically:YES];
                break;
            }
            [NSApp stopModal];
            [NSApp terminate:nil];
        });
        [c run];
    }
    return 0;
}
#endif
