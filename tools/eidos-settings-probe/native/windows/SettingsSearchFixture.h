#pragma once
#include "WinFixture.h"
#include "../SearchProbe.h"
#include "SearchFrames.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Box = controls::AutoSuggestBox;
using Button = controls::Button;
using Item = controls::ListViewItem;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;
using Items = winrt::Windows::Foundation::Collections::IVector<
    winrt::Windows::Foundation::IInspectable>;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
static_assert(std::size(frames) == 5);

EidosBytes Bytes(std::string_view value) {
  return {reinterpret_cast<const uint8_t*>(value.data()), value.size()};
}

void Locate(const xaml::DependencyObject& node, Button& back) {
  if (node.try_as<Box>())
    return;
  if (auto button = node.try_as<Button>()) {
    Require(!back && AX::GetName(button) == L"Back",
            "unexpected header button");
    back = button;
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), back);
}

struct SearchSurface {
  FindRoot surface;
  Box field{nullptr};
  std::string expected;

  void InvokeBack(const Button& back) {
    expected =
        "1|" + std::string(owner) + "|" + std::string(session) + "|2|back";
    Peer(back).Invoke();
    Require(!expected.empty() && !back.IsEnabled(),
            "Back was not consumed before callback");
  }

  Button Verify(unsigned revision) {
    Require(field == surface.Control<Box>(L"SettingsSearch") &&
                field.IsEnabled() == (revision != 0) &&
                field.PlaceholderText() == L"Find a setting" &&
                AX::GetName(field) == L"Find a setting" &&
                !field.UpdateTextOnSelect() && field.Text().empty(),
            "wrong editor identity, name, state or query");
    auto icon = field.QueryIcon().try_as<controls::FontIcon>();
    Require(icon && icon.Glyph() == L"\uF132" && icon.FontSize() == 15 &&
                !icon.IsTextScaleFactorEnabled() &&
                icon.FontFamily().Source() ==
                    L"ms-appx:///AvenIcons.ttf#Aven Interface Icons" &&
                field.MaxSuggestionListHeight() == 320,
            "wrong query icon or suggestion list height");
    Button back{nullptr};
    Locate(surface.root, back);
    if (!revision) {
      Require(!back, "Back survived clear");
    } else {
      Require(back && back.IsEnabled() == (revision != 1),
              "wrong Back availability");
      auto content = back.Content().as<controls::Canvas>().Children();
      Require(content.Size() == 1, "wrong Back content");
      auto glyph = content.GetAt(0).as<controls::TextBlock>();
      Require(glyph.Text() == L"\uF018" &&
                  glyph.FontFamily().Source() ==
                      L"ms-appx:///AvenIcons.ttf#Aven Interface Icons" &&
                  AX::GetAccessibilityView(glyph) ==
                      xaml::Automation::Peers::AccessibilityView::Raw,
              "wrong decorative Back glyph");
    }
    if (revision == 0 || revision == 2 || revision == 5)
      Closed();
    return back;
  }

  void Closed() {
    Require(!field.IsSuggestionListOpen() && !field.ItemsSource(),
            "stale suggestions");
  }
};
}  // namespace
