"""Compile the actual shared Windows key adapter with explicit keyboard peers.

Checks Aven's conversion and nonmutating recorder call contract, not a physical
keyboard layout, Windows message pump, IME provider or global hotkey behavior.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


WINDOWS_PEER = r"""
#pragma once
#include <cstdint>
#include <cassert>
#include <algorithm>
using UINT=unsigned;using SHORT=short;using BYTE=unsigned char;using HKL=void*;
struct MSG {uintptr_t wParam=0;intptr_t lParam=0;UINT message=0;void* hwnd=nullptr;};
constexpr UINT VK_TAB=9,VK_ESCAPE=27,VK_UP=38,VK_DOWN=40,VK_LEFT=37,VK_RIGHT=39,
VK_INSERT=45,VK_DELETE=46,VK_HOME=36,VK_END=35,VK_PRIOR=33,VK_NEXT=34,
VK_SNAPSHOT=44,VK_SCROLL=145,VK_PAUSE=19,VK_CANCEL=3,VK_APPS=93,
VK_PRINT=42,VK_SELECT=41,VK_EXECUTE=43,VK_HELP=47,VK_RETURN=13,VK_BACK=8,
VK_SPACE=32,VK_F1=112,VK_F24=135,VK_SHIFT=16,VK_CONTROL=17,VK_MENU=18,
VK_LWIN=91,VK_RWIN=92,VK_LSHIFT=160,VK_RSHIFT=161,VK_LCONTROL=162,
VK_RCONTROL=163,VK_LMENU=164,VK_RMENU=165,VK_CAPITAL=20,
VK_NUMPAD0=96,VK_NUMPAD9=105,VK_ADD=107,VK_SUBTRACT=109;
constexpr UINT VK_OEM_PLUS=187,VK_OEM_MINUS=189,VK_OEM_COMMA=188,VK_OEM_PERIOD=190,
VK_OEM_1=186,VK_OEM_2=191,VK_OEM_3=192,VK_OEM_4=219,VK_OEM_5=220,VK_OEM_6=221,VK_OEM_7=222;
inline bool russian=false;
inline BYTE keyboard[256]{};
inline int unicode_count=1;inline wchar_t unicode_value=L'a';inline unsigned translated=0;
inline SHORT GetKeyState(int key) {return keyboard[key]&0x80?SHORT(0x8000):0;}
inline bool GetKeyboardState(BYTE* target) {std::copy(keyboard,keyboard+256,target);return true;}
inline HKL GetKeyboardLayout(int) {return reinterpret_cast<HKL>(1);}
inline int HIBYTE(SHORT value) {return (value>>8)&255;}
inline int LOBYTE(SHORT value) {return value&255;}
inline SHORT VkKeyScanExW(char16_t key,HKL) {
  if(russian)return key==u'\u0430'?'F':-1;
  if(key==u'/')return 191;if(key==u'?')return 191|256;
  if(key==u'@')return 50|(6<<8);if(key==u'\u2603')return -1;
  return key>=u'a'&&key<=u'z'?key-32:-1;
}
inline int ToUnicodeEx(UINT,UINT,const BYTE* state,wchar_t* out,int,UINT flags,HKL) {
  assert(flags==4);++translated;
  for(auto key:{VK_SHIFT,VK_LSHIFT,VK_RSHIFT,VK_CONTROL,VK_LCONTROL,VK_RCONTROL,
                VK_MENU,VK_LMENU,VK_RMENU,VK_LWIN,VK_RWIN,VK_CAPITAL})assert(state[key]==0);
  out[0]=unicode_value;return unicode_count;
}
"""


class ShortcutKeysTest(unittest.TestCase):
    def test_shared_mapping_modifiers_and_recorder_preserve_keyboard_state(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        header = WINDOWS_PEER
        harness = r"""
