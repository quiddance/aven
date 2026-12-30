// Non-shipping WinUI probe. Host setup follows Eidos
// check-windows-embedded.cpp.
#include "host.h"
#include "windows-fixture-watchdog.h"

#include <cstdio>
#include <filesystem>
#include <string>
#include <string_view>
#include <utility>

#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Provider.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.XamlTypeInfo.h>
#include <winrt/Microsoft.Windows.ApplicationModel.Resources.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Xaml.Interop.h>

namespace {
namespace xaml = winrt::Microsoft::UI::Xaml;
namespace controls = xaml::Controls;

[[noreturn]] void Finish(int status, const char* message) {
  std::fprintf(stderr, "%s: %s\n", status ? "FAIL" : "PASS", message);
  std::fflush(stderr);
  ExitProcess(status);
}

const char* phase = "initialization";
bool completed = false;

[[noreturn]] void Error(winrt::hresult hr) {
  std::fprintf(stderr, "WinUI %s: 0x%08x\n", phase,
               static_cast<unsigned>(hr.value));
  Finish(1, "native exception");
}

void Require(bool ok, const char* message) {
  if (!ok)
    Finish(1, message);
}

void Check(int ok) {
  if (!ok)
    Finish(1, eidos_windows_host_error());
}

void Find(const xaml::DependencyObject& node,
          const wchar_t* id,
          xaml::DependencyObject& result) {
  if (xaml::Automation::AutomationProperties::GetAutomationId(node) == id) {
    Require(!result, "duplicate Find ID within one root");
    result = node;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Find(Tree::GetChild(node, i), id, result);
}

struct Surface {
  EidosWindowsHost* host{};
  xaml::FrameworkElement root{nullptr};
  std::string expected;
  std::string current;
  unsigned accepted{}, stale{};
  unsigned received{};

  void Mount(const controls::StackPanel& panel) {
    host = eidos_windows_host_create(nullptr, nullptr, nullptr);
    Check(host != nullptr);
    root = eidos_windows_root(host);
    Require(root != nullptr, "missing root");
    Check(eidos_windows_host_callbacks(
        host, this, nullptr, [](void* context, EidosBytes bytes) {
          auto& surface = *static_cast<Surface*>(context);
          Require(
              surface.host && !surface.expected.empty() && bytes.data &&
                  std::string_view(reinterpret_cast<const char*>(bytes.data),
                                   bytes.len) == surface.expected,
              "unexpected or misrouted Find intent");
          if (!surface.current.empty()) {
            if (surface.expected == surface.current)
              ++surface.accepted;
            else
              ++surface.stale;
          }
          surface.expected.clear();
          ++surface.received;
        }));
    Check(eidos_windows_host_lifecycle(host, EIDOS_LAUNCH));
    Check(eidos_windows_host_resize(host, 600, 64));
    panel.Children().Append(root);
  }

  void Snapshot(std::string_view state) {
    Check(eidos_windows_host_snapshot(
        host, {reinterpret_cast<const uint8_t*>(state.data()), state.size()}));
  }

  template <class T>
  T Control(const wchar_t* id) const {
    xaml::DependencyObject result{nullptr};
    Find(root, id, result);
    Require(result != nullptr, "missing Find automation ID");
    return result.as<T>();
  }

  void Verify(const wchar_t* query,
              const wchar_t* count,
              bool previous,
              bool next,
              bool close) const {
    Require(Control<controls::TextBox>(L"find.query").Text() == query &&
                Control<controls::TextBlock>(L"find.count").Text() == count,
            "unexpected Find text");
    Require(
        Control<controls::Button>(L"find.previous").IsEnabled() == previous &&
            Control<controls::Button>(L"find.next").IsEnabled() == next &&
            Control<controls::Button>(L"find.close").IsEnabled() == close,
        "unexpected Find availability");
  }

  void Invoke(const wchar_t* id, std::string_view intent) {
    auto button = Control<controls::Button>(id);
    Require(button.IsEnabled() && expected.empty(), "invalid button state");
    expected = intent;
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1, "expected one native click");
    Require(!expected.empty(), "intent delivered synchronously");
  }

  // Use literal JSON number tokens. A double would merge the adjacent tags.
  void Replace(const char* tags, const char* query) {
    auto editor = Control<controls::TextBox>(L"find.query");
    auto next = Control<controls::Button>(L"find.next");
    Snapshot(
        std::string("{") + tags + R"(,"replace_query":")" + query +
        R"(","count":"1 of 2","previous":false,"next":true,"close":true})");
    Require(root == eidos_windows_root(host) &&
                editor == Control<controls::TextBox>(L"find.query") &&
                next == Control<controls::Button>(L"find.next"),
            "scoped snapshot replaced controls");
    Verify(winrt::to_hstring(query).c_str(), L"1 of 2", false, true, true);
    current = std::string(R"({"action":"find.next",)") + tags + "}";
  }

  void Dispose() {
    eidos_windows_host_dispose(std::exchange(host, nullptr));
    root = nullptr;
  }
};

