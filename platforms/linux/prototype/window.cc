#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <utility>
#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <vector>

#ifdef AVEN_CORE_BRIDGE
#include <sys/random.h>
#endif

#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/base/cef_compiler_specific.h"
#include "include/cef_app.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_download_handler.h"
#include "include/cef_find_handler.h"
#include "include/cef_focus_handler.h"
#include "include/cef_image.h"
#include "include/cef_input_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_menu_model.h"
#include "include/cef_menu_model_delegate.h"
#include "include/cef_request_handler.h"
#include "include/cef_command_line.h"
#include "include/cef_task.h"
#include "include/views/cef_box_layout.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_browser_view_delegate.h"
#include "include/views/cef_fill_layout.h"
#include "include/views/cef_label_button.h"
#include "include/views/cef_layout.h"
#include "include/views/cef_overlay_controller.h"
#include "include/views/cef_panel.h"
#include "include/views/cef_scroll_view.h"
#include "include/views/cef_textfield.h"
#include "include/views/cef_textfield_delegate.h"
#include "include/views/cef_window.h"
#include "include/views/cef_window_delegate.h"
#include "include/wrapper/cef_closure_task.h"
#include "aven_menu_mark.h"
#include "aven_store.h"
#include "aven_view.h"
#include "browser_callback_hosts.h"
#include "download_destination.h"
#include "navigation.h"
#ifdef AVEN_CORE_BRIDGE
#include "cef_page_actions.h"
#include "downloads.h"
#include "glance_window.h"
#include "private_window.h"
#include "profile_contexts.h"
#include "settings_window.h"
#include "space_icon.h"
#include "split_geometry.h"
#include "workspace_sidebar.h"
#endif

namespace {

using aven::desktop::AvenStore;
#ifdef AVEN_CORE_BRIDGE
using aven::desktop::IsProfileID;
using aven::desktop::ProfileContexts;
#endif
using aven::desktop::SidebarPosition;
using namespace aven::linux_ui;
#ifdef AVEN_CORE_BRIDGE
using aven::desktop::BrowserPreference;
using aven::desktop::CommandBarRow;
using aven::desktop::CommandBarSession;
using aven::desktop::CommandBarSubmissionKind;
using aven::desktop::NavigationProfileDecision;
using aven::desktop::NavigationShortcut;
using aven::desktop::NavigationShortcutTarget;
using aven::desktop::RecentTabRow;
using aven::desktop::RecentTabsSession;
using aven::desktop::RegularWindow;
using aven::desktop::SpaceAppearance;
using aven::desktop::SpaceGradientStyle;
using aven::desktop::SpaceStyle;
using aven::desktop::SplitCommandSubmissionKind;
using aven::desktop::SplitLayout;
using aven::desktop::Workspace;
using aven::desktop::WorkspaceAction;
using aven::desktop::WorkspaceRow;
using aven::desktop::WorkspaceRowKind;
#endif

constexpr int kWindowControlsWidth = 84;
constexpr int kSidebarButtonWidth = 28;
constexpr int kBrowserToolbarHeight = 40;
constexpr int kAppMenuCommandBase = 500000;
#ifdef AVEN_CORE_BRIDGE
constexpr int kAppMenuSelectionBase = 501000;
#endif
constexpr int kSidebarInset = 6;
constexpr int kCloseTabWidth = 24;
constexpr int kTabRowGap = 2;
constexpr int kFaviconSize = 16;

#ifdef AVEN_CORE_BRIDGE
constexpr int kRecentWidth = 440;
constexpr int kRecentRowHeight = 46;
constexpr int kRecentRowGap = 3;
constexpr int kRecentListHeight = 414;
constexpr int kRecentPanelInset = 12;
constexpr int kRecentRowsTop = 42;
constexpr int kRecentMaximumRows =
    (kRecentListHeight + kRecentRowGap) / (kRecentRowHeight + kRecentRowGap);
constexpr int kArchiveRailWidth = 80;
constexpr int kArchivePanelWidth = 540;
constexpr int kArchiveRowHeight = 46;
constexpr int kArchiveRowGap = 4;
constexpr size_t kArchivePageSize = 20;

struct TintPreset {
  const char* name;
  const char* hex;
};

constexpr std::array kSpaceTints{
    TintPreset{"Default", ""},           TintPreset{"Gray", "#777777"},
    TintPreset{"Blue", "#6276B8"},       TintPreset{"Lavender", "#8970AD"},
    TintPreset{"Steel Blue", "#577C9E"}, TintPreset{"Sage", "#678C78"},
    TintPreset{"Rose", "#B17388"},       TintPreset{"Sand", "#AF906B"},
    TintPreset{"Clay", "#A36E58"},       TintPreset{"Ruby", "#B85D64"},
    TintPreset{"Amber", "#C99151"},      TintPreset{"Teal", "#75A1A0"},
    TintPreset{"Olive", "#687A54"},
};

struct GradientPreset {
  const char* name;
  double hue;
  int colors;
};

constexpr std::array kSpaceGradients{
    GradientPreset{"Dawn", 0.04, 2},    GradientPreset{"Coast", 0.54, 2},
    GradientPreset{"Dusk", 0.74, 2},    GradientPreset{"Forest", 0.30, 2},
    GradientPreset{"Aurora", 0.45, 3},  GradientPreset{"Prism", 0.62, 3},
    GradientPreset{"Orchard", 0.18, 3}, GradientPreset{"Ember", 0.98, 3},
};

SpaceGradientStyle SpaceGradient(int colors = 2, double hue = 0.61) {
  SpaceGradientStyle gradient{colors, hue, 1.0 / 3, 0.70, 0, 0};
  UpdateSpaceGradientHues(gradient);
  return gradient;
}

CefRefPtr<CefImage> SpaceSwatch(const std::array<cef_color_t, 3>& stops,
                                bool three,
                                int width,
                                int height) {
  auto image = CefImage::CreateImage();
  for (const int scale : {1, 2}) {
    const int pixel_width = width * scale;
    const int pixel_height = height * scale;
    std::vector<unsigned char> pixels(pixel_width * pixel_height * 4);
    for (int y = 0; y < pixel_height; ++y) {
      for (int x = 0; x < pixel_width; ++x) {
        const auto color = SampleSpaceGradient(
            stops, three, (x + 0.5) / pixel_width, (y + 0.5) / pixel_height);
        auto* pixel = &pixels[(y * pixel_width + x) * 4];
        pixel[0] = CefColorGetR(color);
        pixel[1] = CefColorGetG(color);
        pixel[2] = CefColorGetB(color);
        pixel[3] = 255;
      }
    }
    image->AddBitmap(scale, pixel_width, pixel_height, CEF_COLOR_TYPE_RGBA_8888,
                     CEF_ALPHA_TYPE_OPAQUE, pixels.data(), pixels.size());
  }
  return image;
}

std::string EditorNumber(double value) {
  std::array<char, 32> buffer;
  const auto result =
      std::to_chars(buffer.data(), buffer.data() + buffer.size(), value,
                    std::chars_format::general, 10);
  return result.ec == std::errc{} ? std::string(buffer.data(), result.ptr)
                                  : std::string();
}

void SetEditorText(CefRefPtr<CefTextfield> field, const std::string& text) {
  if (!text.empty()) {
    field->SetText(text);
  } else if (!field->GetText().empty()) {
    // The CEF wrapper declines empty SetText arguments.
    field->SelectAll(false);
    field->ExecuteCommand(CEF_TFC_DELETE);
  }
}

bool ReadEditorNumber(CefRefPtr<CefTextfield> field,
                      double low,
                      double high,
                      double& value,
                      double scale = 1) {
  const auto text = field->GetText().ToString();
  if (text == EditorNumber(value * scale))
    return true;
  double input = 0;
  const auto end = text.data() + text.size();
  const auto result = std::from_chars(text.data(), end, input);
  if (result.ec != std::errc{} || result.ptr != end || !std::isfinite(input) ||
      input < low || input > high) {
    return false;
  }
  value = input / scale;
  return true;
}

std::string SpaceTintHex(cef_color_t color) {
  constexpr char kHex[] = "0123456789ABCDEF";
  std::string value = "#000000";
  for (int index = 1; index <= 6; ++index)
    value[index] = kHex[(color >> ((6 - index) * 4)) & 0xf];
  return value;
}

std::string NewPageInstanceID() {
  std::array<uint8_t, 16> bytes;
  if (getrandom(bytes.data(), bytes.size(), 0) !=
      static_cast<ssize_t>(bytes.size())) {
    return {};
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  constexpr char kHex[] = "0123456789abcdef";
  std::string id;
  id.reserve(36);
  for (size_t index = 0; index < bytes.size(); ++index) {
    if (index == 4 || index == 6 || index == 8 || index == 10)
      id += '-';
    id += kHex[bytes[index] >> 4];
    id += kHex[bytes[index] & 0x0f];
  }
  return id;
}
#endif

CefRefPtr<CefImage> AvenMenuImage(cef_color_t color) {
  constexpr int size = aven::desktop::kAvenMenuMarkSize;
  constexpr int width = size + 10;
  auto image = CefImage::CreateImage();
  std::array<uint8_t, width * size * 4> pixels{};
  const auto tint = [&](int x, int y, uint8_t alpha) {
    auto* pixel = &pixels[(y * width + x) * 4];
    pixel[0] = CefColorGetR(color);
    pixel[1] = CefColorGetG(color);
    pixel[2] = CefColorGetB(color);
    pixel[3] = alpha;
  };
  for (int y = 0; y < size; ++y) {
    for (int x = 0; x < size; ++x)
      tint(x, y, aven::desktop::kAvenMenuMarkAlpha[y * size + x]);
  }
  for (int x = 0; x < 7; ++x) {
    const int y = size / 2 - 2 + std::min(x, 6 - x);
    tint(size + 2 + x, y, 224);
    tint(size + 2 + x, y + 1, 112);
  }
  image->AddBitmap(1.0f, width, size, CEF_COLOR_TYPE_RGBA_8888,
                   CEF_ALPHA_TYPE_POSTMULTIPLIED, pixels.data(), pixels.size());
  return image;
}

CefRefPtr<CefImage> GlobeIcon(cef_color_t color, int size_dip = 28) {
  constexpr double kDrawingSize = 28;
  auto image = CefImage::CreateImage();
  for (const int scale : {1, 2}) {
    const int size = size_dip * scale;
    std::vector<unsigned char> pixels(size * size * 4);
    for (int y = 0; y < size; ++y) {
      for (int x = 0; x < size; ++x) {
        const double dx = (x + 0.5) * kDrawingSize / size - kDrawingSize / 2;
        const double dy = (y + 0.5) * kDrawingSize / size - kDrawingSize / 2;
        const double radius = std::hypot(dx, dy);
        const double meridian = std::hypot(dx * 2.2, dy);
        double stroke = std::abs(radius - 12.0);
        if (radius < 12.0)
          stroke = std::min({stroke, std::abs(meridian - 12.0), std::abs(dy)});
        auto* pixel = &pixels[(y * size + x) * 4];
        pixel[0] = CefColorGetR(color);
        pixel[1] = CefColorGetG(color);
        pixel[2] = CefColorGetB(color);
        const double coverage = (1.12 - stroke) * size / kDrawingSize;
        pixel[3] = std::lround(255 * std::clamp(coverage, 0.0, 1.0));
      }
    }
    image->AddBitmap(scale, size, size, CEF_COLOR_TYPE_RGBA_8888,
                     CEF_ALPHA_TYPE_POSTMULTIPLIED, pixels.data(),
                     pixels.size());
  }
  return image;
}

#ifdef AVEN_CORE_BRIDGE
CefRefPtr<CefImage> PageActionsIcon(cef_color_t color) {
  constexpr int kSize = 16;
  auto image = CefImage::CreateImage();
  for (const int scale : {1, 2}) {
    const int size = kSize * scale;
    std::vector<uint8_t> pixels(size * size * 4);
    for (int y = 0; y < size; ++y) {
      for (int x = 0; x < size; ++x) {
        const int row = y / scale;
        const int column = x / scale;
        constexpr std::array kThumb = {5, 10, 4};
        const bool track = row >= 3 && row <= 11 && (row - 3) % 4 == 0 &&
                           column >= 2 && column <= 13;
        bool thumb = false;
        for (size_t line = 0; line < kThumb.size(); ++line) {
          thumb |= std::abs(row - static_cast<int>(3 + 4 * line)) <= 1 &&
                   std::abs(column - kThumb[line]) <= 1;
        }
        auto* pixel = &pixels[(y * size + x) * 4];
        pixel[0] = CefColorGetR(color);
        pixel[1] = CefColorGetG(color);
        pixel[2] = CefColorGetB(color);
        pixel[3] = track || thumb ? 255 : 0;
      }
    }
    image->AddBitmap(scale, size, size, CEF_COLOR_TYPE_RGBA_8888,
                     CEF_ALPHA_TYPE_POSTMULTIPLIED, pixels.data(),
                     pixels.size());
  }
  return image;
}
#endif

class FaviconDownload final : public CefDownloadImageCallback {
 public:
  explicit FaviconDownload(
      base::OnceCallback<void(CefRefPtr<CefImage>)> finished)
      : finished_(std::move(finished)) {}

  void OnDownloadImageFinished(const CefString&,
                               int status,
                               CefRefPtr<CefImage> image) override {
    if (image && !image->IsEmpty() && (status == 0 || status == 200))
      std::move(finished_).Run(image);
  }

 private:
  base::OnceCallback<void(CefRefPtr<CefImage>)> finished_;
  IMPLEMENT_REFCOUNTING(FaviconDownload);
};

enum Action {
  kNew = 1,
  kLocation,
  kBack,
  kForward,
  kReload,
  kClose,
  kFind,
  kFindNext,
  kFindPrevious,
  kFindClose,
  kFindInput,
  kFindCount,
  kFindPanel,
  kDownloads,
  kDownloadsBack,
  kDownloadsList,
  kDownloadsTitle,
  kDownloadRow,
  kDownloadPause,
  kDownloadResume,
  kDownloadCancel,
  kDevTools,
  kNewWindow,
  kNewGlance,
  kNewPrivateWindow,
  kDismiss,
  kSubmit,
  kToggleSidebar,
  kSwapSidebarSide,
  kInput,
  kMinimize,
  kMaximize,
  kCloseWindow,
  kEmptyTitle,
  kEmptyPage,
  kEmptyControls,
  kEmptyGlobe,
  kSidebarHeader,
  kWindowControls,
  kBrowserToolbar,
  kAppMenu,
  kReopenLastClosed,
  kCommandPanel,
  kUnloadPanel,
  kUnloadMessage,
  kStayOnPage,
  kLeavePage,
  kTabList,
  kSidebarPanel,
  kWorkspaceFooter,
  kWorkspaceFooterSpaces,
  kWorkspaceCreate,
  kSplitSidebarRow,
  kWorkspaceEssentials,
  kWorkspaceDivider,
  kWorkspaceEditor,
  kWorkspaceInput,
  kWorkspaceCancel,
  kWorkspaceSave,
  kWorkspaceStatus,
  kWorkspaceSymbol,
  kWorkspaceTint,
  kWorkspaceOpacity,
  kSpaceAutomatic,
  kSpaceLight,
  kSpaceDark,
  kPageLayer,
  kAddSplit,
  kQuickViewClose,
  kQuickViewOrigin,
  kSettings,
  kSpaceIdentity,
  kSpaceTheme,
  kSpaceHue,
  kSpaceSaturation,
  kSpaceSpread,
  kSpaceAddColor,
  kSpaceRemoveColor,
  kSpaceTintPreset,
  kSpaceGradientPreset = kSpaceTintPreset + 13,
  kTab = 100,
#ifdef AVEN_CORE_BRIDGE
  kRecentForward = 400000,
  kRecentBackward,
  kRecentBackquote,
  kRecentDismiss,
  kRecentHeading,
  kRecentRow,
  kArchiveBack,
  kArchiveSearch,
  kArchiveStatus,
  kArchiveList,
  kArchiveRail,
  kArchiveHint,
  kArchiveRailTitle,
  kArchiveTitle,
  kArchivePrevious,
  kArchiveNext,
  kArchivePageNumber,
  kArchiveRow,
  kQuickViewPromote,
  kQuickViewStatus,
  kSpaceIconPreset,
  kPageActions = kSpaceIconPreset + 12,
  kPageActionsDismiss,
  kPageActionsPanel,
  kPageZoomOut,
  kPageZoomReset,
  kPageZoomIn,
#endif
};

#ifdef AVEN_CORE_BRIDGE
static_assert(kSpaceTintPreset + kSpaceTints.size() == kSpaceGradientPreset);
static_assert(kSpaceGradientPreset + kSpaceGradients.size() <= kTab);
static_assert(kSpaceIconPreset + kSpaceIcons.size() < kAppMenuCommandBase);
static_assert(kSpaceIconPreset + kSpaceIcons.size() == kPageActions);
constexpr int kWorkspaceMenuBase = 1;
constexpr int kNavigationShortcutBase = 300000;
struct ShortcutBinding {
  int key;
  bool control;
  bool alt;
  bool shift;
  NavigationShortcut shortcut;
  int ordinal = 0;
};
constexpr auto kNavigationShortcuts = [] {
  std::array<ShortcutBinding, 22> bindings{};
  for (int index = 0; index < 9; ++index) {
    bindings[index] = {'1' + index,
                       true,
                       false,
                       false,
                       index == 8 ? NavigationShortcut::kLastTab
                                  : NavigationShortcut::kNumberedTab,
                       index == 8 ? 0 : index + 1};
    bindings[9 + index] = {
        '1' + index, true, false, true, NavigationShortcut::kNumberedSpace,
        index + 1};
  }
  bindings[18] = {38, true, true, false, NavigationShortcut::kPreviousTab};
  bindings[19] = {40, true, true, false, NavigationShortcut::kNextTab};
  bindings[20] = {37, true, true, false, NavigationShortcut::kPreviousSpace};
  bindings[21] = {39, true, true, false, NavigationShortcut::kNextSpace};
  return bindings;
}();
#endif
constexpr int kWorkspaceButtonBase = 100000;
constexpr int kCommandResultBase = 200000;

std::filesystem::path DataRoot() {
  const char* data_home = std::getenv("XDG_DATA_HOME");
  const char* home = std::getenv("HOME");
  return (data_home && *data_home
              ? std::filesystem::path(data_home)
              : std::filesystem::path(home ? home : "/tmp") / ".local/share") /
         "AvenPrototype";
}

struct Tab {
  CefRefPtr<CefBrowserView> view;
  CefRefPtr<CefPanel> container;
  CefRefPtr<CefLabelButton> row;
  CefRefPtr<CefLabelButton> close;
  CefRefPtr<CefImage> favicon;
  std::string url;
  std::string title;
  int browser_id = 0;
  uint64_t favicon_generation = 0;
  bool detaching = false;
#ifdef AVEN_CORE_BRIDGE
  std::string workspace_id;
  std::string profile_id;
  uint64_t document_generation = 0;
  std::string document_frame;
  std::string document_url;
  bool document_loaded = false;
#endif
};

class AvenWindow;

class BrowserProcess final : public CefClient,
                             public CefBrowserViewDelegate,
                             public CefDisplayHandler,
                             public CefDownloadHandler,
                             public CefFindHandler,
                             public CefFocusHandler,
                             public CefJSDialogHandler,
                             public CefLoadHandler,
                             public CefLifeSpanHandler
#ifdef AVEN_CORE_BRIDGE
    ,
                             public CefInputHandler,
                             public CefRequestHandler
#endif
{
 public:
#ifdef AVEN_CORE_BRIDGE
  BrowserProcess(Workspace workspace, std::string default_profile)
      : workspace(std::move(workspace)),
        profiles(DataRoot()),
        default_profile_(std::move(default_profile)) {
    profiles.SetDefault(default_profile_);
  }

  std::optional<Workspace> workspace;
  ProfileContexts profiles;
#else
  BrowserProcess() = default;
#endif
  std::vector<Tab> tabs;
  BrowserCallbackHosts<AvenWindow> hosts;

  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
#ifdef AVEN_CORE_BRIDGE
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefInputHandler> GetInputHandler() override { return this; }
#endif

  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }
  void OnBrowserCreated(CefRefPtr<CefBrowserView> view,
                        CefRefPtr<CefBrowser> browser) override;

  bool CanDownload(CefRefPtr<CefBrowser> browser,
                   const CefString& url,
                   const CefString& method) override;
  bool OnBeforeDownload(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDownloadItem> item,
                        const CefString& suggested_name,
                        CefRefPtr<CefBeforeDownloadCallback> callback) override;
  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefDownloadItem> item,
                         CefRefPtr<CefDownloadItemCallback> callback) override;
  void OnFindResult(CefRefPtr<CefBrowser> browser,
                    int identifier,
                    int count,
                    const CefRect& selection,
                    int ordinal,
                    bool final_update) override;
#ifdef AVEN_CORE_BRIDGE
  bool OnPreMouseEvent(CefRefPtr<CefBrowser> browser,
                       const CefMouseInputEvent& event) override;
  bool OnPreKeyboardEvent(CefRefPtr<CefBrowser> browser,
                          const CefKeyboardInputEvent& event,
                          const CefInputEventContext& context,
                          bool* is_keyboard_shortcut) override;
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& url,
                        cef_window_open_disposition_t disposition,
                        bool user_gesture) override;
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override;
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                 TerminationStatus status,
                                 int error_code,
                                 const CefString& error_string) override;
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int popup_id,
                     const CefString& url,
                     const CefString& frame_name,
                     cef_window_open_disposition_t disposition,
                     bool user_gesture,
                     const CefPopupFeatures& features,
                     CefWindowInfo& window_info,
                     CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override;
#endif
  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString& message,
                            bool is_reload,
                            CefRefPtr<CefJSDialogCallback> callback) override;
  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override;
  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override;
  void OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                          const std::vector<CefString>& urls) override;
  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override;
  void OnLoadStart(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   TransitionType transition) override;
  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int http_status) override;
  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode code,
                   const CefString& text,
                   const CefString& url) override;
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool loading,
                            bool can_go_back,
                            bool can_go_forward) override;
  void OnGotFocus(CefRefPtr<CefBrowser> browser) override;
  bool DoClose(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

#ifdef AVEN_CORE_BRIDGE
  bool OpenChild(AvenWindow& source, const std::string& tab_id = {});
  void OpenGlance(AvenWindow& source);
  bool HasGlance(AvenWindow& source) const;
  void PrepareProfileContext(const std::string& id,
                             GlanceWindow::ReadyContext ready);
  void CompleteProfileContextRequests(const std::string& id);
  const char* PrivateBrowsingUnavailableReason(const AvenWindow& source) const;
  void OpenPrivate(AvenWindow& source);
  void WindowCreated(AvenWindow& host);
  void WindowDestroyed(AvenWindow& host);
  bool HasChildren() const;
  bool HasSiblingWindows() const;
  void DisplaySelected(AvenWindow& host);
  void MovePage(Tab& tab, AvenWindow& target);
  void PublishWorkspace(AvenWindow& source);
  void CloseRegularWindow(AvenWindow& host);
  bool IsHiddenPrimary(const AvenWindow& host) const;
#endif
  void FinishPrimary();

 private:
#ifdef AVEN_CORE_BRIDGE
  void RestoreParkedPrimary();
  bool VerifyPrivateContext(CefRefPtr<CefRequestContext> context) const;
  const std::string default_profile_;
  CefRefPtr<PrivateBrowserWindow> private_window_;
  std::map<AvenWindow*, CefRefPtr<GlanceWindow>> glances_;
  std::map<std::string, std::vector<GlanceWindow::ReadyContext>>
      profile_context_requests_;
  AvenWindow* primary_ = nullptr;
  std::vector<AvenWindow*> children_;
  bool primary_hidden_ = false;
  bool moving_page_ = false;
#endif
  IMPLEMENT_REFCOUNTING(BrowserProcess);
};

class AvenWindow : public CefWindowDelegate,
                   public CefButtonDelegate,
                   public CefTextfieldDelegate,
                   public CefMenuModelDelegate {
 public:
  AvenWindow(std::string first_url, CefRefPtr<BrowserProcess> process)
      : process_(std::move(process)),
        tabs_(process_->tabs),
        first_url_(std::move(first_url))
#ifdef AVEN_CORE_BRIDGE
        ,
        workspace_(process_->workspace),
        profiles_(process_->profiles)
#endif
  {
  }

#ifdef AVEN_CORE_BRIDGE
  AvenWindow(CefRefPtr<BrowserProcess> process,
             RegularWindow child,
             bool command_on_open)
      : process_(std::move(process)),
        tabs_(process_->tabs),
        workspace_(process_->workspace),
        profiles_(process_->profiles),
        child_(std::move(child)),
        command_on_open_(command_on_open) {}
#endif

  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }
  bool IsFrameless(CefRefPtr<CefWindow>) override { return true; }

  CefSize GetPreferredSize(CefRefPtr<CefView> view) override {
    switch (const int id = view->GetID()) {
      case 0:
        return {appearance::kInitialWindowWidth,
                appearance::kInitialWindowHeight};
      case kSidebarHeader:
        return {1, appearance::kSidebarHeaderHeight};
      case kBrowserToolbar:
        return {1, kBrowserToolbarHeight};
      case kSidebarPanel:
        return {sidebar_width_, 1};
      case kWindowControls:
        return {kWindowControlsWidth, appearance::kSidebarHeaderButtonSize};
      case kEmptyControls:
        return {270, 116};
      case kEmptyGlobe:
        return {270, 34};
      case kInput:
        return {1, 40};
      case kWorkspaceFooter:
        return {1, appearance::kSidebarFooterReservedHeight};
      case kWorkspaceFooterSpaces:
        return {1, 28};
      case kWorkspaceCreate:
        return {28, 28};
      case kSplitSidebarRow:
        return {1, appearance::kTabRowHeight};
      case kWorkspaceEssentials:
        return {1, 52};
      case kWorkspaceDivider:
        return {1, 1};
      case kWorkspaceInput:
        return {1, 40};
      case kDownloads:
        return {28, 28};
      case kDownloadRow:
        return {1, 40};
      case kDownloadPause:
      case kDownloadResume:
      case kDownloadCancel:
        return {86, 30};
      case kQuickViewClose:
        return {62, 24};
      case kQuickViewOrigin:
        return {1, 24};
#ifdef AVEN_CORE_BRIDGE
      case kQuickViewPromote:
        return {88, 24};
      case kQuickViewStatus:
        return {1, 30};
      case kArchiveSearch:
      case kArchiveStatus:
      case kArchivePageNumber:
        return {1, 38};
      case kArchivePrevious:
      case kArchiveNext:
        return {36, 38};
      case kArchiveBack:
        return {1, 36};
      case kArchiveRail:
        return {kArchiveRailWidth, 1};
      case kArchiveRailTitle:
        return {1, 74};
      case kArchiveHint:
        return {archive_.hint_width, 1};
      case kArchiveTitle:
        return {1, appearance::kTabRowHeight};
      case kArchiveRow:
        return {1, kArchiveRowHeight};
      case kWorkspaceStatus:
        return {1, 30};
#endif
      case kLocation:
        return {1, appearance::kAddressHeight};
      case kSubmit:
        return {1, appearance::kCommandBarRowHeight};
      case kMinimize:
      case kMaximize:
      case kCloseWindow:
      case kBack:
      case kForward:
      case kReload:
      case kToggleSidebar:
        return {kSidebarButtonWidth, appearance::kSidebarHeaderButtonSize};
      default:
        if (id >= kCommandResultBase)
          return {1, appearance::kCommandBarRowHeight};
#ifdef AVEN_CORE_BRIDGE
        if (id >= kWorkspaceButtonBase) {
          const auto action = workspace_actions_.find(id);
          if (action != workspace_actions_.end()) {
            const auto& details = action->second;
            if (details.command == WorkspaceAction::kSelectSpace ||
                details.type == WorkspaceButtonType::kCreateMenu) {
              return {28, 28};
            }
            if (details.type == WorkspaceButtonType::kMenu ||
                details.type == WorkspaceButtonType::kCloseTab) {
              return {26, appearance::kTabRowHeight};
            }
          }
          return {1, appearance::kTabRowHeight};
        }
#endif
        return id >= kTab ? CefSize(id % 2 ? kCloseTabWidth : 1,
                                    appearance::kTabRowHeight)
                          : CefSize(1, appearance::kTabRowHeight);
    }
  }

  CefSize GetMinimumSize(CefRefPtr<CefView> view) override {
    return view->GetID() == 0 ? CefSize(appearance::kMinimumWindowWidth,
                                        appearance::kMinimumWindowHeight)
                              : CefSize();
  }

  bool GetLinuxWindowProperties(CefRefPtr<CefWindow>,
                                CefLinuxWindowProperties& properties) override {
    CefString(&properties.wayland_app_id) = "aven-prototype";
    CefString(&properties.wm_class_class) = "Aven";
    return true;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window_ = window;
    process_->hosts.AddWindow(this, window_.get());
#ifdef AVEN_CORE_BRIDGE
    process_->WindowCreated(*this);
    window_->SetTitle(child_ ? "Aven — New Window" : "Aven");
#else
    window_->SetTitle("Aven");
#endif
    auto window_layout = Box(window_, false, {}, 0);
    BuildBrowserToolbar();
    browser_body_ = CefPanel::CreatePanel(nullptr);
    window_->AddChildView(browser_body_);
    window_layout->SetFlexForView(browser_body_, 1);
    auto body_layout =
        Box(browser_body_, true, {}, appearance::kSidebarDividerWidth);
    BuildSidebar();
    page_.Mount(browser_body_, this, kPageLayer);
    body_layout->SetFlexForView(page_.view(), 1);
    BuildEmptyPage();
    BuildDownloads();
    BuildFindBar();
#ifdef AVEN_CORE_BRIDGE
    if (workspace_)
      BuildPageActions();
#endif
    BuildCommandBar();
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      BuildArchive();
      window_layout->SetFlexForView(archive_.view, 1);
      BuildQuickView();
      BuildRecentTabs();
    }
#endif
    BuildUnloadPrompt();
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      BuildWorkspaceEditor();
      split_placeholder_ = CefLabelButton::CreateLabelButton(this, "Add a Tab");
      split_placeholder_->SetFontList("Sans, 13px");
      split_placeholder_->SetHorizontalAlignment(
          CEF_HORIZONTAL_ALIGNMENT_CENTER);
      split_placeholder_->SetAccessibleName("");
      split_placeholder_->SetFocusable(false);
      split_placeholder_->SetInkDropEnabled(false);
      split_placeholder_->SetEnabled(false);
      split_placeholder_->SetVisible(false);
      page_.AddPlaceholder(split_placeholder_);
      RefreshWorkspace();
    }
#endif
    for (const auto [id, key] :
         std::vector<std::pair<int, int>>{{kNew, 'T'},
                                          {kLocation, 'L'},
                                          {kClose, 'W'},
                                          {kFind, 'F'},
                                          {kFindNext, 'G'},
                                          {kReload, 'R'},
                                          {kToggleSidebar, 'S'},
                                          {kDevTools, 123}}) {
      window_->SetAccelerator(id, key, false, id != kDevTools, false, true);
    }
    window_->SetAccelerator(kSwapSidebarSide, 'S', true, true, false, true);
    window_->SetAccelerator(kFindPrevious, 'G', true, true, false, true);
    window_->SetAccelerator(kDownloads, 'J', true, true, false, true);
#ifdef AVEN_CORE_BRIDGE
    window_->SetAccelerator(kAddSplit, 187, true, true, false, true);
    if (workspace_) {
      window_->SetAccelerator(kNewWindow, 'N', false, true, false, true);
      window_->SetAccelerator(kNewGlance, 'N', false, true, true, true);
      window_->SetAccelerator(kNewPrivateWindow, 'N', true, true, false, true);
    }
    if (workspace_ && !child_) {
      window_->SetAccelerator(kReopenLastClosed, 'T', true, true, false, true);
      window_->SetAccelerator(kSettings, 188, false, true, false, true);
      window_->SetAccelerator(kRecentForward, 9, false, true, false, true);
      window_->SetAccelerator(kRecentBackward, 9, true, true, false, true);
      window_->SetAccelerator(kRecentBackquote, 192, false, true, false, true);
    }
    for (size_t index = 0; index < kNavigationShortcuts.size(); ++index) {
      const auto& binding = kNavigationShortcuts[index];
      window_->SetAccelerator(kNavigationShortcutBase + index, binding.key,
                              binding.shift, binding.control, binding.alt,
                              true);
    }
#endif
    RefreshTheme();
    window_->Show();
#ifdef AVEN_CORE_BRIDGE
    if (child_) {
      if (command_on_open_) {
        Run(kNew);
      } else {
        AttachSelectedWorkspaceTab(true, true);
      }
      return;
    }
#endif
    if (!first_url_.empty())
      Add(first_url_);
#ifdef AVEN_CORE_BRIDGE
    else if (workspace_)
      AttachSelectedWorkspaceTab();
