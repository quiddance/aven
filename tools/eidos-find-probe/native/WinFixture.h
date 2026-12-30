#pragma once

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

struct FindRoot {
  EidosWindowsHost* host{};
  xaml::FrameworkElement root{nullptr};

  void Attach(const controls::StackPanel& panel,
              EidosUi* app,
              void* context,
              EidosIntent intent) {
    host = eidos_windows_host_create(nullptr, app, nullptr);
    Check(host != nullptr);
    root = eidos_windows_root(host);
    Require(root != nullptr, "missing root");
    Check(eidos_windows_host_callbacks(host, context, nullptr, intent));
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

  void Click(const wchar_t* id) {
    auto button = Control<controls::Button>(id);
    Require(button.IsEnabled(), "disabled button");
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1, "expected one native click");
  }
  void Dispose() {
    eidos_windows_host_dispose(std::exchange(host, nullptr));
    root = nullptr;
  }
};

template <class Probe>
struct HiddenHost
    : xaml::ApplicationT<Probe, xaml::Markup::IXamlMetadataProvider> {
  xaml::XamlTypeInfo::XamlControlsXamlMetaDataProvider metadata;
  xaml::Window window{nullptr};
  controls::StackPanel panel{nullptr};
  HiddenHost() {
    phase = "resource registration";
    this->UnhandledException(
        [](auto const&, const xaml::UnhandledExceptionEventArgs& args) {
          Error(args.Exception());
        });
    this->ResourceManagerRequested(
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
                    (static_cast<Probe*>(this)->*step)();
                  } catch (...) {
                    Error(winrt::to_hresult());
                  }
                }),
            "dispatch failed");
  }

  void OnLaunched(const xaml::LaunchActivatedEventArgs&) {
    try {
      this->DispatcherShutdownMode(
          xaml::DispatcherShutdownMode::OnExplicitShutdown);
      phase = "controls resources";
      this->Resources().MergedDictionaries().Append(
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
      static_cast<Probe*>(this)->Mount();
      phase = "initial dispatch";
      Later(&Probe::Exercise);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }

  void Shutdown() {
    phase = "dispatcher shutdown";
    window.Content(nullptr);
    panel = nullptr;
    window.Close();
    window = nullptr;
    completed = true;
    xaml::Application::Current().Exit();
  }
};

template <class Probe>
void RunHidden() {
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
}
}  // namespace
