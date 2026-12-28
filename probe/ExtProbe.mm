// ExtProbe — in-app probe for ExtSettings.macos. NOT part of the plugin.
// PREREQ (orchestrator seeds before launch): plugins/Config/ExtSettings.ini:
//   [Settings]
//   WhiteSpaceSize=4
//   UpperLineSpacing=3
//   LowerLineSpacing=2
//   LineWrappingMode=1
//   BackspaceUnindents=true
// ExtSettings loads it at NPPN_READY and applies to both views; re-applies on
// every NPPN_BUFFERACTIVATED (per-tab editor views). The probe verifies the
// SCI state on the startup tab AND on a fresh FILE_NEW tab.
// NOTE: ExtSettings saves its ini at NPPN_SHUTDOWN — orchestrator removes the
// seeded ini after the slot.
// Writes /tmp/claude-502/g08f-probe/ext-probe.log + ext-probe-done.
//
// Compile:
//   clang++ -std=c++17 -fobjc-arc -ObjC++ -dynamiclib -O2 -arch arm64 -arch x86_64 \
//     -I ../../notepad-plus-plus-macos/src -I ../../notepad-plus-plus-macos/scintilla/include \
//     -framework Cocoa probe/ExtProbe.mm -o probe/ExtProbe.dylib

#import <Cocoa/Cocoa.h>
#include <sys/stat.h>
#include <cstdio>
#include <cstring>
#include "Scintilla.h"
#include "NppPluginInterfaceMac.h"

#define IDM_FILE_NEW   41001
#define IDM_FILE_CLOSE 41003
static const char *kDir = "/tmp/claude-502/g08f-probe";

static NppData g_npp;
static FuncItem g_item[1];
static FILE *g_log = nullptr;
static int g_pass = 0, g_fail = 0;
static NSTimer *g_pump = nil;
static int g_pending = -1;
static CFAbsoluteTime g_due = 0;
static bool g_inPump = false;

static intptr_t npp(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, m, w, l);
}
static uintptr_t curSci() {
    int v = 0;
    npp(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&v);
    return v == 1 ? g_npp._scintillaSecondHandle : g_npp._scintillaMainHandle;
}
static intptr_t sci(uint32_t m, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(curSci(), m, w, l);
}
static void logf(const char *fmt, ...) {
    if (!g_log) return;
    va_list a; va_start(a, fmt); vfprintf(g_log, fmt, a); va_end(a);
    fputc('\n', g_log); fflush(g_log);
}
static void check(bool ok, const char *what) {
    (ok ? g_pass : g_fail)++;
    logf("[%s] %s", ok ? "PASS" : "FAIL", what);
}
static void next(int s, double d) { g_pending = s; g_due = CFAbsoluteTimeGetCurrent() + d; }
static void finish() {
    logf("RESULT: %s (%d pass, %d fail)", g_fail ? "FAILURES" : "ALL PASS", g_pass, g_fail);
    if (g_log) fclose(g_log); g_log = nullptr;
    char p[256]; snprintf(p, sizeof(p), "%s/ext-probe-done", kDir);
    FILE *f = fopen(p, "w"); if (f) fclose(f);
    [g_pump invalidate]; g_pump = nil;
}

static void checkSettings(const char *where) {
    char line[160];
    long v = (long)sci(SCI_GETWHITESPACESIZE);
    snprintf(line, sizeof(line), "%s: whitespace size 4 (got %ld)", where, v);
    check(v == 4, line);
    v = (long)sci(SCI_GETEXTRAASCENT);
    snprintf(line, sizeof(line), "%s: extra ascent 3 (got %ld)", where, v);
    check(v == 3, line);
    v = (long)sci(SCI_GETEXTRADESCENT);
    snprintf(line, sizeof(line), "%s: extra descent 2 (got %ld)", where, v);
    check(v == 2, line);
    v = (long)sci(SCI_GETWRAPMODE);
    snprintf(line, sizeof(line), "%s: wrap mode WORD (got %ld)", where, v);
    check(v == 1, line);
    v = (long)sci(SCI_GETBACKSPACEUNINDENTS);
    snprintf(line, sizeof(line), "%s: backspace unindents on (got %ld)", where, v);
    check(v == 1, line);
}

static void step(int s) {
    switch (s) {
    case 0:
        checkSettings("startup tab");
        npp(NPPM_MENUCOMMAND, 0, IDM_FILE_NEW);
        next(1, 1.5);
        break;
    case 1:
        checkSettings("fresh FILE_NEW tab (re-applied on activation)");
        npp(NPPM_MENUCOMMAND, 0, IDM_FILE_CLOSE);   // empty new tab closes silently
        next(2, 1.0);
        break;
    case 2: finish(); break;
    }
}

static void pump() {
    if (g_inPump) return;
    g_inPump = true;
    if (g_pending >= 0 && CFAbsoluteTimeGetCurrent() >= g_due) {
        int s = g_pending; g_pending = -1; step(s);
    }
    g_inPump = false;
}

extern "C" {
NPP_EXPORT void setInfo(struct NppData d) { g_npp = d; }
NPP_EXPORT const char *getName() { return "ExtProbe"; }
static void noop() {}
NPP_EXPORT FuncItem *getFuncsArray(int *n) {
    strncpy(g_item[0]._itemName, "ExtProbe (no-op)", sizeof(g_item[0]._itemName) - 1);
    g_item[0]._pFunc = &noop;
    *n = 1;
    return g_item;
}
NPP_EXPORT void beNotified(SCNotification *n) {
    if (!n || n->nmhdr.code != NPPN_READY) return;
    mkdir("/tmp/claude-502", 0755); mkdir(kDir, 0755);
    char p[256]; snprintf(p, sizeof(p), "%s/ext-probe.log", kDir);
    g_log = fopen(p, "w");
    logf("ExtProbe start");
    g_pump = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *) { pump(); }];
    [NSRunLoop.mainRunLoop addTimer:g_pump forMode:NSRunLoopCommonModes];
    next(0, 2.5);   // give ExtSettings' own READY handler time to apply first
}
NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 1; }
NPP_EXPORT int isUnicode() { return 1; }
}