#endif
    Update();
  }

  void OnWindowBoundsChanged(CefRefPtr<CefWindow>, const CefRect&) override {
    Layout();
#ifdef AVEN_CORE_BRIDGE
    RenderRecentTabs();
#endif
  }

  void OnThemeChanged(CefRefPtr<CefView> view) override {
    if (command_.overlay && window_ && view->IsSame(window_))
      RefreshTheme();
  }

  bool CanClose(CefRefPtr<CefWindow>) override {
#ifdef AVEN_CORE_BRIDGE
    DismissPageActions(false);
    if (child_ || process_->HasSiblingWindows()) {
      if (!closing_ && !unload_callback_) {
        CefPostTask(TID_UI, base::BindOnce(&AvenWindow::CloseSiblingWindow,
                                           CefRefPtr<AvenWindow>(this)));
      }
      return window_close_approved_;
    }
#endif
    bool has_pages = !tabs_.empty();
#ifdef AVEN_CORE_BRIDGE
    has_pages = has_pages || !quick_view_.id.empty();
#endif
    if (window_close_approved_ || !has_pages)
      return true;
    if (closing_ || unload_callback_)
      return false;
#ifdef AVEN_CORE_BRIDGE
    DismissRecentTabs(false);
    DismissArchive(false);
#endif
    closing_ = true;
    CefPostTask(TID_UI, base::BindOnce(&AvenWindow::CloseNextForWindow,
                                       CefRefPtr<AvenWindow>(this)));
    return false;
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow>) override {
    process_->hosts.RemoveWindow(this);
#ifdef AVEN_CORE_BRIDGE
    process_->WindowDestroyed(*this);
    if (auto settings = std::move(settings_window_))
      settings->CloseForParent();
#endif
    window_ = nullptr;
    browser_toolbar_ = browser_body_ = sidebar_ = tab_list_ = nullptr;
    controls_ = empty_page_ = empty_controls_ = nullptr;
    app_menu_ = nullptr;
    app_menu_focus_ = nullptr;
    command_ = {};
    unload_prompt_ = {};
    unload_callback_ = nullptr;
#ifdef AVEN_CORE_BRIDGE
    workspace_sidebar_ = {};
    page_actions_ = {};
    recent_tabs_ = {};
    archive_ = {};
    if (!quick_view_.id.empty() && quick_view_.close_token.empty()) {
      workspace_->DiscardQuickView(quick_view_.id, quick_view_.page_instance);
      quick_view_.id.clear();
    }
    auto preview = std::move(quick_view_.page);
    quick_view_.panel = nullptr;
    quick_view_.scrim = quick_view_.origin = quick_view_.close = nullptr;
    quick_view_.overlay = quick_view_.scrim_overlay = nullptr;
    preview = nullptr;
    workspace_editor_ = {};
    workspace_status_ = nullptr;
    restore_status_ = nullptr;
    restore_status_panel_ = nullptr;
    restore_status_overlay_ = nullptr;
    workspace_actions_.clear();
    workspace_menu_actions_.clear();
    app_menu_selections_.clear();
    command_session_.reset();
    split_placeholder_ = nullptr;
    command_rows_.clear();
    command_result_buttons_.clear();
    command_result_list_ = nullptr;
    command_scroll_ = nullptr;
#endif
    page_ = {};
    find_bar_ = {};
    downloads_view_ = {};
    downloads_.clear();
    detached_downloads_.clear();
    scroll_ = nullptr;
    back_ = forward_ = reload_ = location_ = add_ = empty_ = nullptr;
    minimize_ = maximize_ = window_close_ = toggle_sidebar_ = empty_title_ =
        nullptr;
#ifdef AVEN_CORE_BRIDGE
    if (child_) {
      child_.reset();
      return;
    }
#endif
    process_->FinishPrimary();
  }

  bool CanDownload(CefRefPtr<CefBrowser> browser,
                   const CefString& url,
                   const CefString&) {
    if (!window_ || closing_ || !browser)
      return false;
    const auto* tab = Find(browser);
    const auto address = aven::ValidateHttpURL(url.ToString());
    if (!tab || address.empty())
      return false;
#ifdef AVEN_CORE_BRIDGE
    if (workspace_ &&
        !AllowWorkspaceNavigation(address, tab->profile_id, tab->workspace_id))
      return false;
#endif
    return true;
  }

  bool OnBeforeDownload(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDownloadItem> item,
                        const CefString& suggested_name,
                        CefRefPtr<CefBeforeDownloadCallback> callback) {
    if (!item->IsValid() || !CanDownload(browser, item->GetURL(), {}))
      return true;
    const auto key = DownloadKey(browser, item->GetId());
    if (!key || downloads_.contains(*key))
      return true;
    const auto path =
        DownloadDestination(DataRoot(), suggested_name.ToString());
    const auto transfer_id = ++next_download_transfer_id_;
#ifdef AVEN_CORE_BRIDGE
    const auto source = item->GetURL().ToString();
    const auto mime = item->GetMimeType().ToString();
    const auto path_text = path.string();
    const auto file_name = path.empty()
                               ? std::string("Download could not be saved")
                               : path.filename().string();
    if (!download_records_.Update({transfer_id, key->first, file_name,
                                   path_text, source, mime,
                                   path.empty() ? AVEN_DOWNLOAD_INTERRUPTED
                                                : AVEN_DOWNLOAD_RUNNING})) {
      return true;
    }
    auto native =
        NativeDownload{transfer_id, browser->GetIdentifier(), nullptr};
    native.active = !path.empty();
    downloads_.emplace(*key, std::move(native));
#else
    if (path.empty()) {
      downloads_.emplace(
          *key, NativeDownload{transfer_id, browser->GetIdentifier(),
                               "Download could not be saved",
                               NativeDownload::State::kInterrupted, -1, false});
      UpdateDownloads();
      return true;
    }
    downloads_.emplace(*key,
                       NativeDownload{transfer_id, browser->GetIdentifier(),
                                      path.filename().string()});
#endif
    UpdateDownloads();
    if (!path.empty())
      callback->Continue(path.string(), false);
    return true;
  }

  bool OwnsDownload(CefRefPtr<CefBrowser> browser, uint32_t item_id) const {
    const auto key = DownloadKey(browser, item_id);
    if (!key)
      return false;
    const auto found = downloads_.find(*key);
    return found != downloads_.end() &&
           found->second.browser_id == browser->GetIdentifier();
  }

  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefDownloadItem> item,
                         CefRefPtr<CefDownloadItemCallback> callback) {
    if (!window_ || !item->IsValid())
      return;
    const auto key = DownloadKey(browser, item->GetId());
    if (!key)
      return;
    const auto found = downloads_.find(*key);
    if (found == downloads_.end())
      return;
    auto& download = found->second;
    if (!browser || download.browser_id != browser->GetIdentifier())
      return;
    download.active = item->IsInProgress();
#ifdef AVEN_CORE_BRIDGE
    const auto state = item->IsComplete()      ? AVEN_DOWNLOAD_COMPLETE
                       : item->IsCanceled()    ? AVEN_DOWNLOAD_CANCELLED
                       : item->IsInterrupted() ? AVEN_DOWNLOAD_INTERRUPTED
                                               : AVEN_DOWNLOAD_RUNNING;
    const auto reason = item->GetInterruptReason();
    const bool blocked =
        reason == CEF_DOWNLOAD_INTERRUPT_REASON_FILE_VIRUS_INFECTED ||
        reason == CEF_DOWNLOAD_INTERRUPT_REASON_FILE_BLOCKED ||
        reason == CEF_DOWNLOAD_INTERRUPT_REASON_FILE_SECURITY_CHECK_FAILED;
    download.callback = nullptr;
    if (!download_records_.Update({download.transfer_id,
                                   key->first,
                                   {},
                                   {},
                                   {},
                                   {},
                                   state,
                                   item->GetReceivedBytes(),
                                   item->GetTotalBytes(),
                                   item->GetCurrentSpeed(),
                                   item->IsPaused(),
                                   false,
                                   blocked})) {
      return;
    }
    if (download.active && !blocked &&
        !detached_downloads_.contains(download.transfer_id)) {
      download.callback = std::move(callback);
    }
#else
    download.percent = item->GetPercentComplete();
    download.state = item->IsComplete()   ? NativeDownload::State::kComplete
                     : item->IsCanceled() ? NativeDownload::State::kCancelled
                     : item->IsInterrupted()
                         ? NativeDownload::State::kInterrupted
                         : NativeDownload::State::kRunning;
#endif
    UpdateDownloads();
  }

  void OnFindResult(CefRefPtr<CefBrowser> browser,
                    int identifier,
                    int count,
                    const CefRect&,
                    int ordinal,
                    bool final_update) {
    if (!find_bar_.overlay || !find_bar_.overlay->IsVisible() ||
        browser->GetIdentifier() != find_bar_.browser_id ||
        find_bar_.query.empty() || identifier < find_bar_.result_id) {
      return;
    }
    find_bar_.result_id = identifier;
    if (count >= 0)
      find_bar_.total = count;
    if (ordinal >= 0)
      find_bar_.ordinal = ordinal;
    UpdateFindCount();
    if (final_update && find_bar_.activate_initial) {
      find_bar_.activate_initial = false;
      if (find_bar_.total > 0 && find_bar_.ordinal == 0)
        browser->GetHost()->Find(find_bar_.query, find_bar_.forward, false,
                                 true);
    }
  }
#ifdef AVEN_CORE_BRIDGE
  bool OnPreMouseEvent(CefRefPtr<CefBrowser> browser,
                       const CefMouseInputEvent& event) {
    if (!window_ || !workspace_)
      return false;
    constexpr uint32_t kKeyboardModifiers =
        CEF_EVENTFLAG_SHIFT_DOWN | CEF_EVENTFLAG_CONTROL_DOWN |
        CEF_EVENTFLAG_ALT_DOWN | CEF_EVENTFLAG_COMMAND_DOWN |
        CEF_EVENTFLAG_ALTGR_DOWN;
    const auto current = Current();
    if (event.type == CEF_MOUSE_EVENT_MOVE)
      return false;
    if (event.type != CEF_MOUSE_EVENT_UP)
      quick_view_click_.reset();
    if (browser && current && event.button == CEF_MOUSE_BUTTON_LEFT &&
        event.pointer_type == CEF_POINTER_TYPE_MOUSE &&
        (event.modifiers & kKeyboardModifiers) == CEF_EVENTFLAG_SHIFT_DOWN &&
        browser->IsSame(current) && quick_view_.id.empty()) {
      const auto frame = browser->GetFocusedFrame();
      if (frame && frame->IsMain()) {
        const auto now = std::chrono::steady_clock::now();
        const auto id = browser->GetIdentifier();
        const auto frame_id = frame->GetIdentifier().ToString();
        if (event.type == CEF_MOUSE_EVENT_DOWN) {
          quick_view_click_ =
              QuickViewClick{id, frame_id, now, event.x, event.y};
        } else if (event.type == CEF_MOUSE_EVENT_UP && quick_view_click_ &&
                   quick_view_click_->browser == id &&
                   quick_view_click_->frame == frame_id &&
                   std::hypot(event.x - quick_view_click_->x,
                              event.y - quick_view_click_->y) <= 2.0) {
          quick_view_click_->at = now;
          quick_view_click_->released = true;
        } else {
          quick_view_click_.reset();
        }
        return false;
      }
    }
    quick_view_click_.reset();
    return false;
  }

  bool OnPreKeyboardEvent(CefRefPtr<CefBrowser> browser,
                          const CefKeyboardInputEvent& event,
                          const CefInputEventContext&,
                          bool*) {
    if (event.type == CEF_KEY_EVENT_RAWKEYDOWN)
      quick_view_click_.reset();
    if (HandleReopenKey(event))
      return true;
    constexpr uint32_t kModifiers =
        CEF_EVENTFLAG_CONTROL_DOWN | CEF_EVENTFLAG_SHIFT_DOWN |
        CEF_EVENTFLAG_ALT_DOWN | CEF_EVENTFLAG_COMMAND_DOWN |
        CEF_EVENTFLAG_ALTGR_DOWN;
    if (workspace_ && !child_ && event.type == CEF_KEY_EVENT_RAWKEYDOWN &&
        event.windows_key_code == 188 &&
        (event.modifiers & kModifiers) == CEF_EVENTFLAG_CONTROL_DOWN) {
      if (!(event.modifiers & CEF_EVENTFLAG_IS_REPEAT))
        CefPostTask(TID_UI, base::BindOnce(&AvenWindow::ShowSettings,
                                           CefRefPtr<AvenWindow>(this)));
      return true;
    }
    if (HandleRecentKey(event))
      return true;
    if (!IsQuickView(browser) || event.type != CEF_KEY_EVENT_RAWKEYDOWN ||
        unload_callback_) {
      return false;
    }
    if (event.windows_key_code != 27)
      return false;
    if (event.modifiers & CEF_EVENTFLAG_IS_REPEAT)
      return true;
    RequestQuickViewClose();
    return true;
  }

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& target_url,
                        cef_window_open_disposition_t disposition,
                        bool user_gesture) {
    if (IsQuickView(browser))
      return disposition != CEF_WOD_CURRENT_TAB;
    if (MaybeOpenQuickView(browser, frame, target_url, disposition,
                           user_gesture))
      return true;
    if (disposition != CEF_WOD_NEW_WINDOW || !frame || !frame->IsMain())
      return false;
    return AddPopupFromTab(browser, target_url, user_gesture);
  }

  void OnWindowActivationChanged(CefRefPtr<CefWindow>, bool active) override {
    const auto generation = ++activation_generation_;
    UpdatePageActions();
    if (active && workspace_ && command_.overlay && process_->HasChildren()) {
      CefPostTask(
          TID_UI,
          base::BindOnce(
              [](CefRefPtr<AvenWindow> host, uint64_t expected) {
                if (!host->window_ || host->activation_generation_ != expected)
                  return;
                host->process_->DisplaySelected(*host);
                if (host->store_.command_bar_presented())
                  host->command_.input->RequestFocus();
              },
              CefRefPtr<AvenWindow>(this), generation));
    } else if (!active) {
      DismissPageActions(false);
      quick_view_click_.reset();
      if (archive_.pending && !archive_.pending->archive_generation)
        CancelDirectArchiveRestore();
      DismissRecentTabs(false);
    }
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool,
                      bool) {
    if (!frame->IsMain() || !workspace_)
      return false;
    if (IsQuickView(browser)) {
      const auto context = profiles_.Find(quick_view_.profile);
      return !context ||
             !context->IsSame(browser->GetHost()->GetRequestContext()) ||
             !AllowQuickViewNavigation(request->GetURL().ToString());
    }
    auto* tab = Find(browser);
    if (!tab) {
      const auto view = CefBrowserView::GetForBrowser(browser);
      if (view)
        OnBrowserCreated(view, browser);
      tab = Find(browser);
    }
    if (!tab)
      return true;
    const auto context = profiles_.Find(tab->profile_id);
    const bool allowed =
        context && context->IsSame(browser->GetHost()->GetRequestContext()) &&
        AllowWorkspaceNavigation(request->GetURL().ToString(), tab->profile_id,
                                 tab->workspace_id);
    if (allowed)
      InvalidatePageActionsDocument(*tab);
    return !allowed;
  }

  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser) {
    if (auto* tab = Find(browser))
      InvalidatePageActionsDocument(*tab);
  }

  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int,
                     const CefString& target_url,
                     const CefString&,
                     cef_window_open_disposition_t disposition,
                     bool user_gesture,
                     const CefPopupFeatures&,
                     CefWindowInfo&,
                     CefRefPtr<CefClient>&,
                     CefBrowserSettings&,
                     CefRefPtr<CefDictionaryValue>&,
                     bool*) {
    if (!workspace_)
      return false;
    if (IsQuickView(browser) || MaybeOpenQuickView(browser, frame, target_url,
                                                   disposition, user_gesture))
      return true;
    AddPopupFromTab(browser, target_url, user_gesture);
    return true;
  }
#endif

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString&,
                            bool is_reload,
                            CefRefPtr<CefJSDialogCallback> callback) {
    if (unload_callback_) {
      callback->Continue(false, {});
      return true;
    }
    if (store_.command_bar_presented())
      Dismiss();
    if (downloads_view_.panel->IsVisible())
      ToggleDownloads();
    DismissFind(false);
#ifdef AVEN_CORE_BRIDGE
    DismissPageActions(false);
    DismissArchive(false);
    if (workspace_ && workspace_editor_.overlay->IsVisible())
      DismissWorkspaceEditor();
    if (recent_tabs_.session) {
      recent_tabs_.panel->SetEnabled(false);
      recent_tabs_.scrim->SetEnabled(false);
      recent_tabs_.overlay->SetVisible(false);
    }
#endif
    unload_browser_id_ = browser->GetIdentifier();
    unload_callback_ = callback;
    CefURLParts parts;
    const auto url = browser->GetMainFrame()->GetURL();
    const auto host = CefParseURL(url, parts) && parts.host.length
                          ? CefString(&parts.host).ToString()
                          : std::string("This page");
    unload_prompt_.message->SetText(host + " may have unsaved changes.");
    unload_prompt_.accept->SetText(is_reload ? "Reload" : "Leave Page");
    unload_prompt_.accept->SetAccessibleName(is_reload ? "Reload"
                                                       : "Leave Page");
    unload_prompt_.scrim->SetBackgroundColor(CefColorSetARGB(48, 0, 0, 0));
    unload_prompt_.panel->SetBackgroundColor(background_.command_bar);
    sidebar_->SetEnabled(false);
    page_.view()->SetEnabled(false);
    Layout();
    unload_prompt_.scrim_overlay->SetVisible(true);
    unload_prompt_.overlay->SetVisible(true);
    unload_prompt_.cancel->RequestFocus();
    return true;
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) {
    if (unload_callback_ && unload_browser_id_ == browser->GetIdentifier())
      DismissUnloadPrompt(false);
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) {
    if (!frame->IsMain())
      return;
#ifdef AVEN_CORE_BRIDGE
    if (IsQuickView(browser)) {
      quick_view_.committed_url = aven::ValidateHttpURL(url.ToString());
      SetQuickViewOrigin(quick_view_.committed_url);
      UpdateQuickViewPromotion();
      return;
    }
#endif
    if (auto* tab = Find(browser)) {
#ifdef AVEN_CORE_BRIDGE
      if (workspace_ && !tab->document_url.empty() &&
          tab->document_url != url.ToString()) {
        InvalidatePageActionsDocument(*tab);
      }
#endif
      if (tab->url != url.ToString()) {
        if (browser->GetIdentifier() == find_bar_.browser_id)
          DismissFind(false);
        ++tab->favicon_generation;
        tab->favicon = nullptr;
      }
      tab->url = url;
#ifdef AVEN_CORE_BRIDGE
      if (workspace_ && !closing_ && !tab->url.empty())
        SaveWorkspaceNavigation(*tab);
#endif
      Update();
    }
  }

  void OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                          const std::vector<CefString>& urls) {
    auto* tab = Find(browser);
    if (!tab || urls.empty())
      return;
    const auto generation = ++tab->favicon_generation;
    browser->GetHost()->DownloadImage(
        urls.front(), true, kFaviconSize, false,
        new FaviconDownload(base::BindOnce(
            [](CefRefPtr<AvenWindow> owner, int id, uint64_t generation,
               CefRefPtr<CefImage> icon) {
              auto* tab = owner->Find(id);
              if (tab && tab->favicon_generation == generation) {
                tab->favicon = icon;
                owner->Update();
              }
            },
            CefRefPtr<AvenWindow>(this), browser->GetIdentifier(),
            generation)));
  }

  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) {
#ifdef AVEN_CORE_BRIDGE
    if (IsQuickView(browser)) {
      quick_view_.title = title.ToString();
      return;
    }
#endif
    if (auto* tab = Find(browser)) {
      tab->title = title;
#ifdef AVEN_CORE_BRIDGE
      if (workspace_ && !closing_ && !tab->url.empty())
        SaveWorkspaceNavigation(*tab);
#endif
      Update();
    }
  }

  void OnLoadStart(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   CefLoadHandler::TransitionType) {
#ifdef AVEN_CORE_BRIDGE
    if (frame->IsMain() && IsQuickView(browser) && window_) {
      quick_view_.ready = false;
      quick_view_.load_failed = false;
      ShowQuickViewStatus({});
      UpdateQuickViewPromotion();
      return;
    }
    if (workspace_ && frame->IsMain()) {
      if (auto* tab = Find(browser)) {
        InvalidatePageActionsDocument(*tab);
        tab->document_frame = frame->GetIdentifier().ToString();
        tab->document_url = frame->GetURL().ToString();
      }
    }
#endif
    if (frame->IsMain() && browser->GetIdentifier() == find_bar_.browser_id)
      DismissFind(false);
  }

  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int http_status) {
#ifdef AVEN_CORE_BRIDGE
    if (frame->IsMain() && IsQuickView(browser) && window_) {
      quick_view_.committed_url =
          aven::ValidateHttpURL(frame->GetURL().ToString());
      quick_view_.ready = !quick_view_.load_failed;
      SetQuickViewOrigin(quick_view_.committed_url);
      UpdateQuickViewPromotion();
      if (window_->IsActive() && !unload_callback_ &&
          quick_view_.focus_on_load) {
        quick_view_.focus_on_load = false;
        FocusPage();
      }
      return;
    }
    if (workspace_ && frame->IsMain()) {
      if (auto* tab = Find(browser);
          tab && http_status >= 200 && http_status < 600 &&
          !tab->document_frame.empty() &&
          tab->document_frame == frame->GetIdentifier().ToString() &&
          tab->document_url == frame->GetURL().ToString()) {
        tab->document_loaded = true;
      }
      UpdatePageActions();
    }
#else
    (void)http_status;
#endif
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   CefLoadHandler::ErrorCode code,
                   const CefString&,
                   const CefString&) {
#ifdef AVEN_CORE_BRIDGE
    if (frame->IsMain() && IsQuickView(browser) && window_ &&
        code != ERR_ABORTED) {
      quick_view_.ready = false;
      quick_view_.load_failed = true;
      UpdateQuickViewPromotion();
      quick_view_.origin->SetText("Could not load Quick View");
      quick_view_.origin->SetAccessibleName("Could not load Quick View");
    }
    if (workspace_ && frame->IsMain()) {
      if (auto* tab = Find(browser))
        InvalidatePageActionsDocument(*tab);
    }
#endif
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool loading,
                            bool,
                            bool) {
#ifdef AVEN_CORE_BRIDGE
    if (IsQuickView(browser)) {
      UpdateQuickViewPromotion();
      return;
    }
    if (loading) {
      if (auto* tab = Find(browser))
        InvalidatePageActionsDocument(*tab);
    }
#else
    (void)browser;
    (void)loading;
#endif
    Update();
  }

  void OnBrowserCreated(CefRefPtr<CefBrowserView> view,
                        CefRefPtr<CefBrowser> browser) {
#ifdef AVEN_CORE_BRIDGE
    if (quick_view_.page && quick_view_.page->IsSame(view)) {
      quick_view_.browser_id = browser->GetIdentifier();
      return;
    }
#endif
    for (auto& tab : tabs_) {
      if (tab.view && tab.view->IsSame(view)) {
        tab.browser_id = browser->GetIdentifier();
        break;
      }
    }
  }

  void OnGotFocus(CefRefPtr<CefBrowser> browser) {
#ifdef AVEN_CORE_BRIDGE
    const auto generation = ++pane_focus_generation_;
    const auto* tab = Find(browser);
    if (workspace_ && tab && tab != CurrentTab() && tab->view->IsVisible()) {
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::SelectFocusedPane,
                                         CefRefPtr<AvenWindow>(this),
                                         tab->workspace_id, generation));
    }
#endif
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) {
#ifdef AVEN_CORE_BRIDGE
    if (IsQuickView(browser)) {
      quick_view_.browser_id = browser->GetIdentifier();
      CefPostTask(TID_UI,
                  base::BindOnce(
                      [](CefRefPtr<AvenWindow> shell, int browser_id,
                         const std::string& page_instance) {
                        if (shell->window_ &&
                            shell->quick_view_.browser_id == browser_id &&
                            shell->quick_view_.page_instance == page_instance) {
                          auto view = std::move(shell->quick_view_.page);
                          if (view && view->IsAttached())
                            shell->quick_view_.panel->RemoveChildView(view);
                        }
                      },
                      CefRefPtr<AvenWindow>(this), quick_view_.browser_id,
                      quick_view_.page_instance));
      return true;
    }
#endif
    auto* tab = Find(browser);
    if (!tab)
      return false;
    if (tab->detaching)
      return true;
    tab->detaching = true;
    CefPostTask(TID_UI,
                base::BindOnce(
                    [](CefRefPtr<AvenWindow> shell, int id) {
                      for (auto& tab : shell->tabs_) {
                        if (tab.browser_id == id) {
                          auto view = std::move(tab.view);
                          if (view && shell->page_.Contains(view))
                            shell->page_.Remove(view);
                          break;
                        }
                      }
                    },
                    CefRefPtr<AvenWindow>(this), browser->GetIdentifier()));
    return true;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) {
    if (!window_)
      return;
#ifdef AVEN_CORE_BRIDGE
    if (IsQuickView(browser)) {
      FinishQuickViewClose();
      if (window_ && closing_)
        CefPostTask(TID_UI, base::BindOnce(&AvenWindow::CloseNextForWindow,
                                           CefRefPtr<AvenWindow>(this)));
      return;
    }
#endif
    auto* tab = Find(browser);
    if (!tab)
      return;
    if (browser->GetIdentifier() == find_bar_.browser_id)
      DismissFind(false);
    for (auto& [key, download] : downloads_) {
      if (download.active && download.browser_id == browser->GetIdentifier()) {
        detached_downloads_.insert(download.transfer_id);
#ifdef AVEN_CORE_BRIDGE
        download.callback = nullptr;
#endif
      }
    }
    UpdateDownloads();
    const size_t index = tab - tabs_.data();
    if (tab->view && page_.Contains(tab->view))
      page_.Remove(tab->view);
    if (tab->container)
      tab_list_->RemoveChildView(tab->container);
#ifdef AVEN_CORE_BRIDGE
    const bool recent_close =
        recent_tabs_.closing_browser == browser->GetIdentifier();
    const auto id = tab->workspace_id;
    bool committed_close = false;
    if (workspace_ && !closing_) {
      committed_close = ApplyWorkspace(WorkspaceAction::kCloseTab, id);
    }
#endif
    store_.FinishClosingTab(index, tabs_.size());
    tabs_.erase(tabs_.begin() + index);
    if (closing_) {
      Update();
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::CloseNextForWindow,
                                         CefRefPtr<AvenWindow>(this)));
      return;
    }
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      RefreshWorkspace();
      AttachSelectedWorkspaceTab(false);
    }
    if (recent_close) {
      if (committed_close && recent_tabs_.session)
        recent_tabs_.session->RemoveClosedTab(id);
      FinishRecentClose(committed_close);
    } else if (recent_tabs_.session && committed_close) {
      recent_tabs_.session->RemoveClosedTab(id);
      RenderRecentTabs();
    }
#endif
    Update();
    if (!store_.command_bar_presented())
      FocusPage();
  }

  void OnButtonPressed(CefRefPtr<CefButton> button) override {
    if (button->GetID() == kAppMenu) {
#ifdef AVEN_CORE_BRIDGE
      DismissPageActions(false);
#endif
      ShowAppMenu();
      return;
    }
#ifdef AVEN_CORE_BRIDGE
    if (button->GetID() >= kPageActions && button->GetID() <= kPageZoomIn) {
      Run(button->GetID());
      return;
    }
    if (button->GetID() >= kSpaceIconPreset &&
        button->GetID() <
            kSpaceIconPreset + static_cast<int>(kSpaceIcons.size())) {
      Run(button->GetID());
      return;
    }
    if (button->GetID() == kQuickViewPromote) {
      Run(kQuickViewPromote);
      return;
    }
    if (button->GetID() == kArchiveRow) {
      const auto item = std::ranges::find_if(
          archive_.buttons,
          [&](const auto& row) { return row.first->IsSame(button); });
      if (item != archive_.buttons.end()) {
        CefPostTask(TID_UI, base::BindOnce(&AvenWindow::BeginArchiveRestore,
                                           CefRefPtr<AvenWindow>(this),
                                           archive_.generation, item->second));
      }
      return;
    }
    if (button->GetID() == kRecentDismiss) {
      if (recent_tabs_.session && !unload_callback_)
        DismissRecentTabs();
      return;
    }
    if (button->GetID() == kRecentRow) {
      for (size_t index = 0; index < recent_tabs_.buttons.size(); ++index) {
        if (recent_tabs_.buttons[index]->IsSame(button) &&
            !recent_tabs_.tab_ids[index].empty()) {
          CefPostTask(TID_UI, base::BindOnce(&AvenWindow::ChooseRecentRow,
                                             CefRefPtr<AvenWindow>(this),
                                             recent_tabs_.generation,
                                             recent_tabs_.tab_ids[index]));
          break;
        }
      }
      return;
    }
    if (button->GetID() >= kDownloadPause &&
        button->GetID() <= kDownloadCancel) {
      RunDownloadAction(button);
      return;
    }
    if (workspace_ && button->GetID() == kWorkspaceCreate) {
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::RunWorkspaceAction,
                                         CefRefPtr<AvenWindow>(this),
                                         WorkspaceButtonAction{
                                             WorkspaceButtonType::kCreateMenu,
                                             WorkspaceAction::kAddSpace,
                                             {},
                                             {}},
                                         button));
      return;
    }
    if (command_session_ && button->GetID() >= kCommandResultBase) {
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::SubmitCommandButton,
                                         CefRefPtr<AvenWindow>(this), button));
      return;
    }
    if (workspace_ && button->GetID() >= kWorkspaceButtonBase) {
      const auto found = workspace_actions_.find(button->GetID());
      if (found != workspace_actions_.end()) {
        const auto action = found->second;
        // Rebuilding the sidebar can detach the activated button while Views
        // is still delivering its event, including an AT-SPI default action.
        CefPostTask(TID_UI, base::BindOnce(&AvenWindow::RunWorkspaceAction,
                                           CefRefPtr<AvenWindow>(this), action,
                                           button));
      }
      return;
    }
#endif
    Run(button->GetID());
  }
  void OnButtonStateChanged(CefRefPtr<CefButton> button) override {
    const int id = button->GetID();
    if (id >= kTab && static_cast<size_t>((id - kTab) / 2) < tabs_.size())
      UpdateTabRow((id - kTab) / 2);
  }

  void OnFocus(CefRefPtr<CefView> view) override { RefreshTabFocus(view); }
  void OnBlur(CefRefPtr<CefView> view) override { RefreshTabFocus(view); }

  bool OnAccelerator(CefRefPtr<CefWindow>, int command) override {
#ifdef AVEN_CORE_BRIDGE
    if (command >= kRecentForward && command <= kRecentBackquote) {
      if (!CanCycleRecentTabs())
        return false;
      CycleRecentTabs(command != kRecentForward);
      return true;
    }
    if (command == kQuickViewClose) {
      if (quick_view_.id.empty())
        return false;
      if (unload_callback_)
        FinishUnload(false);
      else
        RequestQuickViewClose();
      return true;
    }
    if (workspace_ && command >= kNavigationShortcutBase &&
        static_cast<size_t>(command - kNavigationShortcutBase) <
            kNavigationShortcuts.size()) {
      DismissRecentTabs(false);
      RunNavigationShortcut(
          kNavigationShortcuts[command - kNavigationShortcutBase]);
      return true;
    }
#endif
    Run(command);
    return true;
  }
#ifdef AVEN_CORE_BRIDGE
  bool OnKeyboardEvent(CefRefPtr<CefWindow>,
                       const CefKeyboardInputEvent& event) override {
    if (PageActionsOpen() && event.type == CEF_KEY_EVENT_RAWKEYDOWN &&
        event.windows_key_code == 27) {
      DismissPageActions();
      return true;
    }
    if (workspace_editor_.overlay && workspace_editor_.overlay->IsVisible() &&
        event.type == CEF_KEY_EVENT_RAWKEYDOWN &&
        event.windows_key_code == 27) {
      if (!unload_callback_ && !closing_)
        DismissWorkspaceEditor();
      return true;
    }
    return HandleReopenKey(event) || HandleRecentKey(event);
  }
#endif
  bool OnKeyEvent(CefRefPtr<CefWindow>, const CefKeyEvent& event) override {
    if (unload_callback_ && event.type == KEYEVENT_RAWKEYDOWN &&
        event.windows_key_code == 27) {
      FinishUnload(false);
      return true;
    }
#ifdef AVEN_CORE_BRIDGE
    if (PageActionsOpen() && event.type == KEYEVENT_RAWKEYDOWN &&
        event.windows_key_code == 27) {
      DismissPageActions();
      return true;
    }
    if (ArchiveOpen() && event.type == KEYEVENT_RAWKEYDOWN &&
        event.windows_key_code == 27) {
      DismissArchive();
      return true;
    }
    if (workspace_editor_.overlay && workspace_editor_.overlay->IsVisible() &&
        event.type == KEYEVENT_RAWKEYDOWN && event.windows_key_code == 27) {
      DismissWorkspaceEditor();
      return true;
    }
#endif
    if (downloads_view_.panel && downloads_view_.panel->IsVisible() &&
        event.type == KEYEVENT_RAWKEYDOWN && event.windows_key_code == 27) {
      ToggleDownloads();
      return true;
    }
    if (find_bar_.overlay && find_bar_.overlay->IsVisible() &&
        event.type == KEYEVENT_RAWKEYDOWN && event.windows_key_code == 27) {
      DismissFind();
      return true;
    }
#ifdef AVEN_CORE_BRIDGE
    if (quick_view_.page && quick_view_.close->HasFocus() &&
        event.type == KEYEVENT_RAWKEYDOWN && event.windows_key_code == 27) {
      RequestQuickViewClose();
      return true;
    }
    if (quick_view_.page && quick_view_.promote->HasFocus() &&
        event.type == KEYEVENT_RAWKEYDOWN && event.windows_key_code == 13) {
      if (!(event.modifiers & EVENTFLAG_IS_REPEAT))
        Run(kQuickViewPromote);
      return true;
    }
#endif
    return false;
  }
  bool OnKeyEvent(CefRefPtr<CefTextfield> field,
                  const CefKeyEvent& event) override {
    if (event.type != KEYEVENT_RAWKEYDOWN)
      return false;
#ifdef AVEN_CORE_BRIDGE
    if (field->GetID() == kArchiveSearch && event.windows_key_code == 27) {
      DismissArchive();
      return true;
    }
#endif
    if (field->GetID() == kFindInput) {
      if (event.windows_key_code == 27) {
        DismissFind();
        return true;
      }
      if (event.windows_key_code == 13) {
        SearchPage(!(event.modifiers & EVENTFLAG_SHIFT_DOWN), true);
        return true;
      }
      return false;
    }
#ifdef AVEN_CORE_BRIDGE
    if (field->GetID() == kInput && command_session_ &&
        store_.command_bar_presented()) {
      if (event.windows_key_code == 38 || event.windows_key_code == 40) {
        command_session_->MoveSelection(event.windows_key_code == 38 ? -1 : 1);
        RenderCommandRows();
        return true;
      }
      if (event.windows_key_code == 9)
        return SubmitWorkspaceCommand({}, true);
      if (event.windows_key_code == 8 && command_.input->GetText().empty() &&
          !command_session_->provider_name().empty()) {
        command_session_->ClearProvider();
        RenderCommandRows();
        return true;
      }
    }
#endif
    if (event.windows_key_code == 13 || event.windows_key_code == 27) {
#ifdef AVEN_CORE_BRIDGE
      if (workspace_ && workspace_editor_.overlay->IsVisible()) {
        Run(event.windows_key_code == 13 ? kWorkspaceSave : kWorkspaceCancel);
        return true;
      }
#endif
      if (field->GetID() == kInput && store_.command_bar_presented()) {
        if (!(event.modifiers & EVENTFLAG_IS_REPEAT))
          Run(event.windows_key_code == 13 ? kSubmit : kDismiss);
        return true;
      }
    }
    return false;
  }
  void OnAfterUserAction(CefRefPtr<CefTextfield> field) override {
#ifdef AVEN_CORE_BRIDGE
    if (field->GetID() == kArchiveSearch) {
      RefreshArchiveSearch();
      return;
    }
#endif
    if (field->GetID() == kFindInput) {
      SearchPage(true, false);
      return;
    }
    if (field->GetID() != kInput) {
#ifdef AVEN_CORE_BRIDGE
      if (field->GetID() == kWorkspaceInput)
        workspace_editor_.save->SetEnabled(!field->GetText().empty());
      if (workspace_editor_.style && workspace_editor_.overlay->IsVisible() &&
          !workspace_editor_.setting_fields) {
        workspace_editor_.status->SetVisible(false);
        const int id = field->GetID();
        if (id == kWorkspaceSymbol)
          StyleSpaceIdentity();
        if (id == kWorkspaceTint || id == kWorkspaceOpacity ||
            (id >= kSpaceHue && id <= kSpaceSpread)) {
          PreviewEditorTheme();
        }
      }
#endif
      return;
    }
    ResolveInput();
  }

#ifdef AVEN_CORE_BRIDGE
  struct ArchiveView {
    CefRefPtr<CefPanel> view;
    CefRefPtr<CefPanel> rail;
    CefRefPtr<CefPanel> rail_spacer;
    CefRefPtr<CefPanel> section;
    CefRefPtr<CefPanel> hint;
    CefRefPtr<CefPanel> list;
    CefRefPtr<CefScrollView> scroll;
    CefRefPtr<CefLabelButton> title;
    CefRefPtr<CefLabelButton> back;
    CefRefPtr<CefLabelButton> prompt;
    CefRefPtr<CefLabelButton> status;
    CefRefPtr<CefLabelButton> previous;
    CefRefPtr<CefLabelButton> next;
    CefRefPtr<CefLabelButton> page_number;
    CefRefPtr<CefPanel> paging;
    CefRefPtr<CefTextfield> search;
    std::array<CefRefPtr<CefLabelButton>, 3> caption;
    std::vector<std::pair<CefRefPtr<CefLabelButton>, std::string>> buttons;
    struct PendingRestore {
      uint64_t token = 0;
      std::string id;
      std::string profile;
      std::optional<uint64_t> archive_generation;
      std::string source_space;
      std::string source_tab;
      uint64_t activation_generation;
    };
    std::optional<PendingRestore> pending;
    uint64_t next_restore_token = 0;
    std::set<int> hidden_accessibility;
    std::string query;
    size_t page = 0;
    uint64_t generation = 0;
    int hint_width = 0;
  };

  struct RecentTabsView {
    CefRefPtr<CefLabelButton> scrim;
    CefRefPtr<CefPanel> root;
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefLabelButton> heading;
    CefRefPtr<CefOverlayController> overlay;
    std::array<CefRefPtr<CefLabelButton>, kRecentMaximumRows> buttons;
    std::array<std::string, kRecentMaximumRows> tab_ids;
    std::optional<RecentTabsSession> session;
    uint64_t generation = 0;
    int closing_browser = 0;
    int visible_rows = 0;
    bool commit_after_close = false;
  };

  struct QuickViewClick {
    int browser;
    std::string frame;
    std::chrono::steady_clock::time_point at;
    float x;
    float y;
    bool released = false;
  };

  struct QuickView {
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefLabelButton> scrim;
    CefRefPtr<CefLabelButton> origin;
    CefRefPtr<CefLabelButton> close;
    CefRefPtr<CefLabelButton> promote;
    CefRefPtr<CefLabelButton> status;
    CefRefPtr<CefOverlayController> overlay;
    CefRefPtr<CefOverlayController> scrim_overlay;
    CefRefPtr<CefBrowserView> page;
    std::string id;
    std::string page_instance;
    std::string close_token;
    std::string source;
    std::string profile;
    std::string committed_url;
    std::string title;
    int browser_id = 0;
    bool focus_on_load = false;
    bool ready = false;
    bool load_failed = false;
    bool rehoming = false;
  };

  enum class WorkspaceButtonType {
    kApply,
    kNewTab,
    kAddSplit,
    kSelectTab,
    kCloseTab,
    kShowTabInWindow,
    kMenu,
    kEdit,
    kEditSpace,
    kCreateMenu,
    kNewGlance,
    kNewPrivateWindow,
    kSettings,
    kArchive
  };

  struct WorkspaceButtonAction {
    WorkspaceButtonType type;
    WorkspaceAction command;
    std::string id;
    std::string value;
    std::string argument = {};
  };

  struct WorkspaceEditor {
    CefRefPtr<CefPanel> scrim;
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefTextfield> input;
    CefRefPtr<CefTextfield> symbol;
    CefRefPtr<CefTextfield> tint;
    CefRefPtr<CefTextfield> opacity;
    std::array<CefRefPtr<CefLabelButton>, 7> field_labels;
    CefRefPtr<CefLabelButton> identity_section;
    CefRefPtr<CefLabelButton> icon_preview;
    CefRefPtr<CefLabelButton> icons_heading;
    std::array<CefRefPtr<CefLabelButton>, kSpaceIcons.size()> icons;
    std::optional<cef_color_t> icon_color;
    CefRefPtr<CefLabelButton> theme_section;
    std::array<CefRefPtr<CefLabelButton>, 3> appearance_buttons;
    CefRefPtr<CefLabelButton> swatch;
    CefRefPtr<CefLabelButton> tint_heading;
    CefRefPtr<CefLabelButton> gradient_heading;
    std::array<CefRefPtr<CefLabelButton>, kSpaceTints.size()> tints;
    std::array<CefRefPtr<CefLabelButton>, kSpaceGradients.size()> gradients;
    CefRefPtr<CefLabelButton> add_color;
    CefRefPtr<CefLabelButton> remove_color;
    std::array<CefRefPtr<CefTextfield>, 3> gradient_fields;
    CefRefPtr<CefLabelButton> status;
    CefRefPtr<CefLabelButton> save;
    CefRefPtr<CefLabelButton> cancel;
    CefRefPtr<CefLabelButton> heading;
    CefRefPtr<CefOverlayController> scrim_overlay;
    CefRefPtr<CefOverlayController> overlay;
    WorkspaceAction action = WorkspaceAction::kAddSpace;
    std::string id;
    std::optional<SpaceStyle> style;
    std::optional<SpaceStyle> preview;
    std::optional<bool> preset_dark;
    SpaceGradientStyle last_gradient = SpaceGradient();
    double inherited_opacity = appearance::kDefaultBackgroundOpacity;
    bool showing_theme = false;
    bool setting_fields = false;
  };
