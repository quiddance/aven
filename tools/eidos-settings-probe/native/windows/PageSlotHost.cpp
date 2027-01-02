#include "WinFixture.h"
#include "../PageSlotProbe.h"
#include "DesktopFrames.h"

#include "PageFrames.h"

#include <deque>

namespace {
using Button = controls::Button;
bool modal{};

void Locate(const xaml::DependencyObject& node,
            const wchar_t* name,
            Button& found) {
  if (auto button = node.try_as<Button>()) {
    if (xaml::Automation::AutomationProperties::GetName(button) == name) {
      Require(!found, "duplicate action in desktop root");
      found = button;
    }
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), name, found);
}

struct Slot {
  controls::Grid wrapper{nullptr}, child{nullptr};
  uint64_t key{};
  bool disposed{};
  xaml::FrameworkElement::SizeChanged_revoker resize;

  static bool Update(void* context, EidosBytes bytes) {
    auto& slot = *static_cast<Slot*>(context);
    Require(!slot.disposed && bytes.len == 8 && bytes.data, "bad page key");
    uint64_t next = 0;
    for (unsigned i = 0; i < 8; ++i)
      next |= uint64_t(bytes.data[i]) << (8 * i);
    if (next != slot.key) {
      slot.wrapper.Children().Clear();
      slot.child = nullptr;
      slot.key = next;
      if (next) {
        slot.child = controls::Grid();
        // Give the transparent page a XAML hit target.
        slot.child.Background(
            xaml::Media::SolidColorBrush(winrt::Windows::UI::Color{}));
        slot.wrapper.Children().Append(slot.child);
      }
    }
    return true;
  }

  static bool Create(void* context,
                     EidosBytes,
                     EidosBytes properties,
                     EidosNativeCallbacks,
                     EidosNativeView* out) {
    auto& slot = *static_cast<Slot*>(context);
    Require(!slot.wrapper && !slot.disposed, "page wrapper recreated");
    slot.wrapper = controls::Grid();
    xaml::Media::RectangleGeometry clip;
    slot.wrapper.Clip(clip);
    slot.resize = slot.wrapper.SizeChanged(
        winrt::auto_revoke, [clip](auto const&, auto const& args) {
          auto size = args.NewSize();
          clip.Rect({0, 0, size.Width, size.Height});
        });
    out->view = slot.wrapper;
    out->state = context;
    out->update = Update;
    out->measure = [](void*, float, float) { return EidosUiSize{0, 0}; };
    out->dispose = [](void* state) {
      auto& slot = *static_cast<Slot*>(state);
      Require(!slot.disposed && !slot.key && !slot.child,
              "unexpected page disposal");
      slot.resize.revoke();
      slot.wrapper = nullptr;
      slot.disposed = true;
    };
    return Update(context, properties);
  }
};

struct Probe : HiddenHost<Probe> {
  Slot slot;
  FindRoot surface;
  std::deque<std::string_view> pending;
  controls::TextBox editor{nullptr};
  Button address{nullptr}, back{nullptr}, command{nullptr};
  controls::Grid page{nullptr};
  double width{}, height{};
  struct Bounds {
    double left, top, right, bottom;
    bool operator==(const Bounds&) const = default;
  };
  Bounds resized{};
  controls::Canvas shield{nullptr};

  void Mount() {
    EidosNativeRegistry registry;
    Require(registry.add("space.aven.page", 1, Slot::Create, &slot),
            "page registration");
    constexpr std::string_view id(firstOwner);
    auto factory =
        modal ? aven_command_overlay_probe_create : aven_page_slot_probe_create;
    auto* app =
        factory({reinterpret_cast<const uint8_t*>(id.data()), id.size()}, 2);
    Require(app != nullptr, "missing page factory");
    surface.host = eidos_windows_host_create(nullptr, app, &registry);
    Check(surface.host != nullptr);
    surface.root = eidos_windows_root(surface.host);
    Require(surface.root != nullptr, "missing page root");
    Check(eidos_windows_host_callbacks(
        surface.host, this, nullptr, [](void* context, EidosBytes bytes) {
          auto& expected = static_cast<Probe*>(context)->pending;
          Require(
              !expected.empty() && bytes.data &&
                  std::string_view(reinterpret_cast<const char*>(bytes.data),
                                   bytes.len) == expected.front(),
              "unexpected window event");
          expected.pop_front();
        }));
    Check(eidos_windows_host_lifecycle(surface.host, EIDOS_LAUNCH));
    Check(eidos_windows_host_resize(surface.host, 1200, 800));
    panel.Children().Append(surface.root);
  }

