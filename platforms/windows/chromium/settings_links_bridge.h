#ifndef AVEN_WINDOWS_SETTINGS_LINKS_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_LINKS_BRIDGE_H_
#include "ui_bridge.h"
namespace aven {
enum class LinksSettingsAction : uint32_t { kRead, kEdit, kWebsite };
struct LinksSettingsDisplay {
  bool global_glance, modifier_glance, external_glance, pinned_quick_view;
  int32_t archive_hours;
  bool can_open_glance, can_use_global;
  const wchar_t* shortcut_label;
  const wchar_t* status;
};
using LinksSettingsSnapshot = void (*)(void*, const LinksSettingsDisplay&);
struct LinksSettingsCallbacks {
  bool (*read)(void*, HWND settings, void*, LinksSettingsSnapshot);
  bool (*set)(void*,
              HWND settings,
              int32_t key,
              bool expected,
              bool value,
              void*,
              void (*error)(void*, const wchar_t*));
  bool (*set_archive)(void*,
                      HWND settings,
                      int32_t expected,
                      int32_t value,
                      void*,
                      void (*error)(void*, const wchar_t*));
  bool (*open_glance)(void*,
                      HWND settings,
                      void*,
                      void (*error)(void*, const wchar_t*));
  bool (*read_websites)(void*, HWND settings, void*, WebsiteProfileSnapshot);
  bool (*can_assign_website)(void*, HWND settings, const wchar_t*, const char*);
  bool (*assign_website)(void*,
                         HWND settings,
                         const wchar_t*,
                         const char* expected_profile,
                         const char* profile,
                         void*,
                         void (*error)(void*, const wchar_t*));
  bool operator==(const LinksSettingsCallbacks&) const = default;
};
struct GlanceQuickViewKey {
  PinnedGlanceKey source{};
  PinnedQuickViewKey view{};
  bool operator==(const GlanceQuickViewKey& other) const {
    return source == other.source && view.owner == other.view.owner &&
           view.window == other.view.window &&
           view.generation == other.view.generation;
  }
};
struct GlanceQuickViewCallbacks {
  void (*request_close)(void*, GlanceQuickViewKey);
  void (*request_promote)(void*, GlanceQuickViewKey);
  void (*prompt_result)(void*, GlanceQuickViewKey, uint64_t, bool);
};
struct GlanceDestinationSource {
  // Opaque identity passed by value across the fixed WinUI DLL interface.
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context = nullptr;
  PinnedGlanceKey glance{};
  GlanceQuickViewKey preview{};
  bool (*admit)(void*) = nullptr;
  bool is_preview() const { return preview.view.window != nullptr; }
};
struct PinnedSettingsLinksApi {
  uint32_t version, size;
  bool (*bind)(HWND owner, void* context, LinksSettingsCallbacks);
  bool (*admit)(HWND owner, void* context, HWND settings, LinksSettingsAction);
  bool (*refresh)(HWND owner, void* context);
  bool (*hide_for_glance)(HWND owner, void* context, HWND settings);
  GlanceQuickViewKey (*open_preview)(void* source,
                                     PinnedGlanceKey,
                                     void* context,
                                     GlanceQuickViewCallbacks,
                                     const RECT*,
                                     const POINT*);
  bool (*admit_preview)(void*, GlanceQuickViewKey);
  bool (*layout_preview)(void*, GlanceQuickViewKey, RECT*);
  bool (*frame_preview)(void*, GlanceQuickViewKey, PinnedQuickViewMotionFrame);
  bool (*settle_preview)(void*, GlanceQuickViewKey);
  bool (*update_preview)(void*, GlanceQuickViewKey, PinnedQuickViewDisplay);
  bool (*prompt_preview)(void*, GlanceQuickViewKey, uint64_t, bool);
  bool (*close_preview)(void*, GlanceQuickViewKey);
  PinnedGlanceKey (*open_link_glance)(void* source_context,
                                      PinnedGlanceKey source,
                                      void* preview_context,
                                      GlanceQuickViewKey preview,
                                      PinnedGlanceCallbacks,
                                      const PinnedGlanceDisplay*,
                                      bool initial_editing,
                                      void* admission,
                                      bool (*admit)(void*));
  bool (*suspend_preview)(void*, GlanceQuickViewKey, bool suspended);
  uintptr_t (*open_preview_destination)(GlanceDestinationSource,
                                        UiCallbacks,
                                        bool right,
                                        bool sidebar_visible,
                                        const SpaceStyleDisplay*,
                                        PrimaryPlacementApi::Moved);
  HWND (*reopen_preview_primary)(GlanceDestinationSource,
                                 void* retired,
                                 void** retained,
                                 UiCallbacks,
                                 bool right,
                                 bool sidebar_visible,
                                 const SpaceStyleDisplay*,
                                 PrimaryPlacementApi::Moved);
  bool (*confirm_reload)(GlanceDestinationSource,
                         const wchar_t* destination,
                         void*,
                         void (*resolved)(void*, bool),
                         void (*suspend_page)(void*, bool));
  void (*cancel_reload)(void* source_context);
};
using GetPinnedSettingsLinksApi = const PinnedSettingsLinksApi* (*)();
inline constexpr uint32_t kPinnedSettingsLinksVersion = 3;
inline constexpr char kGetPinnedSettingsLinksApiSymbol[] =
    "AvenGetPinnedSettingsLinksApi3";
}  // namespace aven
#endif