#endif

  void ExecuteCommand(CefRefPtr<CefMenuModel>,
                      int command,
                      cef_event_flags_t) override {
    if (command >= kAppMenuCommandBase) {
      app_menu_focus_ = nullptr;
#ifdef AVEN_CORE_BRIDGE
      if (command >= kAppMenuSelectionBase) {
        const auto found = app_menu_selections_.find(command);
        if (found != app_menu_selections_.end()) {
          CefPostTask(TID_UI, base::BindOnce(&AvenWindow::RunWorkspaceAction,
                                             CefRefPtr<AvenWindow>(this),
                                             found->second, nullptr));
        }
        return;
      }
#endif
      const int action = command - kAppMenuCommandBase;
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::Run,
                                         CefRefPtr<AvenWindow>(this), action));
      return;
    }
#ifdef AVEN_CORE_BRIDGE
    const auto found = workspace_menu_actions_.find(command);
    if (found != workspace_menu_actions_.end()) {
      const auto action = found->second;
      CefPostTask(TID_UI, base::BindOnce(
                              [](CefRefPtr<AvenWindow> owner,
                                 WorkspaceButtonAction action) {
                                owner->RunWorkspaceAction(action, nullptr);
                              },
                              CefRefPtr<AvenWindow>(this), action));
    }
#endif
  }

  void MenuClosed(CefRefPtr<CefMenuModel> menu) override {
    if (menu->GetIndexOf(kAppMenuCommandBase + kNew) < 0)
      return;
    app_menu_open_ = false;
    auto focus = std::exchange(app_menu_focus_, nullptr);
    CefPostTask(
        TID_UI,
        base::BindOnce(
            [](CefRefPtr<AvenWindow> owner, CefRefPtr<CefView> previous) {
              if (!owner->window_)
                return;
              owner->Update();
              if (!owner->AppMenuAvailable() || !owner->window_->IsActive())
                return;
              if (previous && previous->IsAttached() && previous->IsDrawn() &&
                  previous->IsEnabled()) {
                previous->RequestFocus();
              } else if (previous) {
                owner->FocusPage();
              }
            },
            CefRefPtr<AvenWindow>(this), std::move(focus)));
  }

 private:
  struct UnloadPrompt {
    CefRefPtr<CefPanel> scrim;
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefLabelButton> message;
    CefRefPtr<CefLabelButton> cancel;
    CefRefPtr<CefLabelButton> accept;
    CefRefPtr<CefOverlayController> scrim_overlay;
    CefRefPtr<CefOverlayController> overlay;
  };

  struct FindBar {
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefTextfield> input;
    CefRefPtr<CefLabelButton> count;
    CefRefPtr<CefLabelButton> previous;
    CefRefPtr<CefLabelButton> next;
    CefRefPtr<CefLabelButton> close;
    CefRefPtr<CefOverlayController> overlay;
    std::string query;
    int browser_id = 0;
    int result_id = 0;
    int ordinal = 0;
    int total = 0;
    bool activate_initial = false;
    bool forward = true;
  };

#ifdef AVEN_CORE_BRIDGE
  struct PageActions {
    CefRefPtr<CefLabelButton> anchor;
    CefRefPtr<CefPanel> scrim;
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefLabelButton> dismiss;
    CefRefPtr<CefLabelButton> origin;
    CefRefPtr<CefLabelButton> security;
    std::array<CefRefPtr<CefLabelButton>, 3> zoom;
    CefRefPtr<CefOverlayController> scrim_overlay;
    CefRefPtr<CefOverlayController> overlay;
    int browser_id = 0;
    uint64_t document_generation = 0;
  };
  static constexpr std::array kPageZoomCommands = {
      CEF_ZOOM_COMMAND_OUT, CEF_ZOOM_COMMAND_RESET, CEF_ZOOM_COMMAND_IN};
#endif

  struct DownloadsView {
    struct Row {
      CefRefPtr<CefLabelButton> label;
#ifdef AVEN_CORE_BRIDGE
      CefRefPtr<CefLabelButton> playback;
      CefRefPtr<CefLabelButton> cancel;
#endif
    };
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefPanel> list;
    CefRefPtr<CefScrollView> scroll;
    CefRefPtr<CefLabelButton> heading;
    CefRefPtr<CefLabelButton> back;
    CefRefPtr<CefLabelButton> footer;
    CefRefPtr<CefLabelButton> empty;
    std::map<uint64_t, Row> rows;
  };

  struct NativeDownload {
    uint64_t transfer_id;
    int browser_id;
#ifdef AVEN_CORE_BRIDGE
    CefRefPtr<CefDownloadItemCallback> callback;
#else
    enum class State { kRunning, kComplete, kCancelled, kInterrupted };
    std::string name;
    State state = State::kRunning;
    int percent = -1;
#endif
    bool active = true;
  };

  using DownloadItemKey = std::pair<std::string, uint32_t>;

  std::optional<DownloadItemKey> DownloadKey(CefRefPtr<CefBrowser> browser,
                                             uint32_t item_id) const {
#ifdef AVEN_CORE_BRIDGE
    if (!browser)
      return std::nullopt;
    const auto profile =
        profiles_.ProfileFor(browser->GetHost()->GetRequestContext());
    if (!profile)
      return std::nullopt;
    return DownloadItemKey{*profile, item_id};
#else
    return DownloadItemKey{{}, item_id};
#endif
  }

  static CefRefPtr<CefBoxLayout> Box(
      CefRefPtr<CefPanel> panel,
      bool horizontal,
      CefInsets insets,
      int gap,
      cef_axis_alignment_t alignment = CEF_AXIS_ALIGNMENT_START,
      cef_axis_alignment_t cross_alignment = CEF_AXIS_ALIGNMENT_STRETCH) {
    CefBoxLayoutSettings settings;
    settings.horizontal = horizontal;
    settings.main_axis_alignment = alignment;
    settings.cross_axis_alignment = cross_alignment;
    settings.inside_border_insets = insets;
    settings.between_child_spacing = gap;
    return panel->SetToBoxLayout(settings);
  }

  CefRefPtr<CefLabelButton> Button(CefRefPtr<CefPanel> panel,
                                   int id,
                                   const CefString& label) {
    auto button = CefLabelButton::CreateLabelButton(this, label);
    button->SetID(id);
    button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_LEFT);
    button->SetFontList("Sans, 14px");
    StyleButton(button, background_.sidebar, background_.foreground,
                background_.secondary);
    panel->AddChildView(button);
    return button;
  }

  bool AppMenuAvailable() const {
    if (!window_ || closing_ || unload_callback_ || LibraryOpen() ||
        store_.command_bar_presented() || app_menu_open_)
      return false;
#ifdef AVEN_CORE_BRIDGE
    if (process_->IsHiddenPrimary(*this) ||
        (workspace_ && (!quick_view_.id.empty() || recent_tabs_.session ||
                        (workspace_editor_.overlay &&
                         workspace_editor_.overlay->IsVisible()))))
      return false;
#endif
    return true;
  }

  void ShowAppMenu() {
    if (!AppMenuAvailable())
      return;
    auto menu = CefMenuModel::CreateMenuModel(this);
    const auto add = [&](int action, const char* label, int key = 0,
                         bool shift = false, bool alt = false) {
      const int id = kAppMenuCommandBase + action;
      menu->AddItem(id, label);
      if (key)
        menu->SetAccelerator(id, key, shift, true, alt);
    };
    add(kNew, "New Tab", 'T');
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      add(kNewWindow, "New Window", 'N');
      if (!process_->PrivateBrowsingUnavailableReason(*this))
        add(kNewPrivateWindow, "New Private Window", 'N', true);
      add(kNewGlance, "New Glance", 'N', false, true);
      app_menu_selections_.clear();
      CefRefPtr<CefMenuModel> spaces;
      CefRefPtr<CefMenuModel> tabs;
      const auto* selected_space = workspace_sidebar_.selected_space();
      for (const auto& row : workspace_sidebar_.rows) {
        const bool space = row.kind == WorkspaceRowKind::kSpace;
        const bool tab = row.kind == WorkspaceRowKind::kTab && selected_space &&
                         row.container_id == selected_space->id &&
                         !(row.flags & WorkspaceRow::kUnsupportedNavigation);
        if (!space && !tab)
          continue;
        if (!spaces && !tabs)
          menu->AddSeparator();
        auto& section = space ? spaces : tabs;
        if (!section)
          section = menu->AddSubMenu(kAppMenuCommandBase - (space ? 1 : 2),
                                     space ? "Spaces" : "Tabs");
        const int id = kAppMenuSelectionBase +
                       static_cast<int>(app_menu_selections_.size());
        const auto type = space ? WorkspaceButtonType::kApply
                                : WorkspaceButtonType::kSelectTab;
        const auto action =
            space ? WorkspaceAction::kSelectSpace : WorkspaceAction::kSelectTab;
        app_menu_selections_.emplace(
            id, WorkspaceButtonAction{type, action, row.id, {}});
        section->AddCheckItem(id, row.title.empty() ? row.url : row.title);
        section->SetChecked(id, row.selected());
      }
      if (!child_) {
        const auto archived = workspace_->archive_rows();
        if (tabs || !archived.empty()) {
          if (tabs) {
            tabs->AddSeparator();
          } else {
            if (!spaces)
              menu->AddSeparator();
            tabs = menu->AddSubMenu(kAppMenuCommandBase - 2, "Tabs");
          }
          const int reopen = kAppMenuCommandBase + kReopenLastClosed;
          tabs->AddItem(reopen, "Reopen Last Closed Tab");
          tabs->SetAccelerator(reopen, 'T', true, true, false);
          tabs->SetEnabled(reopen, !archived.empty() && !archive_.pending);
        }
      }
      menu->AddSeparator();
      if (!child_)
        add(kSettings, "Settings…", 188);
    } else {
      menu->AddSeparator();
    }
#else
    menu->AddSeparator();
#endif
    add(kCloseWindow, "Close Window");
    app_menu_focus_ = window_->GetFocusedView();
    app_menu_open_ = true;
    const auto bounds = app_menu_->GetBoundsInScreen();
    window_->ShowMenu(menu, {bounds.x, bounds.y + bounds.height},
                      CEF_MENU_ANCHOR_TOPLEFT);
  }

  void BuildBrowserToolbar() {
    browser_toolbar_ = CefPanel::CreatePanel(this);
    browser_toolbar_->SetID(kBrowserToolbar);
    window_->AddChildView(browser_toolbar_);
    app_menu_ = Button(browser_toolbar_, kAppMenu, "");
    app_menu_->SetAccessibleName("Aven Menu");
    app_menu_->SetTooltipText("Aven Menu");
    toggle_sidebar_ = Button(browser_toolbar_, kToggleSidebar, "▥");
    toggle_sidebar_->SetTooltipText("Show or Hide Sidebar (Ctrl+S)");
    back_ = Button(browser_toolbar_, kBack, "←");
    back_->SetAccessibleName("Back");
    back_->SetTooltipText("Back");
    forward_ = Button(browser_toolbar_, kForward, "→");
    forward_->SetAccessibleName("Forward");
    forward_->SetTooltipText("Forward");
    reload_ = Button(browser_toolbar_, kReload, "↻");
    for (const auto& button :
         {app_menu_, toggle_sidebar_, back_, forward_, reload_}) {
      button->SetInsets({});
      button->SetFontList("Sans, 16px");
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    }
    for (const auto& button : {back_, forward_, reload_})
      button->SetFontList("Sans, Medium 17px");
    location_ = Button(browser_toolbar_, kLocation, kSearchOrEnterURL);
    location_->SetFontList("Sans, 13px");
    location_->SetInsets({0, 10, 0, 10});
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      page_actions_.anchor = Button(browser_toolbar_, kPageActions, "");
      page_actions_.anchor->SetInsets({});
      page_actions_.anchor->SetHorizontalAlignment(
          CEF_HORIZONTAL_ALIGNMENT_CENTER);
      page_actions_.anchor->SetFontList("Sans, 17px");
      page_actions_.anchor->SetTooltipText("Page Actions");
      page_actions_.anchor->SetAccessibleName("Page Actions");
      page_actions_.anchor->SetEnabled(false);
    }
    if (workspace_ && !child_) {
      restore_status_panel_ = CefPanel::CreatePanel(nullptr);
      restore_status_panel_->SetToFillLayout();
      restore_status_ = Button(restore_status_panel_, kWorkspaceStatus, "");
      restore_status_->SetFontList("Sans, 12px");
      restore_status_->SetInsets({0, 10, 0, 10});
      restore_status_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      restore_status_->SetFocusable(false);
      restore_status_->SetInkDropEnabled(false);
      restore_status_overlay_ = window_->AddOverlayView(
          restore_status_panel_, CEF_DOCKING_MODE_CUSTOM, false);
    }
#endif
    BuildWindowControls();
    browser_toolbar_->AddChildView(controls_);
  }

  void BuildSidebar() {
    sidebar_ = CefPanel::CreatePanel(this);
    sidebar_->SetID(kSidebarPanel);
    auto sidebar_layout =
        Box(sidebar_, false, {8, kSidebarInset, 12, kSidebarInset}, 0);
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      workspace_sidebar_.essentials = CefPanel::CreatePanel(nullptr);
      Box(workspace_sidebar_.essentials, false, {0, 0, 8, 0}, 8);
      sidebar_->AddChildView(workspace_sidebar_.essentials);
      workspace_status_ = Button(sidebar_, kWorkspaceStatus, "");
      workspace_status_->SetFocusable(false);
      workspace_status_->SetInkDropEnabled(false);
      workspace_status_->SetVisible(false);
    } else
#endif
    {
      add_ = Button(sidebar_, kNew, "+  New Tab");
      add_->SetAccessibleName("New Tab");
    }
    scroll_ = CefScrollView::CreateScrollView(nullptr);
    tab_list_ = CefPanel::CreatePanel(this);
    tab_list_->SetID(kTabList);
    Box(tab_list_, false, {}, kTabRowGap);
    scroll_->SetContentView(tab_list_);
    sidebar_->AddChildView(scroll_);
    sidebar_layout->SetFlexForView(scroll_, 1);
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      workspace_sidebar_.footer = CefPanel::CreatePanel(this);
      workspace_sidebar_.footer->SetID(kWorkspaceFooter);
      auto footer_layout =
          Box(workspace_sidebar_.footer, true, {8, 6, 8, 6}, 6,
              CEF_AXIS_ALIGNMENT_START, CEF_AXIS_ALIGNMENT_CENTER);
      sidebar_->AddChildView(workspace_sidebar_.footer);
      downloads_view_.footer =
          Button(workspace_sidebar_.footer, kDownloads, "↓");
      workspace_sidebar_.footer_spaces = CefPanel::CreatePanel(this);
      workspace_sidebar_.footer_spaces->SetID(kWorkspaceFooterSpaces);
      Box(workspace_sidebar_.footer_spaces, true, {}, 4,
          CEF_AXIS_ALIGNMENT_CENTER, CEF_AXIS_ALIGNMENT_CENTER);
      workspace_sidebar_.footer->AddChildView(workspace_sidebar_.footer_spaces);
      footer_layout->SetFlexForView(workspace_sidebar_.footer_spaces, 1);
      workspace_sidebar_.create =
          Button(workspace_sidebar_.footer, kWorkspaceCreate, "+");
      workspace_sidebar_.create->SetAccessibleName("Create New");
      workspace_sidebar_.create->SetTooltipText("Create New");
      workspace_sidebar_.create->SetHorizontalAlignment(
          CEF_HORIZONTAL_ALIGNMENT_CENTER);
      workspace_sidebar_.create->SetInsets({});
      workspace_sidebar_.create->SetMinimumSize({28, 28});
      workspace_sidebar_.create->SetMaximumSize({28, 28});
    }
#endif
    if (!downloads_view_.footer)
      downloads_view_.footer = Button(sidebar_, kDownloads, "Downloads");
    downloads_view_.footer->SetAccessibleName("Downloads");
    downloads_view_.footer->SetTooltipText("Downloads (Ctrl+Shift+J)");
    downloads_view_.footer->SetHorizontalAlignment(
        CEF_HORIZONTAL_ALIGNMENT_CENTER);
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      downloads_view_.footer->SetMinimumSize({28, 28});
      downloads_view_.footer->SetMaximumSize({28, 28});
      downloads_view_.footer->SetInsets({});
    }
#endif
    browser_body_->AddChildView(sidebar_);
  }

  void BuildWindowControls() {
    controls_ = CefPanel::CreatePanel(this);
    controls_->SetID(kWindowControls);
    Box(controls_, true, {}, 0);
    minimize_ = Button(controls_, kMinimize, "−");
    minimize_->SetAccessibleName("Minimize");
    minimize_->SetTooltipText("Minimize");
    maximize_ = Button(controls_, kMaximize, "□");
    window_close_ = Button(controls_, kCloseWindow, "×");
    window_close_->SetAccessibleName("Close window");
    window_close_->SetTooltipText("Close window");
    for (const auto& button : {minimize_, maximize_, window_close_}) {
      button->SetInsets({});
      button->SetFontList("Sans, 16px");
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      button->SetMinimumSize(
          {kSidebarButtonWidth, appearance::kSidebarHeaderButtonSize});
    }
  }

  void BuildEmptyPage() {
    empty_page_ = CefPanel::CreatePanel(this);
    empty_page_->SetID(kEmptyPage);
    Box(empty_page_, false, {}, 0, CEF_AXIS_ALIGNMENT_CENTER,
        CEF_AXIS_ALIGNMENT_CENTER);
    page_.view()->AddChildView(empty_page_);
    empty_controls_ = CefPanel::CreatePanel(this);
    empty_controls_->SetID(kEmptyControls);
    Box(empty_controls_, false, {}, 5);
    empty_page_->AddChildView(empty_controls_);
    empty_globe_ = Button(empty_controls_, kEmptyGlobe, "");
    empty_globe_->SetAccessibleName("");
    empty_globe_->SetFocusable(false);
    empty_globe_->SetInkDropEnabled(false);
    empty_globe_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    auto title =
        Button(empty_controls_, kEmptyTitle, "A little room to explore.");
    title->SetFocusable(false);
    title->SetInkDropEnabled(false);
    title->SetFontList("Sans, Medium 17px");
    title->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    empty_title_ = title;
    empty_ = Button(empty_controls_, kNew, "Search or enter a URL  ·  Ctrl+T");
    empty_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
  }

  void BuildFindBar() {
    find_bar_.panel = CefPanel::CreatePanel(this);
    find_bar_.panel->SetID(kFindPanel);
    find_bar_.input = CefTextfield::CreateTextfield(this);
    find_bar_.input->SetID(kFindInput);
    find_bar_.input->SetAccessibleName("Find in page");
    find_bar_.input->SetPlaceholderText("Find in page");
    find_bar_.panel->AddChildView(find_bar_.input);
    find_bar_.count = Button(find_bar_.panel, kFindCount, "");
    find_bar_.count->SetFocusable(false);
    find_bar_.count->SetInkDropEnabled(false);
    find_bar_.count->SetFontList("Monospace, 11px");
    find_bar_.previous = Button(find_bar_.panel, kFindPrevious, "⌃");
    find_bar_.next = Button(find_bar_.panel, kFindNext, "⌄");
    find_bar_.close = Button(find_bar_.panel, kFindClose, "×");
    find_bar_.previous->SetAccessibleName("Find Previous");
    find_bar_.previous->SetTooltipText("Find Previous (Shift+Enter)");
    find_bar_.next->SetAccessibleName("Find Next");
    find_bar_.next->SetTooltipText("Find Next (Enter)");
    find_bar_.close->SetAccessibleName("Close Find");
    find_bar_.close->SetTooltipText("Close Find (Escape)");
    for (const auto& button : {find_bar_.count, find_bar_.previous,
                               find_bar_.next, find_bar_.close}) {
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      button->SetInsets({});
    }
    find_bar_.overlay =
        window_->AddOverlayView(find_bar_.panel, CEF_DOCKING_MODE_CUSTOM, true);
    UpdateFindCount();
  }

  void BuildDownloads() {
    downloads_view_.panel = CefPanel::CreatePanel(nullptr);
    auto layout = Box(downloads_view_.panel, false, {12, 12, 12, 12}, 6);
    downloads_view_.heading =
        Button(downloads_view_.panel, kDownloadsTitle, "Downloads");
    downloads_view_.heading->SetFontList("Sans, Medium 16px");
    downloads_view_.heading->SetFocusable(false);
    downloads_view_.heading->SetInkDropEnabled(false);
    downloads_view_.scroll = CefScrollView::CreateScrollView(nullptr);
    downloads_view_.list = CefPanel::CreatePanel(this);
    downloads_view_.list->SetID(kDownloadsList);
    Box(downloads_view_.list, false, {}, 3);
    downloads_view_.scroll->SetContentView(downloads_view_.list);
    downloads_view_.panel->AddChildView(downloads_view_.scroll);
    layout->SetFlexForView(downloads_view_.scroll, 1);
    downloads_view_.empty =
        Button(downloads_view_.list, kDownloadsTitle, "No Downloads Yet");
    downloads_view_.empty->SetFocusable(false);
    downloads_view_.empty->SetInkDropEnabled(false);
    downloads_view_.back =
        Button(downloads_view_.panel, kDownloadsBack, "←  Back to Browser");
    downloads_view_.back->SetAccessibleName("Back to Browser");
    downloads_view_.panel->SetVisible(false);
    page_.view()->AddChildView(downloads_view_.panel);
  }

#ifdef AVEN_CORE_BRIDGE
  const NativeDownload* FindDownload(
      const aven::desktop::DownloadRow& row) const {
    const auto entry = std::ranges::find_if(downloads_, [&](const auto& entry) {
      return entry.first.first == row.profile_id &&
             entry.second.transfer_id == row.transfer_id;
    });
    return entry == downloads_.end() ? nullptr : &entry->second;
  }

  void RunDownloadAction(CefRefPtr<CefButton> button) {
    if (!window_ || closing_ || unload_callback_ || !button->IsAttached() ||
        !downloads_view_.panel->IsVisible() || !button->IsEnabled()) {
      return;
    }
    const auto visual =
        std::ranges::find_if(downloads_view_.rows, [&](const auto& entry) {
          const auto& row = entry.second;
          return (row.playback && row.playback->IsSame(button)) ||
                 (row.cancel && row.cancel->IsSame(button));
        });
    if (visual == downloads_view_.rows.end())
      return;
    const auto rows = download_records_.rows();
    const auto row = std::ranges::find(
        rows, visual->first, &aven::desktop::DownloadRow::transfer_id);
    if (row == rows.end() || detached_downloads_.contains(row->transfer_id))
      return;
    const auto* transfer = FindDownload(*row);
    if (!transfer || !transfer->active || !transfer->callback ||
        !Find(transfer->browser_id)) {
      return;
    }
    const auto callback = transfer->callback;
    switch (button->GetID()) {
      case kDownloadPause:
        if (row->can_pause)
          callback->Pause();
        break;
      case kDownloadResume:
        if (row->can_resume_now)
          callback->Resume();
        break;
      case kDownloadCancel:
        if (row->can_cancel)
          callback->Cancel();
        break;
    }
  }
#endif

  void UpdateDownloads() {
    downloads_view_.panel->SetBackgroundColor(background_.sidebar);
    downloads_view_.scroll->SetBackgroundColor(background_.sidebar);
    downloads_view_.list->SetBackgroundColor(background_.sidebar);
    downloads_view_.empty->SetVisible(downloads_.empty());
    for (const auto& button : {downloads_view_.heading, downloads_view_.back,
                               downloads_view_.footer, downloads_view_.empty}) {
      StyleButton(button, background_.sidebar, background_.foreground,
                  background_.secondary);
    }
    auto render = [&](uint64_t id,
                      const std::string& label) -> DownloadsView::Row& {
      auto& row = downloads_view_.rows[id];
      if (!row.label) {
        const auto container = CefPanel::CreatePanel(this);
        container->SetID(kDownloadRow);
        const auto layout =
            Box(container, true, {0, 0, 0, 6}, 6, CEF_AXIS_ALIGNMENT_START,
                CEF_AXIS_ALIGNMENT_CENTER);
        downloads_view_.list->AddChildViewAt(container, 0);
        row.label = Button(container, kDownloadRow, "");
        row.label->SetFocusable(false);
        row.label->SetInkDropEnabled(false);
        row.label->SetMinimumSize({0, 40});
        row.label->SetFontList("Sans, 14px");
        layout->SetFlexForView(row.label, 1);
#ifdef AVEN_CORE_BRIDGE
        row.playback = Button(container, kDownloadPause, "Pause");
        row.cancel = Button(container, kDownloadCancel, "Cancel");
        for (const auto& control : {row.playback, row.cancel}) {
          control->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
          control->SetMinimumSize({86, 30});
        }
#endif
      }
      row.label->SetText(label);
      row.label->SetAccessibleName(label);
      row.label->GetParentView()->SetBackgroundColor(background_.sidebar);
      StyleButton(row.label, background_.sidebar, background_.foreground,
                  background_.secondary);
      return row;
    };
#ifdef AVEN_CORE_BRIDGE
    const auto rows = download_records_.rows();
    const auto active = std::ranges::count_if(rows, [&](const auto& row) {
      return row.state == AVEN_DOWNLOAD_RUNNING && !row.blocked &&
             !detached_downloads_.contains(row.transfer_id);
    });
    auto accessible_name = std::string("Downloads");
    if (active) {
      accessible_name += ", " + std::to_string(active) + " in progress";
      if (detached_downloads_.empty()) {
        if (const auto progress = download_records_.overall_progress()) {
          accessible_name +=
              ", " + std::to_string(std::lround(*progress * 100)) + " percent";
        }
      }
    }
    downloads_view_.footer->SetAccessibleName(accessible_name);
    for (auto it = rows.rbegin(); it != rows.rend(); ++it) {
      const auto status = detached_downloads_.contains(it->transfer_id)
                              ? "Status unavailable · source tab closed"
                              : it->status;
      auto label = it->name + " · " + status;
      if (it->state == AVEN_DOWNLOAD_RUNNING && !it->blocked &&
          !detached_downloads_.contains(it->transfer_id)) {
        label += " · " + std::to_string(it->received) + " bytes";
      }
      auto& row = render(it->transfer_id, label);
      const auto* transfer = FindDownload(*it);
      const bool actionable = transfer && transfer->callback;
      const bool playback = actionable && (it->can_pause || it->can_resume_now);
      const bool cancel = actionable && it->can_cancel;
      if ((!playback && row.playback->HasFocus()) ||
          (!cancel && row.cancel->HasFocus())) {
        downloads_view_.back->RequestFocus();
      }
      row.playback->SetVisible(playback);
      row.cancel->SetVisible(cancel);
      const auto title = it->can_resume_now ? "Resume" : "Pause";
      row.playback->SetID(it->can_resume_now ? kDownloadResume
                                             : kDownloadPause);
      row.playback->SetText(title);
      row.playback->SetAccessibleName(std::string(title) + " " + it->name);
      row.playback->SetTooltipText(std::string(title) + " " + it->name);
      row.cancel->SetAccessibleName("Cancel Download " + it->name);
      row.cancel->SetTooltipText("Cancel Download " + it->name);
      for (const auto& control : {row.playback, row.cancel}) {
        StyleButton(control, background_.hover, background_.foreground,
                    background_.secondary);
      }
    }
#else
    for (const auto& [key, download] : downloads_) {
      const auto detail =
          download.state == NativeDownload::State::kComplete    ? "Completed"
          : download.state == NativeDownload::State::kCancelled ? "Cancelled"
          : download.state == NativeDownload::State::kInterrupted
              ? "Interrupted"
          : download.percent < 0 ? "In Progress"
                                 : std::to_string(download.percent) + "%";
      const auto status = detached_downloads_.contains(download.transfer_id)
                              ? "Status unavailable · source tab closed"
                              : detail;
      render(download.transfer_id, download.name + " · " + status);
    }
#endif
    LayoutDownloads();
  }

  void LayoutDownloads() {
    const int width = downloads_view_.scroll->GetSize().width;
    const int rows = std::max(1, static_cast<int>(downloads_view_.rows.size()));
    downloads_view_.list->SetSize({width, rows * 43});
    downloads_view_.list->Layout();
  }

  bool ArchiveOpen() const {
#ifdef AVEN_CORE_BRIDGE
    return archive_.view && archive_.view->IsVisible();
#else
    return false;
#endif
  }

  bool LibraryOpen() const {
    return ArchiveOpen() ||
           (downloads_view_.panel && downloads_view_.panel->IsVisible());
  }