  Button Action(const wchar_t* name) const {
    Button found{nullptr};
    Locate(surface.root, name, found);
    return found;
  }

  void Invoke(const Button& button, std::string_view event) {
    Require(button && button.IsEnabled() &&
                button.Visibility() == xaml::Visibility::Visible,
            "missing page action");
    pending.push_back(event);
    auto count = pending.size();
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1 && pending.size() == count,
            "expected deferred window event");
  }

  void Hidden() {
    xaml::DependencyObject field{nullptr};
    Find(surface.root, L"find.query", field);
    Require(slot.wrapper && !slot.disposed && slot.key == 0 && !slot.child &&
                slot.wrapper.Children().Size() == 0 &&
                slot.wrapper.Visibility() == xaml::Visibility::Collapsed &&
                !field && !Action(L"Back") && !Action(L"New Document"),
            "page not retired");
  }

  Bounds Measure(const xaml::FrameworkElement& view) {
    Require(view && view.IsLoaded() &&
                view.Visibility() == xaml::Visibility::Visible &&
                view.ActualWidth() > 0 && view.ActualHeight() > 0,
            "missing visible layout target");
    auto start = view.TransformToVisual(surface.root).TransformPoint({0, 0});
    return {start.X, start.Y, start.X + view.ActualWidth(),
            start.Y + view.ActualHeight()};
  }

  xaml::UIElement Hit(double x, double y) {
    auto point = surface.root.TransformToVisual(nullptr).TransformPoint(
        {static_cast<float>(x), static_cast<float>(y)});
    auto hits = xaml::Media::VisualTreeHelper::FindElementsInHostCoordinates(
        point, surface.root, false);
    auto first = hits.First();
    Require(first.HasCurrent(), "no hit in attached XAML tree");
    return first.Current();
  }

  void ExpectHit(const xaml::FrameworkElement& view) {
    const auto bounds = Measure(view);
    xaml::DependencyObject hit =
        Hit((bounds.left + bounds.right) / 2, (bounds.top + bounds.bottom) / 2);
    while (hit && hit != view)
      hit = xaml::Media::VisualTreeHelper::GetParent(hit);
    Require(hit != nullptr, "covered overlay control");
  }

  void CheckLayer(const Bounds& bounds,
                  const Button& row,
                  const controls::TextBox& field) {
    const auto query = Measure(field);
    Require(field.ActualWidth() >= 100, "collapsed Find editor");
    const auto y = (query.top + query.bottom) / 2;
    Require(bounds.left + 1 < query.left, "missing exposed strip");
    auto exposed = Hit(bounds.left + 1, y);
    if (row)
      ExpectHit(row);
    if (!modal || !row) {
      Require(exposed == slot.child && (!shield || !shield.IsLoaded()),
              "page blocked outside Find");
      ExpectHit(field);
      return;
    }
    auto active = exposed.try_as<controls::Canvas>();
    Require(active && (!shield || shield == active) && !active.IsTabStop() &&
                !active.AllowFocusOnInteraction() &&
                Measure(active) == bounds &&
                Hit((query.left + query.right) / 2, y) == active,
            "missing or misplaced command shield");
    shield = active;
  }

  Bounds Geometry(uint64_t expected, bool find, bool commands) {
    surface.root.UpdateLayout();
    auto view = slot.wrapper;
    Require(view && view.IsLoaded() && !slot.disposed && slot.key == expected &&
                view.Visibility() == xaml::Visibility::Visible && slot.child &&
                slot.child.IsLoaded() && view.Children().Size() == 1 &&
                view.Children().GetAt(0) == slot.child,
            "wrong native child");
    auto origin = view.TransformToVisual(surface.root).TransformPoint({0, 0});
    auto clip = view.Clip().as<xaml::Media::RectangleGeometry>().Rect();
    auto w = view.ActualWidth(), h = view.ActualHeight();
    Require(w > 0 && h > 0 && origin.X > 0 && origin.Y > 0 &&
                origin.X + w <= surface.root.ActualWidth() &&
                origin.Y + h <= surface.root.ActualHeight() && clip.X == 0 &&
                clip.Y == 0 && clip.Width == w && clip.Height == h &&
                slot.child.ActualWidth() == w && slot.child.ActualHeight() == h,
            "page geometry");
    const auto bounds = Measure(view);
    auto overlay = [&](const xaml::FrameworkElement& control) {
      auto rect = Measure(control);
      Require(rect.left >= bounds.left && rect.top >= bounds.top &&
                  rect.right <= bounds.right && rect.bottom <= bounds.bottom,
              "overlay outside page bounds");
    };
    Require(Measure(Action(L"Back")).bottom <= bounds.top &&
                Measure(Action(L"example.test")).bottom <= bounds.top &&
                Measure(Action(L"Regular, Active")).right <= bounds.left,
            "toolbar or sidebar overlaps page");
    auto row = Action(L"New Document");
    if (commands)
      overlay(row);
    else
      Require(!row, "command row remained mounted");
    xaml::DependencyObject field{nullptr};
    Find(surface.root, L"find.query", field);
    if (find) {
      Require(field != nullptr, "Find field missing");
      auto query = field.as<controls::TextBox>();
      overlay(query);
      CheckLayer(bounds, row, query);
      overlay(surface.Control<controls::TextBlock>(L"find.count"));
      for (auto name : {L"Find Previous", L"Find Next", L"Close Find"})
        overlay(Action(name));
    } else {
      Require(!field && !Action(L"Find Next"), "Find remained mounted");
    }
    return bounds;
  }

  void Exercise() {
    phase = "initial page";
    Hidden();
    surface.Snapshot(frame1);
    Later(&Probe::First);
  }

  void First() {
    Geometry(1, true, true);
    width = slot.wrapper.ActualWidth();
    height = slot.wrapper.ActualHeight();
    page = slot.child;
    editor = surface.Control<controls::TextBox>(L"find.query");
    Require(editor.Text() == L"seed" &&
                surface.Control<controls::TextBlock>(L"find.count").Text() ==
                    L"1 of 2",
            "initial Find");
    address = Action(L"example.test");
    back = Action(L"Back");
    command = Action(L"New Document");
    Require(back && command, "missing navigation or command");
    Invoke(address, action1);
    Invoke(Action(L"Regular, Active"), firstTab);
    Later(&Probe::Refresh);
  }

  void Refresh() {
    phase = "same page refresh";
    Require(pending.empty(), "initial events missing");
    surface.Snapshot(frame2);
    Check(eidos_windows_host_resize(surface.host, 1300, 850));
    Later(&Probe::Resized);
  }

  void Resized() {
    resized = Geometry(1, true, true);
    Require(slot.child == page && slot.wrapper.ActualWidth() > width &&
                slot.wrapper.ActualHeight() > height,
            "page did not resize in place");
    Require(address == Action(L"example.test") && back == Action(L"Back") &&
                command == Action(L"New Document") &&
                editor == surface.Control<controls::TextBox>(L"find.query") &&
                editor.Text() == L"seed" &&
                surface.Control<controls::TextBlock>(L"find.count").Text() ==
                    L"2 of 2",
            "controls replaced during refresh");
    Invoke(back, action2);
    Invoke(command, refreshedCommand);
    if (!modal)
      Invoke(Action(L"Find Next"), refreshedNext);
    Later(&Probe::Replace);
  }

  void Replace() {
    phase = "replacement page";
    Require(pending.empty(), "refresh events missing");
    surface.Snapshot(frame3);
    Later(&Probe::Replaced);
  }

  void Replaced() {
    Require(Geometry(2, true, false) == resized,
            "closing commands moved the page");
    auto next = surface.Control<controls::TextBox>(L"find.query");
    Require(page != slot.child && !page.Parent() && next != editor &&
                next.Text() == L"second",
            "page or editor incorrectly retained");
    page = slot.child;
    surface.Snapshot(frame4);
    Later(&Probe::PageOnly);
  }

  void PageOnly() {
    phase = "page without overlays";
    Require(Geometry(2, false, false) == resized && page == slot.child,
            "hiding Find moved or replaced the page");
    surface.Snapshot(frame5);
    Later(&Probe::Clear);
  }

  void Clear() {
    phase = "address only";
    Hidden();
    Require(Action(L"Search or Enter URL\u2026") != nullptr,
            "missing empty address");
    surface.Snapshot(clearPage);
    Later(&Probe::Done);
  }

  void Done() {
    phase = "page disposal";
    Hidden();
    Require(!Action(L"Search or Enter URL\u2026") && !Action(L"New Tab") &&
                pending.empty(),
            "incomplete clear");
    panel.Children().Clear();
    surface.Dispose();
    Require(slot.disposed && !slot.wrapper, "page not disposed");
    Shutdown();
  }
};
}  // namespace

int wmain(int argc, wchar_t** argv) {
  modal = argc == 2 && std::wstring_view(argv[1]) == L"--overlay";
  if (argc != 1 && !modal)
    return 2;
  RunHidden<Probe>();
  std::fputs(
      modal ? "PASS: WinUI synthetic page, command shield and clear\n"
            : "PASS: WinUI synthetic page, controls, replacement and clear\n",
      stderr);
  return 0;
}
