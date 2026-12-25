#ifndef AVEN_WINDOWS_ONBOARDING_BRIDGE_H_
#define AVEN_WINDOWS_ONBOARDING_BRIDGE_H_

#include "settings_profiles_bridge.h"
#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#endif

namespace aven {

// Keep these two sets of raw values in sync with DesktopOnboarding.swift.
enum class SetupAction : int32_t {
  kProbe,
  kBegin,
  kNext,
  kBack,
  kSave,
  kApplied,
  kFailed,
  kSkip,
  kTour,
  kReplay,
  kDismiss,
};
enum class SetupPage : int32_t {
  kError = -1,
  kClosed,
  kIntro,
  kBookmarks,
  kBlocking,
  kDefaultBrowser,
  kSearch,
  kSaving,
  kReady,
  kSpaces,
  kPins,
  kCommandBar,
  kSplits,
  kGlance,
};

struct SetupCallbacks {
  // Borrowed opaque token in the WinUI DLL ABI. Only the host resolves it,
  // through CallbackWindow, while the initiating presentation is live.
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context;
  BookmarkImportCallbacks bookmarks;
  bool blocking_available;
  SetupPage (*move)(void*,
                    SetupAction,
                    SetupPage,
                    bool ads,
                    bool trackers,
                    const char* keyword,
                    void*,
                    AvenOnboardingVisitor);
  bool (*defaults)(void*, HWND, void*, void (*report)(void*, const wchar_t*));
  void (*closed)(void*, HWND);
};

using ShowOnboarding = HWND (*)(HWND parent, SetupCallbacks);
using BindGettingStarted = bool (*)(HWND, void*, void (*)(void*));
}  // namespace aven

#endif