#ifdef AVEN_CORE_BRIDGE
  void BuildArchive() {
    auto& archive = archive_;
    archive.view = CefPanel::CreatePanel(nullptr);
    auto view_layout = Box(archive.view, false, {}, 0);
    auto header = CefPanel::CreatePanel(this);
    header->SetID(kSidebarHeader);
    Box(header, true, {0, 0, 0, 6}, 2, CEF_AXIS_ALIGNMENT_START,
        CEF_AXIS_ALIGNMENT_CENTER);
    archive.view->AddChildView(header);
    archive.caption = {Button(header, kMinimize, "−"),
                       Button(header, kMaximize, "□"),
                       Button(header, kCloseWindow, "×")};
    for (auto [control, name] :
         {std::pair{archive.caption[0], "Minimize"},
          std::pair{archive.caption[1], "Maximize"},
          std::pair{archive.caption[2], "Close window"}}) {
      control->SetAccessibleName(name);
      control->SetTooltipText(name);
      control->SetInsets({});
      control->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    }

    auto body = CefPanel::CreatePanel(nullptr);
    archive.view->AddChildView(body);
    view_layout->SetFlexForView(body, 1);
    auto body_layout = Box(body, true, {}, appearance::kSidebarDividerWidth);
    archive.rail = CefPanel::CreatePanel(this);
    archive.rail->SetID(kArchiveRail);
    auto rail_layout = Box(archive.rail, false, {8, 8, 8, 8}, 8);
    archive.rail_spacer = CefPanel::CreatePanel(nullptr);
    body->AddChildView(archive.rail);
    archive.title = Button(archive.rail, kArchiveRailTitle, "Archive");
    archive.title->SetFontList("Sans, Medium 11px");
    archive.title->SetAccessibleName("Archived Tabs, selected");
    archive.title->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    archive.title->SetInsets({});
    archive.title->SetFocusable(false);
    archive.title->SetInkDropEnabled(false);
    archive.title->SetTooltipText("Archived Tabs");
    archive.rail->AddChildView(archive.rail_spacer);
    rail_layout->SetFlexForView(archive.rail_spacer, 1);
    archive.back = Button(archive.rail, kArchiveBack, "←");
    archive.back->SetAccessibleName("Back to Browser");
    archive.back->SetTooltipText("Back to Browser (Escape)");
    archive.back->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);

    archive.section = CefPanel::CreatePanel(nullptr);
    auto section_layout = Box(archive.section, false, {8, 14, 8, 14}, 6);
    body->AddChildView(archive.section);
    body_layout->SetFlexForView(archive.section, 1);
    archive.search = CefTextfield::CreateTextfield(this);
    archive.search->SetID(kArchiveSearch);
    archive.search->SetAccessibleName("Search Archived Tabs");
    archive.search->SetPlaceholderText("Search Archived Tabs…");
    archive.section->AddChildView(archive.search);
    archive.status = Button(archive.section, kArchiveStatus, "");
    archive.status->SetFocusable(false);
    archive.status->SetInkDropEnabled(false);
    archive.scroll = CefScrollView::CreateScrollView(nullptr);
    archive.list = CefPanel::CreatePanel(nullptr);
    archive.list->SetID(kArchiveList);
    Box(archive.list, false, {}, kArchiveRowGap);
    archive.scroll->SetContentView(archive.list);
    archive.section->AddChildView(archive.scroll);
    section_layout->SetFlexForView(archive.scroll, 1);
    archive.paging = CefPanel::CreatePanel(nullptr);
    auto paging_layout = Box(archive.paging, true, {}, 6);
    archive.section->AddChildView(archive.paging);
    archive.previous = Button(archive.paging, kArchivePrevious, "‹");
    archive.previous->SetAccessibleName("Previous Page");
    archive.previous->SetTooltipText("Previous Page");
    archive.page_number = Button(archive.paging, kArchivePageNumber, "");
    paging_layout->SetFlexForView(archive.page_number, 1);
    archive.page_number->SetHorizontalAlignment(
        CEF_HORIZONTAL_ALIGNMENT_CENTER);
    archive.page_number->SetFocusable(false);
    archive.page_number->SetInkDropEnabled(false);
    archive.next = Button(archive.paging, kArchiveNext, "›");
    archive.next->SetAccessibleName("Next Page");
    archive.next->SetTooltipText("Next Page");

    archive.hint = CefPanel::CreatePanel(this);
    archive.hint->SetID(kArchiveHint);
    Box(archive.hint, false, {0, 12, 0, 12}, 8, CEF_AXIS_ALIGNMENT_CENTER);
    archive.prompt = Button(archive.hint, kArchiveTitle,
                            "Select a tab to return to browsing.");
    archive.prompt->SetFontList("Sans, 14px");
    archive.prompt->SetFocusable(false);
    archive.prompt->SetInkDropEnabled(false);
    archive.prompt->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    body->AddChildView(archive.hint);
    window_->AddChildView(archive.view);
    archive.view->SetVisible(false);
  }

  static std::string FormatArchiveDate(double seconds) {
    const auto now = std::chrono::duration<double>(
        std::chrono::system_clock::now().time_since_epoch());
    const auto elapsed = now - std::chrono::duration<double>(seconds);
    if (!std::isfinite(seconds) || elapsed.count() >= 60.0 * 60 * 24 * 36500)
      return "Date unavailable";
    if (elapsed.count() <= 0)
      return "Just now";
    const auto minutes =
        std::chrono::duration_cast<std::chrono::minutes>(elapsed);
    if (minutes.count() <= 0)
      return "Just now";
    if (minutes.count() < 60)
      return std::to_string(minutes.count()) +
             (minutes.count() == 1 ? " minute ago" : " minutes ago");
    const auto hours = std::chrono::duration_cast<std::chrono::hours>(elapsed);
    if (hours.count() < 24)
      return std::to_string(hours.count()) +
             (hours.count() == 1 ? " hour ago" : " hours ago");
    const auto days = hours.count() / 24;
    return std::to_string(days) + (days == 1 ? " day ago" : " days ago");
  }

  void ShowArchiveStatus(const std::string& text) {
    archive_.status->SetText(text);
    archive_.status->SetAccessibleName(text);
    archive_.status->SetTooltipText(text);
    archive_.status->SetVisible(!text.empty());
  }

  void RefreshArchiveSearch() {
    const std::string query = archive_.search->GetText().ToString();
    if (query == archive_.query)
      return;
    archive_.query = query;
    archive_.page = 0;
    RenderArchive();
  }

  void RenderArchive() {
    auto& archive = archive_;
    const auto rows = workspace_->archive_rows(archive.query);
    const size_t total_pages = std::max<size_t>(
        1, (rows.size() + kArchivePageSize - 1) / kArchivePageSize);
    archive.page = std::min(archive.page, total_pages - 1);
    archive.paging->SetVisible(total_pages > 1);
    archive.previous->SetEnabled(archive.page != 0);
    archive.next->SetEnabled(archive.page + 1 < total_pages);
    archive.page_number->SetText(std::to_string(archive.page + 1) + " of " +
                                 std::to_string(total_pages));
    archive.list->RemoveAllChildViews();
    archive.buttons.clear();
    if (rows.empty()) {
      const auto empty =
          Button(archive.list, kArchiveTitle,
                 archive.query.empty() ? "No Archived Tabs"
                                       : "No matching archived tabs");
      empty->SetFocusable(false);
      empty->SetInkDropEnabled(false);
      StyleButton(empty, background_.sidebar, background_.secondary,
                  background_.secondary);
    }
    const size_t start = archive.page * kArchivePageSize;
    for (size_t index = start;
         index < std::min(rows.size(), start + kArchivePageSize); ++index) {
      const auto& item = rows[index];
      const auto date = FormatArchiveDate(item.closed_at);
      const auto details = item.title + " · " + item.host + " · " + date;
      const auto action = item.restorable ? "Restore " + details
                                          : details + " · Restore unavailable";
      const auto button =
          Button(archive.list, kArchiveRow,
                 details + (item.restorable ? "  ↶" : " · Unavailable"));
      button->SetFontList("Sans, 13px");
      button->SetAccessibleName(action);
      button->SetTooltipText(action);
      button->SetEnabled(item.restorable);
      button->SetImage(CEF_BUTTON_STATE_NORMAL,
                       GlobeIcon(background_.secondary));
      StyleButton(button, background_.hover, background_.foreground,
                  background_.secondary);
      archive.buttons.emplace_back(button, item.id);
    }
    Layout();
  }

  void LayoutArchive(int width) {
    auto& archive = archive_;
    const int panel_width =
        std::min(kArchivePanelWidth, std::max(360, width - 280));
    const bool show_hint = width >= panel_width + 170;
    archive.hint->SetVisible(show_hint);
    const int hint_width =
        std::max(0, width - panel_width - 2 * appearance::kSidebarDividerWidth);
    if (archive.hint_width != hint_width) {
      archive.hint_width = hint_width;
      archive.hint->InvalidateLayout();
    }
    const auto size = archive.scroll->GetSize();
    const auto rows = static_cast<int>(archive.list->GetChildViewCount());
    archive.list->SetSize(
        {size.width, rows * (kArchiveRowHeight + kArchiveRowGap)});
    archive.list->Layout();
  }

  void ShowArchive() {
    if (!window_ || !workspace_ || LibraryOpen() || settings_window_ ||
        closing_ || unload_callback_ || !quick_view_.id.empty() ||
        recent_tabs_.session || workspace_editor_.overlay->IsVisible() ||
        store_.command_bar_presented()) {
      return;
    }
    CancelDirectArchiveRestore();
    DismissFind(false);
    ++pane_focus_generation_;
    ++archive_.generation;
    archive_.query.clear();
    archive_.search->SetText("");
    archive_.page = 0;
    ShowArchiveStatus({});
    sidebar_->SetEnabled(false);
    page_.view()->SetEnabled(false);
    for (const auto& tab : tabs_) {
      if (const auto browser = tab.view ? tab.view->GetBrowser() : nullptr) {
        browser->GetHost()->SetAccessibilityState(STATE_DISABLED);
        archive_.hidden_accessibility.insert(browser->GetIdentifier());
      }
    }
    archive_.view->SetVisible(true);
    Update();
    RenderArchive();
    archive_.search->RequestFocus();
  }

  void DismissArchive(bool focus = true) {
    if (!ArchiveOpen())
      return;
    ++archive_.generation;
    archive_.pending.reset();
    archive_.view->SetVisible(false);
    sidebar_->SetEnabled(!unload_callback_);
    page_.view()->SetEnabled(!unload_callback_);
    for (const int id : archive_.hidden_accessibility) {
      if (const auto* tab = Find(id); tab && tab->view) {
        if (const auto browser = tab->view->GetBrowser()) {
          browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
        }
      }
    }
    archive_.hidden_accessibility.clear();
    Update();
    if (focus)
      FocusPage();
  }

  void CancelDirectArchiveRestore() {
    if (archive_.pending && !archive_.pending->archive_generation)
      archive_.pending.reset();
    if (!restore_status_ || restore_status_->GetText().empty())
      return;
    restore_status_->SetText("");
    restore_status_->SetAccessibleName("");
    restore_status_->SetTooltipText("");
    restore_status_overlay_->SetVisible(false);
  }

  bool CanReopenLastClosed() const {
    return window_ && window_->IsActive() && workspace_ && !child_ &&
           !closing_ && !unload_callback_ && !app_menu_open_ &&
           !LibraryOpen() && !recent_tabs_.session && quick_view_.id.empty() &&
           !workspace_editor_.overlay->IsVisible() && !settings_window_ &&
           !process_->IsHiddenPrimary(*this);
  }

  bool HandleReopenKey(const CefKeyboardInputEvent& event) {
    constexpr uint32_t kModifiers =
        CEF_EVENTFLAG_CONTROL_DOWN | CEF_EVENTFLAG_SHIFT_DOWN |
        CEF_EVENTFLAG_ALT_DOWN | CEF_EVENTFLAG_COMMAND_DOWN |
        CEF_EVENTFLAG_ALTGR_DOWN;
    if (!workspace_ || child_ || event.type != CEF_KEY_EVENT_RAWKEYDOWN ||
        event.windows_key_code != 'T' ||
        (event.modifiers & kModifiers) !=
            (CEF_EVENTFLAG_CONTROL_DOWN | CEF_EVENTFLAG_SHIFT_DOWN)) {
      return false;
    }
    if (!(event.modifiers & CEF_EVENTFLAG_IS_REPEAT)) {
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::ReopenLastClosed,
                                         CefRefPtr<AvenWindow>(this)));
    }
    return true;
  }

  void ReopenLastClosed() {
    if (!CanReopenLastClosed() || archive_.pending)
      return;
    const auto archived = workspace_->archive_rows();
    if (archived.empty())
      return;
    if (store_.command_bar_presented())
      Dismiss();
    const auto* space = workspace_sidebar_.selected_space();
    const auto* tab = workspace_sidebar_.selected_tab();
    BeginArchiveRestoreRequest({0,
                                archived.front().id,
                                {},
                                std::nullopt,
                                space ? space->id : "",
                                tab ? tab->id : "",
                                activation_generation_});
  }

  void BeginArchiveRestore(uint64_t generation, const std::string& id) {
    BeginArchiveRestoreRequest({0, id, {}, generation, {}, {}, 0});
  }

  bool ArchiveRestoreCurrent(const ArchiveView::PendingRestore& request) const {
    if (!window_ || closing_ || unload_callback_)
      return false;
    if (request.archive_generation)
      return ArchiveOpen() &&
             *request.archive_generation == archive_.generation;
    const auto* space = workspace_sidebar_.selected_space();
    const auto* tab = workspace_sidebar_.selected_tab();
    return CanReopenLastClosed() && !store_.command_bar_presented() &&
           request.activation_generation == activation_generation_ &&
           request.source_space == (space ? space->id : "") &&
           request.source_tab == (tab ? tab->id : "");
  }

  void ReportArchiveRestore(const ArchiveView::PendingRestore& request,
                            const std::string& message) {
    if (request.archive_generation) {
      ShowArchiveStatus(message);
      Layout();
    } else {
      restore_status_->SetText(message);
      restore_status_->SetAccessibleName(message);
      restore_status_->SetTooltipText(message);
      Layout();
    }
  }

  void BeginArchiveRestoreRequest(ArchiveView::PendingRestore request) {
    if (archive_.pending || !ArchiveRestoreCurrent(request))
      return;
    const auto plan = workspace_->PrepareArchiveRestore(request.id);
    if (!plan || aven::ValidateHttpURL(plan.url).empty()) {
      ReportArchiveRestore(request,
                           "Could not open this archived tab in its profile.");
      return;
    }
    request.profile = plan.profile_id;
    if (profiles_.Find(plan.profile_id)) {
      CommitArchiveRestore(request);
      return;
    }
    ReportArchiveRestore(request, "Opening this tab’s profile…");
    const auto token = ++archive_.next_restore_token;
    request.token = token;
    archive_.pending = std::move(request);
    process_->PrepareProfileContext(
        plan.profile_id, base::BindOnce(&AvenWindow::CompleteArchiveProfile,
                                        CefRefPtr<AvenWindow>(this), token));
  }

  void CompleteArchiveProfile(uint64_t token,
                              CefRefPtr<CefRequestContext> context) {
    if (!archive_.pending || archive_.pending->token != token) {
      return;
    }
    auto request = std::move(*archive_.pending);
    archive_.pending.reset();
    if (!ArchiveRestoreCurrent(request)) {
      if (!request.archive_generation)
        CancelDirectArchiveRestore();
      return;
    }
    if (context) {
      CommitArchiveRestore(request);
    } else {
      ReportArchiveRestore(
          request, "Could not open this archived tab’s profile storage.");
    }
  }

  void CommitArchiveRestore(const ArchiveView::PendingRestore& request) {
    const auto plan = workspace_->PrepareArchiveRestore(request.id);
    const auto context = profiles_.Find(request.profile);
    const auto url = plan ? aven::ValidateHttpURL(plan.url) : std::string();
    if (url.empty() || plan.profile_id != request.profile || !context) {
      ReportArchiveRestore(request,
                           "Could not open this archived tab in its profile.");
      return;
    }
    // CEF attaches the browser to its native widget only when added. Prepare
    // the Views object before consuming the archive and mount it after saving.
    const auto view = CefBrowserView::CreateBrowserView(
        process_, url, {}, nullptr, context, process_);
    if (!view) {
      ReportArchiveRestore(request,
                           "Could not create a browser for this archived tab.");
      return;
    }
    const auto result =
        workspace_->RestoreArchivedTab(request.id, request.profile);
    if (!result) {
      ReportArchiveRestore(request, result.error.empty()
                                        ? "Could not restore this tab."
                                        : result.error);
      return;
    }
    if (!request.archive_generation)
      ReportArchiveRestore(request, {});
    process_->PublishWorkspace(*this);
    const auto* restored = workspace_sidebar_.selected_tab();
    if (restored && restored->id == result.id &&
        restored->profile_id == request.profile) {
      Tab tab;
      tab.view = view;
      tab.url = url;
      tab.title = restored->title;
      tab.workspace_id = restored->id;
      tab.profile_id = request.profile;
      tabs_.push_back(std::move(tab));
      process_->hosts.ExpectView(view.get(), this);
      page_.Add(view);
    }
    DismissArchive(false);
    AttachSelectedWorkspaceTab();
  }
#endif

  void ToggleDownloads() {
    const bool open = !downloads_view_.panel->IsVisible();
    if (open) {
      if (store_.command_bar_presented())
        Dismiss();
      DismissFind(false);
    }
    downloads_view_.panel->SetVisible(open);
    if (add_)
      add_->SetEnabled(!open);
    scroll_->SetEnabled(!open);
    downloads_view_.footer->SetEnabled(!open);
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      workspace_sidebar_.essentials->SetEnabled(!open);
      workspace_sidebar_.footer->SetEnabled(!open);
    }
#endif
    Update();
    UpdateDownloads();
    if (open)
      downloads_view_.back->RequestFocus();
    else
      FocusPage();
  }

  void LayoutFindBar(int width, int reserved_sidebar_width, bool left) {
    constexpr int kPanelWidth = 360;
    constexpr int kPanelHeight = 44;
    constexpr int kPanelInset = 12;
    const int right = width - (left ? 0 : reserved_sidebar_width) - kPanelInset;
    const int panel_width =
        std::min(kPanelWidth, width - reserved_sidebar_width - 24);
    find_bar_.overlay->SetBounds({right - panel_width,
                                  kBrowserToolbarHeight + kPanelInset,
                                  panel_width, kPanelHeight});
    LayoutFindContents(panel_width);
  }

  void LayoutFindContents(int panel_width) {
    constexpr int kPanelInset = 12;
    constexpr int kButtonSize = 24;
    constexpr int kCountWidth = 62;
    const int count_x =
        panel_width - kPanelInset - 3 * kButtonSize - kCountWidth;
    find_bar_.input->SetBounds(
        {kPanelInset, 7, std::max(0, count_x - kPanelInset), 30});
    find_bar_.count->SetBounds({count_x, 10, kCountWidth, kButtonSize});
    const int button_x = count_x + kCountWidth;
    find_bar_.previous->SetBounds({button_x, 10, kButtonSize, kButtonSize});
    find_bar_.next->SetBounds(
        {button_x + kButtonSize, 10, kButtonSize, kButtonSize});
    find_bar_.close->SetBounds(
        {button_x + 2 * kButtonSize, 10, kButtonSize, kButtonSize});
  }

  void StyleFindBar() {
    find_bar_.panel->SetBackgroundColor(background_.command_bar);
    find_bar_.input->SetBackgroundColor(
        window_->GetThemeColor(CEF_ColorPrimaryBackground));
    for (const auto& button : {find_bar_.count, find_bar_.previous,
                               find_bar_.next, find_bar_.close}) {
      StyleButton(button, background_.command_bar, background_.foreground,
                  background_.secondary);
    }
  }

  void UpdateFindCount() {
    const bool has_query = !find_bar_.query.empty();
    find_bar_.count->SetVisible(has_query);
    find_bar_.previous->SetEnabled(has_query);
    find_bar_.next->SetEnabled(has_query);
    if (has_query) {
      find_bar_.count->SetText(std::to_string(find_bar_.ordinal) + " of " +
                               std::to_string(find_bar_.total));
    }
  }

  void SearchPage(bool forward, bool next) {
    const auto browser = Current();
    if (!browser || browser->GetIdentifier() != find_bar_.browser_id)
      return;
    const auto text = find_bar_.input->GetText().ToString();
    const bool restart = text != find_bar_.query || !next;
    find_bar_.activate_initial = restart && !text.empty();
    find_bar_.forward = forward;
    if (restart) {
      // CEF's Chromium FindTabHelper discards replies from stopped sessions.
      browser->GetHost()->StopFinding(true);
      find_bar_.query = text;
      find_bar_.ordinal = 0;
      find_bar_.total = 0;
      UpdateFindCount();
    }
    // CEF's findNext flag maps to FindTabHelper's find_match. Set it for
    // initial requests as well to activate the first match after the stop.
#ifdef AVEN_CORE_BRIDGE
    switch (aven::desktop::ResolveFindAction(text, forward, !restart)) {
      case AVEN_FIND_SEARCH_INITIAL_FORWARD:
      case AVEN_FIND_SEARCH_NEXT_FORWARD:
        browser->GetHost()->Find(text, true, false, true);
        break;
      case AVEN_FIND_SEARCH_INITIAL_BACKWARD:
      case AVEN_FIND_SEARCH_NEXT_BACKWARD:
        browser->GetHost()->Find(text, false, false, true);
        break;
      case AVEN_FIND_STOP:
        if (!restart)
          browser->GetHost()->StopFinding(true);
        break;
    }
#else
    if (!text.empty())
      browser->GetHost()->Find(text, forward, false, true);
#endif
  }

  void ShowFind(bool focus, bool forward = true, bool next = false) {
    const auto browser = Current();
    if (!browser || !browser->HasDocument())
      return;
    if (store_.command_bar_presented())
      Dismiss();
    find_bar_.browser_id = browser->GetIdentifier();
    find_bar_.overlay->SetVisible(true);
    StyleFindBar();
    Layout();
    SearchPage(forward, next);
    if (focus)
      find_bar_.input->RequestFocus();
  }

  void DismissFind(bool focus = true) {
    if (!find_bar_.overlay || !find_bar_.overlay->IsVisible())
      return;
    find_bar_.overlay->SetVisible(false);
    if (const auto* tab = Find(find_bar_.browser_id); tab && tab->view) {
      if (const auto browser = tab->view->GetBrowser())
        browser->GetHost()->StopFinding(true);
    }
    find_bar_.browser_id = 0;
    find_bar_.result_id = 0;
    find_bar_.query.clear();
    find_bar_.ordinal = 0;
    find_bar_.total = 0;
    find_bar_.activate_initial = false;
    UpdateFindCount();
    if (focus)
      FocusPage();
  }

#ifdef AVEN_CORE_BRIDGE
  void BuildPageActions() {
    auto& actions = page_actions_;
    actions.scrim = CefPanel::CreatePanel(nullptr);
    actions.scrim->SetToFillLayout();
    actions.dismiss = Button(actions.scrim, kPageActionsDismiss, "");
    actions.dismiss->SetFocusable(false);
    actions.dismiss->SetInkDropEnabled(false);
    actions.scrim_overlay =
        window_->AddOverlayView(actions.scrim, CEF_DOCKING_MODE_CUSTOM, false);
    actions.panel = CefPanel::CreatePanel(this);
    actions.panel->SetID(kPageActionsPanel);
    const auto label = [&](const char* font) {
      const auto view = Button(actions.panel, kEmptyTitle, "");
      view->SetFontList(font);
      view->SetFocusable(false);
      view->SetInkDropEnabled(false);
      view->SetMinimumSize({0, 28});
      return view;
    };
    actions.origin = label("Sans, Bold 14px");
    constexpr std::array kLabels = {"−", "100%", "+"};
    constexpr std::array kNames = {"Zoom Out", "Reset Zoom", "Zoom In"};
    for (size_t i = 0; i < actions.zoom.size(); ++i) {
      auto button = Button(actions.panel, kPageZoomOut + i, kLabels[i]);
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      button->SetMinimumSize({40, 32});
      button->SetInsets({});
      button->SetAccessibleName(kNames[i]);
      actions.zoom[i] = button;
    }
    actions.security = label("Sans, 12px");
    actions.overlay =
        window_->AddOverlayView(actions.panel, CEF_DOCKING_MODE_CUSTOM, true);
  }

  bool PageActionsOpen() const {
    return page_actions_.overlay && page_actions_.overlay->IsVisible();
  }

  void LayoutPageActions(int width) {
    constexpr int kSide = 40;
    constexpr int kGap = 4;
    constexpr int kPadding = 14;
    const int body = width - 2 * kPadding;
    if (body < 2 * (kSide + kGap))
      return;
    page_actions_.origin->SetBounds({kPadding, 10, body, 30});
    page_actions_.security->SetBounds({kPadding, 86, body, 26});
    page_actions_.zoom[0]->SetBounds({kPadding, 46, kSide, 32});
    page_actions_.zoom[1]->SetBounds(
        {kPadding + kSide + kGap, 46, body - 2 * (kSide + kGap), 32});
    page_actions_.zoom[2]->SetBounds({width - kPadding - kSide, 46, kSide, 32});
  }

  bool PageActionsAvailable() const {
    return page_actions_.anchor && window_ && window_->IsActive() &&
           AppMenuAvailable() && !settings_window_ && !find_bar_.browser_id;
  }

  std::optional<aven::desktop::CefPageActionFacts> PageActionFacts(
      CefRefPtr<CefBrowser> browser,
      const Tab* tab) {
    if (!browser || !tab || !tab->document_loaded || tab->detaching ||
        browser->GetIdentifier() != tab->browser_id) {
      return std::nullopt;
    }
    const auto frame = browser->GetMainFrame();
    if (!frame || frame->GetIdentifier().ToString() != tab->document_frame)
      return std::nullopt;
    return aven::desktop::ReadCefPageActionFacts(browser, tab->document_url);
  }

  void InvalidatePageActionsDocument(Tab& tab) {
    ++tab.document_generation;
    tab.document_frame.clear();
    tab.document_url.clear();
    tab.document_loaded = false;
    if (page_actions_.browser_id == tab.browser_id)
      DismissPageActions(false);
    UpdatePageActions();
  }

  void StylePageActions(bool insecure = false) {
    auto& actions = page_actions_;
    const auto surface = background_.command_bar;
    const auto foreground = background_.foreground;
    const auto secondary = background_.secondary;
    actions.anchor->SetImage(CEF_BUTTON_STATE_NORMAL,
                             PageActionsIcon(foreground));
    actions.anchor->SetImage(CEF_BUTTON_STATE_DISABLED,
                             PageActionsIcon(secondary));
    StyleButton(actions.anchor,
                PageActionsOpen() ? background_.selection : background_.window,
                foreground, secondary);
    if (!PageActionsOpen())
      return;
    actions.scrim->SetBackgroundColor(0);
    actions.dismiss->SetBackgroundColor(0);
    actions.panel->SetBackgroundColor(surface);
    StyleButton(actions.origin, surface, foreground, secondary);
    for (const auto& button : actions.zoom)
      StyleButton(button, Blend(surface, foreground, 0.07), foreground,
                  secondary);
    const auto warning = CefColorGetR(surface) < 128
                             ? CefColorSetARGB(255, 255, 179, 170)
                             : CefColorSetARGB(255, 137, 36, 27);
    StyleButton(actions.security, surface, insecure ? warning : secondary,
                secondary);
  }

  bool PresentPageActionFacts(const Tab& tab,
                              const aven::desktop::CefPageActionFacts& facts) {
    CefURLParts parts;
    if (!CefParseURL(tab.document_url, parts) || !parts.host.length)
      return false;
    int32_t percent = 0;
    int32_t insecure = 0;
    using Text = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
    const Text security(aven_core_page_action_presentation(
                            tab.document_url.c_str(), facts.security,
                            facts.zoom_factor, &percent, &insecure),
                        &aven_core_dispose_string);
    if (!security)
      return false;
    auto& actions = page_actions_;
    std::string origin = CefString(&parts.host).ToString();
    if (parts.port.length)
      origin += ":" + CefString(&parts.port).ToString();
    actions.origin->SetText(origin);
    actions.origin->SetTooltipText(origin);
    actions.origin->SetAccessibleName(origin);
    actions.origin->SetImage(CEF_BUTTON_STATE_NORMAL,
                             GlobeIcon(background_.secondary, 18));
    actions.security->SetText(security.get());
    actions.security->SetAccessibleName(security.get());
    const auto percentage = std::to_string(percent) + "%";
    actions.zoom[1]->SetText(percentage);
    actions.zoom[1]->SetTooltipText("Reset Zoom · " + percentage);
    actions.zoom[1]->SetAccessibleName("Reset Zoom, " + percentage);
    const std::array available = {facts.can_zoom_out, facts.can_reset_zoom,
                                  facts.can_zoom_in};
    for (size_t i = 0; i < available.size(); ++i)
      actions.zoom[i]->SetEnabled(available[i]);
    StylePageActions(insecure != 0);
    return true;
  }

  void UpdatePageActions() {
    if (!page_actions_.anchor || !page_actions_.overlay)
      return;
    const auto* tab = CurrentTab();
    const auto facts =
        PageActionsAvailable() ? PageActionFacts(Current(), tab) : std::nullopt;
    page_actions_.anchor->SetEnabled(facts.has_value());
    if (PageActionsOpen() &&
        (!facts || page_actions_.browser_id != tab->browser_id ||
         page_actions_.document_generation != tab->document_generation ||
         !PresentPageActionFacts(*tab, *facts))) {
      DismissPageActions(false);
    }
  }

  void TogglePageActions() {
    if (PageActionsOpen()) {
      DismissPageActions();
      return;
    }
    if (!PageActionsAvailable())
      return;
    const auto* tab = CurrentTab();
    const auto facts = PageActionFacts(Current(), tab);
    if (!facts)
      return;
    page_actions_.browser_id = tab->browser_id;
    page_actions_.document_generation = tab->document_generation;
    page_actions_.scrim_overlay->SetVisible(true);
    page_actions_.overlay->SetVisible(true);
    if (!PresentPageActionFacts(*tab, *facts)) {
      DismissPageActions();
      return;
    }
    sidebar_->SetEnabled(false);
    page_.view()->SetEnabled(false);
    Layout();
    page_actions_.zoom[facts->can_zoom_in ? 2 : 0]->RequestFocus();
  }

  void DismissPageActions(bool focus = true) {
    if (!PageActionsOpen())
      return;
    page_actions_.overlay->SetVisible(false);
    page_actions_.scrim_overlay->SetVisible(false);
    page_actions_.browser_id = 0;
    page_actions_.document_generation = 0;
    sidebar_->SetEnabled(true);
    page_.view()->SetEnabled(true);
    StylePageActions();
    Layout();
    if (focus)
      FocusPage();
  }

  void ZoomPage(int action) {
    if (!PageActionsOpen())
      return;
    const auto browser = Current();
    const auto* tab = CurrentTab();
    if (!PageActionsAvailable() || !PageActionFacts(browser, tab) ||
        page_actions_.browser_id != tab->browser_id ||
        page_actions_.document_generation != tab->document_generation) {
      DismissPageActions();
      return;
    }
    const auto command = kPageZoomCommands[action - kPageZoomOut];
    const auto host = browser->GetHost();
    if (host->CanZoom(command))
      host->Zoom(command);
    UpdatePageActions();
  }
#endif

  void BuildCommandBar() {
    command_.scrim = CefPanel::CreatePanel(nullptr);
    command_.scrim->SetToFillLayout();
    command_.dismiss = Button(command_.scrim, kDismiss, "");
    command_.dismiss->SetAccessibleName("Dismiss command bar");
    command_.dismiss->SetFocusable(false);
    command_.dismiss->SetInkDropEnabled(false);
    command_.scrim_overlay =
        window_->AddOverlayView(command_.scrim, CEF_DOCKING_MODE_CUSTOM, true);
    command_.panel = CefPanel::CreatePanel(this);
    command_.panel->SetID(kCommandPanel);
    command_.input = CefTextfield::CreateTextfield(this);
    command_.input->SetID(kInput);
    command_.input->SetPlaceholderText(kSearchOrEnterURL);
    command_.input->SetAccessibleName("Search or Enter URL");
    command_.input->SetFontList("Sans, 17px");
    command_.panel->AddChildView(command_.input);
    command_.result =
        Button(command_.panel, kSubmit, "Enter a web address or search.");
    command_.result->SetInsets({0, 12, 0, 12});
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      command_.result->SetVisible(false);
      command_scroll_ = CefScrollView::CreateScrollView(nullptr);
      command_result_list_ = CefPanel::CreatePanel(nullptr);
      Box(command_result_list_, false, {}, appearance::kCommandBarRowSpacing);
      command_scroll_->SetContentView(command_result_list_);
      command_.panel->AddChildView(command_scroll_);
    }
#endif
    command_.overlay =
        window_->AddOverlayView(command_.panel, CEF_DOCKING_MODE_CUSTOM, true);
  }

  void BuildUnloadPrompt() {
    unload_prompt_.scrim = CefPanel::CreatePanel(nullptr);
    unload_prompt_.scrim_overlay = window_->AddOverlayView(
        unload_prompt_.scrim, CEF_DOCKING_MODE_CUSTOM, false);
    unload_prompt_.panel = CefPanel::CreatePanel(this);
    unload_prompt_.panel->SetID(kUnloadPanel);
    unload_prompt_.message = Button(unload_prompt_.panel, kUnloadMessage, "");
    unload_prompt_.message->SetFocusable(false);
    unload_prompt_.message->SetInkDropEnabled(false);
    unload_prompt_.message->SetFontList("Sans, Bold 15px");
    unload_prompt_.cancel =
        Button(unload_prompt_.panel, kStayOnPage, "Stay on Page");
    unload_prompt_.accept =
        Button(unload_prompt_.panel, kLeavePage, "Leave Page");
    unload_prompt_.overlay = window_->AddOverlayView(
        unload_prompt_.panel, CEF_DOCKING_MODE_CUSTOM, true);
  }

