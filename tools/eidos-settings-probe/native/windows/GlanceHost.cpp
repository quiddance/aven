#include "WinFixture.h"
#include "../GlanceProbe.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Menu = controls::DropDownButton;
using Label = controls::TextBlock;
using Tree = xaml::Media::VisualTreeHelper;
constexpr auto addressText = L"glance.invalid";
constexpr auto warning = L"Not secure, glance.invalid";
constexpr auto promoteText = L"Open in Work";

struct Header {
  Label profile{nullptr};
  Button address{nullptr};
  Button promote{nullptr};
  Menu choose{nullptr};

  void Read(const xaml::DependencyObject& node) {
    if (auto menu = node.try_as<Menu>()) {
      Require(!choose && winrt::unbox_value_or<winrt::hstring>(
                             menu.Content(), L"") == L"Choose Space",
              "unexpected Glance menu");
      choose = menu;
      return;
    }
    if (auto button = node.try_as<Button>()) {
      const auto name = AX::GetName(button);
      if (name == promoteText) {
        Require(!promote, "duplicate Glance promotion");
        promote = button;
      } else {
        Require(!address && (name == addressText || name == warning),
                "unexpected Glance address");
        address = button;
      }
      return;
    }
    if (auto label = node.try_as<Label>(); label && !label.Text().empty()) {
      Require(!profile && label.Text() == L"Team", "unexpected Glance profile");
      profile = label;
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i));
  }
};

bool HasCaption(const xaml::DependencyObject& node, const wchar_t* text) {
  if (auto label = node.try_as<Label>())
    return label.Text() == text &&
           label.Visibility() == xaml::Visibility::Visible &&
           label.ActualWidth() > 0 && label.ActualHeight() > 0;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    if (HasCaption(Tree::GetChild(node, i), text))
      return true;
  return false;
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  std::string_view pending;
  unsigned step{};
  Button oldAddress{nullptr};
  Button oldPromotion{nullptr};

  void Mount() {
    auto* app = aven_glance_probe_create(2);
    Require(app != nullptr, "missing Glance factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Glance marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 860, 60));
  }

  Header Read() const {
    surface.root.UpdateLayout();
    Header header;
    header.Read(surface.root);
    return header;
  }

  void Empty() const {
    const auto header = Read();
    Require(
        !header.profile && !header.address && !header.promote && !header.choose,
        "Glance controls survived retirement");
  }

  void Exercise() {
    Require(pending.empty(), "missing Glance marker");
    constexpr const char* frames[] = {"1", "2", "3", "4"};
    Require(step < 4, "unexpected Glance step");
    if (step < 3)
      Empty();
    if (step == 1)
      Check(eidos_windows_host_resize(surface.host, 620, 60));
    phase = frames[step++];
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  double Right(const xaml::FrameworkElement& view, double left) const {
    auto origin = view.TransformToVisual(surface.root).TransformPoint({0, 0});
    double right = origin.X + view.ActualWidth();
    Require(view.Visibility() == xaml::Visibility::Visible &&
                view.ActualWidth() > 0 && view.ActualHeight() > 0 &&
                origin.X >= left && origin.Y >= 0 &&
                right <= surface.root.ActualWidth() &&
                origin.Y + view.ActualHeight() <= surface.root.ActualHeight(),
            "collapsed, overlapping or clipped Glance controls");
    return right;
  }

  static void Click(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1, "expected one native Glance click");
  }

  void Verify() {
    if (step == 4) {
      Empty();
      Click(oldAddress);
      Later(&Probe::Done);
      return;
    }
    const auto h = Read();
    Require(h.profile && h.address && h.promote && h.choose,
            "missing Glance controls");
    if (!h.profile.IsLoaded() || !h.address.IsLoaded() ||
        !h.promote.IsLoaded() || !h.choose.IsLoaded()) {
      Later(&Probe::Verify);
      return;
    }
    Require(surface.root.ActualWidth() == (step == 1 ? 860 : 620) &&
                surface.root.ActualHeight() == 60,
            "unexpected Glance size");
    double edge = Right(h.profile, 0);
    edge = Right(h.address, edge);
    edge = Right(h.promote, edge);
    Right(h.choose, edge);
    const bool insecure = step == 2;
    Require(
        AX::GetName(h.address) == (insecure ? warning : addressText) &&
            AX::GetHelpText(h.address) ==
                (insecure ? L"Connection is not secure" : L"Open Location") &&
            HasCaption(h.address, addressText) &&
            HasCaption(h.promote, promoteText),
        "wrong Glance address or promotion label");
    Require(h.address.IsEnabled() == !insecure &&
                h.promote.IsEnabled() == (step == 2) &&
                h.choose.IsEnabled() == (step != 3),
            "wrong Glance availability");
    Require(h.address != oldAddress && h.promote != oldPromotion,
            "reused retired Glance control");
    if (step == 1) {
      oldAddress = h.address;
      pending = "edit";
      Click(h.address);
      Require(!pending.empty(), "expected deferred Glance edit");
      Later(&Probe::Exercise);
    } else if (step == 2) {
      oldPromotion = h.promote;
      // Do not arm the promotion until a stale edit had a turn to deliver.
      Click(oldAddress);
      Later(&Probe::Promote);
    } else {
      oldAddress = h.address;
      Click(oldPromotion);
      Later(&Probe::Exercise);
    }
  }

  void Promote() {
    const auto h = Read();
    Require(h.promote == oldPromotion && h.promote.IsEnabled(),
            "lost Glance promotion");
    pending = "promote";
    Click(h.promote);
    Require(!pending.empty(), "expected deferred Glance promotion");
    Later(&Probe::Exercise);
  }

  void Done() {
    Empty();
    oldAddress = nullptr;
    oldPromotion = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain(int argc, wchar_t**) {
  Require(argc == 1, "unexpected Glance arguments");
  RunHidden<Probe>();
  std::fputs("PASS: hidden WinUI Glance header\n", stderr);
  return 0;
}
