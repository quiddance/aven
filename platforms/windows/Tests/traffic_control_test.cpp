#include "../chromium/pinned_browser_bridge.h"

#include <microsoft.ui.xaml.window.h>
#undef GetCurrentTime
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>

#include "../WinUI/TrafficControl.h"
#include "../WinUI/GlanceWindow.h"

namespace aven::winui {

// Mounted XAML assertions; callbacks are owned fixtures. These do not establish
// real Chromium routing, physical keyboard input, IME, or compositor
// appearance.
struct TrafficControlTest {
  static void Check(bool value, const char* message) {
    if (!value)
      throw std::runtime_error(message);
  }

  template <typename Ready>
  static void PumpUntil(Ready ready) {
    if (ready())
      return;
    const auto queue =
        Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
    const auto timer = queue.CreateTimer();
    timer.Interval(std::chrono::milliseconds(10));
    const auto start = GetTickCount64();
    bool complete = false;
    const auto tick = timer.Tick([&](auto&&, auto&&) {
      complete = ready();
      if (complete || GetTickCount64() - start > 5000)
        queue.EnqueueEventLoopExit();
    });
    timer.Start();
    queue.RunEventLoop(
        Microsoft::UI::Dispatching::DispatcherRunOptions::QuitOnlyLocalLoop,
        nullptr);
    timer.Stop();
    timer.Tick(tick);
    Check(complete, "Traffic Control XAML readiness timed out");
  }

  struct Rule {
    std::string id, pattern;
    int32_t match = AVEN_TRAFFIC_CONTAINS;
  };
  struct State {
    std::vector<Rule> rules{{"first", "one"}, {"second", "two"}};
    bool allowed = true, refuse_save = false, close_in_visit = false,
         locked = false, work_available = true;
    int opens = 0, closes = 0, writes = 0;
    TrafficControl* editor = nullptr;
  };

  static TrafficControlCallbacks Callbacks() {
    return {
        +[](void* context, HWND) -> void* {
          ++static_cast<State*>(context)->opens;
          return context;
        },
        +[](void* context, HWND, bool) {
          return static_cast<State*>(context)->allowed;
        },
        +[](void* draft) { ++static_cast<State*>(draft)->closes; },
        +[](void* draft, void* sink, AvenCoreTrafficStateVisitor state,
            AvenCoreTrafficSpaceVisitor space,
            AvenCoreTrafficRuleVisitor rule) -> int32_t {
          auto& value = *static_cast<State*>(draft);
          state(sink, "current", "", "",
                value.locked
                    ? "Unlock protected Spaces to edit Traffic Control."
                    : "",
                value.locked ? 0 : 1);
          if (!value.locked) {
            space(sink, "space", "Personal", "profile", 1);
            space(sink, "work", "Work", "work-profile", value.work_available);
            for (const auto& row : value.rules)
              rule(sink, row.id.c_str(), row.match, row.pattern.c_str(),
                   "space", 1);
          }
          if (value.close_in_visit) {
            value.close_in_visit = false;
            value.editor->Close();
          }
          return 1;
        },
        +[](void* draft, int32_t action, const char* id,
            const char* text) -> int32_t {
          auto& value = *static_cast<State*>(draft);
          const auto found =
              std::ranges::find(value.rules, std::string(id), &Rule::id);
          switch (action) {
            case AVEN_TRAFFIC_SPACE:
              if (!value.work_available)
                return 0;
              break;
            case AVEN_TRAFFIC_PATTERN:
              if (found == value.rules.end())
                return 0;
              found->pattern = text;
              break;
            case AVEN_TRAFFIC_MATCH:
              if (found == value.rules.end())
                return 0;
              found->match = std::stoi(text);
              break;
            case AVEN_TRAFFIC_UP:
              if (found != value.rules.begin() && found != value.rules.end())
                std::iter_swap(found, found - 1);
              break;
            case AVEN_TRAFFIC_ADD:
              value.rules.push_back({"third", ""});
              break;
            case AVEN_TRAFFIC_REMOVE:
              if (found != value.rules.end())
                value.rules.erase(found);
              break;
            default:
              break;
          }
          return 1;
        },
        +[](void* draft, char**) -> int32_t {
          auto& value = *static_cast<State*>(draft);
          if (value.refuse_save)
            return 1;
          ++value.writes;
          return 0;
        },
        +[](char*) {},
    };
  }