struct Probe : xaml::ApplicationT<Probe, xaml::Markup::IXamlMetadataProvider> {
  xaml::XamlTypeInfo::XamlControlsXamlMetaDataProvider metadata;
  xaml::Window window{nullptr};
  controls::StackPanel panel{nullptr};
  Surface one, two;

  Probe() {
    phase = "resource registration";
    UnhandledException(
        [](auto const&, const xaml::UnhandledExceptionEventArgs& args) {
          Error(args.Exception());
        });
    ResourceManagerRequested(
        [](auto const&, const xaml::ResourceManagerRequestedEventArgs& args) {
          wchar_t path[MAX_PATH];
          DWORD size = GetModuleFileNameW(nullptr, path, MAX_PATH);
          Require(size && size < MAX_PATH, "invalid executable path");
          auto pri = std::filesystem::path(path).parent_path() /
                     L"Microsoft.UI.Xaml.Controls.pri";
          args.CustomResourceManager(
              winrt::Microsoft::Windows::ApplicationModel::Resources::
                  ResourceManager(pri.c_str()));
        });
  }

  auto GetXamlType(const winrt::Windows::UI::Xaml::Interop::TypeName& type) {
    return metadata.GetXamlType(type);
  }
  auto GetXamlType(const winrt::hstring& name) {
    return metadata.GetXamlType(name);
  }
  auto GetXmlnsDefinitions() { return metadata.GetXmlnsDefinitions(); }

  void Later(void (Probe::*step)()) {
    Require(panel.DispatcherQueue().TryEnqueue(
                winrt::Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [this, step] {
                  try {
                    Require(!window.Visible(), "probe window became visible");
                    (this->*step)();
                  } catch (...) {
                    Error(winrt::to_hresult());
                  }
                }),
            "dispatch failed");
  }