#include <cassert>
#include "ACTUAL_HEADER"
using namespace aven::windows;
int main() {
  assert(ShortcutVirtualKey(u"a",kShortcutControl)==UINT('A'));
  assert(ShortcutVirtualKey(u"\uF70E",0)==VK_F1+10);
  assert(ShortcutVirtualKey(u"\uF703",kShortcutAlt)==VK_RIGHT);
  assert(ShortcutVirtualKey(u"\r",kShortcutControl)==VK_RETURN);
  assert(!ShortcutVirtualKey(u"ab",kShortcutControl));
  assert(!ShortcutVirtualKey(u"\u2603",kShortcutControl));
  assert(!ShortcutVirtualKey(u"@",kShortcutControl|kShortcutAlt));
  assert(!ShortcutVirtualKey(u"?",kShortcutControl));
  assert(ShortcutVirtualKey(u"?",kShortcutControl|kShortcutShift)==191);
  assert(!ShortcutVirtualKey(u"\uF747",kShortcutControl));
  assert(ShortcutKeyMatches(u"=",kShortcutControl,VK_ADD));
  assert(ShortcutKeyMatches(u"-",kShortcutControl,VK_SUBTRACT));
  assert(ShortcutKeyMatches(u"0",kShortcutControl,VK_NUMPAD0));
  assert(!ShortcutKeyMatches(u"=",kShortcutControl,VK_SUBTRACT));
  assert(!ShortcutKeyMatches(u"a",kShortcutControl,VK_ADD));
  assert(ShortcutRecordedKey({VK_ADD,0})==std::u16string(u"="));
  assert(ShortcutRecordedKey({VK_SUBTRACT,0})==std::u16string(u"-"));
  assert(ShortcutRecordedKey({VK_NUMPAD9,0})==std::u16string(u"9"));
  keyboard[VK_CONTROL]=keyboard[VK_SHIFT]=keyboard[VK_RWIN]=0x80;
  assert(ShortcutModifiers()==(kShortcutControl|kShortcutShift|kShortcutWin));
  assert(!ShortcutRecordedKey({VK_SHIFT,0}));assert(translated==0);
  assert(ShortcutRecordedKey({VK_F1+10,0})==std::u16string(u"\uF70E"));
  assert(ShortcutRecordedKey({VK_RIGHT,0})==std::u16string(u"\uF703"));
  russian=true;
  unicode_value=0x0430;  // Cyrillic small a on the physical F key.
  assert(ShortcutRecordedKey({'F',0})==u"f");
  assert(ShortcutVirtualKey(u"f",kShortcutControl)=='F');
  assert(ShortcutVirtualKey(u"n",kShortcutControl|kShortcutAlt)=='N');
  assert(ShortcutVirtualKey(u"\u0430",kShortcutControl)=='F');
  assert(ShortcutRecordedKey({'3',0})==u"3");
  assert(ShortcutKeyMatches(u"3",kShortcutControl,'3'));
  assert(ShortcutRecordedKey({VK_OEM_PLUS,0})==u"=");
  assert(ShortcutKeyMatches(u"=",kShortcutControl|kShortcutShift,VK_OEM_PLUS));
  assert(ShortcutRecordedKey({VK_OEM_COMMA,0})==u",");
  assert(ShortcutKeyMatches(u",",kShortcutControl,VK_OEM_COMMA));
  assert(translated==0);
  russian=false;
  unicode_value=L'/';assert(ShortcutRecordedKey({'A',0})==std::u16string(u"/"));
  assert(keyboard[VK_CONTROL]==0x80&&keyboard[VK_SHIFT]==0x80&&keyboard[VK_RWIN]==0x80);
  unicode_count=-1;assert(!ShortcutRecordedKey({'A',0}));
  unicode_count=2;assert(!ShortcutRecordedKey({'A',0}));
  unicode_count=1;unicode_value=0xd800;assert(!ShortcutRecordedKey({'A',0}));
}
""".replace("ACTUAL_HEADER", str(ROOT / "platforms/windows/chromium/shortcut_keys.h"))
        with tempfile.TemporaryDirectory(prefix="aven-shortcut-keys-") as temporary:
            path = Path(temporary)
            (path / "windows.h").write_text(header)
            (path / "test.cc").write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-I",
                    str(path),
                    str(path / "test.cc"),
                    "-o",
                    str(path / "test"),
                ],
                check=True,
            )
            subprocess.run([str(path / "test")], check=True)


if __name__ == "__main__":
    unittest.main()