  static void OwnerlessGlanceIdentity(HWND window) {
    struct Lease {
      int retains = 0, releases = 0, retired = 0, actions = 0;
    } lease;
    const PinnedGlanceCallbacks callbacks{
        kPinnedGlanceUiVersion,
        sizeof(PinnedGlanceCallbacks),
        &lease,
        +[](void* context) {
          ++static_cast<Lease*>(context)->retains;
          return true;
        },
        +[](void* context) { ++static_cast<Lease*>(context)->releases; },
        +[](void* context, PinnedGlanceKey, PinnedGlanceAction, const char*) {
          ++static_cast<Lease*>(context)->actions;
          return true;
        },
        +[](void*, PinnedGlanceKey, const wchar_t*) { return true; },
        +[](void*, PinnedGlanceKey, RECT, bool) {},
        +[](void*, PinnedGlanceKey, uint64_t, bool) {},
        +[](void* context, PinnedGlanceKey) {
          ++static_cast<Lease*>(context)->retired;
        },
    };
    PinnedGlanceState legacy(callbacks);
    Check(legacy.Acquire() && !legacy.Publish({nullptr, window, 101}),
          "Legacy Glance accepted an ownerless key without the new mode");
    legacy.Retire();
    PinnedGlanceState external(callbacks);
    const PinnedGlanceKey key{nullptr, window, 102};
    Check(external.Acquire() && external.Publish(key, true) &&
              external.ownerless() && external.Matches(&lease, key) &&
              !external.Matches(&lease, {nullptr, window, 103}),
          "Ownerless Glance did not retain its exact explicit identity mode");
    Check(external.Send(PinnedGlanceAction::kOpenInSpace, "space") &&
              external.Send(PinnedGlanceAction::kRequestClose),
          "Ownerless mode lost promotion or close dispatch");
    external.Retire();
    external.Retire();
    Check(lease.retains == 2 && lease.releases == 2 && lease.retired == 1 &&
              lease.actions == 2,
          "Ownerless Glance key or lease did not retire exactly once");
  }