  void OnLaunched(const xaml::LaunchActivatedEventArgs&) {
    try {
      DispatcherShutdownMode(xaml::DispatcherShutdownMode::OnExplicitShutdown);
      phase = "controls resources";
      Resources().MergedDictionaries().Append(
          controls::XamlControlsResources{});
      // Attach real XAML controls without showing or activating a window.
      phase = "window creation";
      window = xaml::Window();
      Require(!window.Visible(), "window unexpectedly visible");
      window.Activated(
          [](auto const&, const xaml::WindowActivatedEventArgs& args) {
            Require(args.WindowActivationState() ==
                        xaml::WindowActivationState::Deactivated,
                    "unexpected window activation");
          });
      phase = "content attachment";
      panel = controls::StackPanel();
      window.Content(panel);
      phase = "first root";
      one.Mount(panel);
      phase = "second root";
      two.Mount(panel);
      phase = "initial dispatch";
      Later(&Probe::Exercise);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }

  void Exercise() {
    phase = "snapshot checks";
    Require(one.root != two.root && one.root.XamlRoot() && two.root.XamlRoot(),
            "expected two attached roots");
    one.Verify(L"", L"", false, false, false);
    two.Verify(L"", L"", false, false, false);
    auto editor = one.Control<controls::TextBox>(L"find.query");
    Require(editor != two.Control<controls::TextBox>(L"find.query"),
            "shared editor");
    one.Snapshot(
        R"({"replace_query":"alpha","count":"1 of 2","previous":false,"next":true,"close":true})");
    one.Snapshot(
        R"({"count":"2 of 3","previous":true,"next":true,"close":true})");
    Require(editor == one.Control<controls::TextBox>(L"find.query"),
            "snapshot replaced editor");
    Check(eidos_windows_host_resize(one.host, 480, 72));
    Require(editor == one.Control<controls::TextBox>(L"find.query"),
            "resize replaced editor");
    constexpr uint8_t invalid[] = {'{'};
    Require(
        eidos_windows_host_snapshot(one.host, {invalid, sizeof invalid}) == 0,
        "malformed snapshot accepted");
    Require(one.root == eidos_windows_root(one.host) &&
                editor == one.Control<controls::TextBox>(L"find.query"),
            "bad snapshot replaced root or editor");
    one.Verify(L"alpha", L"2 of 3", true, true, true);
    two.Verify(L"", L"", false, false, false);
    phase = "Next";
    one.Invoke(L"find.next", R"({"action":"find.next"})");
    Later(&Probe::CloseFirst);
  }

  void CloseFirst() {
    Require(one.received == 1 && !two.received, "missing Next intent");
    phase = "Close";
    one.Invoke(L"find.close", R"({"action":"find.close"})");
    Later(&Probe::UseSibling);
  }

  void UseSibling() {
    Require(one.received == 2 && !two.received, "missing Close intent");
    phase = "sibling after disposal";
    panel.Children().RemoveAt(0);
    one.Dispose();
    two.Snapshot(
        R"({"replace_query":"beta","count":"2 of 2","previous":true,"next":false,"close":true})");
    two.Verify(L"beta", L"2 of 2", true, false, true);
    two.Invoke(L"find.previous", R"({"action":"find.previous"})");
    Later(&Probe::StartScoped);
  }

  void StartScoped() {
    Require(one.received == 2 && two.received == 1, "missing Previous intent");
    phase = "delayed generation";
    two.Replace(R"("generation":1)", "first");
    Switch(R"("generation":2)", "second");
  }

  void Switch(const char* tags, const char* query) {
    two.Invoke(L"find.next", two.current);
    two.Replace(tags, query);
    Require(!two.expected.empty() && two.expected != two.current,
            "callback ran during replacement or tags unchanged");
    Later(&Probe::CheckStale);
  }

  void CheckStale() {
    Require(two.expected.empty() && two.stale == two.accepted + 1,
            "missing delayed action or accepted stale action");
    two.Invoke(L"find.next", two.current);
    Later(&Probe::CheckCurrent);
  }

  void CheckCurrent() {
    Require(two.expected.empty() && two.accepted == two.stale,
            "missing or rejected current action");
    if (two.accepted == 1) {
      phase = "delayed query revision";
      two.Replace(
          R"("generation":18446744073709551614,"query_revision":18446744073709551614)",
          "before");
      Switch(
          R"("generation":18446744073709551614,"query_revision":18446744073709551615)",
          "after");
    } else if (two.accepted == 2) {
      phase = "delayed document change";
      Switch(
          R"("generation":18446744073709551615,"query_revision":18446744073709551615)",
          "rebound");
    } else {
      Later(&Probe::Complete);
    }
  }

  void Complete() {
    Require(one.received == 2 && two.received == 7 && two.accepted == 3 &&
                two.stale == 3,
            "unexpected scoped intent totals");
    panel.Children().Clear();
    two.Dispose();
    phase = "dispatcher shutdown";
    window.Content(nullptr);
    panel = nullptr;
    window.Close();
    window = nullptr;
    completed = true;
    xaml::Application::Current().Exit();
  }
};
}  // namespace

int wmain() {
  OwnedFixtureWatchdog watchdog;
  try {
    winrt::init_apartment(winrt::apartment_type::single_threaded);
    phase = "application start";
    std::fputs("WinUI STA ready\n", stderr);
    xaml::Application::Start([](auto const&) {
      phase = "probe construction";
      try {
        winrt::make<Probe>();
      } catch (...) {
        Error(winrt::to_hresult());
      }
    });
  } catch (...) {
    Error(winrt::to_hresult());
  }
  Require(completed, "application exited early");
  std::fputs(
      "PASS: two hidden WinUI Find roots, snapshots, routing and disposal\n",
      stderr);
  std::fputs(
      "PASS: delayed Find generations and query revisions retained exact "
      "UInt64 tags\n",
      stderr);
  return 0;
}
