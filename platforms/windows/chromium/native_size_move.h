#ifndef AVEN_WINDOWS_CHROMIUM_NATIVE_SIZE_MOVE_H_
#define AVEN_WINDOWS_CHROMIUM_NATIVE_SIZE_MOVE_H_

#include <windows.h>

#include <commctrl.h>

#include "base/task/current_thread.h"

namespace aven {

inline LRESULT CALLBACK NativeResizeLoop(HWND owner,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR) {
  if (message == WM_NCDESTROY)
    RemoveWindowSubclass(owner, NativeResizeLoop, id);
  if (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_SIZE &&
      base::CurrentUIThread::IsSet()) {
    // Chromium must process renderer/compositor work inside native resizing.
    base::CurrentThread::ScopedAllowApplicationTasksInNativeNestedLoop allow;
    return DefSubclassProc(owner, message, wparam, lparam);
  }
  return DefSubclassProc(owner, message, wparam, lparam);
}

inline bool InstallNativeResizeLoop(HWND owner) {
  return owner && base::CurrentUIThread::IsSet() &&
         GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId() &&
         GetAncestor(owner, GA_ROOT) == owner &&
         SetWindowSubclass(owner, NativeResizeLoop, 1, 0);
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_NATIVE_SIZE_MOVE_H_