#ifdef AVEN_CORE_BRIDGE
  void BuildRecentTabs() {
    recent_tabs_.root = CefPanel::CreatePanel(nullptr);
    recent_tabs_.scrim = Button(recent_tabs_.root, kRecentDismiss, "");
    recent_tabs_.scrim->SetAccessibleName("Dismiss Recent Tabs");
    recent_tabs_.scrim->SetFocusable(false);
    recent_tabs_.scrim->SetInkDropEnabled(false);
    recent_tabs_.panel = CefPanel::CreatePanel(nullptr);
    recent_tabs_.heading =
        Button(recent_tabs_.panel, kRecentHeading, "Recent Tabs");
    recent_tabs_.heading->SetFocusable(false);
    recent_tabs_.heading->SetInkDropEnabled(false);
    recent_tabs_.heading->SetFontList("Sans, Bold 12px");
    for (auto& row : recent_tabs_.buttons) {
      row = Button(recent_tabs_.panel, kRecentRow, "");
      row->SetFontList("Sans, 13px");
    }
    recent_tabs_.root->AddChildView(recent_tabs_.panel);
    recent_tabs_.overlay = window_->AddOverlayView(
        recent_tabs_.root, CEF_DOCKING_MODE_CUSTOM, true);
  }

  bool CanCycleRecentTabs() const {
    return window_ && window_->IsActive() && workspace_ && !child_ &&
           !closing_ && !unload_callback_ && quick_view_.id.empty() &&
           !LibraryOpen() && !workspace_editor_.overlay->IsVisible() &&
           !store_.command_bar_presented() && !find_bar_.overlay->IsVisible();
  }

  bool HandleRecentKey(const CefKeyboardInputEvent& event) {
    if (!window_ || !workspace_)
      return false;
    constexpr uint32_t kChordModifiers =
        CEF_EVENTFLAG_CONTROL_DOWN | CEF_EVENTFLAG_SHIFT_DOWN |
        CEF_EVENTFLAG_ALT_DOWN | CEF_EVENTFLAG_COMMAND_DOWN |
        CEF_EVENTFLAG_ALTGR_DOWN;
    const int key = event.windows_key_code;
    const auto modifiers = event.modifiers & kChordModifiers;
    const bool control = modifiers & CEF_EVENTFLAG_CONTROL_DOWN;
    if (event.type == CEF_KEY_EVENT_KEYUP && recent_tabs_.session &&
        (key == 17 || key == 162 || key == 163) && !control) {
      if (recent_tabs_.closing_browser || unload_callback_)
        recent_tabs_.commit_after_close = true;
      else
        FinishRecentTabs();
      return true;
    }
    if (event.type != CEF_KEY_EVENT_RAWKEYDOWN)
      return false;
    const bool reverse =
        (key == 9 && modifiers == (CEF_EVENTFLAG_CONTROL_DOWN |
                                   CEF_EVENTFLAG_SHIFT_DOWN)) ||
        (key == 192 && modifiers == CEF_EVENTFLAG_CONTROL_DOWN);
    if ((reverse || (key == 9 && modifiers == CEF_EVENTFLAG_CONTROL_DOWN)) &&
        CanCycleRecentTabs()) {
      CycleRecentTabs(reverse);
      return true;
    }
    if (!recent_tabs_.session || unload_callback_)
      return false;
    if (key == 27) {
      DismissRecentTabs();
      return true;
    }
    if (key == 'W' && modifiers == CEF_EVENTFLAG_CONTROL_DOWN) {
      if (!(event.modifiers & CEF_EVENTFLAG_IS_REPEAT))
        CloseRecentTab();
      return true;
    }
    if (key == 13 && !modifiers) {
      FinishRecentTabs();
      return true;
    }
    return false;
  }

  void CycleRecentTabs(bool backward) {
    DismissPageActions(false);
    auto& recent = recent_tabs_;
    if (recent.closing_browser)
      return;
    if (recent.session) {
      if (!recent.session->Advance(backward)) {
        DismissRecentTabs();
        return;
      }
    } else {
      auto session = workspace_->NewRecentTabs(backward);
      if (!session)
        return;
      recent.session.emplace(std::move(session));
      ++recent.generation;
      sidebar_->SetEnabled(false);
      page_.view()->SetEnabled(false);
      recent.overlay->SetVisible(true);
    }
    RenderRecentTabs();
  }

  int RecentRowsPerPage() const {
    const int height = window_->GetClientAreaBoundsInScreen().height;
    return std::clamp(
        (height - kRecentRowsTop - kRecentPanelInset - 24 + kRecentRowGap) /
            (kRecentRowHeight + kRecentRowGap),
        1, kRecentMaximumRows);
  }

  void LayoutRecentTabs() {
    auto& recent = recent_tabs_;
    if (!recent.session)
      return;
    const auto client = window_->GetClientAreaBoundsInScreen();
    const int width = std::min(kRecentWidth, client.width - 24);
    const int list = recent.visible_rows * (kRecentRowHeight + kRecentRowGap) -
                     kRecentRowGap;
    const int height = kRecentRowsTop + list + kRecentPanelInset;
    recent.overlay->SetBounds({0, 0, client.width, client.height});
    recent.scrim->SetBounds({0, 0, client.width, client.height});
    recent.panel->SetBounds({(client.width - width) / 2,
                             (client.height - height) / 2, width, height});
    recent.heading->SetBounds(
        {kRecentPanelInset, 8, width - 2 * kRecentPanelInset, 30});
    for (int index = 0; index < recent.visible_rows; ++index) {
      recent.buttons[index]->SetBounds(
          {kRecentPanelInset,
           kRecentRowsTop + index * (kRecentRowHeight + kRecentRowGap),
           width - 2 * kRecentPanelInset, kRecentRowHeight});
    }
  }

  void RenderRecentTabs() {
    auto& recent = recent_tabs_;
    if (!recent.session)
      return;
    const auto rows = recent.session->rows();
    if (rows.empty()) {
      DismissRecentTabs();
      return;
    }
    const auto highlighted =
        std::ranges::find(rows, true, &RecentTabRow::highlighted);
    const int per_page = RecentRowsPerPage();
    const auto position =
        highlighted == rows.end() ? 0 : highlighted - rows.begin();
    const size_t start = position / per_page * per_page;
    recent.visible_rows = std::min<size_t>(rows.size() - start, per_page);
    recent.scrim->SetBackgroundColor(CefColorSetARGB(41, 0, 0, 0));
    recent.panel->SetBackgroundColor(background_.command_bar);
    StyleButton(recent.heading, background_.command_bar, background_.secondary,
                background_.secondary);
    const auto highlight =
        Blend(background_.command_bar, background_.foreground, 0.10);
    CefRefPtr<CefLabelButton> focus;
    for (size_t index = 0; index < recent.buttons.size(); ++index) {
      auto& button = recent.buttons[index];
      if (index >= static_cast<size_t>(recent.visible_rows)) {
        recent.tab_ids[index].clear();
        button->SetAccessibleName("");
        button->SetFocusable(false);
        button->SetEnabled(false);
        button->SetVisible(false);
        continue;
      }
      const auto& row = rows[start + index];
      recent.tab_ids[index] = row.tab_id;
      button->SetVisible(true);
      button->SetEnabled(true);
      button->SetFocusable(true);
      button->SetText(row.title + "  ·  " + row.space_title);
      button->SetAccessibleName(row.title + ", " + row.space_title +
                                (row.highlighted ? ", selected" : ""));
      button->SetTooltipText(row.title + " · " + row.space_title);
      const auto* tab = FindWorkspaceTab(row.tab_id);
      button->SetImage(CEF_BUTTON_STATE_NORMAL,
                       tab && tab->favicon
                           ? tab->favicon
                           : GlobeIcon(background_.secondary, 18));
      StyleButton(button, row.highlighted ? highlight : background_.command_bar,
                  background_.foreground, background_.secondary);
      if (row.highlighted)
        focus = button;
    }
    LayoutRecentTabs();
    if (focus && !unload_callback_ && !closing_)
      focus->RequestFocus();
  }

  void DismissRecentTabs(bool focus = true) {
    auto& recent = recent_tabs_;
    if (!recent.session)
      return;
    recent.session.reset();
    recent.commit_after_close = false;
    recent.overlay->SetVisible(false);
    sidebar_->SetEnabled(!unload_callback_);
    page_.view()->SetEnabled(!unload_callback_);
    if (focus && !unload_callback_)
      FocusPage();
  }

  void ChooseRecentRow(uint64_t generation, const std::string& id) {
    if (recent_tabs_.generation == generation)
      FinishRecentTabs(id);
  }

  void FinishRecentTabs(std::string_view explicit_id = {}) {
    auto& recent = recent_tabs_;
    if (!recent.session || recent.closing_browser || unload_callback_)
      return;
    const auto id = recent.session->Choice(explicit_id);
    DismissRecentTabs(false);
    if (!id.empty()) {
      const auto* row = workspace_sidebar_.Find(WorkspaceRowKind::kTab, id);
      const auto* tab = FindWorkspaceTab(id);
      const auto browser = tab && tab->view ? tab->view->GetBrowser() : nullptr;
      const auto context = row ? profiles_.Find(row->profile_id) : nullptr;
      if (row && !(row->flags & WorkspaceRow::kUnsupportedNavigation) &&
          (!tab ||
           (!tab->detaching && row->profile_id == tab->profile_id &&
            (!browser ||
             (context &&
              context->IsSame(browser->GetHost()->GetRequestContext()))))) &&
          AllowWorkspaceNavigation(row->url, row->profile_id, id) &&
          ApplyWorkspace(WorkspaceAction::kSelectTab, id)) {
        RefreshWorkspace();
        AttachSelectedWorkspaceTab();
        return;
      }
    }
    FocusPage();
  }

  void CloseRecentTab() {
    auto& recent = recent_tabs_;
    if (!recent.session || recent.closing_browser || unload_callback_)
      return;
    const auto id = recent.session->Choice();
    const auto* row = workspace_sidebar_.Find(WorkspaceRowKind::kTab, id);
    if (!row)
      return;
    if (const auto* tab = FindWorkspaceTab(id)) {
      const auto browser = tab->view ? tab->view->GetBrowser() : nullptr;
      if (browser && !tab->detaching) {
        recent.closing_browser = browser->GetIdentifier();
        browser->GetHost()->CloseBrowser(false);
      }
      return;
    }
    if (ApplyWorkspace(WorkspaceAction::kCloseTab, id)) {
      recent.session->RemoveClosedTab(id);
      RefreshWorkspace();
      AttachSelectedWorkspaceTab(false);
      RenderRecentTabs();
    }
  }

  void FinishRecentClose(bool closed) {
    auto& recent = recent_tabs_;
    recent.closing_browser = 0;
    const bool commit = std::exchange(recent.commit_after_close, false);
    if (!recent.session)
      return;
    RenderRecentTabs();
    if (closed && commit)
      FinishRecentTabs();
  }

  bool IsQuickView(CefRefPtr<CefBrowser> browser) const {
    if (!browser || quick_view_.id.empty())
      return false;
    if (quick_view_.browser_id)
      return browser->GetIdentifier() == quick_view_.browser_id;
    const auto view = CefBrowserView::GetForBrowser(browser);
    return view && quick_view_.page && quick_view_.page->IsSame(view);
  }

  bool AllowQuickViewNavigation(const std::string& address) {
    const auto url = aven::ValidateHttpURL(address);
    const auto decision = workspace_->CheckNavigationProfile(
        url, quick_view_.profile, quick_view_.source);
    if (decision == NavigationProfileDecision::kAllowed)
      return true;
    const char* status = decision == NavigationProfileDecision::kProfileMismatch
                             ? "This address requires a different profile."
                             : "Quick View cannot open this address.";
    quick_view_.origin->SetText(status);
    quick_view_.origin->SetAccessibleName(status);
    return false;
  }

  bool MaybeOpenQuickView(CefRefPtr<CefBrowser> browser,
                          CefRefPtr<CefFrame> frame,
                          const CefString& address,
                          cef_window_open_disposition_t disposition,
                          bool user_gesture) {
    if (disposition != CEF_WOD_NEW_WINDOW || !quick_view_click_)
      return false;
    const auto click = std::exchange(quick_view_click_, std::nullopt);
    if (!window_ || !workspace_ || !browser || !frame || !frame->IsMain() ||
        !user_gesture || !click->released ||
        click->browser != browser->GetIdentifier() ||
        click->frame != frame->GetIdentifier().ToString() ||
        std::chrono::steady_clock::now() - click->at >
            std::chrono::milliseconds(250)) {
      return false;
    }
    const auto* source = CurrentTab();
    const auto url = aven::ValidateHttpURL(address.ToString());
    if (!source || source->browser_id != click->browser || url.empty())
      return false;
    return RequestLinkPresentation(*source, url);
  }

  bool RequestLinkPresentation(const Tab& source, const std::string& url) {
    const auto decision = workspace_->ResolveLinkPresentation(
        url, source.workspace_id, source.profile_id,
        aven::desktop::kShiftOnly | aven::desktop::kOpensNewPage);
    switch (decision) {
      case aven::desktop::LinkPresentationDecision::kProfileMismatch:
        ShowWorkspaceStatus("This address requires a different profile.");
        return true;
      case aven::desktop::LinkPresentationDecision::kQuickView:
        CefPostTask(TID_UI, base::BindOnce(&AvenWindow::OpenQuickView,
                                           CefRefPtr<AvenWindow>(this),
                                           source.browser_id, url));
        return true;
      default:
        return false;
    }
  }

  void BuildQuickView() {
    auto scrim = CefPanel::CreatePanel(nullptr);
    scrim->SetToFillLayout();
    quick_view_.scrim = Button(scrim, kQuickViewClose, "");
    quick_view_.scrim->SetFocusable(false);
    quick_view_.scrim->SetInkDropEnabled(false);
    quick_view_.scrim_overlay =
        window_->AddOverlayView(scrim, CEF_DOCKING_MODE_CUSTOM, false);
    quick_view_.panel = CefPanel::CreatePanel(this);
    Box(quick_view_.panel, false, {}, 0);
    auto header = CefPanel::CreatePanel(nullptr);
    auto header_layout = Box(header, true, {0, 8, 0, 8}, 8);
    quick_view_.panel->AddChildView(header);
    quick_view_.origin = Button(header, kQuickViewOrigin, "Quick View");
    quick_view_.origin->SetFontList("Sans, 11px");
    quick_view_.origin->SetFocusable(false);
    quick_view_.origin->SetInkDropEnabled(false);
    header_layout->SetFlexForView(quick_view_.origin, 1);
    quick_view_.close = Button(header, kQuickViewClose, "Close");
    quick_view_.close->SetAccessibleName("Close Quick View");
    quick_view_.close->SetTooltipText("Close Quick View (Escape)");
    quick_view_.promote = Button(header, kQuickViewPromote, "Maximize");
    quick_view_.promote->SetAccessibleName("Maximize Quick View");
    quick_view_.promote->SetTooltipText("Maximize into a New Tab");
    quick_view_.promote->SetEnabled(false);
    quick_view_.status = Button(quick_view_.panel, kQuickViewStatus, "");
    quick_view_.status->SetFocusable(false);
    quick_view_.status->SetInkDropEnabled(false);
    quick_view_.status->SetVisible(false);
    quick_view_.overlay = window_->AddOverlayView(
        quick_view_.panel, CEF_DOCKING_MODE_CUSTOM, true);
  }

  void StyleQuickView() {
    quick_view_.scrim->SetBackgroundColor(CefColorSetARGB(102, 0, 0, 0));
    quick_view_.panel->SetBackgroundColor(background_.command_bar);
    quick_view_.origin->GetParentView()->SetBackgroundColor(
        background_.command_bar);
    StyleButton(quick_view_.origin, background_.command_bar,
                background_.foreground, background_.secondary);
    StyleButton(quick_view_.close, background_.command_bar,
                background_.foreground, background_.secondary);
    StyleButton(quick_view_.promote, background_.command_bar,
                background_.foreground, background_.secondary);
    StyleButton(quick_view_.status, background_.command_bar,
                background_.foreground, background_.secondary);
  }

  void ShowQuickViewStatus(const std::string& message) {
    quick_view_.status->SetText(message);
    quick_view_.status->SetAccessibleName(message);
    quick_view_.status->SetVisible(!message.empty());
    quick_view_.panel->Layout();
  }

  bool CanPromoteQuickView(CefRefPtr<CefBrowser> browser) const {
    return window_ && !closing_ && !unload_callback_ && quick_view_.ready &&
           !quick_view_.id.empty() && quick_view_.page && browser &&
           quick_view_.browser_id == browser->GetIdentifier() &&
           quick_view_.close_token.empty() &&
           !quick_view_.committed_url.empty() && !quick_view_.rehoming &&
           !browser->IsLoading();
  }

  void UpdateQuickViewPromotion() {
    const auto browser =
        quick_view_.page ? quick_view_.page->GetBrowser() : nullptr;
    quick_view_.promote->SetEnabled(CanPromoteQuickView(browser));
  }

  void SetQuickViewOrigin(const std::string& url) {
    CefURLParts parts;
    if (!CefParseURL(url, parts) || !parts.host.length)
      return;
    const auto host = CefString(&parts.host).ToString();
    const auto port = CefString(&parts.port).ToString();
    const auto origin = host + (port.empty() ? "" : ":" + port);
    const bool insecure = CefString(&parts.scheme).ToString() == "http";
    quick_view_.origin->SetText(insecure ? "Not secure · " + origin : origin);
    quick_view_.origin->SetAccessibleName(
        "Quick View, " + std::string(insecure ? "Not secure, " : "") + origin);
  }

  void OpenQuickView(int browser_id, std::string url) {
    if (!window_ || child_ || closing_ || unload_callback_ ||
        !quick_view_.id.empty() || store_.command_bar_presented() ||
        LibraryOpen() || workspace_editor_.overlay->IsVisible()) {
      return;
    }
    const auto* source = CurrentTab();
    if (!source || source->browser_id != browser_id) {
      return;
    }
    const auto context = profiles_.Find(source->profile_id);
    const auto browser = source->view ? source->view->GetBrowser() : nullptr;
    if (!context || !browser ||
        !context->IsSame(browser->GetHost()->GetRequestContext())) {
      return;
    }
    auto page_instance = NewPageInstanceID();
    if (page_instance.empty())
      return;
    auto id = workspace_->BeginQuickView(
        url, source->workspace_id, source->profile_id,
        aven::desktop::kShiftOnly | aven::desktop::kOpensNewPage,
        page_instance);
    if (id.empty())
      return;
    quick_view_.page = CefBrowserView::CreateBrowserView(
        process_, url, {}, nullptr, context, process_);
    if (!quick_view_.page) {
      workspace_->DiscardQuickView(id, page_instance);
      return;
    }
    quick_view_.id = std::move(id);
    quick_view_.page_instance = std::move(page_instance);
    quick_view_.source = source->workspace_id;
    quick_view_.profile = source->profile_id;
    quick_view_.focus_on_load = true;
    DismissPageActions(false);
    DismissFind(false);
    quick_view_.origin->SetText("Quick View");
    quick_view_.origin->SetAccessibleName("Quick View");
    ShowQuickViewStatus({});
    UpdateQuickViewPromotion();
    process_->hosts.ExpectView(quick_view_.page.get(), this);
    quick_view_.panel->AddChildView(quick_view_.page);
    quick_view_.panel->GetLayout()->AsBoxLayout()->SetFlexForView(
        quick_view_.page, 1);
    LayoutQuickView();
    quick_view_.scrim_overlay->SetVisible(true);
    quick_view_.overlay->SetVisible(true);
    window_->SetAccelerator(kQuickViewClose, 27, false, false, false, true);
    sidebar_->SetEnabled(false);
    page_.view()->SetEnabled(false);
    StyleQuickView();
    FocusPage();
  }

  void LayoutQuickView() {
    if (!quick_view_.page || quick_view_.rehoming)
      return;
    auto area = page_.view()->GetBoundsInScreen();
    if (const auto* source = FindWorkspaceTab(quick_view_.source);
        source && source->view) {
      area = source->view->GetBoundsInScreen();
    }
    const auto window = window_->GetClientAreaBoundsInScreen();
    const int width = static_cast<int>(area.width * 0.75);
    const int height = static_cast<int>(area.height * 0.95);
    quick_view_.scrim_overlay->SetBounds({0, 0, window.width, window.height});
    quick_view_.overlay->SetBounds(
        {area.x - window.x + (area.width - width) / 2,
         area.y - window.y + (area.height - height) / 2, width, height});
  }

  void RequestQuickViewClose() {
    if (!quick_view_.page || !quick_view_.close_token.empty() ||
        unload_callback_) {
      return;
    }
    const auto browser = quick_view_.page->GetBrowser();
    if (!IsQuickView(browser))
      return;
    quick_view_.close_token = workspace_->RequestQuickViewClose(
        quick_view_.id, quick_view_.page_instance);
    if (!quick_view_.close_token.empty()) {
      UpdateQuickViewPromotion();
      browser->GetHost()->CloseBrowser(false);
    }
  }

  void PromoteQuickView(const std::string& id, const std::string& generation) {
    const auto view = quick_view_.page;
    const auto browser = view ? view->GetBrowser() : nullptr;
    if (!CanPromoteQuickView(browser) || id != quick_view_.id ||
        generation != quick_view_.page_instance ||
        !page_.view()->IsAttached() || FindWorkspaceTab(id)) {
      return;
    }
    const auto actual =
        profiles_.ProfileFor(browser->GetHost()->GetRequestContext());
    const auto frame = browser->GetMainFrame();
    const auto url = quick_view_.committed_url;
    const auto parent = view->GetParentView();
    if (!actual || *actual != quick_view_.profile || !frame ||
        aven::ValidateHttpURL(frame->GetURL().ToString()) != url || !parent ||
        !parent->IsSame(quick_view_.panel)) {
      ShowQuickViewStatus("This preview cannot be opened as a tab.");
      return;
    }

    // Keep an owning reference while removing the overlay child. The page is
    // inert under the overlay until Swift commits the adoption.
    quick_view_.rehoming = true;
    view->SetVisible(false);
    quick_view_.panel->RemoveChildView(view);
    if (!view->IsAttached())
      page_.Add(view);
    const auto rehomed = view->GetBrowser();
    const auto result =
        page_.Contains(view) && rehomed && rehomed->IsSame(browser)
            ? workspace_->PromoteQuickView(id, generation, *actual, url,
                                           quick_view_.title)
            : aven::desktop::WorkspaceResult{
                  {}, {}, aven::desktop::WorkspaceStatus::kInvalid};
    if (!result) {
      if (page_.Contains(view))
        page_.Remove(view);
      if (!view->IsAttached()) {
        quick_view_.panel->AddChildView(view);
        quick_view_.panel->GetLayout()->AsBoxLayout()->SetFlexForView(view, 1);
      }
      view->SetVisible(true);
      quick_view_.rehoming = false;
      ShowQuickViewStatus(result.error.empty()
                              ? "Could not maximize Quick View."
                              : result.error);
      LayoutQuickView();
      UpdateQuickViewPromotion();
      quick_view_.promote->RequestFocus();
      return;
    }

    Tab tab;
    tab.view = view;
    tab.browser_id = browser->GetIdentifier();
    tab.workspace_id = result.id;
    tab.profile_id = *actual;
    tab.url = url;
    tab.title = quick_view_.title;
    tabs_.push_back(std::move(tab));
    ClearQuickView();
    RefreshWorkspace();
    Update();
    FocusPage();
  }

  void FinishQuickViewClose() {
    if (quick_view_.close_token.empty()) {
      workspace_->DiscardQuickView(quick_view_.id, quick_view_.page_instance);
    } else {
      workspace_->FinishQuickViewClose(quick_view_.id,
                                       quick_view_.page_instance,
                                       quick_view_.close_token, true);
    }
    ClearQuickView();
    FocusPage();
  }

  void ClearQuickView() {
    quick_view_.page = nullptr;
    quick_view_.id.clear();
    quick_view_.page_instance.clear();
    quick_view_.close_token.clear();
    quick_view_.source.clear();
    quick_view_.profile.clear();
    quick_view_.committed_url.clear();
    quick_view_.title.clear();
    quick_view_.browser_id = 0;
    quick_view_.focus_on_load = false;
    quick_view_.ready = false;
    quick_view_.load_failed = false;
    quick_view_.rehoming = false;
    UpdateQuickViewPromotion();
    if (!window_)
      return;
    window_->RemoveAccelerator(kQuickViewClose);
    quick_view_.overlay->SetVisible(false);
    quick_view_.scrim_overlay->SetVisible(false);
    sidebar_->SetEnabled(true);
    page_.view()->SetEnabled(true);
  }
#endif

#ifdef AVEN_CORE_BRIDGE
  void CloseSiblingWindow() {
    if (!window_ || unload_callback_ || closing_)
      return;
    if (!quick_view_.id.empty()) {
      if (!quick_view_.close_token.empty())
        return;
      closing_ = true;
      RequestQuickViewClose();
      return;
    }
    if (child_ || process_->HasSiblingWindows())
      process_->CloseRegularWindow(*this);
  }
#endif

  void CloseNextForWindow() {
    if (!window_ || !closing_ || unload_callback_)
      return;
#ifdef AVEN_CORE_BRIDGE
    if (!quick_view_.id.empty()) {
      RequestQuickViewClose();
      return;
    }
    if (child_ || process_->HasSiblingWindows()) {
      closing_ = false;
      CloseSiblingWindow();
      return;
    }
#endif
    for (const auto& tab : tabs_) {
      if (!tab.view)
        continue;
      if (auto browser = tab.view->GetBrowser()) {
        browser->GetHost()->CloseBrowser(false);
        return;
      }
    }
    window_close_approved_ = true;
#ifdef AVEN_CORE_BRIDGE
    if (auto settings = std::move(settings_window_))
      settings->CloseForParent();
#endif
    window_->Close();
  }

  void DismissUnloadPrompt(bool approved) {
#ifdef AVEN_CORE_BRIDGE
    const bool preview = !quick_view_.id.empty();
    if (preview && !approved && unload_browser_id_ == quick_view_.browser_id &&
        !quick_view_.close_token.empty() &&
        workspace_->FinishQuickViewClose(quick_view_.id,
                                         quick_view_.page_instance,
                                         quick_view_.close_token, false)) {
      quick_view_.close_token.clear();
    }
    const bool recent_close =
        recent_tabs_.closing_browser &&
        recent_tabs_.closing_browser == unload_browser_id_;
    const bool modal = preview || recent_tabs_.session;
#else
    constexpr bool modal = false;
#endif
    unload_callback_ = nullptr;
    unload_browser_id_ = 0;
    unload_prompt_.overlay->SetVisible(false);
    unload_prompt_.scrim_overlay->SetVisible(false);
    if (!approved)
      closing_ = false;
#ifdef AVEN_CORE_BRIDGE
    if (preview)
      UpdateQuickViewPromotion();
#endif
    sidebar_->SetEnabled(!modal);
    page_.view()->SetEnabled(!modal);
    Layout();
#ifdef AVEN_CORE_BRIDGE
    if (recent_tabs_.session) {
      recent_tabs_.panel->SetEnabled(true);
      recent_tabs_.scrim->SetEnabled(true);
      recent_tabs_.overlay->SetVisible(true);
      if (recent_close && !approved)
        FinishRecentClose(false);
      else
        RenderRecentTabs();
      return;
    }
    if (recent_close && !approved)
      FinishRecentClose(false);
#endif
    FocusPage();
  }

  void FinishUnload(bool approved) {
    const auto callback = unload_callback_;
    DismissUnloadPrompt(approved);
    callback->Continue(approved, {});
  }

  void OnLayoutChanged(CefRefPtr<CefView> view,
                       const CefRect& bounds) override {
    if (view->GetID() == kPageLayer && command_.overlay && !ArchiveOpen())
      LayoutPages();
    if (view->GetID() == kFindPanel && find_bar_.close)
      LayoutFindContents(bounds.width);
    if (view->GetID() == kCommandPanel && command_.result)
      LayoutCommandContents(bounds.width, bounds.height);
    if (view->GetID() == kUnloadPanel && unload_prompt_.accept)
      LayoutUnloadPrompt(bounds.width);
    if (view->GetID() == kTabList)
      view->SetBackgroundColor(background_.sidebar);
#ifdef AVEN_CORE_BRIDGE
    if (view->GetID() == kWorkspaceEditor && workspace_editor_.save)
      LayoutWorkspaceEditor(bounds.width);
    if (view->GetID() == kPageActionsPanel && page_actions_.security)
      LayoutPageActions(bounds.width);
#endif
  }

  void LayoutCommandContents(int width, int height) {
    command_.LayoutContents(width);
#ifdef AVEN_CORE_BRIDGE
    if (command_scroll_) {
      constexpr int kPadding = appearance::kCommandBarResultsPadding;
      constexpr int kInput = appearance::kCommandBarInputHeight;
      const int list_width = std::max(0, width - 2 * kPadding);
      const int viewport_height = std::max(0, height - kInput - 2 * kPadding);
      const int rows = static_cast<int>(command_result_buttons_.size());
      const int content_height =
          rows * appearance::kCommandBarRowHeight +
          std::max(0, rows - 1) * appearance::kCommandBarRowSpacing;
      command_scroll_->SetBounds(
          {kPadding, kInput + kPadding, list_width, viewport_height});
      const int scrollbar = content_height > viewport_height
                                ? command_scroll_->GetVerticalScrollbarWidth()
                                : 0;
      command_result_list_->SetSize(
          {std::max(0, list_width - scrollbar), content_height});
      command_result_list_->Layout();
    }
#endif
  }

  void LayoutUnloadPrompt(int width) {
    unload_prompt_.message->SetBounds({16, 16, width - 32, 38});
    const int button_width = std::min(130, (width - 40) / 2);
    unload_prompt_.cancel->SetBounds(
        {width - 24 - 2 * button_width, 76, button_width, 36});
    unload_prompt_.accept->SetBounds(
        {width - 16 - button_width, 76, button_width, 36});
  }