  static int Run(void*) {
    try {
      Window window;
      Grid root;
      root.MinWidth(800);
      root.MinHeight(600);
      window.Content(root);
      window.Activate();
      PumpUntil([&] { return root.IsLoaded() && root.XamlRoot(); });
      HWND hwnd = nullptr;
      check_hresult(window.as<::IWindowNative>()->get_WindowHandle(&hwnd));
      OwnerlessGlanceIdentity(hwnd);
      auto lifetime = std::make_shared<int>(0);
      State state;
      TrafficControl editor;
      state.editor = &editor;
      const auto open = [&] {
        Check(editor.Open(root.XamlRoot(), hwnd, &state, Callbacks(), lifetime,
                          {}),
              "Traffic dialog did not open");
        PumpUntil([&] { return editor.dialog_ && editor.dialog_.IsLoaded(); });
      };
      open();
      const auto second = editor.rows_.at("second");
      const auto field = second.Children().GetAt(2).as<TextBox>();
      const auto order = second.Children().GetAt(5).as<StackPanel>();
      const auto destination = second.Children().GetAt(4).as<ComboBox>();
      Check(order.Orientation() == Orientation::Horizontal &&
                order.Visibility() == Visibility::Visible &&
                field.VerticalAlignment() == VerticalAlignment::Center,
            "Rule actions must not stretch the pattern field");
      Check(destination.Items().Size() == 2, "Missing initial Space choices");
      state.work_available = false;
      destination.SelectedIndex(1);
      Check(destination.Items().Size() == 1 &&
                TrafficControl::Choice(destination) == "space" &&
                editor.fallback_.Items().Size() == 3 &&
                editor.error_.Visibility() == Visibility::Visible,
            "Refused Space stayed selected or exposed a locked destination");
      field.Text(L"edited draft");
      TrafficControl::ArrangeRule(second, true);
      Check(Grid::GetRow(destination) == 1 && Grid::GetRow(order) == 1 &&
                Grid::GetColumnSpan(field) > 1,
            "Narrow rule did not move its destination below the pattern");
      TrafficControl::ArrangeRule(second, false);
      Check(Grid::GetRow(destination) == 0 && Grid::GetRow(order) == 0 &&
                Grid::GetColumnSpan(field) == 1 &&
                field.Text() == L"edited draft",
            "Restoring the wide layout changed the rule or lost its pattern");
      Check(state.rules[1].pattern == "edited draft" &&
                editor.rows_.at("second") == second,
            "Typing recreated the rule or lost the draft");
      second.Children().GetAt(1).as<ComboBox>().SelectedIndex(
          AVEN_TRAFFIC_HOST);
      Check(field.PlaceholderText() == L"example.com",
            "Match did not update the live pattern placeholder");
      field.Focus(FocusState::Programmatic);
      editor.Edit(AVEN_TRAFFIC_UP, "second", {}, true);
      Check(editor.rows_.at("second") == second &&
                editor.list_.Children().GetAt(0) == second,
            "Reordering recreated or misplaced the same rule");
      Check(Input::FocusManager::GetFocusedElement(root.XamlRoot()) == field,
            "Reordering lost field focus");
      state.allowed = false;
      Check(!editor.Edit(AVEN_TRAFFIC_PATTERN, "second", "denied") &&
                state.rules[0].pattern == "edited draft",
            "Native admission refusal reached Core edit");
      Check(editor.suspended_ && editor.dialog_.Content() != editor.content_ &&
                !editor.dialog_.IsPrimaryButtonEnabled(),
            "Admission refusal retained an exposed routing edit subtree");
      field.Text(L"detached rejected edit");
      Check(state.rules[0].pattern == "edited draft",
            "Detached controls mutated the retained draft");
      state.allowed = true;
      editor.Refresh();
      Check(!editor.suspended_ && editor.dialog_.Content() == editor.content_ &&
                editor.rows_.at("second") == second &&
                field.Text() == L"edited draft",
            "Revalidation lost control identity or retained a rejected edit");
      state.allowed = false;
      editor.Refresh();
      Check(editor.suspended_ && editor.dialog_.Content() != editor.content_,
            "A refused passive read retained stale routing controls");
      state.allowed = true;
      editor.Refresh();
      state.refuse_save = true;
      Check(!editor.Save() && editor.dialog_ &&
                editor.error_.Visibility() == Visibility::Visible &&
                state.writes == 0,
            "Save refusal closed or discarded the draft");
      editor.Edit(AVEN_TRAFFIC_REMOVE, "first", {}, true);
      Check(editor.rows_.size() == 1 &&
                order.Visibility() == Visibility::Collapsed,
            "A single rule retained unusable move buttons");
      editor.Edit(AVEN_TRAFFIC_ADD, {}, {}, true);
      Check(order.Visibility() == Visibility::Visible,
            "Adding a second rule did not restore move buttons");
      editor.Close();
      PumpUntil([&] { return !second.IsLoaded(); });
      Check(state.closes == 1 && state.writes == 0,
            "Cancel persisted or failed to release the draft");
      state.refuse_save = false;
      open();
      const auto retired = editor.dialog_;
      state.close_in_visit = true;
      editor.Refresh();
      Check(!editor.dialog_ && !editor.calling_ && !editor.updating_ &&
                state.closes == 2,
            "A callback close left the reusable component busy");
      PumpUntil([&] { return !retired.IsLoaded(); });
      open();
      Check(editor.Save() && state.writes == 1,
            "Reopened component could not save");
      state.locked = true;
      editor.Refresh();
      Check(editor.rows_.empty() && !editor.add_ &&
                !editor.dialog_.IsPrimaryButtonEnabled(),
            "A protection change left live routing controls visible");
      const auto saved_dialog = editor.dialog_;
      editor.Close();
      PumpUntil([&] { return !saved_dialog.IsLoaded(); });
      open();
      Check(editor.rows_.empty() && !editor.add_ &&
                !editor.dialog_.IsPrimaryButtonEnabled(),
            "Unavailable routing exposed editable rule controls");
      editor.Close();
      window.Content(nullptr);
      PumpUntil([&] { return !root.IsLoaded(); });
      window.Close();
      root = nullptr;
      window = nullptr;
      std::puts("traffic_control_component=passed");
      return 0;
    } catch (const std::exception& error) {
      std::printf("traffic_control_component=failed error=%s\n", error.what());
      return 1;
    } catch (const hresult_error& error) {
      std::printf("traffic_control_component=failed HRESULT=%08lx\n",
                  static_cast<unsigned long>(error.code().value));
      return 1;
    }
  }
};
}  // namespace aven::winui

int wmain(int argc, wchar_t** argv) {
  if (argc != 2 || !std::filesystem::path(argv[1]).is_absolute())
    return 2;
  const auto module = LoadLibraryExW(
      argv[1], nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  const auto get =
      module ? reinterpret_cast<aven::GetPinnedBrowserUiApi>(
                   GetProcAddress(module, aven::kGetPinnedBrowserUiApiSymbol))
             : nullptr;
  const auto api = get ? get() : nullptr;
  int result = 2;
  return api && api->run &&
                 api->run(&aven::winui::TrafficControlTest::Run, nullptr,
                          &result)
             ? result
             : 2;
}
