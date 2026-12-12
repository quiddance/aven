#ifndef AVEN_WINDOWS_CHROMIUM_SHORTCUT_KEYS_H_
#define AVEN_WINDOWS_CHROMIUM_SHORTCUT_KEYS_H_

#include <windows.h>
#include <array>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

namespace aven::windows {
inline constexpr uint64_t kShortcutShift = uint64_t{1} << 17;
inline constexpr uint64_t kShortcutControl = uint64_t{1} << 18;
inline constexpr uint64_t kShortcutAlt = uint64_t{1} << 19;
inline constexpr uint64_t kShortcutWin = uint64_t{1} << 20;
inline constexpr std::array<std::pair<char16_t, UINT>, 24> kShortcutSpecialKeys{
    {
        {u'\t', VK_TAB},       {0x1b, VK_ESCAPE},    {0xf700, VK_UP},
        {0xf701, VK_DOWN},     {0xf702, VK_LEFT},    {0xf703, VK_RIGHT},
        {0xf727, VK_INSERT},   {0xf728, VK_DELETE},  {0xf729, VK_HOME},
        {0xf72b, VK_END},      {0xf72c, VK_PRIOR},   {0xf72d, VK_NEXT},
        {0xf72e, VK_SNAPSHOT}, {0xf72f, VK_SCROLL},  {0xf730, VK_PAUSE},
        {0xf732, VK_CANCEL},   {0xf735, VK_APPS},    {0xf738, VK_PRINT},
        {0xf741, VK_SELECT},   {0xf742, VK_EXECUTE}, {0xf746, VK_HELP},
        {u'\r', VK_RETURN},    {u'\x08', VK_BACK},   {u' ', VK_SPACE},
    }};
inline uint64_t ShortcutModifiers() {
  return ((GetKeyState(VK_SHIFT) & 0x8000) ? kShortcutShift : 0) |
         ((GetKeyState(VK_CONTROL) & 0x8000) ? kShortcutControl : 0) |
         ((GetKeyState(VK_MENU) & 0x8000) ? kShortcutAlt : 0) |
         (((GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) & 0x8000)
              ? kShortcutWin
              : 0);
}
inline std::optional<UINT> ShortcutVirtualKey(std::u16string_view text,
                                              uint64_t modifiers) {
  if (text.size() != 1)
    return std::nullopt;
  const auto key = text.front();
  for (const auto& [character, code] : kShortcutSpecialKeys)
    if (character == key)
      return code;
  if (key >= 0xf704 && key <= 0xf71b)
    return VK_F1 + (key - 0xf704);
  if (key >= 0xf700)
    return std::nullopt;
  const SHORT scan = VkKeyScanExW(key, GetKeyboardLayout(0));
  if (scan == -1 || (HIBYTE(scan) & ~7) || ((HIBYTE(scan) & 6) == 6))
    return std::nullopt;
  const auto required = ((HIBYTE(scan) & 1) ? kShortcutShift : 0) |
                        ((HIBYTE(scan) & 2) ? kShortcutControl : 0) |
                        ((HIBYTE(scan) & 4) ? kShortcutAlt : 0);
  return (modifiers & required) == required ? std::optional<UINT>(LOBYTE(scan))
                                            : std::nullopt;
}
inline bool ShortcutKeyMatches(std::u16string_view key,
                               uint64_t modifiers,
                               UINT code) {
  const auto primary = ShortcutVirtualKey(key, modifiers);
  if (primary && code == *primary)
    return true;
  if (key.size() != 1)
    return false;
  if (key.front() >= u'0' && key.front() <= u'9')
    return code == VK_NUMPAD0 + key.front() - u'0';
  return (key == u"=" && code == VK_ADD) ||
         (key == u"-" && code == VK_SUBTRACT);
}
inline std::optional<std::u16string> ShortcutRecordedKey(const MSG& message) {
  const auto code = static_cast<UINT>(message.wParam);
  if (code >= VK_NUMPAD0 && code <= VK_NUMPAD9)
    return std::u16string(1, u'0' + code - VK_NUMPAD0);
  if (code == VK_ADD || code == VK_SUBTRACT)
    return std::u16string(code == VK_ADD ? u"=" : u"-");
  for (const auto& [character, key] : kShortcutSpecialKeys)
    if (key == code)
      return std::u16string(1, character);
  if (code >= VK_F1 && code <= VK_F24)
    return std::u16string(1, 0xf704 + code - VK_F1);
  if (code == VK_SHIFT || code == VK_CONTROL || code == VK_MENU ||
      code == VK_LWIN || code == VK_RWIN || code == VK_LSHIFT ||
      code == VK_RSHIFT || code == VK_LCONTROL || code == VK_RCONTROL ||
      code == VK_LMENU || code == VK_RMENU)
    return std::nullopt;
  std::array<BYTE, 256> state{};
  if (!GetKeyboardState(state.data()))
    return std::nullopt;
  for (const auto key :
       {VK_SHIFT, VK_LSHIFT, VK_RSHIFT, VK_CONTROL, VK_LCONTROL, VK_RCONTROL,
        VK_MENU, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN, VK_CAPITAL})
    state[key] = 0;
  std::array<wchar_t, 8> buffer{};
  // The no-state-change flag is supported before Aven's Windows baseline. It
  // keeps dead-key/IME state intact while reading the unmodified character.
  const int count =
      ToUnicodeEx(code, (message.lParam >> 16) & 0xff, state.data(),
                  buffer.data(), buffer.size(), 4, GetKeyboardLayout(0));
  if (count != 1 || (buffer[0] >= 0xd800 && buffer[0] <= 0xdfff))
    return std::nullopt;
  return std::u16string(1, static_cast<char16_t>(buffer[0]));
}
}  // namespace aven::windows
#endif