#ifdef AVEN_CORE_BRIDGE
  void SubmitCommandButton(CefRefPtr<CefButton> button) {
    if (command_session_ && button->IsAttached())
      SubmitWorkspaceCommand(button->GetID() - kCommandResultBase, false);
  }

  void RenderCommandRows() {
    command_rows_ = command_session_->rows();
    command_result_list_->RemoveAllChildViews();
    command_result_buttons_.clear();
    const auto provider = command_session_->provider_name();
    command_.input->SetPlaceholderText(
        provider.empty()
            ? (command_adds_split_ ? kAddTabToSplitPrompt : kSearchOrEnterURL)
            : "Search " + provider + "…");
    command_result_list_->SetBackgroundColor(background_.command_bar);
    command_scroll_->SetBackgroundColor(background_.command_bar);
    if (command_rows_.empty()) {
      auto empty = Button(command_result_list_, kCommandResultBase,
                          "Enter a web address or search.");
      empty->SetEnabled(false);
      empty->SetFocusable(false);
      StyleButton(empty, background_.command_bar, background_.foreground,
                  background_.secondary);
      command_result_buttons_.push_back(empty);
    }
    for (size_t index = 0; index < command_rows_.size(); ++index) {
      const auto& row = command_rows_[index];
      const auto title =
          row.title + (row.action.empty() ? "" : "  ·  " + row.action);
      auto result =
          Button(command_result_list_, kCommandResultBase + index, title);
      result->SetEnabled(row.enabled);
      result->SetAccessibleName(title + (row.selected ? ", selected" : ""));
      result->SetTooltipText(row.detail.empty() ? title : row.detail);
      result->SetInsets({0, 12, 0, 10});
      StyleButton(result,
                  row.selected ? Blend(background_.command_bar,
                                       background_.foreground, 0.11)
                               : background_.command_bar,
                  background_.foreground, background_.secondary);
      command_result_buttons_.push_back(result);
    }
    Layout();
  }

  void EnterCommandProvider() {
    command_.input->SetText("");
    command_query_.clear();
    RenderCommandRows();
    command_.input->RequestFocus();
  }

  bool SubmitWorkspaceCommand(std::optional<size_t> index, bool provider_only) {
    if (command_adds_split_) {
      const auto submission =
          command_session_->SubmitSplit(index, provider_only);
      switch (submission.kind) {
        case SplitCommandSubmissionKind::kProvider:
          EnterCommandProvider();
          return true;
        case SplitCommandSubmissionKind::kCommitted:
          RefreshWorkspace();
          Dismiss();
          AttachSelectedWorkspaceTab();
          return true;
        case SplitCommandSubmissionKind::kNone:
          if (!provider_only)
            RenderCommandRows();
          return false;
      }
      return false;
    }
    const auto submission = command_session_->Submit(index, provider_only);
    switch (submission.kind) {
      case CommandBarSubmissionKind::kProvider:
        EnterCommandProvider();
        return true;
      case CommandBarSubmissionKind::kSelectTab:
        Dismiss();
        RunWorkspaceAction({WorkspaceButtonType::kSelectTab,
                            WorkspaceAction::kSelectTab,
                            submission.value,
                            {}},
                           nullptr);
        return true;
      case CommandBarSubmissionKind::kNavigate: {
        const auto url = aven::ValidateHttpURL(submission.value);
        if (url.empty()) {
          RenderCommandRows();
          return true;
        }
        const bool edit_current = store_.command_bar_edits_current_tab();
        if (const auto* tab = CurrentTab();
            edit_current && tab &&
            !AllowWorkspaceNavigation(url, tab->profile_id,
                                      tab->workspace_id)) {
          Dismiss();
          return true;
        }
        Dismiss();
        if (auto browser = Current(); edit_current && browser)
          browser->GetMainFrame()->LoadURL(url);
        else
          Add(url);
        return true;
      }
      case CommandBarSubmissionKind::kNone:
        if (!provider_only)
          RenderCommandRows();
        return false;
    }
    return false;
  }

  Tab* FindWorkspaceTab(std::string_view id) {
    const auto found = std::ranges::find_if(
        tabs_, [id](const Tab& tab) { return tab.workspace_id == id; });
    return found == tabs_.end() ? nullptr : &*found;
  }

  void ShowWorkspaceStatus(const std::string& message) {
    workspace_status_->SetText(message);
    workspace_status_->SetTooltipText(message);
    workspace_status_->SetVisible(true);
    Layout();
  }

  bool AllowWorkspaceNavigation(const std::string& url,
                                const std::string& profile_id,
                                std::string_view tab_id = {}) {
    const auto decision =
        child_ ? child_->CheckNavigationProfile(url, profile_id, tab_id)
               : workspace_->CheckNavigationProfile(url, profile_id, tab_id);
    switch (decision) {
      case NavigationProfileDecision::kAllowed:
        workspace_status_->SetVisible(false);
        return true;
      case NavigationProfileDecision::kProfileMismatch:
        ShowWorkspaceStatus("This address requires a different profile.");
        return false;
      case NavigationProfileDecision::kInvalid:
        ShowWorkspaceStatus("Aven cannot open this address.");
        return false;
    }
    return false;
  }

  void AddPopupTab(int source_browser,
                   const std::string& source_space,
                   const std::string& url) {
    const auto* current = workspace_sidebar_.selected_space();
    const auto* tab = CurrentTab();
    if (window_ && !closing_ && !unload_callback_ && current &&
        current->id == source_space && tab &&
        tab->browser_id == source_browser &&
        tab->profile_id == current->profile_id) {
      Add(url);
    }
  }

  bool AddPopupFromTab(CefRefPtr<CefBrowser> browser,
                       const CefString& address,
                       bool user_gesture) {
    if (!workspace_ || !browser)
      return false;
    if (child_)
      return true;
    const auto* tab = Find(browser);
    const auto* space = workspace_sidebar_.selected_space();
    const auto url = aven::ValidateHttpURL(address.ToString());
    const auto context = tab ? profiles_.Find(tab->profile_id) : nullptr;
    if (user_gesture && tab && tab == CurrentTab() && space && !url.empty() &&
        tab->profile_id == space->profile_id && context &&
        context->IsSame(browser->GetHost()->GetRequestContext())) {
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::AddPopupTab,
                                         CefRefPtr<AvenWindow>(this),
                                         tab->browser_id, space->id, url));
    }
    return true;
  }

  void RunNavigationShortcut(const ShortcutBinding& binding) {
    if (!window_ || child_ || closing_ || unload_callback_ || ArchiveOpen() ||
        !quick_view_.id.empty() || workspace_editor_.overlay->IsVisible()) {
      return;
    }
    const auto result = workspace_->ResolveNavigationShortcut(binding.shortcut,
                                                              binding.ordinal);
    if (result.target == NavigationShortcutTarget::kNone)
      return;
    DismissPageActions(false);
    const auto action = result.target == NavigationShortcutTarget::kTab
                            ? WorkspaceAction::kSelectTab
                            : WorkspaceAction::kSelectSpace;
    if (!ApplyWorkspace(action, result.id))
      return;
    if ((result.focus || command_adds_split_) && store_.command_bar_presented())
      Dismiss();
    RefreshWorkspace();
    AttachSelectedWorkspaceTab(result.focus);
    if (!result.focus && command_session_) {
      command_session_ =
          workspace_->NewCommandBar(store_.command_bar_edits_current_tab());
      ResolveInput();
    }
  }

  bool ApplyWorkspace(WorkspaceAction action,
                      std::string_view id = {},
                      std::string_view value = {},
                      std::string_view argument = {}) {
    if (child_ && action != WorkspaceAction::kSelectSpace &&
        action != WorkspaceAction::kSelectTab)
      return false;
    const auto result = child_ ? child_->Select(action, std::string(id))
                               : workspace_->Apply(action, id, value, argument);
    if (!result) {
      ShowWorkspaceStatus(result.error.empty()
                              ? "Unable to save Workspace changes."
                              : result.error);
      return false;
    }
    workspace_status_->SetVisible(false);
    return true;
  }

  void RefreshWorkspace() {
    workspace_sidebar_.rows = child_ ? child_->rows() : workspace_->rows();
    workspace_sidebar_.splits =
        child_ ? child_->split_groups() : workspace_->split_groups();
    if (archive_.pending && !archive_.pending->archive_generation &&
        !ArchiveRestoreCurrent(*archive_.pending)) {
      CancelDirectArchiveRestore();
    }
    if (const auto* sidebar =
            workspace_sidebar_.Find(WorkspaceRowKind::kSidebar, "")) {
      if (static_cast<bool>(sidebar->flags & WorkspaceRow::kVisible) !=
          store_.sidebar_visible()) {
        store_.ToggleSidebar();
      }
      store_.SetSidebarPosition(sidebar->flags & WorkspaceRow::kRight
                                    ? SidebarPosition::kRight
                                    : SidebarPosition::kLeft);
    }
    const auto background = CurrentBackground();
    if (background == background_)
      RenderWorkspace();
    else
      RefreshTheme(background);
    if (command_session_)
      RenderCommandRows();
  }

  void SaveWorkspaceNavigation(const Tab& tab) {
    CefURLParts parts;
    if (!CefParseURL(tab.url, parts) || !parts.host.length)
      return;
    const auto scheme = CefString(&parts.scheme).ToString();
    if (scheme != "http" && scheme != "https")
      return;
    const auto* saved =
        workspace_sidebar_.Find(WorkspaceRowKind::kTab, tab.workspace_id);
    if (saved && saved->url == tab.url && saved->title == tab.title)
      return;
    const auto browser = tab.view ? tab.view->GetBrowser() : nullptr;
    const auto profile =
        browser ? profiles_.ProfileFor(browser->GetHost()->GetRequestContext())
                : std::nullopt;
    if (!profile || *profile != tab.profile_id)
      return;
    bool saved_change;
    if (child_) {
      const auto result =
          child_->ApplyNavigation(WorkspaceAction::kUpdateTab, tab.workspace_id,
                                  tab.url, tab.title, *profile);
      saved_change = static_cast<bool>(result);
      if (!result && !result.error.empty())
        ShowWorkspaceStatus(result.error);
    } else {
      saved_change = ApplyWorkspace(WorkspaceAction::kUpdateTab,
                                    tab.workspace_id, tab.url, tab.title);
    }
    if (saved_change)
      process_->PublishWorkspace(*this);
  }

  std::vector<std::string> VisibleWorkspaceTabs() const {
    const auto* selected = workspace_sidebar_.selected_tab();
    if (!selected)
      return {};
    if (const auto* group = workspace_sidebar_.split_containing(selected->id))
      return group->pane_ids;
    return {selected->id};
  }

  void SelectFocusedPane(const std::string& id, uint64_t generation) {
    if (generation != pane_focus_generation_ || !window_ ||
        !window_->IsActive() || closing_ || unload_callback_ ||
        !quick_view_.id.empty() || recent_tabs_.session ||
        store_.command_bar_presented() || LibraryOpen() ||
        workspace_editor_.overlay->IsVisible()) {
      return;
    }
    const auto* selected = workspace_sidebar_.selected_tab();
    const auto* group = workspace_sidebar_.split_containing(id);
    if (selected && selected->id != id && group &&
        group->selected_tab_id == selected->id &&
        ApplyWorkspace(WorkspaceAction::kSelectTab, id)) {
      RefreshWorkspace();
      Update();
    }
  }

  void AttachSelectedWorkspaceTab(bool focus = true, bool activated = false) {
    for (const auto& id : VisibleWorkspaceTabs()) {
      const auto* projected =
          workspace_sidebar_.Find(WorkspaceRowKind::kTab, id);
      if (auto* existing = FindWorkspaceTab(id); existing && existing->view) {
        if ((activated || window_->IsActive()) &&
            !page_.Contains(existing->view))
          process_->MovePage(*existing, *this);
        continue;
      }
      if (!projected ||
          (projected->flags & WorkspaceRow::kUnsupportedNavigation)) {
        continue;
      }
      const WorkspaceRow row = *projected;
      if (!AllowWorkspaceNavigation(row.url, row.profile_id, row.id))
        continue;
      auto context = profiles_.Find(row.profile_id);
      if (!context) {
        if (!profiles_.Start(
                row.profile_id,
                base::BindOnce(&AvenWindow::OnProfileInitialized,
                               CefRefPtr<AvenWindow>(this), row.profile_id))) {
          ShowWorkspaceStatus("Could not open this profile’s browser storage.");
        }
        continue;
      }
      const auto browser = CefBrowserView::CreateBrowserView(
          process_, row.url, {}, nullptr, context, process_);
      if (browser) {
        Tab tab;
        tab.view = browser;
        tab.url = row.url;
        tab.title = row.title;
        tab.workspace_id = row.id;
        tab.profile_id = row.profile_id;
        tabs_.push_back(std::move(tab));
        process_->hosts.ExpectView(browser.get(), this);
        page_.Add(browser);
      }
    }
    Update();
    if (focus)
      FocusPage();
  }

  void OnProfileInitialized(const std::string& profile_id,
                            CefRefPtr<CefRequestContext> context) {
    const bool usable = profiles_.Finish(profile_id, std::move(context));
    process_->CompleteProfileContextRequests(profile_id);
    if (!window_)
      return;
    if (child_ && pending_child_add_ &&
        pending_child_add_->profile == profile_id) {
      auto request = std::exchange(pending_child_add_, std::nullopt);
      const auto* space = workspace_sidebar_.selected_space();
      if (usable && !closing_ && space && space->id == request->space)
        Add(request->url);
      else if (!usable)
        ShowWorkspaceStatus("Could not open this profile’s browser storage.");
      return;
    }
    if (closing_)
      return;
    const auto visible = VisibleWorkspaceTabs();
    if (std::ranges::none_of(visible, [&](const auto& id) {
          const auto* row = workspace_sidebar_.Find(WorkspaceRowKind::kTab, id);
          return row && row->profile_id == profile_id;
        })) {
      return;
    }
    if (!usable) {
      ShowWorkspaceStatus("Could not open this profile’s browser storage.");
      return;
    }
    const auto* selected = workspace_sidebar_.selected_tab();
    AttachSelectedWorkspaceTab(selected && selected->profile_id == profile_id &&
                               !store_.command_bar_presented() &&
                               !workspace_editor_.overlay->IsVisible() &&
                               !LibraryOpen() && !unload_callback_);
  }

  CefRefPtr<CefLabelButton> WorkspaceButton(CefRefPtr<CefPanel> parent,
                                            const std::string& title,
                                            WorkspaceButtonAction action,
                                            const std::string& accessible_name,
                                            cef_color_t fill) {
    const int id =
        kWorkspaceButtonBase + static_cast<int>(workspace_actions_.size());
    workspace_actions_.emplace(id, std::move(action));
    const auto button = Button(parent, id, title);
    button->SetAccessibleName(accessible_name);
    button->SetTooltipText(accessible_name);
    button->SetInsets({0, 10, 0, 6});
    button->SetFontList("Sans, 13px");
    StyleButton(button, fill, background_.foreground, background_.secondary);
    return button;
  }

  static void SetSpaceIcon(CefRefPtr<CefLabelButton> button,
                           std::string_view symbol,
                           cef_color_t color,
                           int size) {
    if (const auto* preset = FindSpaceIcon(symbol)) {
      button->SetText("");
      button->SetImage(CEF_BUTTON_STATE_NORMAL,
                       SpaceIconImage(*preset, color, size));
    } else {
      button->SetImage(CEF_BUTTON_STATE_NORMAL, nullptr);
      button->SetText(!symbol.empty() &&
                              static_cast<unsigned char>(symbol.front()) >= 0x80
                          ? std::string(symbol)
                          : "●");
    }
  }

  void RenderWorkspace() {
    if (!window_ || !workspace_sidebar_.footer)
      return;
    tab_list_->RemoveAllChildViews();
    workspace_sidebar_.essentials->RemoveAllChildViews();
    workspace_sidebar_.footer_spaces->RemoveAllChildViews();
    const bool left = store_.sidebar_position() == SidebarPosition::kLeft;
    workspace_sidebar_.footer->ReorderChildView(downloads_view_.footer,
                                                left ? 0 : -1);
    workspace_sidebar_.footer->ReorderChildView(workspace_sidebar_.create,
                                                left ? -1 : 0);
    workspace_actions_.clear();
    workspace_sidebar_.footer->SetBackgroundColor(background_.sidebar);
    workspace_sidebar_.footer_spaces->SetBackgroundColor(background_.sidebar);
    workspace_sidebar_.essentials->SetBackgroundColor(background_.sidebar);

    const auto* space = workspace_sidebar_.selected_space();
    if (space) {
      auto heading = WorkspaceButton(
          tab_list_,
          (space->flags & WorkspaceRow::kCollapsed ? "›  " : "⌄  ") +
              space->title,
          {WorkspaceButtonType::kApply, WorkspaceAction::kTogglePins, {}, {}},
          std::string(space->flags & WorkspaceRow::kCollapsed
                          ? "Show pinned tabs for "
                          : "Hide pinned tabs for ") +
              space->title,
          background_.sidebar);
      heading->SetFontList("Sans, Bold 12px");
      heading->SetEnabled(!child_);
    }

    CefRefPtr<CefPanel> essential_row;
    CefRefPtr<CefBoxLayout> essential_layout;
    int essential_count = 0;
    for (const auto& row : workspace_sidebar_.rows) {
      if (row.kind == WorkspaceRowKind::kSpace) {
        const auto name =
            row.selected() ? row.title + ", current Space" : row.title;
        auto button = WorkspaceButton(
            workspace_sidebar_.footer_spaces, "",
            {WorkspaceButtonType::kApply,
             WorkspaceAction::kSelectSpace,
             row.id,
             {}},
            name, row.selected() ? background_.selection : background_.sidebar);
        button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
        SetSpaceIcon(
            button, row.icon,
            row.selected() ? background_.foreground : background_.secondary,
            16);
        if (const auto* icon = FindSpaceIcon(row.icon))
          button->SetTooltipText(row.title + " · " + std::string(icon->name));
        button->SetAccessibleName(name);
        button->SetMinimumSize({28, 28});
        button->SetMaximumSize({28, 28});
        button->SetInsets({});
        continue;
      }
      if (row.kind == WorkspaceRowKind::kEssential) {
        if (essential_count++ % 4 == 0) {
          essential_row = CefPanel::CreatePanel(this);
          essential_row->SetID(kWorkspaceEssentials);
          essential_layout = Box(essential_row, true, {}, 8);
          workspace_sidebar_.essentials->AddChildView(essential_row);
          essential_row->SetBackgroundColor(background_.sidebar);
        }
        auto tile = WorkspaceButton(
            essential_row, row.icon.empty() ? row.title : row.icon,
            {WorkspaceButtonType::kSelectTab,
             WorkspaceAction::kSelectTab,
             row.id,
             {}},
            row.title +
                (row.selected() ? ", selected Essential" : ", Essential"),
            row.selected() ? background_.selection : background_.hover);
        tile->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
        tile->SetEnabled(!(row.flags & WorkspaceRow::kUnsupportedNavigation));
        if (auto* tab = FindWorkspaceTab(row.id);
            tab && tab->favicon && row.icon.empty()) {
          tile->SetText("");
          tile->SetImage(CEF_BUTTON_STATE_NORMAL, tab->favicon);
        }
        essential_layout->SetFlexForView(tile, 1);
        continue;
      }
      if (row.kind == WorkspaceRowKind::kFolder) {
        const auto folder = WorkspaceButton(
            tab_list_,
            (row.flags & WorkspaceRow::kCollapsed ? "›  " : "⌄  ") + row.title,
            {WorkspaceButtonType::kApply,
             WorkspaceAction::kToggleFolder,
             row.id,
             {}},
            row.title + (row.flags & WorkspaceRow::kCollapsed
                             ? ", collapsed folder"
                             : ", expanded folder"),
            background_.sidebar);
        folder->SetEnabled(!child_);
        continue;
      }
      if (row.kind == WorkspaceRowKind::kDivider) {
        const auto divider = CefPanel::CreatePanel(this);
        divider->SetID(kWorkspaceDivider);
        tab_list_->AddChildView(divider);
        divider->SetBackgroundColor(background_.hover);
        continue;
      }
      if (row.kind == WorkspaceRowKind::kNewTab) {
        auto add = Button(tab_list_, kNew, "+  New Tab");
        add->SetAccessibleName("New Tab");
        StyleButton(add, background_.sidebar, background_.secondary,
                    background_.secondary);
        continue;
      }
      if (row.kind != WorkspaceRowKind::kRegular &&
          row.kind != WorkspaceRowKind::kPin &&
          row.kind != WorkspaceRowKind::kFolderTab) {
        continue;
      }
      const auto* group = workspace_sidebar_.split_containing(row.id);
      if (!group) {
        RenderWorkspaceTab(row);
        continue;
      }
      if (group->anchor_id != row.id)
        continue;
      RenderSplitRow(*group);
    }
    workspace_sidebar_.essentials->SetVisible(essential_count > 0);
    workspace_sidebar_.create->SetVisible(!child_);
    StyleButton(workspace_sidebar_.create, background_.sidebar,
                background_.foreground, background_.secondary);
    StyleButton(downloads_view_.footer, background_.sidebar,
                background_.foreground, background_.secondary);
    Layout();
  }

  void RenderSplitRow(const aven::desktop::SplitGroup& group) {
    constexpr int kSegmentInset = 4;
    constexpr int kSegmentHeight =
        appearance::kTabRowHeight - 2 * kSegmentInset;
    const bool active = !group.selected_tab_id.empty();
    const auto row_fill = active ? background_.selection : background_.sidebar;
    const auto container = CefPanel::CreatePanel(this);
    container->SetID(kSplitSidebarRow);
    const auto layout =
        Box(container, true,
            {kSegmentInset, kSegmentInset, kSegmentInset, kSegmentInset},
            kSegmentInset);
    tab_list_->AddChildView(container);
    container->SetBackgroundColor(row_fill);
    for (size_t index = 0; index < group.pane_ids.size(); ++index) {
      const auto* pane = workspace_sidebar_.Find(WorkspaceRowKind::kTab,
                                                 group.pane_ids[index]);
      if (!pane)
        continue;
      const bool selected = pane->id == group.selected_tab_id;
      const auto fill = !active ? row_fill
                                : Blend(row_fill, background_.foreground,
                                        selected ? 0.15 : 0.08);
      const auto segment = CefPanel::CreatePanel(nullptr);
      const auto segment_layout = Box(segment, true, {}, 0);
      container->AddChildView(segment);
      layout->SetFlexForView(segment, 1);
      const auto select = WorkspaceButton(
          segment, pane->title,
          {WorkspaceButtonType::kSelectTab,
           WorkspaceAction::kSelectTab,
           pane->id,
           {}},
          pane->title + ", split pane " + std::to_string(index + 1) + " of " +
              std::to_string(group.pane_ids.size()) +
              (selected ? ", selected" : ""),
          fill);
      select->SetEnabled(!(pane->flags & WorkspaceRow::kUnsupportedNavigation));
      select->SetFontList(selected ? "Sans, Bold 13px" : "Sans, 13px");
      select->SetMinimumSize({1, kSegmentHeight});
      select->SetInkDropEnabled(false);
      select->SetInsets({0, 6, 0, 2});
      if (const auto* tab = FindWorkspaceTab(pane->id); tab && tab->favicon)
        select->SetImage(CEF_BUTTON_STATE_NORMAL, tab->favicon);
      segment_layout->SetFlexForView(select, 1);
      const auto menu = WorkspaceButton(segment, "⋯",
                                        {WorkspaceButtonType::kMenu,
                                         WorkspaceAction::kSelectTab,
                                         pane->id,
                                         {}},
                                        "Options for " + pane->title, fill);

      menu->SetMinimumSize({22, kSegmentHeight});
      menu->SetMaximumSize({22, kSegmentHeight});
      menu->SetInsets({});
      menu->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      segment->SetBackgroundColor(fill);
    }
  }

  void RenderWorkspaceTab(const WorkspaceRow& row) {
    auto container = CefPanel::CreatePanel(nullptr);
    const auto fill =
        row.selected() ? background_.selection : background_.sidebar;
    auto layout =
        Box(container, true,
            {0, 0, 0, row.kind == WorkspaceRowKind::kFolderTab ? 16 : 0}, 2);
    tab_list_->AddChildView(container);
    auto select = WorkspaceButton(
        container, row.icon.empty() ? row.title : row.icon + "  " + row.title,
        {WorkspaceButtonType::kSelectTab,
         WorkspaceAction::kSelectTab,
         row.id,
         {}},
        row.title + (row.selected() ? ", selected" : ""), fill);
    select->SetEnabled(!(row.flags & WorkspaceRow::kUnsupportedNavigation));
    auto* tab = FindWorkspaceTab(row.id);
    if (row.icon.empty() && tab && tab->favicon)
      select->SetImage(CEF_BUTTON_STATE_NORMAL, tab->favicon);
    select->SetInkDropEnabled(false);
    layout->SetFlexForView(select, 1);

    auto options = WorkspaceButton(
        container, "⋯",
        {WorkspaceButtonType::kMenu, WorkspaceAction::kSelectTab, row.id, {}},
        "Options for " + row.title, fill);

    options->SetMinimumSize({26, appearance::kTabRowHeight});
    options->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    const std::string close_name = !(row.flags & WorkspaceRow::kPinned)
                                       ? "Close Tab"
                                   : tab ? "Reset Pin"
                                         : "Close Pinned Tab";
    auto close = WorkspaceButton(
        container, row.flags & WorkspaceRow::kPinned && !tab ? "−" : "×",
        {WorkspaceButtonType::kCloseTab,
         WorkspaceAction::kCloseTab,
         row.id,
         {}},
        close_name + " " + row.title, fill);
    close->SetEnabled(!child_ && !process_->HasChildren());
    close->SetMinimumSize({26, appearance::kTabRowHeight});
    close->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    container->SetBackgroundColor(fill);
  }

  void ShowWorkspaceMenu(CefRefPtr<CefButton> anchor,
                         const std::string& tab_id) {
    if (!anchor)
      return;
    auto menu = CefMenuModel::CreateMenuModel(this);
    workspace_menu_actions_.clear();
    const auto add = [&](const std::string& title,
                         WorkspaceButtonAction action) {
      const int id =
          kWorkspaceMenuBase + static_cast<int>(workspace_menu_actions_.size());
      workspace_menu_actions_.emplace(id, std::move(action));
      menu->AddItem(id, title);
    };
    if (tab_id.empty()) {
      add("New Tab",
          {WorkspaceButtonType::kNewTab, WorkspaceAction::kAddTab, {}, {}});
      add("New Glance", {WorkspaceButtonType::kNewGlance,
                        WorkspaceAction::kAddTab, {}, {}});
      add("New Private Window", {WorkspaceButtonType::kNewPrivateWindow,
                                 WorkspaceAction::kAddTab, {}, {}});
      add("New Space",
          {WorkspaceButtonType::kEdit, WorkspaceAction::kAddSpace, {}, {}});
      for (const auto& row : workspace_sidebar_.rows) {
        if (row.kind == WorkspaceRowKind::kProfile &&
            !(row.flags & WorkspaceRow::kDefaultProfile)) {
          add("New Space in " + row.title,
              {WorkspaceButtonType::kEdit, WorkspaceAction::kAddSpace, row.id, {
               }});
        }
      }
      add("New Profile",
          {WorkspaceButtonType::kEdit, WorkspaceAction::kAddProfile, {}, {}});
      add("New Folder",
          {WorkspaceButtonType::kEdit, WorkspaceAction::kAddFolder, {}, {}});
      if (const auto* space = workspace_sidebar_.selected_space()) {
        add("Edit Space", {WorkspaceButtonType::kEditSpace,
                           WorkspaceAction::kSelectSpace,
                           space->id,
                           {}});
      }
      menu->AddSeparator();
      add("Archived Tabs",
          {WorkspaceButtonType::kArchive, WorkspaceAction::kSelectSpace, {}, {
           }});
      add("Settings…",
          {WorkspaceButtonType::kSettings, WorkspaceAction::kSelectSpace, {}, {
           }});
    } else {
      const auto* row = workspace_sidebar_.Find(WorkspaceRowKind::kTab, tab_id);
      if (!row)
        return;
      if (!(row->flags & WorkspaceRow::kUnsupportedNavigation)) {
        add("Show in New Window", {WorkspaceButtonType::kShowTabInWindow,
                                   WorkspaceAction::kSelectTab,
                                   tab_id,
                                   {}});
      }
      if (child_) {
        if (menu->GetCount()) {
          const auto bounds = anchor->GetBoundsInScreen();
          window_->ShowMenu(menu, {bounds.x, bounds.y + bounds.height},
                            CEF_MENU_ANCHOR_TOPLEFT);
        }
        return;
      }
      add("Rename Tab", {WorkspaceButtonType::kEdit,
                         WorkspaceAction::kRenameTab, tab_id, row->title});
      if (row->flags & WorkspaceRow::kPinned)
        add("Remove Pin",
            {WorkspaceButtonType::kApply, WorkspaceAction::kUnpinTab, tab_id, {
             }});
      else
        add("Pin Tab",
            {WorkspaceButtonType::kApply, WorkspaceAction::kPinTab, tab_id, {
             }});
      add("Make Essential", {WorkspaceButtonType::kApply,
                             WorkspaceAction::kMakeEssential,
                             tab_id,
                             {}});
      const auto* selected = workspace_sidebar_.selected_tab();
      const auto* split = workspace_sidebar_.split_containing(tab_id);
      const auto* active_split =
          selected ? workspace_sidebar_.split_containing(selected->id)
                   : nullptr;
      if (selected && selected->id == tab_id &&
          (!active_split || active_split->pane_ids.size() < 4)) {
        add("Add Split View", {WorkspaceButtonType::kAddSplit,
                               WorkspaceAction::kOpenInSplit,
                               {},
                               {}});
      }
      if (split) {
        if (split->pane_ids.size() == 2) {
          const bool side_by_side = split->layout == SplitLayout::kSideBySide;
          add(side_by_side ? "Stack Panes" : "Place Panes Side by Side",
              {WorkspaceButtonType::kApply, WorkspaceAction::kSetSplitLayout,
               split->id, side_by_side ? "stacked" : "sideBySide"});
        }
        add("Detach Pane", {WorkspaceButtonType::kApply,
                            WorkspaceAction::kDetachSplitPane,
                            tab_id,
                            {}});
        add("Dissolve Split", {WorkspaceButtonType::kApply,
                               WorkspaceAction::kDissolveSplit,
                               split->id,
                               {}});
        if (!process_->HasChildren())
          add("Close Pane", {WorkspaceButtonType::kCloseTab,
                             WorkspaceAction::kCloseTab,
                             tab_id,
                             {}});
      } else if (selected &&
                 !(row->flags & WorkspaceRow::kUnsupportedNavigation)) {
        if (!active_split) {
          add("Open in Split View", {WorkspaceButtonType::kApply,
                                     WorkspaceAction::kOpenInSplit,
                                     tab_id,
                                     {}});
        } else if (active_split->pane_ids.size() < 4) {
          add("Add Pane to Split",
              {WorkspaceButtonType::kApply, WorkspaceAction::kAddTabToSplit,
               tab_id, selected->id});
        }
      }
      for (const auto& folder : workspace_sidebar_.rows) {
        if (folder.kind == WorkspaceRowKind::kFolder)
          add("Move to " + folder.title,
              {WorkspaceButtonType::kApply, WorkspaceAction::kMoveTabToFolder,
               tab_id, folder.id});
      }
    }
    const auto bounds = anchor->GetBoundsInScreen();
    window_->ShowMenu(menu, {bounds.x, bounds.y + bounds.height},
                      CEF_MENU_ANCHOR_TOPLEFT);
  }

  void RunWorkspaceAction(const WorkspaceButtonAction& action,
                          CefRefPtr<CefButton> anchor) {
    if (!window_ || closing_ || unload_callback_ || LibraryOpen() ||
        store_.command_bar_presented() ||
        workspace_editor_.overlay->IsVisible()) {
      return;
    }
    DismissPageActions(false);
    if ((process_->HasChildren() &&
         action.type == WorkspaceButtonType::kCloseTab) ||
        recent_tabs_.session ||
        (child_ && action.type != WorkspaceButtonType::kSelectTab &&
         action.type != WorkspaceButtonType::kNewTab &&
         action.type != WorkspaceButtonType::kNewGlance &&
         action.type != WorkspaceButtonType::kNewPrivateWindow &&
         action.type != WorkspaceButtonType::kCreateMenu &&
         action.type != WorkspaceButtonType::kMenu &&
         action.type != WorkspaceButtonType::kShowTabInWindow &&
         !(action.type == WorkspaceButtonType::kApply &&
           action.command == WorkspaceAction::kSelectSpace))) {
      return;
    }
    switch (action.type) {
      case WorkspaceButtonType::kNewTab:
        Run(kNew);
        return;
      case WorkspaceButtonType::kNewGlance:
        Run(kNewGlance);
        return;
      case WorkspaceButtonType::kNewPrivateWindow:
        Run(kNewPrivateWindow);
        return;
      case WorkspaceButtonType::kAddSplit:
        Run(kAddSplit);
        return;
      case WorkspaceButtonType::kMenu:
      case WorkspaceButtonType::kCreateMenu:
        ShowWorkspaceMenu(anchor, action.id);
        return;
      case WorkspaceButtonType::kShowTabInWindow:
        if (!process_->OpenChild(*this, action.id))
          ShowWorkspaceStatus("Could not show this tab in a new window.");
        return;
      case WorkspaceButtonType::kSettings:
        ShowSettings();
        return;
      case WorkspaceButtonType::kArchive:
        ShowArchive();
        return;
      case WorkspaceButtonType::kEdit:
      case WorkspaceButtonType::kEditSpace:
        ShowWorkspaceEditor(action);
        return;
      case WorkspaceButtonType::kCloseTab:
        if (auto* tab = FindWorkspaceTab(action.id); tab && tab->view) {
          if (auto browser = tab->view->GetBrowser())
            browser->GetHost()->CloseBrowser(false);
          return;
        }
        break;
      case WorkspaceButtonType::kApply:
      case WorkspaceButtonType::kSelectTab:
        break;
    }
    if (ApplyWorkspace(action.command, action.id, action.value,
                       action.argument)) {
      process_->PublishWorkspace(*this);
      AttachSelectedWorkspaceTab(
          action.command == WorkspaceAction::kSelectTab ||
          action.command == WorkspaceAction::kSelectSpace ||
          action.command == WorkspaceAction::kOpenInSplit ||
          action.command == WorkspaceAction::kAddTabToSplit ||
          action.command == WorkspaceAction::kDetachSplitPane ||
          action.command == WorkspaceAction::kDissolveSplit ||
          action.command == WorkspaceAction::kSetSplitLayout);
    }
  }

  void BuildWorkspaceEditor() {
    workspace_editor_.scrim = CefPanel::CreatePanel(nullptr);
    workspace_editor_.scrim->SetToFillLayout();
    auto dismiss = Button(workspace_editor_.scrim, kWorkspaceCancel, "");
    dismiss->SetAccessibleName("Dismiss Space editor");
    dismiss->SetFocusable(false);
    dismiss->SetInkDropEnabled(false);
    dismiss->SetBackgroundColor(CefColorSetARGB(30, 0, 0, 0));
    workspace_editor_.scrim_overlay = window_->AddOverlayView(
        workspace_editor_.scrim, CEF_DOCKING_MODE_CUSTOM, true);
    workspace_editor_.panel = CefPanel::CreatePanel(this);
    workspace_editor_.panel->SetID(kWorkspaceEditor);
    workspace_editor_.heading =
        Button(workspace_editor_.panel, kEmptyTitle, "");
    workspace_editor_.heading->SetFocusable(false);
    workspace_editor_.heading->SetFontList("Sans, Bold 15px");
    workspace_editor_.identity_section =
        Button(workspace_editor_.panel, kSpaceIdentity, "Identity");
    workspace_editor_.theme_section =
        Button(workspace_editor_.panel, kSpaceTheme, "Theme");
    workspace_editor_.input = CefTextfield::CreateTextfield(this);
    workspace_editor_.input->SetID(kWorkspaceInput);
    workspace_editor_.panel->AddChildView(workspace_editor_.input);
    workspace_editor_.tint = CefTextfield::CreateTextfield(this);
    workspace_editor_.tint->SetID(kWorkspaceTint);
    workspace_editor_.tint->SetAccessibleName("Space tint");
    workspace_editor_.tint->SetPlaceholderText("Solid tint · #RRGGBB");
    workspace_editor_.panel->AddChildView(workspace_editor_.tint);
    constexpr std::array kLabels = {"Automatic", "Light", "Dark"};
    for (size_t index = 0; index < kLabels.size(); ++index) {
      workspace_editor_.appearance_buttons[index] = Button(
          workspace_editor_.panel, kSpaceAutomatic + index, kLabels[index]);
    }
    auto label = [this](const char* text) {
      auto item = Button(workspace_editor_.panel, kEmptyTitle, text);
      item->SetFocusable(false);
      item->SetInkDropEnabled(false);
      item->SetFontList("Sans, 12px");
      return item;
    };
    workspace_editor_.icon_preview = label("");
    workspace_editor_.icon_preview->SetHorizontalAlignment(
        CEF_HORIZONTAL_ALIGNMENT_CENTER);
    workspace_editor_.icon_preview->SetFontList("Sans, 23px");
    workspace_editor_.icons_heading = label("Icon");
    for (size_t index = 0; index < kSpaceIcons.size(); ++index) {
      const auto& icon = kSpaceIcons[index];
      auto button =
          Button(workspace_editor_.panel, kSpaceIconPreset + index, "");
      button->SetTooltipText(std::string(icon.name));
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
      button->SetInsets({});
      workspace_editor_.icons[index] = button;
    }
    workspace_editor_.symbol = CefTextfield::CreateTextfield(this);
    workspace_editor_.symbol->SetID(kWorkspaceSymbol);
    workspace_editor_.symbol->SetAccessibleName("Space symbol");
    workspace_editor_.symbol->SetPlaceholderText("Symbol or emoji");
    workspace_editor_.panel->AddChildView(workspace_editor_.symbol);
    workspace_editor_.swatch = label("");
    workspace_editor_.tint_heading = label("Solid Colors");
    workspace_editor_.gradient_heading = label("Gradients");
    for (size_t index = 0; index < kSpaceTints.size(); ++index) {
      auto button =
          Button(workspace_editor_.panel, kSpaceTintPreset + index, "");
      button->SetTooltipText(kSpaceTints[index].name);
      workspace_editor_.tints[index] = button;
    }
    for (size_t index = 0; index < kSpaceGradients.size(); ++index) {
      auto button =
          Button(workspace_editor_.panel, kSpaceGradientPreset + index, "");
      button->SetTooltipText(kSpaceGradients[index].name);
      workspace_editor_.gradients[index] = button;
    }
    workspace_editor_.remove_color =
        Button(workspace_editor_.panel, kSpaceRemoveColor, "−");
    workspace_editor_.add_color =
        Button(workspace_editor_.panel, kSpaceAddColor, "+");
    workspace_editor_.remove_color->SetAccessibleName("Remove Color");
    workspace_editor_.add_color->SetAccessibleName("Add Color");
    workspace_editor_.remove_color->SetTooltipText("Remove Color");
    workspace_editor_.add_color->SetTooltipText("Add Color");
    constexpr std::array kGradientFields = {"Hue", "Saturation", "Spread"};
    for (size_t index = 0; index < kGradientFields.size(); ++index) {
      auto field = CefTextfield::CreateTextfield(this);
      field->SetID(kSpaceHue + index);
      field->SetAccessibleName(kGradientFields[index]);
      workspace_editor_.panel->AddChildView(field);
      workspace_editor_.gradient_fields[index] = field;
    }
    workspace_editor_.opacity = CefTextfield::CreateTextfield(this);
    workspace_editor_.opacity->SetID(kWorkspaceOpacity);
    workspace_editor_.opacity->SetAccessibleName("Solid tint opacity");
    workspace_editor_.opacity->SetPlaceholderText("Tint opacity · 0–100%");
    workspace_editor_.panel->AddChildView(workspace_editor_.opacity);
    constexpr std::array kFields = {"Name",        "Symbol",  "Solid tint",
                                    "Opacity (%)", "Hue (°)", "Saturation (%)",
                                    "Spread (%)"};
    for (size_t index = 0; index < kFields.size(); ++index)
      workspace_editor_.field_labels[index] = label(kFields[index]);
    for (const auto& button :
         {workspace_editor_.identity_section, workspace_editor_.theme_section,
          workspace_editor_.swatch, workspace_editor_.add_color,
          workspace_editor_.remove_color}) {
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    }
    using Buttons = std::span<const CefRefPtr<CefLabelButton>>;
    for (const auto buttons : {Buttons(workspace_editor_.appearance_buttons),
                               Buttons(workspace_editor_.tints),
                               Buttons(workspace_editor_.gradients)}) {
      for (const auto& button : buttons)
        button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    }
    workspace_editor_.status = Button(workspace_editor_.panel, kEmptyTitle, "");
    workspace_editor_.status->SetFocusable(false);
    workspace_editor_.status->SetInkDropEnabled(false);
    workspace_editor_.cancel =
        Button(workspace_editor_.panel, kWorkspaceCancel, "Cancel");
    workspace_editor_.save =
        Button(workspace_editor_.panel, kWorkspaceSave, "Save");
    workspace_editor_.overlay = window_->AddOverlayView(
        workspace_editor_.panel, CEF_DOCKING_MODE_CUSTOM, true);
  }

  void LayoutWorkspaceEditor(int width) {
    auto& editor = workspace_editor_;
    const bool edit_space = workspace_editor_.style.has_value();
    editor.heading->SetBounds({12, 5, width - (edit_space ? 166 : 24), 30});
    editor.identity_section->SetBounds({width - 149, 5, 68, 30});
    editor.theme_section->SetBounds({width - 81, 5, 68, 30});
    editor.input->SetBounds(edit_space ? CefRect{76, 62, width - 88, 34}
                                       : CefRect{12, 40, width - 24, 34});
    editor.field_labels[0]->SetBounds({76, 41, width - 88, 20});
    editor.icon_preview->SetBounds({12, 45, 52, 52});
    editor.icons_heading->SetBounds({12, 108, width - 24, 20});
    editor.symbol->SetBounds({12, 240, width - 24, 34});
    editor.field_labels[1]->SetBounds({12, 219, width - 24, 20});
    const auto place_row = [width](const auto& views, int columns, int y,
                                   int height, int gap = 4) {
      const int size = (width - 24 - (columns - 1) * gap) / columns;
      for (size_t index = 0; index < views.size(); ++index) {
        const int cell = static_cast<int>(index);
        views[index]->SetBounds({12 + cell % columns * (size + gap),
                                 y + cell / columns * (height + gap), size,
                                 height});
      }
    };
    place_row(editor.icons, 6, 132, 34, 6);
    if (editor.showing_theme) {
      place_row(editor.appearance_buttons, 3, 42, 28);
      editor.swatch->SetBounds({12, 76, width - 24, 64});
      editor.remove_color->SetBounds({width - 76, 145, 30, 26});
      editor.add_color->SetBounds({width - 42, 145, 30, 26});
      editor.tint_heading->SetBounds({12, 171, width - 24, 20});
      place_row(editor.tints, 7, 193, 29);
      editor.gradient_heading->SetBounds({12, 259, width - 24, 20});
      place_row(editor.gradients, 8, 281, 28);
      const bool gradient = editor.style->gradient.has_value();
      if (gradient) {
        const int columns = editor.style->gradient->count;
        place_row(editor.gradient_fields, columns, 336, 32);
        const std::array labels{editor.field_labels[4], editor.field_labels[5],
                                editor.field_labels[6]};
        place_row(labels, columns, 315, 20);
      } else {
        editor.field_labels[2]->SetBounds({12, 315, width - 24, 20});
        editor.tint->SetBounds({12, 336, width - 24, 32});
      }
      editor.field_labels[3]->SetBounds({12, 373, width - 148, 32});
      editor.opacity->SetBounds({width - 132, 373, 120, 32});
    }
    const int bottom = editor.showing_theme ? 442 : edit_space ? 310 : 84;
    editor.status->SetBounds({12, bottom - 32, width - 24, 24});
    editor.cancel->SetBounds({width - 184, bottom, 80, 28});
    editor.save->SetBounds({width - 92, bottom, 80, 28});
  }

  void StyleSpaceIdentity() {
    auto& editor = workspace_editor_;
    const auto symbol = editor.symbol->GetText().ToString();
    const auto* selected = FindSpaceIcon(symbol);
    const auto surface = background_.command_bar;
    const auto foreground = background_.foreground;
    const std::string preview_name =
        "Space icon preview, " + std::string(selected         ? selected->name
                                             : symbol.empty() ? "No icon"
                                                              : "Custom");
    SetSpaceIcon(editor.icon_preview, symbol, foreground, 24);
    editor.icon_preview->SetAccessibleName(preview_name);
    editor.icon_preview->SetTooltipText(selected ? preview_name : symbol);
    StyleButton(editor.icon_preview, Blend(surface, foreground, 0.10),
                foreground, background_.secondary);
    StyleButton(editor.icons_heading, surface, background_.secondary,
                background_.secondary);
    for (size_t index = 0; index < kSpaceIcons.size(); ++index) {
      const auto& icon = kSpaceIcons[index];
      const auto& button = editor.icons[index];
      const bool chosen = selected == &icon;
      button->SetAccessibleName(std::string(icon.name) +
                                (chosen ? ", selected" : ""));
      if (editor.icon_color != foreground) {
        button->SetImage(CEF_BUTTON_STATE_NORMAL,
                         SpaceIconImage(icon, foreground, 18));
      }
      StyleButton(button, Blend(surface, foreground, chosen ? 0.18 : 0.045),
                  foreground, background_.secondary);
    }
    editor.icon_color = foreground;
  }

  void StyleWorkspaceEditor() {
    auto& editor = workspace_editor_;
    const auto surface = background_.command_bar;
    const auto foreground = background_.foreground;
    const auto secondary = background_.secondary;
    const auto choice = [&](CefRefPtr<CefLabelButton> button, std::string label,
                            bool selected) {
      button->SetAccessibleName(label + (selected ? ", selected" : ""));
      StyleButton(button, selected ? Blend(surface, foreground, 0.16) : surface,
                  foreground, secondary);
    };
    editor.panel->SetBackgroundColor(surface);
    for (const auto& button :
         {editor.heading, editor.cancel, editor.save, editor.status,
          editor.swatch, editor.tint_heading, editor.gradient_heading,
          editor.add_color, editor.remove_color}) {
      StyleButton(button, surface, foreground, secondary);
    }
    for (const auto& field :
         {editor.input, editor.symbol, editor.tint, editor.opacity,
          editor.gradient_fields[0], editor.gradient_fields[1],
          editor.gradient_fields[2]}) {
      field->SetBackgroundColor(
          window_->GetThemeColor(CEF_ColorTextfieldBackground));
    }
    for (const auto& label : editor.field_labels)
      StyleButton(label, surface, secondary, secondary);
    if (!editor.style)
      return;
    const auto& style = *editor.style;
    const auto appearance =
        style.appearance == SpaceAppearance::kAutomatic
            ? std::nullopt
            : std::optional(style.appearance == SpaceAppearance::kDark);
    const bool dark = DarkSpace(window_, appearance);
    const bool refresh_icons = editor.preset_dark != dark;
    editor.preset_dark = dark;
    choice(editor.identity_section, "Identity", !editor.showing_theme);
    choice(editor.theme_section, "Theme", editor.showing_theme);
    if (!editor.showing_theme)
      StyleSpaceIdentity();
    for (size_t index = 0; index < editor.appearance_buttons.size(); ++index) {
      const auto& button = editor.appearance_buttons[index];
      choice(button, button->GetText().ToString(),
             index == static_cast<size_t>(style.appearance));
    }
    if (!editor.showing_theme)
      return;
    const auto& preview = editor.preview ? *editor.preview : style;
    const auto preview_tint = SolidSpaceColor(preview.tint);
    const auto& preview_gradient = preview.gradient;
    const auto display = preview_tint.value_or(background_.window);
    editor.swatch->SetImage(
        CEF_BUTTON_STATE_NORMAL,
        SpaceSwatch(preview_gradient
                        ? SpaceGradientStops(*preview_gradient, dark)
                        : std::array{display, display, display},
                    preview_gradient && preview_gradient->count == 3, 298, 58));
    editor.swatch->SetAccessibleName(
        preview_gradient ? std::to_string(preview_gradient->count) +
                               "-color gradient preview"
                         : "Solid color preview");
    for (size_t index = 0; index < editor.tints.size(); ++index) {
      const auto& preset = kSpaceTints[index];
      const auto color = SolidSpaceColor(preset.hex);
      if (refresh_icons || !color ||
          !editor.tints[index]->GetImage(CEF_BUTTON_STATE_NORMAL)) {
        const auto fill = color.value_or(surface);
        editor.tints[index]->SetImage(
            CEF_BUTTON_STATE_NORMAL,
            SpaceSwatch({fill, color.value_or(secondary), fill}, false, 17,
                        17));
      }
      choice(editor.tints[index], preset.name,
             !preview_gradient &&
                 (color ? color == preview_tint : preview.tint.empty()));
    }
    for (size_t index = 0; index < editor.gradients.size(); ++index) {
      const auto& preset = kSpaceGradients[index];
      const auto colors = SpaceGradient(preset.colors, preset.hue);
      auto button = editor.gradients[index];
      if (refresh_icons || !button->GetImage(CEF_BUTTON_STATE_NORMAL)) {
        button->SetImage(CEF_BUTTON_STATE_NORMAL,
                         SpaceSwatch(SpaceGradientStops(colors, dark),
                                     preset.colors == 3, 25, 18));
      }
      choice(button,
             std::string(preset.name) + ", " + std::to_string(preset.colors) +
                 "-color gradient",
             preview_gradient && preview_gradient->count == colors.count &&
                 preview_gradient->hue == colors.hue &&
                 preview_gradient->spread == colors.spread &&
                 preview_gradient->saturation == colors.saturation);
    }
  }

  void SetWorkspaceEditorSection(bool theme) {
    auto& editor = workspace_editor_;
    const bool edit_space = editor.style.has_value();
    editor.showing_theme = edit_space && theme;
    editor.identity_section->SetVisible(edit_space);
    editor.theme_section->SetVisible(edit_space);
    const bool show_identity = edit_space && !editor.showing_theme;
    SetEditorFieldVisible(editor.input, !editor.showing_theme);
    SetEditorFieldVisible(editor.symbol, show_identity);
    for (const auto& label : {editor.field_labels[0], editor.field_labels[1],
                              editor.icon_preview, editor.icons_heading}) {
      label->SetVisible(show_identity);
    }
    for (const auto& button : editor.icons) {
      button->SetVisible(show_identity);
      button->SetEnabled(show_identity);
      button->SetFocusable(show_identity);
    }
    UpdateThemeEditorControls();
    Layout();
  }

  void SetEditorFieldVisible(CefRefPtr<CefTextfield> field, bool visible) {
    field->SetVisible(visible);
    field->SetEnabled(visible);
    field->SetFocusable(visible);
    const std::array names = {"Hue", "Saturation", "Spread"};
    const int id = field->GetID();
    if (id >= kSpaceHue && id <= kSpaceSpread)
      field->SetAccessibleName(visible ? names[id - kSpaceHue] : "");
  }

  void UpdateThemeEditorControls() {
    auto& editor = workspace_editor_;
    const bool show = editor.showing_theme;
    const int colors = editor.style && editor.style->gradient
                           ? editor.style->gradient->count
                           : 1;
    for (const auto& button :
         {editor.swatch, editor.tint_heading, editor.gradient_heading,
          editor.add_color, editor.remove_color}) {
      button->SetVisible(show);
    }
    using Buttons = std::span<const CefRefPtr<CefLabelButton>>;
    for (const auto buttons :
         {Buttons(editor.appearance_buttons), Buttons(editor.tints),
          Buttons(editor.gradients)}) {
      for (const auto& button : buttons)
        button->SetVisible(show);
    }
    editor.add_color->SetEnabled(colors < 3);
    editor.remove_color->SetEnabled(colors > 1);
    SetEditorFieldVisible(editor.tint, show && colors == 1);
    editor.field_labels[2]->SetVisible(show && colors == 1);
    SetEditorFieldVisible(editor.opacity, show);
    editor.field_labels[3]->SetVisible(show);
    for (size_t index = 0; index < editor.gradient_fields.size(); ++index) {
      const bool visible =
          show && colors > 1 && index < static_cast<size_t>(colors);
      SetEditorFieldVisible(editor.gradient_fields[index], visible);
      editor.field_labels[4 + index]->SetVisible(visible);
    }
  }

  void WriteEditorGradientFields() {
    auto& editor = workspace_editor_;
    if (const auto& gradient = editor.style->gradient) {
      editor.gradient_fields[0]->SetText(EditorNumber(gradient->hue * 360));
      editor.gradient_fields[1]->SetText(
          EditorNumber(gradient->saturation * 100));
      editor.gradient_fields[2]->SetText(EditorNumber(gradient->spread * 100));
    }
  }

  const char* ReadEditorTheme(SpaceStyle& style) {
    auto& editor = workspace_editor_;
    if (auto& gradient = style.gradient) {
      if (!ReadEditorNumber(editor.gradient_fields[0], 0, 360, gradient->hue,
                            360) ||
          !ReadEditorNumber(editor.gradient_fields[1], 0, 100,
                            gradient->saturation, 100) ||
          (gradient->count == 3 &&
           !ReadEditorNumber(editor.gradient_fields[2], 10, 36,
                             gradient->spread, 100))) {
        return "Enter hue 0–360°, saturation 0–100%, and spread 10–36%.";
      }
      gradient->hue = WrapSpaceHue(gradient->hue);
      UpdateSpaceGradientHues(*gradient);
    } else {
      style.tint = editor.tint->GetText().ToString();
      if (!style.tint.empty() && !SolidSpaceColor(style.tint))
        return "Enter a name, symbol, and valid #RRGGBB tint.";
    }
    if (editor.opacity->GetText().empty()) {
      style.opacity.reset();
      style.effective_opacity = editor.inherited_opacity;
    } else {
      double opacity = style.opacity.value_or(editor.inherited_opacity);
      if (!ReadEditorNumber(editor.opacity, 0, 100, opacity, 100))
        return "Enter tint opacity from 0 to 100.";
      style.opacity = opacity;
      style.effective_opacity = opacity;
    }
    return nullptr;
  }

  void PreviewEditorTheme() {
    auto& editor = workspace_editor_;
    if (!editor.style || !editor.overlay->IsVisible())
      return;
    auto preview = *editor.style;
    if (ReadEditorTheme(preview)) {
      if (!editor.preview)
        editor.preview = *editor.style;
      return;
    }
    editor.preview = std::move(preview);
    const auto next = CurrentBackground();
    if (next == background_)
      StyleWorkspaceEditor();
    else
      RefreshTheme(next);
  }

  bool ChangeEditorColorCount(int change) {
    auto& editor = workspace_editor_;
    const int colors =
        editor.style->gradient ? editor.style->gradient->count : 1;
    const int count = colors + change;
    if (count < 1 || count > 3)
      return false;
    auto draft = *editor.style;
    if (const auto error = ReadEditorTheme(draft)) {
      editor.status->SetText(error);
      editor.status->SetVisible(true);
      return false;
    }
    if (count == 1) {
      editor.last_gradient = *draft.gradient;
      editor.style->gradient.reset();
      const auto color = SpaceHue(editor.last_gradient.hue,
                                  editor.last_gradient.saturation, 0.98);
      editor.style->tint = SpaceTintHex(color);
      SetEditorText(editor.tint, editor.style->tint);
    } else {
      auto gradient = draft.gradient.value_or(editor.last_gradient);
      if (!draft.gradient) {
        if (const auto tint = SolidSpaceColor(draft.tint)) {
          const double red = CefColorGetR(*tint) / 255.0;
          const double green = CefColorGetG(*tint) / 255.0;
          const double blue = CefColorGetB(*tint) / 255.0;
          const double max = std::max({red, green, blue});
          const double delta = max - std::min({red, green, blue});
          gradient.saturation = max == 0 ? 0 : delta / max;
          if (delta > 0) {
            const double sector = max == red     ? (green - blue) / delta
                                  : max == green ? 2 + (blue - red) / delta
                                                 : 4 + (red - green) / delta;
            gradient.hue = WrapSpaceHue(sector / 6);
          }
        } else {
          gradient.saturation = 0;
        }
      }
      gradient.count = count;
      UpdateSpaceGradientHues(gradient);
      editor.style->gradient = editor.last_gradient = gradient;
      editor.style->tint.clear();
      ClearGradientTint();
      WriteEditorGradientFields();
    }
    return true;
  }

  void RunSpaceEditorAction(int action) {
    auto& editor = workspace_editor_;
    if (!editor.showing_theme && action >= kSpaceIconPreset &&
        action < kSpaceIconPreset + static_cast<int>(kSpaceIcons.size())) {
      const auto& icon = kSpaceIcons[action - kSpaceIconPreset];
      const std::string symbol(icon.symbol);
      if (editor.symbol->GetText().ToString() != symbol)
        editor.symbol->SetText(symbol);
      editor.status->SetVisible(false);
      StyleSpaceIdentity();
      return;
    }
    if (action == kSpaceIdentity || action == kSpaceTheme) {
      SetWorkspaceEditorSection(action == kSpaceTheme);
      PreviewEditorTheme();
      return;
    }
    if (action >= kSpaceAutomatic && action <= kSpaceDark) {
      constexpr std::array kAppearances = {SpaceAppearance::kAutomatic,
                                           SpaceAppearance::kLight,
                                           SpaceAppearance::kDark};
      editor.style->appearance = kAppearances[action - kSpaceAutomatic];
    } else if (action >= kSpaceTintPreset && action < kSpaceGradientPreset) {
      editor.style->gradient.reset();
      editor.style->tint = kSpaceTints[action - kSpaceTintPreset].hex;
      SetEditorText(editor.tint, editor.style->tint);
    } else if (action >= kSpaceGradientPreset && action < kTab) {
      const auto& preset = kSpaceGradients[action - kSpaceGradientPreset];
      editor.style->gradient = editor.last_gradient =
          SpaceGradient(preset.colors, preset.hue);
      editor.style->tint.clear();
      ClearGradientTint();
      WriteEditorGradientFields();
    } else if (action == kSpaceAddColor || action == kSpaceRemoveColor) {
      if (!ChangeEditorColorCount(action == kSpaceAddColor ? 1 : -1))
        return;
    } else {
      return;
    }
    editor.status->SetVisible(false);
    UpdateThemeEditorControls();
    Layout();
    PreviewEditorTheme();
  }

  void ClearGradientTint() {
    auto& editor = workspace_editor_;
    editor.setting_fields = true;
    SetEditorText(editor.tint, "");
    editor.setting_fields = false;
  }

  void ShowWorkspaceEditor(const WorkspaceButtonAction& action) {
    workspace_editor_.action = action.command;
    workspace_editor_.id = action.id;
    const bool edit_space = action.type == WorkspaceButtonType::kEditSpace;
    workspace_editor_.style =
        edit_space ? workspace_->GetSpaceStyle(action.id) : std::nullopt;
    if (edit_space && !workspace_editor_.style)
      return;
    workspace_editor_.preview.reset();
    const auto* label =
        edit_space                                       ? "Edit Space"
        : action.command == WorkspaceAction::kAddSpace   ? "New Space"
        : action.command == WorkspaceAction::kAddFolder  ? "New Folder"
        : action.command == WorkspaceAction::kAddProfile ? "New Profile"
                                                         : "Rename Tab";
    workspace_editor_.heading->SetText(label);
    workspace_editor_.input->SetAccessibleName(
        edit_space || action.command == WorkspaceAction::kAddSpace
            ? "Space name"
        : action.command == WorkspaceAction::kAddFolder  ? "Folder name"
        : action.command == WorkspaceAction::kAddProfile ? "Profile name"
                                                         : "Tab name");
    const auto& style = workspace_editor_.style;
    SetEditorText(workspace_editor_.input, style ? style->name : action.value);
    workspace_editor_.status->SetText("");
    workspace_editor_.status->SetVisible(false);
    if (style) {
      SetEditorText(workspace_editor_.symbol, style->symbol);
      SetEditorText(workspace_editor_.tint, style->tint);
      workspace_editor_.last_gradient =
          style->gradient.value_or(SpaceGradient());
      workspace_editor_.inherited_opacity = style->effective_opacity;
      if (style->opacity) {
        workspace_editor_.inherited_opacity =
            appearance::kDefaultBackgroundOpacity;
        for (const auto& row : workspace_sidebar_.rows) {
          if (row.kind != WorkspaceRowKind::kSpace || row.id == action.id)
            continue;
          const auto other = workspace_->GetSpaceStyle(row.id);
          if (other && !other->opacity) {
            workspace_editor_.inherited_opacity = other->effective_opacity;
            break;
          }
        }
      }
      SetEditorText(workspace_editor_.opacity,
                    style->opacity ? EditorNumber(*style->opacity * 100) : "");
      workspace_editor_.opacity->SetPlaceholderText(
          EditorNumber(workspace_editor_.inherited_opacity * 100) +
          "% default");
      WriteEditorGradientFields();
    }
    workspace_editor_.save->SetEnabled(
        !workspace_editor_.input->GetText().empty());
    SetWorkspaceEditorSection(false);
    StyleWorkspaceEditor();
    sidebar_->SetEnabled(false);
    page_.view()->SetEnabled(false);
    workspace_editor_.scrim_overlay->SetVisible(true);
    workspace_editor_.overlay->SetVisible(true);
    Layout();
    workspace_editor_.input->RequestFocus();
    workspace_editor_.input->SelectAll(false);
  }

  void SaveWorkspaceEditor() {
    const auto value = workspace_editor_.input->GetText().ToString();
    if (value.empty())
      return;
    if (auto style = workspace_editor_.style) {
      style->name = value;
      style->symbol = workspace_editor_.symbol->GetText().ToString();
      if (const char* error = ReadEditorTheme(*style)) {
        SetWorkspaceEditorSection(true);
        workspace_editor_.status->SetText(error);
        workspace_editor_.status->SetVisible(true);
        return;
      }
      const auto result = workspace_->EditSpace(workspace_editor_.id, *style);
      if (!result) {
        workspace_editor_.status->SetText(
            result.status == aven::desktop::WorkspaceStatus::kInvalid
                ? "Enter a name, symbol, and valid #RRGGBB tint."
                : result.error);
        workspace_editor_.status->SetVisible(true);
        return;
      }
    } else if (!ApplyWorkspace(workspace_editor_.action, workspace_editor_.id,
                               value)) {
      return;
    }
    DismissWorkspaceEditor();
    RefreshWorkspace();
    AttachSelectedWorkspaceTab();
  }

  void DismissWorkspaceEditor() {
    workspace_editor_.overlay->SetVisible(false);
    workspace_editor_.scrim_overlay->SetVisible(false);
    workspace_editor_.preview.reset();
    workspace_editor_.style.reset();
    workspace_editor_.showing_theme = false;
    sidebar_->SetEnabled(true);
    page_.view()->SetEnabled(true);
    const auto background = CurrentBackground();
    if (background != background_)
      RefreshTheme(background);
    FocusPage();
  }

  SettingsWindow::Values ReadSettings() const {
    return {
        store_.sidebar_position() == SidebarPosition::kRight,
        workspace_->GetBrowserPreference(BrowserPreference::kShowFullURL)
            .value_or(false),
        workspace_
            ->GetBrowserPreference(BrowserPreference::kQuickViewShiftClick)
            .value_or(true),
    };
  }

  SettingsWindow::WebsiteProfiles ReadWebsiteProfiles() const {
    SettingsWindow::WebsiteProfiles data;
    if (const auto* space = workspace_sidebar_.selected_space())
      data.active_profile = space->profile_id;
    for (const auto& row : workspace_->rows()) {
      if (row.kind == WorkspaceRowKind::kProfile)
        data.profiles.push_back({row.id, row.title});
    }
    data.rules = workspace_->website_profiles();
    return data;
  }

  bool CanAddWebsiteProfile(const std::string& host,
                            const std::string& profile) const {
    return window_ && workspace_ && !closing_ &&
           workspace_->CanAssignWebsiteProfile(host, profile);
  }

  aven::desktop::WorkspaceResult ApplyWebsiteProfile(
      const std::string& host,
      const std::optional<std::string>& profile) {
    if (!window_ || !workspace_ || closing_)
      return {{}, {}, aven::desktop::WorkspaceStatus::kInvalid};
    return workspace_->SetWebsiteProfile(
        host, profile ? std::optional<std::string_view>(*profile)
                      : std::nullopt);
  }

  aven::desktop::WorkspaceResult ApplySettings(SettingsWindow::Change change,
                                               bool value) {
    if (!workspace_ || !window_ || closing_)
      return {{}, {}, aven::desktop::WorkspaceStatus::kInvalid};
    aven::desktop::WorkspaceResult result;
    switch (change) {
      case SettingsWindow::Change::kSidebarRight:
        result = workspace_->Apply(WorkspaceAction::kSetSidebarPosition, {},
                                   value ? "right" : "left");
        if (result)
          RefreshWorkspace();
        break;
      case SettingsWindow::Change::kFullURL:
        result = workspace_->SetBrowserPreference(
            BrowserPreference::kShowFullURL, value);
        if (result)
          Update();
        break;
      case SettingsWindow::Change::kShiftQuickView:
        result = workspace_->SetBrowserPreference(
            BrowserPreference::kQuickViewShiftClick, value);
        break;
    }
    return result;
  }

  void ShowSettings() {
    if (!window_ || !workspace_ || closing_ || unload_callback_ ||
        !quick_view_.id.empty() || workspace_editor_.overlay->IsVisible() ||
        store_.command_bar_presented() || LibraryOpen()) {
      return;
    }
    DismissRecentTabs(false);
    if (!settings_window_) {
      settings_window_ =
          new SettingsWindow(window_, background_.accent,
                             base::BindRepeating(&AvenWindow::ReadSettings,
                                                 base::Unretained(this)),
                             base::BindRepeating(&AvenWindow::ApplySettings,
                                                 base::Unretained(this)),
                             SettingsWindow::WebsiteActions{
                                 base::BindRepeating(&AvenWindow::ReadWebsiteProfiles,
                                                     base::Unretained(this)),
                                 base::BindRepeating(&AvenWindow::CanAddWebsiteProfile,
                                                     base::Unretained(this)),
                                 base::BindRepeating(&AvenWindow::ApplyWebsiteProfile,
                                                     base::Unretained(this)),
                             },
                             base::BindOnce(&AvenWindow::OnSettingsClosed,
                                            CefRefPtr<AvenWindow>(this)));
    }
    settings_window_->Show();
  }

  void OnSettingsClosed(bool restore_parent_focus) {
    settings_window_ = nullptr;
    if (window_ && !closing_ && restore_parent_focus) {
      window_->BringToTop();
      window_->Activate();
      FocusPage();
    }
  }
