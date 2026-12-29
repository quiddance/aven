#ifndef AVEN_WINDOWS_CHROMIUM_COMMAND_PRESENTATION_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_COMMAND_PRESENTATION_BRIDGE_H_

#include "sidebar_favicon_bridge.h"

#if defined(AVEN_DESKTOP)
#define AVEN_COMMAND_PRESENTATION_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_COMMAND_PRESENTATION_BORROWED
#endif

namespace aven {

enum class CommandPresentationKind {
  kProvider,
  kNavigation,
  kOpenTab,
  kClosedTab,
  kHistory,
  kSuggestion,
  kAction,
  kBrowse,
  kFrequent,
  kFolio
};

// Every pointer is borrowed only for the synchronous result callback. Consumers
// copy strings and bounded image bytes before returning.
struct CommandPresentationRow {
  AVEN_COMMAND_PRESENTATION_BORROWED const char* id;
  CommandPresentationKind kind;
  AVEN_COMMAND_PRESENTATION_BORROWED const wchar_t* title;
  AVEN_COMMAND_PRESENTATION_BORROWED const wchar_t* detail;
  AVEN_COMMAND_PRESENTATION_BORROWED const wchar_t* action;
  bool selected;
  bool enabled;
  SidebarFaviconDisplay icon;
};

struct CommandPresentationProvider {
  AVEN_COMMAND_PRESENTATION_BORROWED const char* id;
  AVEN_COMMAND_PRESENTATION_BORROWED const wchar_t* name;
  SidebarFaviconDisplay icon;
  bool has_color;
  uint8_t red;
  uint8_t green;
  uint8_t blue;
};

struct CommandPresentation {
  uint64_t ticket;
  AVEN_COMMAND_PRESENTATION_BORROWED const CommandPresentationRow* rows;
  size_t count;
  AVEN_COMMAND_PRESENTATION_BORROWED const CommandPresentationProvider*
      provider;
  bool history_unavailable;
  AVEN_COMMAND_PRESENTATION_BORROWED const wchar_t* completion = nullptr;
  bool preview = false;
};

using CommandPresentationResults = void (*)(void*, const CommandPresentation&);
enum class CommandSplitState { kUnavailable, kNoPage, kReady, kFull, kAdding };

struct CommandPresentationCallbacks {
  AVEN_COMMAND_PRESENTATION_BORROWED void* context = nullptr;
  void (*query)(void*,
                const wchar_t*,
                int move,
                bool clear_provider,
                void*,
                CommandPresentationResults) = nullptr;
  // True only when this exact current snapshot changed Core selection.
  bool (*hover)(void*, uint64_t ticket, size_t index) = nullptr;
  CommandResult (*submit)(void*,
                          uint64_t ticket,
                          size_t index,
                          bool use_index,
                          bool provider_only,
                          bool split) = nullptr;
  CommandSplitState (*split_state)(void*) = nullptr;
};

inline constexpr uint32_t kCommandPresentationVersion = 5;
struct CommandPresentationApi {
  uint32_t version;
  size_t size;
  // Empty callbacks retire the exact owner's presentation capability.
  bool (*bind)(HWND, void* owner_context, const CommandPresentationCallbacks&);
  bool (*private_bind)(PrivateWindowKey, const CommandPresentationCallbacks&);
  // V4. Only the focused editor knows which tiles fit the current layout.
  bool (*frequent_shortcut)(HWND,
                            void* owner_context,
                            uint64_t ticket,
                            uint32_t key,
                            bool repeat);
};
using GetCommandPresentationApi = const CommandPresentationApi* (*)();
inline constexpr char kGetCommandPresentationApiSymbol[] =
    "AvenGetCommandPresentationApi1";

}  // namespace aven

#undef AVEN_COMMAND_PRESENTATION_BORROWED

#endif  // AVEN_WINDOWS_CHROMIUM_COMMAND_PRESENTATION_BRIDGE_H_