#endif

  BrowserBackground CurrentBackground() const {
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      const auto* space = workspace_sidebar_.selected_space();
      const auto& editor = workspace_editor_;
      if (auto style = !space ? std::nullopt
                       : editor.preview && editor.id == space->id
                           ? editor.preview
                           : workspace_->GetSpaceStyle(space->id)) {
        const auto appearance =
            style->appearance == SpaceAppearance::kAutomatic
                ? std::nullopt
                : std::optional(style->appearance == SpaceAppearance::kDark);
        return BrowserBackground::From(
            window_, appearance, style->tint, style->effective_opacity,
            style->gradient ? &*style->gradient : nullptr);
      }
    }
#endif
    return BrowserBackground::From(window_);
  }

  void RefreshTheme() { RefreshTheme(CurrentBackground()); }

  void RefreshTheme(const BrowserBackground& background) {
    background_ = background;
#ifdef AVEN_CORE_BRIDGE
    if (archive_.view) {
      archive_.view->SetBackgroundColor(background_.window);
      archive_.rail->SetBackgroundColor(background_.sidebar);
      archive_.rail_spacer->SetBackgroundColor(background_.sidebar);
      archive_.section->SetBackgroundColor(background_.sidebar);
      archive_.list->SetBackgroundColor(background_.sidebar);
      archive_.scroll->SetBackgroundColor(background_.sidebar);
      archive_.hint->SetBackgroundColor(background_.window);
      archive_.search->SetBackgroundColor(
          window_->GetThemeColor(CEF_ColorTextfieldBackground));
      for (const auto& button :
           {archive_.back, archive_.previous, archive_.next,
            archive_.page_number, archive_.status}) {
        StyleButton(button, background_.sidebar, background_.foreground,
                    background_.secondary);
      }
      StyleButton(archive_.title, background_.selection, background_.foreground,
                  background_.secondary);
      StyleButton(archive_.prompt, 0, background_.secondary,
                  background_.secondary);
      for (const auto& button : archive_.caption) {
        StyleButton(button, background_.window, background_.foreground,
                    background_.secondary);
      }
      if (ArchiveOpen())
        RenderArchive();
    }
#endif
    window_->SetBackgroundColor(background_.window);
    page_.SetBackgroundColor(background_.window);
    empty_page_->SetBackgroundColor(background_.window);
    empty_controls_->SetBackgroundColor(background_.window);
    StyleButton(empty_globe_, background_.window, background_.secondary,
                background_.secondary);
    empty_globe_->SetImage(CEF_BUTTON_STATE_NORMAL,
                           GlobeIcon(background_.secondary));
    for (const auto& panel : {sidebar_, tab_list_})
      panel->SetBackgroundColor(background_.sidebar);
    for (const auto& panel : {browser_toolbar_, browser_body_, controls_})
      panel->SetBackgroundColor(background_.window);
    scroll_->SetBackgroundColor(background_.sidebar);
    for (const auto& button :
         {app_menu_, back_, forward_, reload_, toggle_sidebar_, minimize_,
          maximize_, window_close_})
      StyleButton(button, background_.window, background_.foreground,
                  Blend(background_.window, background_.foreground, 0.42));
    app_menu_->SetImage(CEF_BUTTON_STATE_NORMAL,
                        AvenMenuImage(background_.foreground));
    if (add_)
      StyleButton(add_, background_.sidebar, background_.secondary,
                  background_.secondary);
    StyleButton(location_, background_.address, background_.foreground,
                background_.secondary);
#ifdef AVEN_CORE_BRIDGE
    if (page_actions_.anchor && !PageActionsOpen())
      StylePageActions();
    if (restore_status_) {
      restore_status_panel_->SetBackgroundColor(background_.command_bar);
      StyleButton(restore_status_, background_.command_bar,
                  background_.foreground, background_.secondary);
    }
#endif
    for (const auto& button : {empty_title_, empty_})
      StyleButton(button, background_.window, background_.foreground,
                  background_.secondary);
    StyleCommandBar();
    StyleFindBar();
    UpdateDownloads();
    unload_prompt_.scrim->SetBackgroundColor(CefColorSetARGB(48, 0, 0, 0));
    unload_prompt_.panel->SetBackgroundColor(background_.command_bar);
    for (const auto& button : {unload_prompt_.message, unload_prompt_.cancel,
                               unload_prompt_.accept}) {
      StyleButton(button, background_.command_bar, background_.foreground,
                  background_.secondary);
    }
#ifdef AVEN_CORE_BRIDGE
    if (workspace_ && workspace_editor_.overlay) {
      workspace_sidebar_.essentials->SetBackgroundColor(background_.sidebar);
      workspace_sidebar_.footer->SetBackgroundColor(background_.sidebar);
      StyleWorkspaceEditor();
      StyleButton(workspace_status_, background_.sidebar, background_.secondary,
                  background_.secondary);
      RenderWorkspace();
    }
    if (quick_view_.overlay)
      StyleQuickView();
    if (recent_tabs_.session)
      RenderRecentTabs();
#endif
    Update();
  }

  Tab* Find(CefRefPtr<CefBrowser> browser) {
    return Find(browser->GetIdentifier());
  }

  Tab* Find(int browser_id) {
    for (auto& tab : tabs_) {
      if (tab.browser_id == browser_id)
        return &tab;
    }
    return nullptr;
  }

  CefRefPtr<CefBrowser> Current() {
    const auto* tab = CurrentTab();
    return tab && tab->view && page_.Contains(tab->view)
               ? tab->view->GetBrowser()
               : nullptr;
  }

  Tab* CurrentTab() {
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      const auto* row = workspace_sidebar_.selected_tab();
      return row ? FindWorkspaceTab(row->id) : nullptr;
    }
#endif
    return tabs_.empty() ? nullptr : &tabs_[store_.selected_tab_index()];
  }

  void Add(const std::string& url) {
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      const auto* space = workspace_sidebar_.selected_space();
      if (!space || !AllowWorkspaceNavigation(url, space->profile_id))
        return;
      if (child_) {
        if (!profiles_.Find(space->profile_id)) {
          pending_child_add_ = ChildAdd{space->id, space->profile_id, url};
          if (!profiles_.Start(space->profile_id,
                               base::BindOnce(&AvenWindow::OnProfileInitialized,
                                              CefRefPtr<AvenWindow>(this),
                                              space->profile_id))) {
            pending_child_add_.reset();
            ShowWorkspaceStatus(
                "Could not open this profile’s browser storage.");
          }
          return;
        }
        const auto result = child_->ApplyNavigation(
            WorkspaceAction::kAddTab, space->id, url, {}, space->profile_id);
        if (!result) {
          ShowWorkspaceStatus(result.error);
          return;
        }
        process_->PublishWorkspace(*this);
        AttachSelectedWorkspaceTab();
        return;
      }
      if (ApplyWorkspace(WorkspaceAction::kAddTab, {}, url)) {
        RefreshWorkspace();
        AttachSelectedWorkspaceTab();
      }
      return;
    }
#endif
    const size_t index = tabs_.size();
    auto view = CefBrowserView::CreateBrowserView(process_, url, {}, nullptr,
                                                  nullptr, process_);
    if (!view)
      return;
    auto container = CefPanel::CreatePanel(nullptr);
    auto row_layout = Box(container, true, {0, 6, 0, 0}, 0);
    auto row = Button(container, kTab + 2 * index, "New Tab");
    row->SetInsets({0, 10, 0, 4});
    auto close = Button(container, kTab + 2 * index + 1, "×");
    close->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    close->SetFontList("Sans, 12px");
    row_layout->SetFlexForView(row, 1);
    close->SetAccessibleName("Close tab");
    tab_list_->AddChildView(container);
    tabs_.push_back({view, container, row, close, nullptr, url, {}});
    store_.SelectTab(index, tabs_.size());
    process_->hosts.ExpectView(view.get(), this);
    page_.Add(view);
    Update();
    view->RequestFocus();
  }

  void LayoutBrowserToolbar(int width, int left_sidebar_width) {
    constexpr int kInset = 6;
    constexpr int kButton = kSidebarButtonWidth;
    constexpr int kLogoWidth = 44;
    constexpr int kGap = 8;
    constexpr int kNavigationWidth = 3 * kButton;
    constexpr int kCenterHeight = appearance::kAddressHeight;
    const int caption_x = width - kWindowControlsWidth - kInset;
    const int left_end = kInset + kLogoWidth + kButton;
    const int navigation_x = std::clamp(
        left_sidebar_width + kInset, left_end + kGap,
        std::max(left_end + kGap, caption_x - kNavigationWidth - 144));
    const int first_address_x = navigation_x + kNavigationWidth + kGap;
    const int available = std::max(0, caption_x - kGap - first_address_x);
    int page_actions_width = 0;
#ifdef AVEN_CORE_BRIDGE
    if (page_actions_.anchor)
      page_actions_width = kButton + 4;
#endif
    const int address_width =
        std::min(std::max(0, available - page_actions_width), 440);
    const int address_x =
        first_address_x + (available - address_width - page_actions_width) / 2;
    app_menu_->SetBounds({kInset, 6, kLogoWidth, kButton});
    toggle_sidebar_->SetBounds({kInset + kLogoWidth, 6, kButton, kButton});
    back_->SetBounds({navigation_x, 6, kButton, kButton});
    forward_->SetBounds({navigation_x + kButton, 6, kButton, kButton});
    reload_->SetBounds({navigation_x + 2 * kButton, 6, kButton, kButton});
    location_->SetBounds({address_x,
                          (kBrowserToolbarHeight - kCenterHeight) / 2,
                          address_width, kCenterHeight});
#ifdef AVEN_CORE_BRIDGE
    if (page_actions_.anchor) {
      page_actions_.anchor->SetBounds(
          {address_x + address_width + 4, 6, kButton, kButton});
    }
#endif
    controls_->SetBounds({caption_x, 6, kWindowControlsWidth, kButton});
    controls_->Layout();
    std::vector<CefDraggableRegion> drag_regions;
    if (AppMenuAvailable()
#ifdef AVEN_CORE_BRIDGE
        && !PageActionsOpen()
#endif
    ) {
      for (const auto [start, end] :
           {std::pair{left_end, navigation_x},
            std::pair{navigation_x + kNavigationWidth, address_x},
            std::pair{address_x + address_width + page_actions_width,
                      caption_x}}) {
        if (end > start)
          drag_regions.push_back(
              {CefRect(start, 0, end - start, kBrowserToolbarHeight), true});
      }
    }
    window_->SetDraggableRegions(drag_regions);
  }

  void Layout() {
    if (!window_ || !command_.overlay)
      return;
#ifdef AVEN_CORE_BRIDGE
    if (process_->IsHiddenPrimary(*this))
      return;
#endif
    const auto size = window_->GetClientAreaBoundsInScreen();
    const int width = size.width;
    const int height = size.height;
    const bool archive_open = ArchiveOpen();
#ifdef AVEN_CORE_BRIDGE
    if (restore_status_overlay_) {
      const int status_width = std::min(390, std::max(0, width - 16));
      restore_status_overlay_->SetBounds({(width - status_width) / 2,
                                          kBrowserToolbarHeight + 8,
                                          status_width, 30});
      restore_status_overlay_->SetVisible(!restore_status_->GetText().empty() &&
                                          AppMenuAvailable());
      if (restore_status_overlay_->IsVisible()) {
        restore_status_panel_->SetBackgroundColor(background_.command_bar);
        StyleButton(restore_status_, background_.command_bar,
                    background_.foreground, background_.secondary);
      }
    }
#endif
    const bool sidebar_shown = store_.sidebar_visible() && !archive_open;
    const bool left = store_.sidebar_position() == SidebarPosition::kLeft;
    const int sidebar_width = std::min(static_cast<int>(store_.sidebar_width()),
                                       std::max(0, width - 240));
    if (sidebar_width != sidebar_width_) {
      sidebar_width_ = sidebar_width;
      sidebar_->InvalidateLayout();
    }
    if (left != sidebar_left_) {
      sidebar_left_ = left;
      browser_body_->ReorderChildView(sidebar_, left ? 0 : 1);
    }
    sidebar_->SetVisible(sidebar_shown);
    browser_toolbar_->SetVisible(!archive_open);
    browser_body_->SetVisible(!archive_open);
    const bool browser_surface = AppMenuAvailable();
    const bool caption_enabled = !unload_callback_ && !closing_;
    app_menu_->SetEnabled(browser_surface || app_menu_open_);
    location_->SetEnabled(browser_surface);
    toggle_sidebar_->SetEnabled(browser_surface
#ifdef AVEN_CORE_BRIDGE
                                && !child_
#endif
    );
    toggle_sidebar_->SetAccessibleName(sidebar_shown ? "Hide Sidebar"
                                                     : "Show Sidebar");
    controls_->SetEnabled(caption_enabled);
#ifdef AVEN_CORE_BRIDGE
    page_.view()->SetVisible(!archive_open);
    if (archive_open)
      LayoutArchive(width);
#endif
    window_->Layout();
    browser_body_->Layout();
    if (archive_open) {
      window_->SetDraggableRegions(
          {{CefRect(96, 4, std::max(0, width - 108), 30), true}});
    } else {
      LayoutBrowserToolbar(
          width, sidebar_shown && left
                     ? sidebar_width + appearance::kSidebarDividerWidth
                     : 0);
    }
#ifdef AVEN_CORE_BRIDGE
    if (archive_open)
      LayoutArchive(width);
    else
#endif
      LayoutPages();
#ifdef AVEN_CORE_BRIDGE
    if (page_actions_.overlay) {
      const int panel_width = std::min(304, std::max(0, width - 16));
      const int x = std::clamp(page_actions_.anchor->GetBounds().x +
                                   kSidebarButtonWidth - panel_width,
                               8, std::max(8, width - panel_width - 8));
      page_actions_.scrim_overlay->SetBounds({0, 0, width, height});
      page_actions_.overlay->SetBounds(
          {x, kBrowserToolbarHeight + 6, panel_width, 124});
      LayoutPageActions(panel_width);
    }
    LayoutQuickView();
    LayoutRecentTabs();
#endif
    if (downloads_view_.panel->IsVisible())
      LayoutDownloads();
    LayoutFindBar(
        width,
        sidebar_shown ? sidebar_width + appearance::kSidebarDividerWidth : 0,
        left);
    tab_list_->SetSize({std::max(0, sidebar_width - 2 * kSidebarInset),
                        static_cast<int>(tab_list_->GetChildViewCount()) *
                            (appearance::kTabRowHeight + kTabRowGap)});
    tab_list_->Layout();
    const bool maximized = window_->IsMaximized();
    maximize_->SetText(maximized ? "❐" : "□");
    maximize_->SetAccessibleName(maximized ? "Restore window" : "Maximize");
    maximize_->SetTooltipText(maximized ? "Restore window" : "Maximize");
#ifdef AVEN_CORE_BRIDGE
    if (archive_.caption[1]) {
      archive_.caption[1]->SetText(maximized ? "❐" : "□");
      archive_.caption[1]->SetAccessibleName(maximized ? "Restore window"
                                                       : "Maximize");
      archive_.caption[1]->SetTooltipText(maximized ? "Restore window"
                                                    : "Maximize");
    }
    command_.Layout(width, height, command_rows_.size());
#else
    command_.Layout(width, height);
#endif
    const auto command_bounds = command_.overlay->GetBounds();
    LayoutCommandContents(command_bounds.width, command_bounds.height);
    const int prompt_width = std::min(440, std::max(40, width - 32));
    unload_prompt_.scrim_overlay->SetBounds({0, 0, width, height});
    unload_prompt_.overlay->SetBounds({(width - prompt_width) / 2,
                                       std::max(0, (height - 128) / 2),
                                       prompt_width, 128});
    LayoutUnloadPrompt(prompt_width);
#ifdef AVEN_CORE_BRIDGE
    if (workspace_ && workspace_editor_.overlay) {
      const bool edit_space = workspace_editor_.style.has_value();
      const int editor_width = std::min(edit_space ? 354 : 380, width - 24);
      const int editor_height = workspace_editor_.showing_theme ? 482
                                : edit_space                    ? 352
                                                                : 122;
      const int inset = std::clamp(sidebar_shown ? sidebar_width + 14 : 12, 12,
                                   std::max(12, width - editor_width - 12));
      workspace_editor_.scrim_overlay->SetBounds({0, 0, width, height});
      workspace_editor_.overlay->SetBounds(
          {edit_space ? (left ? inset : width - editor_width - inset)
                      : (width - editor_width) / 2,
           edit_space ? std::max(0, height - editor_height - 14)
                      : std::max(0, (height - editor_height) / 2),
           editor_width, editor_height});
      LayoutWorkspaceEditor(editor_width);
    }
#endif
  }

  void LayoutPages() {
    const auto size = page_.size();
    const CefRect bounds(0, 0, size.width, size.height);
    page_.HideOutline();
#ifdef AVEN_CORE_BRIDGE
    if (split_placeholder_)
      split_placeholder_->SetVisible(false);
    const auto* selected = workspace_sidebar_.selected_tab();
    if (selected) {
      const auto* split = workspace_sidebar_.split_containing(selected->id);
      const bool preview =
          command_adds_split_ && (!split || split->pane_ids.size() < 4);
      if (split || preview) {
        const auto pane_ids =
            split ? split->pane_ids : std::vector{selected->id};
        auto layout = split ? split->layout : SplitLayout::kSideBySide;
        if (preview) {
          // Swift's desktop command uses automatic layout without a viewport.
          constexpr std::array kPreviewLayouts = {SplitLayout::kSideBySide,
                                                  SplitLayout::kColumns,
                                                  SplitLayout::kGrid};
          layout = kPreviewLayouts[pane_ids.size() - 1];
        }
        const auto frames = aven::desktop::SplitFrames(
            bounds, aven::desktop::kSplitGutterDips, layout);
        for (size_t index = 0; index < frames.size() && index < pane_ids.size();
             ++index) {
          if (auto* tab = FindWorkspaceTab(pane_ids[index]);
              tab && tab->view && page_.Contains(tab->view)) {
            tab->view->SetBounds(
                page_.InsetPane(frames[index],
                                tab->workspace_id == selected->id &&
                                    !downloads_view_.panel->IsVisible(),
                                background_.accent));
          }
        }
        if (preview && frames.size() > pane_ids.size()) {
          const auto frame = frames.back();
          split_placeholder_->SetVisible(true);
          split_placeholder_->SetBounds(frame);
          StyleButton(split_placeholder_, background_.hover,
                      background_.foreground, background_.secondary);
        }
        return;
      }
    }
#endif
    if (const auto* tab = CurrentTab();
        tab && tab->view && page_.Contains(tab->view)) {
      tab->view->SetBounds(bounds);
    }
  }

  void UpdateTabRow(size_t index) {
    auto& tab = tabs_[index];
    const bool selected = index == store_.selected_tab_index();
    const auto hovering = [](const CefRefPtr<CefLabelButton>& button) {
      return button->GetState() == CEF_BUTTON_STATE_HOVERED ||
             button->GetState() == CEF_BUTTON_STATE_PRESSED;
    };
    const bool reveal =
        hovering(tab.row) || hovering(tab.close) || tab.close->HasFocus();
    const auto fill = selected ? background_.selection
                      : reveal ? background_.hover
                               : background_.sidebar;
    tab.container->SetBackgroundColor(fill);
    StyleButton(tab.row, fill, background_.foreground, background_.secondary);
    StyleButton(tab.close, fill, reveal ? background_.secondary : fill, fill);
  }

  void RefreshTabFocus(CefRefPtr<CefView> view) {
    const int id = view->GetID();
    if (id >= kTab && static_cast<size_t>((id - kTab) / 2) < tabs_.size())
      UpdateTabRow((id - kTab) / 2);
  }

  void Update() {
    if (!window_ || !command_.overlay)
      return;
#ifdef AVEN_CORE_BRIDGE
    if (process_->IsHiddenPrimary(*this))
      return;
#endif
    const auto browser = Current();
#ifdef AVEN_CORE_BRIDGE
    UpdatePageActions();
#endif
    if (find_bar_.browser_id &&
        (!browser || browser->GetIdentifier() != find_bar_.browser_id)) {
      DismissFind(false);
    }
    const auto* current = CurrentTab();
    const bool library = LibraryOpen();
    back_->SetEnabled(!library && browser && browser->CanGoBack());
    forward_->SetEnabled(!library && browser && browser->CanGoForward());
    reload_->SetEnabled(!library && browser != nullptr);
    const bool loading = browser && browser->IsLoading();
    reload_->SetText(loading ? "×" : "↻");
    reload_->SetAccessibleName(loading ? "Stop Loading" : "Reload");
    reload_->SetTooltipText(loading ? "Stop Loading" : "Reload");
    CefURLParts parts;
    const std::string url = current ? current->url : "";
    const std::string host = CefParseURL(url, parts) && parts.host.length
                                 ? CefString(&parts.host).ToString()
                                 : kSearchOrEnterURL;
    std::string address = host;
    std::string tooltip = url;
#ifdef AVEN_CORE_BRIDGE
    if (workspace_) {
      tooltip = aven::ValidateHttpURL(url);
      if (!tooltip.empty() &&
          workspace_->GetBrowserPreference(BrowserPreference::kShowFullURL)
              .value_or(false)) {
        address = tooltip;
      }
    }
#endif
    location_->SetText(address);
    location_->SetTooltipText(tooltip.empty() ? "Open Location (Ctrl+L)"
                                              : tooltip);
    location_->SetAccessibleName(
        url.starts_with("http://") ? "Not secure, " + address : address);
    bool has_page = false;
#ifdef AVEN_CORE_BRIDGE
    const auto visible = VisibleWorkspaceTabs();
#endif
    for (size_t index = 0; index < tabs_.size(); ++index) {
      auto& tab = tabs_[index];
      if (tab.view && page_.Contains(tab.view)) {
        bool shown = &tab == current;
#ifdef AVEN_CORE_BRIDGE
        if (workspace_)
          shown = std::ranges::find(visible, tab.workspace_id) != visible.end();
#endif
        tab.view->SetVisible(!library && shown);
        has_page |= shown;
      }
      if (!tab.row)
        continue;
      tab.row->SetID(kTab + 2 * index);
      tab.close->SetID(kTab + 2 * index + 1);
      const auto& title = tab.title.empty() ? tab.url : tab.title;
      const bool selected = index == store_.selected_tab_index();
      tab.row->SetText(title);
      tab.row->SetTooltipText(title);
      tab.row->SetAccessibleName(selected ? title + ", selected" : title);
      tab.row->SetImage(CEF_BUTTON_STATE_NORMAL, tab.favicon);
      tab.close->SetAccessibleName("Close " + title);
      tab.close->SetTooltipText("Close Tab");
      UpdateTabRow(index);
    }
#ifdef AVEN_CORE_BRIDGE
    const bool displayed_elsewhere =
        !has_page && current && current->view && !page_.Contains(current->view);
    empty_title_->SetText(displayed_elsewhere ? "Tab is in another window"
                                              : "A little room to explore.");
    empty_->SetVisible(!displayed_elsewhere);
#endif
    empty_page_->SetVisible(!library && !has_page);
    Layout();
  }

  void ResolveInput() {
#ifdef AVEN_CORE_BRIDGE
    if (command_session_) {
      const auto text = command_.input->GetText().ToString();
      command_session_->SetQuery(text);
      command_query_ = text;
      RenderCommandRows();
      return;
    }
#endif
    destination_ = aven::Resolve(command_.input->GetText().ToString());
    command_.result->SetEnabled(!destination_.url.empty());
    command_.result->SetText(destination_.url.empty()
                                 ? "Enter a web address or search."
                             : destination_.search ? "Search the Web"
                                                   : "Open URL");
  }

  void StyleCommandBar() {
    command_.Apply(background_);
    // CEF uses its native color provider for editing, caret and selection.
    command_.input->SetBackgroundColor(
        window_->GetThemeColor(CEF_ColorTextfieldBackground));
  }

  void FocusPage() {
#ifdef AVEN_CORE_BRIDGE
    if (recent_tabs_.session || ArchiveOpen())
      return;
    if (!quick_view_.id.empty()) {
      if (quick_view_.page && !quick_view_.rehoming &&
          quick_view_.close_token.empty()) {
        quick_view_.page->RequestFocus();
        if (const auto browser = quick_view_.page->GetBrowser())
          browser->GetHost()->SetFocus(true);
      }
      return;
    }
#endif
    const auto* tab = CurrentTab();
    if (tab && tab->view && page_.Contains(tab->view))
      tab->view->RequestFocus();
    else
      empty_->RequestFocus();
  }

  void Dismiss() {
    store_.DismissCommandBar();
#ifdef AVEN_CORE_BRIDGE
    command_session_.reset();
    command_rows_.clear();
    command_query_.clear();
    command_adds_split_ = false;
#endif
    command_.Present(false);
    sidebar_->SetEnabled(true);
    page_.view()->SetEnabled(true);
    Update();
    FocusPage();
  }

  void Run(int action) {
    if (!window_)
      return;
    if (unload_callback_) {
      if (action == kStayOnPage || action == kLeavePage)
        FinishUnload(action == kLeavePage);
      return;
    }
    if (closing_)
      return;
#ifdef AVEN_CORE_BRIDGE
    if (action == kPageActions) {
      TogglePageActions();
      return;
    }
    if (action == kPageActionsDismiss ||
        (PageActionsOpen() && action == kDismiss)) {
      DismissPageActions();
      return;
    }
    if (action >= kPageZoomOut && action <= kPageZoomIn) {
      ZoomPage(action);
      return;
    }
    DismissPageActions(false);
    if (action == kReopenLastClosed) {
      ReopenLastClosed();
      return;
    }
    CancelDirectArchiveRestore();
    if (ArchiveOpen()) {
      if (action == kArchiveBack || action == kDismiss) {
        DismissArchive();
        return;
      }
      if (action == kArchivePrevious || action == kArchiveNext) {
        if (action == kArchiveNext)
          ++archive_.page;
        else if (archive_.page)
          --archive_.page;
        RenderArchive();
        (action == kArchiveNext && archive_.next->IsEnabled()
             ? archive_.next
             : archive_.previous)
            ->RequestFocus();
        return;
      }
      if (action != kMinimize && action != kMaximize && action != kCloseWindow)
        return;
    }
    if (action == kNewWindow) {
      if (workspace_ && !process_->OpenChild(*this))
        ShowWorkspaceStatus("Could not open another window.");
      return;
    }
    if (action == kNewPrivateWindow) {
      if (workspace_)
        process_->OpenPrivate(*this);
      return;
    }
    if (action == kNewGlance) {
      if (workspace_)
        process_->OpenGlance(*this);
      return;
    }
    if (child_ && (action == kSettings || action == kAddSplit ||
                   action == kToggleSidebar || action == kSwapSidebarSide)) {
      return;
    }
    if (action == kClose && !store_.command_bar_presented() &&
        (child_ || process_->HasChildren())) {
      return;
    }
    if (action == kSettings) {
      CefPostTask(TID_UI, base::BindOnce(&AvenWindow::ShowSettings,
                                         CefRefPtr<AvenWindow>(this)));
      return;
    }
    if (recent_tabs_.session) {
      if (action == kClose) {
        CloseRecentTab();
        return;
      }
      if (action == kDismiss) {
        DismissRecentTabs();
        return;
      }
      if (action != kCloseWindow && action != kMinimize && action != kMaximize)
        return;
      DismissRecentTabs(false);
    }
    if (!quick_view_.id.empty() && action != kCloseWindow &&
        action != kMinimize && action != kMaximize) {
      if (action == kQuickViewClose || action == kClose)
        RequestQuickViewClose();
      if (action == kQuickViewPromote) {
        CefPostTask(TID_UI,
                    base::BindOnce(&AvenWindow::PromoteQuickView,
                                   CefRefPtr<AvenWindow>(this), quick_view_.id,
                                   quick_view_.page_instance));
      }
      return;
    }
    if (workspace_ && workspace_editor_.overlay->IsVisible()) {
      if (action == kWorkspaceSave)
        SaveWorkspaceEditor();
      else if (action == kWorkspaceCancel)
        DismissWorkspaceEditor();
      else if (workspace_editor_.style)
        RunSpaceEditorAction(action);
      return;
    }
#endif
    if (action == kMinimize) {
      window_->Minimize();
      return;
    }
    if (action == kDownloads || action == kDownloadsBack) {
      ToggleDownloads();
      return;
    }
    if (action == kMaximize) {
      if (window_->IsMaximized())
        window_->Restore();
      else
        window_->Maximize();
      return;
    }
    if (action == kCloseWindow) {
      window_->Close();
      return;
    }
    if (downloads_view_.panel->IsVisible())
      return;
    if (action == kDownloadRow || action == kDownloadsTitle)
      return;
    if (action == kToggleSidebar || action == kSwapSidebarSide) {
      if (store_.command_bar_presented())
        Dismiss();
#ifdef AVEN_CORE_BRIDGE
      if (workspace_) {
        if (action == kToggleSidebar)
          ApplyWorkspace(WorkspaceAction::kSetSidebarVisible, {},
                         store_.sidebar_visible() ? "false" : "true");
        else
          ApplyWorkspace(WorkspaceAction::kSetSidebarPosition, {},
                         store_.sidebar_position() == SidebarPosition::kLeft
                             ? "right"
                             : "left");
        RefreshWorkspace();
        Layout();
        if (!store_.sidebar_visible())
          FocusPage();
        return;
      }
#endif
      if (action == kToggleSidebar)
        store_.ToggleSidebar();
      else
        store_.SetSidebarPosition(store_.sidebar_position() ==
                                          SidebarPosition::kLeft
                                      ? SidebarPosition::kRight
                                      : SidebarPosition::kLeft);
      Layout();
      if (!store_.sidebar_visible())
        FocusPage();
      return;
    }
    if (action == kNew || action == kLocation || action == kAddSplit) {
      const auto* tab = CurrentTab();
      const bool edit_current = action == kLocation && tab && Current();
#ifdef AVEN_CORE_BRIDGE
      const bool adding_split = action == kAddSplit;
      std::optional<CommandBarSession> session;
      if (workspace_) {
        auto opened = adding_split ? workspace_->NewSplitCommandBar()
                      : child_     ? child_->NewCommandBar(edit_current)
                                   : workspace_->NewCommandBar(edit_current);
        if (opened)
          session.emplace(std::move(opened));
      }
      if (adding_split && (!tab || !session))
        return;
      const bool same_mode = command_adds_split_ == adding_split;
#else
      if (action == kAddSplit)
        return;
      constexpr bool same_mode = true;
#endif
      DismissFind(false);
      if (store_.command_bar_presented() && same_mode &&
          edit_current == store_.command_bar_edits_current_tab()) {
        Dismiss();
        return;
      }
      store_.ShowCommandBar(edit_current, tab != nullptr);
#ifdef AVEN_CORE_BRIDGE
      command_adds_split_ = adding_split;
      command_session_ = std::move(session);
      command_.input->SetAccessibleName(adding_split ? "Add a Tab to Split View"
                                                     : "Search or Enter URL");
#endif
      command_.input->SetText(edit_current ? tab->url : "");
      ResolveInput();
      command_.Present(true);
      sidebar_->SetEnabled(false);
      page_.view()->SetEnabled(false);
      StyleCommandBar();
      Layout();
      command_.input->RequestFocus();
      command_.input->SelectAll(false);
      return;
    }
    if (action == kFind || action == kFindNext || action == kFindPrevious) {
      ShowFind(action == kFind, action != kFindPrevious, action != kFind);
      return;
    }
    if (action == kFindClose) {
      DismissFind();
      return;
    }
    if (store_.command_bar_presented()) {
      if (action == kDismiss || action == kClose) {
        Dismiss();
      } else if (action == kSubmit) {
#ifdef AVEN_CORE_BRIDGE
        if (command_session_) {
          if (command_query_ != command_.input->GetText().ToString()) {
            ResolveInput();
            return;
          }
          SubmitWorkspaceCommand({}, false);
          return;
        }
#endif
        ResolveInput();
        const auto url = destination_.url;
        if (!url.empty()) {
          const bool edit_current = store_.command_bar_edits_current_tab();
          Dismiss();
          if (auto browser = Current(); edit_current && browser)
            browser->GetMainFrame()->LoadURL(url);
          else
            Add(url);
        }
      }
      return;
    }
    if (action >= kTab) {
      const size_t index = (action - kTab) / 2;
      if (index >= tabs_.size())
        return;
      if ((action - kTab) % 2) {
        if (const auto& view = tabs_[index].view) {
          if (auto browser = view->GetBrowser())
            browser->GetHost()->CloseBrowser(false);
        }
      } else {
        store_.SelectTab(index, tabs_.size());
        Update();
        FocusPage();
      }
      return;
    }
    if (auto browser = Current()) {
      switch (action) {
        case kBack:
          browser->GoBack();
          break;
        case kForward:
          browser->GoForward();
          break;
        case kReload:
          if (browser->IsLoading())
            browser->StopLoad();
          else
            browser->Reload();
          break;
        case kClose:
          browser->GetHost()->CloseBrowser(false);
          break;
        case kDevTools:
          browser->GetHost()->ShowDevTools({}, process_, {}, {});
          break;
      }
    }
  }

#ifdef AVEN_CORE_BRIDGE
  void SetPrimaryParked(bool parked) {
    if (parked) {
      DismissPageActions(false);
      DismissRecentTabs(false);
      DismissArchive(false);
      DismissFind(false);
      if (downloads_view_.panel->IsVisible())
        ToggleDownloads();
      if (workspace_editor_.overlay->IsVisible())
        DismissWorkspaceEditor();
    }
    page_.view()->SetVisible(!parked);
    page_.view()->SetEnabled(!parked);
    browser_toolbar_->SetVisible(!parked);
    browser_body_->SetVisible(!parked);
    sidebar_->SetEnabled(!parked);
    sidebar_->SetVisible(!parked && store_.sidebar_visible());
    for (const auto& tab : tabs_) {
      if (tab.view && page_.Contains(tab.view)) {
        if (const auto browser = tab.view->GetBrowser())
          browser->GetHost()->SetAccessibilityState(parked ? STATE_DISABLED
                                                           : STATE_ENABLED);
      }
    }
    if (!parked)
      Update();
  }
#endif

  friend class BrowserProcess;
  const CefRefPtr<BrowserProcess> process_;
  CefRefPtr<CefWindow> window_;
  CefRefPtr<CefPanel> browser_toolbar_, browser_body_, sidebar_, controls_,
      tab_list_, empty_page_, empty_controls_;
  CefRefPtr<CefScrollView> scroll_;
  CefRefPtr<CefLabelButton> back_, forward_, reload_, location_, add_, empty_,
      empty_title_, empty_globe_, minimize_, maximize_, window_close_,
      toggle_sidebar_, app_menu_;
  CefRefPtr<CefView> app_menu_focus_;
  bool app_menu_open_ = false;
  PageHost page_;
  FindBar find_bar_;
#ifdef AVEN_CORE_BRIDGE
  PageActions page_actions_;
#endif
  DownloadsView downloads_view_;
  std::map<DownloadItemKey, NativeDownload> downloads_;
  std::set<uint64_t> detached_downloads_;
  uint64_t next_download_transfer_id_ = 0;
#ifdef AVEN_CORE_BRIDGE
  aven::desktop::Downloads download_records_;
#endif
  CommandBar command_;
  UnloadPrompt unload_prompt_;
  CefRefPtr<CefJSDialogCallback> unload_callback_;
  int unload_browser_id_ = 0;
  std::vector<Tab>& tabs_;
  std::string first_url_;
  aven::Destination destination_;
  AvenStore store_;
#ifdef AVEN_CORE_BRIDGE
  std::optional<Workspace>& workspace_;
  CefRefPtr<SettingsWindow> settings_window_;
  RecentTabsView recent_tabs_;
  ArchiveView archive_;
  QuickView quick_view_;
  std::optional<QuickViewClick> quick_view_click_;
  ProfileContexts& profiles_;
  std::optional<RegularWindow> child_;
  bool command_on_open_ = false;
  struct ChildAdd {
    std::string space;
    std::string profile;
    std::string url;
  };
  std::optional<ChildAdd> pending_child_add_;
  std::optional<CommandBarSession> command_session_;
  std::map<int, WorkspaceButtonAction> app_menu_selections_;
  std::vector<CommandBarRow> command_rows_;
  std::string command_query_;
  bool command_adds_split_ = false;
  CefRefPtr<CefLabelButton> split_placeholder_;
  CefRefPtr<CefScrollView> command_scroll_;
  CefRefPtr<CefPanel> command_result_list_;
  std::vector<CefRefPtr<CefLabelButton>> command_result_buttons_;
  WorkspaceSidebar workspace_sidebar_;
  WorkspaceEditor workspace_editor_;
  CefRefPtr<CefLabelButton> workspace_status_;
  CefRefPtr<CefLabelButton> restore_status_;
  CefRefPtr<CefPanel> restore_status_panel_;
  CefRefPtr<CefOverlayController> restore_status_overlay_;
  std::map<int, WorkspaceButtonAction> workspace_actions_;
  std::map<int, WorkspaceButtonAction> workspace_menu_actions_;
  uint64_t pane_focus_generation_ = 0;
  uint64_t activation_generation_ = 0;
#endif
  BrowserBackground background_{};
  int sidebar_width_ = appearance::kSidebarWidth;
  bool sidebar_left_ = true;
  bool closing_ = false;
  bool window_close_approved_ = false;
  IMPLEMENT_REFCOUNTING(AvenWindow);
};

void BrowserProcess::OnBrowserCreated(CefRefPtr<CefBrowserView> view,
                                      CefRefPtr<CefBrowser> browser) {
  if (const auto host = hosts.ViewCreated(view, browser))
    host->OnBrowserCreated(view, browser);
}

bool BrowserProcess::CanDownload(CefRefPtr<CefBrowser> browser,
                                 const CefString& url,
                                 const CefString& method) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->CanDownload(browser, url, method) : false;
}

bool BrowserProcess::OnBeforeDownload(
    CefRefPtr<CefBrowser> browser,
    CefRefPtr<CefDownloadItem> item,
    const CefString& suggested_name,
    CefRefPtr<CefBeforeDownloadCallback> callback) {
  if (!browser || !item->IsValid())
    return true;
  const auto host = hosts.ForBrowser(browser);
  return !host ||
         host->OnBeforeDownload(browser, item, suggested_name, callback);
}

void BrowserProcess::OnDownloadUpdated(
    CefRefPtr<CefBrowser> browser,
    CefRefPtr<CefDownloadItem> item,
    CefRefPtr<CefDownloadItemCallback> callback) {
  if (!browser || !item->IsValid())
    return;
  const auto host = hosts.FindWindow([&](AvenWindow& window) {
    return window.OwnsDownload(browser, item->GetId());
  });
  if (host)
    host->OnDownloadUpdated(browser, item, callback);
}

void BrowserProcess::OnFindResult(CefRefPtr<CefBrowser> browser,
                                  int identifier,
                                  int count,
                                  const CefRect& selection,
                                  int ordinal,
                                  bool final_update) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnFindResult(browser, identifier, count, selection, ordinal,
                       final_update);
}

#ifdef AVEN_CORE_BRIDGE
bool BrowserProcess::OnPreMouseEvent(CefRefPtr<CefBrowser> browser,
                                     const CefMouseInputEvent& event) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->OnPreMouseEvent(browser, event) : false;
}

bool BrowserProcess::OnPreKeyboardEvent(CefRefPtr<CefBrowser> browser,
                                        const CefKeyboardInputEvent& event,
                                        const CefInputEventContext& context,
                                        bool* is_keyboard_shortcut) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->OnPreKeyboardEvent(browser, event, context,
                                         is_keyboard_shortcut)
              : false;
}

bool BrowserProcess::OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                                      CefRefPtr<CefFrame> frame,
                                      const CefString& url,
                                      cef_window_open_disposition_t disposition,
                                      bool user_gesture) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->OnOpenURLFromTab(browser, frame, url, disposition,
                                       user_gesture)
              : disposition != CEF_WOD_CURRENT_TAB;
}

bool BrowserProcess::OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                                    CefRefPtr<CefFrame> frame,
                                    CefRefPtr<CefRequest> request,
                                    bool user_gesture,
                                    bool is_redirect) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->OnBeforeBrowse(browser, frame, request, user_gesture,
                                     is_redirect)
              : frame && frame->IsMain();
}

void BrowserProcess::OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                               TerminationStatus,
                                               int,
                                               const CefString&) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnRenderProcessTerminated(browser);
}

bool BrowserProcess::OnBeforePopup(CefRefPtr<CefBrowser> browser,
                                   CefRefPtr<CefFrame> frame,
                                   int popup_id,
                                   const CefString& url,
                                   const CefString& frame_name,
                                   cef_window_open_disposition_t disposition,
                                   bool user_gesture,
                                   const CefPopupFeatures& features,
                                   CefWindowInfo& window_info,
                                   CefRefPtr<CefClient>& client,
                                   CefBrowserSettings& settings,
                                   CefRefPtr<CefDictionaryValue>& extra_info,
                                   bool* no_javascript_access) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->OnBeforePopup(browser, frame, popup_id, url, frame_name,
                                    disposition, user_gesture, features,
                                    window_info, client, settings, extra_info,
                                    no_javascript_access)
              : true;
}

#endif
bool BrowserProcess::OnBeforeUnloadDialog(
    CefRefPtr<CefBrowser> browser,
    const CefString& message,
    bool is_reload,
    CefRefPtr<CefJSDialogCallback> callback) {
  const auto host = hosts.ForBrowser(browser);
  return host
             ? host->OnBeforeUnloadDialog(browser, message, is_reload, callback)
             : false;
}

void BrowserProcess::OnResetDialogState(CefRefPtr<CefBrowser> browser) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnResetDialogState(browser);
}

void BrowserProcess::OnAddressChange(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefFrame> frame,
                                     const CefString& url) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnAddressChange(browser, frame, url);
}

void BrowserProcess::OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                                        const std::vector<CefString>& urls) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnFaviconURLChange(browser, urls);
}

void BrowserProcess::OnTitleChange(CefRefPtr<CefBrowser> browser,
                                   const CefString& title) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnTitleChange(browser, title);
}

void BrowserProcess::OnLoadStart(CefRefPtr<CefBrowser> browser,
                                 CefRefPtr<CefFrame> frame,
                                 TransitionType transition) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnLoadStart(browser, frame, transition);
}

void BrowserProcess::OnLoadEnd(CefRefPtr<CefBrowser> browser,
                               CefRefPtr<CefFrame> frame,
                               int http_status) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnLoadEnd(browser, frame, http_status);
}

void BrowserProcess::OnLoadError(CefRefPtr<CefBrowser> browser,
                                 CefRefPtr<CefFrame> frame,
                                 ErrorCode code,
                                 const CefString& text,
                                 const CefString& url) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnLoadError(browser, frame, code, text, url);
}

void BrowserProcess::OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                                          bool loading,
                                          bool can_go_back,
                                          bool can_go_forward) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnLoadingStateChange(browser, loading, can_go_back, can_go_forward);
}

void BrowserProcess::OnGotFocus(CefRefPtr<CefBrowser> browser) {
  if (const auto host = hosts.ForBrowser(browser))
    host->OnGotFocus(browser);
}

bool BrowserProcess::DoClose(CefRefPtr<CefBrowser> browser) {
  const auto host = hosts.ForBrowser(browser);
  return host ? host->DoClose(browser) : false;
}

void BrowserProcess::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  const auto host = hosts.ForBrowser(browser);
  hosts.Forget(browser->GetIdentifier());
  if (host)
    host->OnBeforeClose(browser);
}

#ifdef AVEN_CORE_BRIDGE
bool BrowserProcess::HasGlance(AvenWindow& source) const {
  return glances_.contains(&source);
}

void BrowserProcess::OpenGlance(AvenWindow& source) {
  if (const auto existing = glances_.find(&source); existing != glances_.end()) {
    existing->second->Show();
    return;
  }
  if (source.closing_ || source.unload_callback_ || !source.quick_view_.id.empty() ||
      source.recent_tabs_.session || source.store_.command_bar_presented() ||
      source.workspace_editor_.overlay->IsVisible()) {
    return;
  }
  const auto* space = source.workspace_sidebar_.selected_space();
  if (!space) {
    source.ShowWorkspaceStatus("This profile is unavailable.");
    return;
  }
  const auto profile_id = space->profile_id;
  const auto* profile = source.workspace_sidebar_.Find(WorkspaceRowKind::kProfile,
                                                       profile_id);
  if (!profile) {
    source.ShowWorkspaceStatus("This profile is unavailable.");
    return;
  }
  auto session = workspace->NewGlance(source.child_ ? &*source.child_ : nullptr,
                                      profile_id, NewPageInstanceID());
  if (!session) {
    source.ShowWorkspaceStatus("Could not start Glance.");
    return;
  }
  CefRefPtr<GlanceWindow> glance = new GlanceWindow(
      std::move(*session), profile->title,
      base::BindRepeating(
          [](CefRefPtr<BrowserProcess> owner, const std::string& id) {
            return owner->profiles.Find(id);
          },
          CefRefPtr<BrowserProcess>(this)),
      base::BindRepeating(&BrowserProcess::PrepareProfileContext,
                          CefRefPtr<BrowserProcess>(this)),
      base::BindOnce(
          [](CefRefPtr<BrowserProcess> owner, CefRefPtr<AvenWindow> parent,
             bool focus) {
            owner->glances_.erase(parent.get());
            owner->RestoreParkedPrimary();
            if (focus && parent->window_ && !owner->IsHiddenPrimary(*parent)) {
              parent->window_->BringToTop();
              parent->window_->Activate();
              parent->FocusPage();
            }
          },
          CefRefPtr<BrowserProcess>(this), CefRefPtr<AvenWindow>(&source)));
  glances_.emplace(&source, glance);
  if (!glance->Show()) {
    glance->FailedCreation();
    glances_.erase(&source);
    source.ShowWorkspaceStatus("Could not open Glance.");
  }
}

void BrowserProcess::PrepareProfileContext(const std::string& id,
                                           GlanceWindow::ReadyContext ready) {
  if (auto context = profiles.Find(id)) {
    std::move(ready).Run(std::move(context));
    return;
  }
  auto& requests = profile_context_requests_[id];
  requests.push_back(std::move(ready));
  if (requests.size() != 1)
    return;
  if (!profiles.Start(
          id,
          base::BindOnce(
              [](CefRefPtr<BrowserProcess> owner, const std::string& id,
                 CefRefPtr<CefRequestContext> initialized) {
                owner->profiles.Finish(id, std::move(initialized));
                owner->CompleteProfileContextRequests(id);
                if (owner->primary_ && owner->primary_->window_)
                  owner->primary_->AttachSelectedWorkspaceTab();
                for (auto* child : owner->children_) {
                  if (child->window_)
                    child->AttachSelectedWorkspaceTab();
                }
              }, CefRefPtr<BrowserProcess>(this), id))) {
    CompleteProfileContextRequests(id);
  }
}

void BrowserProcess::CompleteProfileContextRequests(const std::string& id) {
  auto requests = profile_context_requests_.extract(id);
  if (requests.empty())
    return;
  auto context = profiles.Find(id);
  for (auto& ready : requests.mapped())
    std::move(ready).Run(context);
}

const char* BrowserProcess::PrivateBrowsingUnavailableReason(
    const AvenWindow& source) const {
  if (private_window_)
    return nullptr;
  const auto switches = CefCommandLine::GetGlobalCommandLine();
  if (switches->HasSwitch("single-process") ||
      switches->HasSwitch("remote-debugging-port") ||
      switches->HasSwitch("remote-debugging-pipe") ||
      switches->HasSwitch("auto-open-devtools-for-tabs")) {
    return "Private browsing is unavailable with the current browser flags.";
  }
  const auto* space = source.workspace_sidebar_.selected_space();
  if (!space || space->profile_id != default_profile_)
    return "Private browsing is available from the default profile only.";
  return nullptr;
}

void BrowserProcess::OpenPrivate(AvenWindow& source) {
  if (private_window_) {
    private_window_->Activate();
    return;
  }
  if (const char* reason = PrivateBrowsingUnavailableReason(source)) {
    source.ShowWorkspaceStatus(reason);
    return;
  }
  if (source.closing_ || source.unload_callback_ || !source.quick_view_.id.empty())
    return;
  auto session =
      workspace->NewPrivateWindow(source.child_ ? &*source.child_ : nullptr);
  if (!session || session.parent_profile_id() != default_profile_) {
    source.ShowWorkspaceStatus("Could not start a private browsing session.");
    return;
  }
  private_window_ = new PrivateBrowserWindow(
      std::move(session),
      base::BindOnce(&BrowserProcess::VerifyPrivateContext,
                     CefRefPtr<BrowserProcess>(this)),
      base::BindOnce(
          [](CefRefPtr<BrowserProcess> process, CefRefPtr<AvenWindow> source,
             std::string error) {
            process->private_window_ = nullptr;
            process->RestoreParkedPrimary();
            if (!error.empty() && source->window_)
              source->ShowWorkspaceStatus(error);
          },
          CefRefPtr<BrowserProcess>(this), CefRefPtr<AvenWindow>(&source)));
  const auto starting = private_window_;
  starting->Start();
}

bool BrowserProcess::VerifyPrivateContext(
    CefRefPtr<CefRequestContext> context) const {
  const auto regular_default = profiles.Find(default_profile_);
  if (!regular_default)
    return false;
  const auto separated = [&](CefRefPtr<CefRequestContext> regular) {
    return !regular || (!context->IsSame(regular) &&
                        !context->IsSharingWith(regular) &&
                        !regular->IsSharingWith(context));
  };
  if (!separated(regular_default))
    return false;
  for (const auto& row : workspace->rows()) {
    if (row.kind == WorkspaceRowKind::kProfile &&
        !separated(profiles.Find(row.id))) {
      return false;
    }
  }
  return true;
}

bool BrowserProcess::OpenChild(AvenWindow& source, const std::string& tab_id) {
  if (children_.size() >= 32 || source.closing_ || source.unload_callback_ ||
      !source.quick_view_.id.empty()) {
    return false;
  }
  if (!tab_id.empty()) {
    const auto* row =
        source.workspace_sidebar_.Find(WorkspaceRowKind::kTab, tab_id);
    if (!row || row->flags & WorkspaceRow::kUnsupportedNavigation ||
        !source.AllowWorkspaceNavigation(row->url, row->profile_id, tab_id)) {
      return false;
    }
    if (auto* tab = source.FindWorkspaceTab(tab_id); tab && tab->view) {
      const auto browser = tab->view->GetBrowser();
      const auto context = profiles.Find(row->profile_id);
      const auto current_host = hosts.FindWindow(
          [&](AvenWindow& host) { return host.page_.Contains(tab->view); });
      if (tab->detaching || !browser || !context ||
          !context->IsSame(browser->GetHost()->GetRequestContext()) ||
          (current_host &&
           (current_host->closing_ || current_host->unload_callback_ ||
            !current_host->quick_view_.id.empty()))) {
        return false;
      }
    }
  }
  auto child =
      workspace->NewRegularWindow(source.child_ ? &*source.child_ : nullptr);
  if (!child ||
      (!tab_id.empty() && !child.Select(WorkspaceAction::kSelectTab, tab_id))) {
    return false;
  }
  return CefWindow::CreateTopLevelWindow(
             new AvenWindow(this, std::move(child), tab_id.empty())) != nullptr;
}

void BrowserProcess::WindowCreated(AvenWindow& host) {
  if (host.child_) {
    children_.push_back(&host);
    if (primary_)
      primary_->RenderWorkspace();
  } else {
    primary_ = &host;
  }
}

void BrowserProcess::WindowDestroyed(AvenWindow& host) {
  std::erase(children_, &host);
  if (primary_ == &host) {
    primary_ = nullptr;
    return;
  }
  if (!primary_hidden_ && children_.empty() && primary_ && primary_->window_)
    primary_->RenderWorkspace();
  RestoreParkedPrimary();
}

void BrowserProcess::RestoreParkedPrimary() {
  if (!primary_hidden_ || HasSiblingWindows() || !primary_ || !primary_->window_)
    return;
  primary_hidden_ = false;
  CefPostTask(TID_UI, base::BindOnce(
                          [](CefRefPtr<AvenWindow> root) {
                            if (root->window_ && !root->process_->primary_hidden_) {
                              root->RenderWorkspace();
                              root->SetPrimaryParked(false);
                              root->window_->Show();
                              root->window_->Activate();
                            }
                          },
                          CefRefPtr<AvenWindow>(primary_)));
}

bool BrowserProcess::HasChildren() const {
  return !children_.empty();
}

bool BrowserProcess::HasSiblingWindows() const {
  return HasChildren() || private_window_ || !glances_.empty();
}

void BrowserProcess::MovePage(Tab& tab, AvenWindow& target) {
  const auto view = tab.view;
  if (!view || tab.detaching || target.page_.Contains(view) || moving_page_)
    return;
  const auto previous = hosts.FindWindow(
      [&](AvenWindow& host) { return host.page_.Contains(view); });
  if (previous && (previous->closing_ || previous->unload_callback_ ||
                   !previous->quick_view_.id.empty())) {
    return;
  }
  const auto browser = view->GetBrowser();
  if (!browser)
    return;
  moving_page_ = true;
  view->SetVisible(false);
  if (previous)
    previous->page_.Remove(view);
  if (!view->IsAttached())
    target.page_.Add(view);
  const auto attached = view->GetBrowser();
  if (!target.page_.Contains(view) || !attached || !browser->IsSame(attached)) {
    if (target.page_.Contains(view))
      target.page_.Remove(view);
    if (previous && !view->IsAttached())
      previous->page_.Add(view);
  }
  if (const auto routed = view->GetBrowser()) {
    hosts.ForBrowser(routed);
    if ((previous && IsHiddenPrimary(*previous)) || IsHiddenPrimary(target)) {
      routed->GetHost()->SetAccessibilityState(
          IsHiddenPrimary(target) ? STATE_DISABLED : STATE_ENABLED);
    }
  }
  moving_page_ = false;
  if (previous)
    previous->Update();
}

void BrowserProcess::DisplaySelected(AvenWindow& host) {
  if (!HasChildren() || !host.page_.view() || moving_page_ || host.closing_ ||
      host.unload_callback_ || !host.quick_view_.id.empty() ||
      host.LibraryOpen())
    return;
  host.AttachSelectedWorkspaceTab(false, true);
}

void BrowserProcess::PublishWorkspace(AvenWindow& source) {
  if (primary_ && primary_->window_ && primary_ != &source) {
    primary_->RefreshWorkspace();
    primary_->Update();
  }
  for (auto* child : children_) {
    if (child != &source && child->window_) {
      child->RefreshWorkspace();
      child->Update();
    }
  }
  source.RefreshWorkspace();
}

bool BrowserProcess::IsHiddenPrimary(const AvenWindow& host) const {
  return primary_hidden_ && primary_ == &host;
}

void BrowserProcess::CloseRegularWindow(AvenWindow& host) {
  if (!host.child_) {
    if (host.store_.command_bar_presented())
      host.Dismiss();
    primary_hidden_ = true;
    host.SetPrimaryParked(true);
    host.window_->Hide();
    return;
  }
  if (HasGlance(host)) {
    host.ShowWorkspaceStatus("Close Glance before closing this window.");
    return;
  }
  if (!primary_ || !primary_->window_)
    return;
  for (auto& tab : tabs) {
    if (tab.view && host.page_.Contains(tab.view))
      MovePage(tab, *primary_);
  }
  if (std::ranges::any_of(tabs, [&](const Tab& tab) {
        return tab.view && host.page_.Contains(tab.view);
      })) {
    return;
  }
  primary_->Update();
  host.window_close_approved_ = true;
  host.window_->Close();
}
#endif

void BrowserProcess::FinishPrimary() {
  auto retiring_tabs = std::exchange(tabs, {});
  retiring_tabs.clear();
#ifdef AVEN_CORE_BRIDGE
  profile_context_requests_.clear();
  profiles.Clear();
#endif
  CefQuitMessageLoop();
}

class App : public CefApp, public CefBrowserProcessHandler {
 public:
  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override {
    return this;
  }
  void OnContextInitialized() override {
    const auto command_line = CefCommandLine::GetGlobalCommandLine();
    std::vector<CefString> arguments;
    command_line->GetArguments(arguments);
    auto first = arguments.empty()
                     ? aven::Destination{}
                     : aven::Resolve(arguments.front().ToString());
#ifdef AVEN_CORE_BRIDGE
    std::string error;
    auto workspace = Workspace::Open(DataRoot() / "Workspace.json", error);
    if (!workspace) {
      std::cerr << "Could not open Aven Workspace: " << error << '\n';
      CefQuitMessageLoop();
      return;
    }
    const auto rows = workspace->rows();
    std::string default_profile;
    std::set<std::string> profile_ids;
    for (const auto& row : rows) {
      if (row.kind != WorkspaceRowKind::kProfile)
        continue;
      if (IsProfileID(row.id))
        profile_ids.insert(row.id);
      if (row.flags & WorkspaceRow::kDefaultProfile)
        default_profile = row.id;
    }
    if (!profile_ids.contains(default_profile) ||
        std::ranges::any_of(rows, [&](const WorkspaceRow& row) {
          return (row.kind == WorkspaceRowKind::kSpace ||
                  row.kind == WorkspaceRowKind::kTab) &&
                 !profile_ids.contains(row.profile_id);
        })) {
      std::cerr << "Aven could not verify the Workspace's browser profiles.\n";
      CefQuitMessageLoop();
      return;
    }
    process_ =
        new BrowserProcess(std::move(*workspace), std::move(default_profile));
#else
    process_ = new BrowserProcess();
#endif
    CefWindow::CreateTopLevelWindow(
        new AvenWindow(std::move(first.url), process_));
  }

 private:
  CefRefPtr<BrowserProcess> process_;
  IMPLEMENT_REFCOUNTING(App);
};

NOINLINE int RunBrowser(const CefMainArgs& args, CefRefPtr<App> app) {
  CefSettings settings;
  const auto profile = DataRoot();
  CefString(&settings.root_cache_path) = profile.string();
#ifdef AVEN_CORE_BRIDGE
  CefString(&settings.cache_path) = (profile / "Chromium").string();
#endif
  if (!CefInitialize(args, settings, app, nullptr))
    return 1;
  CefRunMessageLoop();
  CefShutdown();
  return 0;
}

}  // namespace

// CEF's child process can rotate the stack canary before returning here.
NO_STACK_PROTECTOR
int main(int argc, char** argv) {
  CefMainArgs args(argc, argv);
  CefRefPtr<App> app = new App;
  if (int result = CefExecuteProcess(args, app, nullptr); result >= 0)
    return result;
  return RunBrowser(args, std::move(app));
}
