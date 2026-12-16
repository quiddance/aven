#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_ICONS_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_ICONS_H_

#include <algorithm>
#include <array>
#include <limits>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <tuple>
#include <vector>

#include <objidl.h>
#include <shcore.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include "../chromium/sidebar_favicon_bridge.h"
#include "IconPicker.h"
#include "SidebarStyle.h"
#include "EssentialPalette.h"

namespace aven::winui {

// A sidebar owns its favicon cache and decorative folder visuals. Normal rows,
// Essentials, outgoing snapshots and drag visuals share the same
// custom > live > saved > globe image builder.
class SidebarIcons {
  struct Entry;

 public:
  using Key = std::tuple<std::string, uintptr_t, uint64_t>;

  struct Visual {
    Grid root{nullptr};

   private:
    friend class SidebarIcons;
    std::shared_ptr<Entry> entry;
    std::optional<Key> key;
    std::wstring text;
    double size = 0;
  };

  struct FolderVisual {
    Grid root, badge;
    FontIcon back{nullptr};
    Microsoft::UI::Xaml::Shapes::Path front;
    PathFigure figure;
    LineSegment top, right, bottom, left;
    QuadraticBezierSegment top_right, bottom_right, bottom_left, top_left;
    TranslateTransform badge_offset;
    SolidColorBrush fill{nullptr};
    std::wstring icon;
    bool expanded = false;
    Microsoft::UI::Xaml::Media::Animation::Storyboard motion{nullptr};

    void Stop() noexcept {
      try {
        if (motion)
          motion.Stop();
      } catch (const hresult_error&) {
      }
      motion = nullptr;
    }
    ~FolderVisual() { Stop(); }
  };

  static std::shared_ptr<FolderVisual> MakeFolder(
      const std::wstring& icon,
      bool expanded,
      const SolidColorBrush& foreground,
      Windows::UI::Color surface) {
    auto visual = std::make_shared<FolderVisual>();
    visual->root.Width(22);
    visual->root.Height(22);
    visual->root.HorizontalAlignment(HorizontalAlignment::Left);
    visual->root.VerticalAlignment(VerticalAlignment::Center);
    visual->back = Glyph(L"\uE8B7", 22);
    visual->back.Foreground(foreground);
    visual->figure.IsClosed(true);
    for (const auto& segment :
         {visual->top.as<PathSegment>(), visual->top_right.as<PathSegment>(),
          visual->right.as<PathSegment>(),
          visual->bottom_right.as<PathSegment>(),
          visual->bottom.as<PathSegment>(),
          visual->bottom_left.as<PathSegment>(), visual->left.as<PathSegment>(),
          visual->top_left.as<PathSegment>()})
      visual->figure.Segments().Append(segment);
    PathGeometry geometry;
    geometry.Figures().Append(visual->figure);
    visual->front.Data(geometry);
    visual->front.Width(22);
    visual->front.Height(22);
    visual->front.Stretch(Stretch::None);
    visual->fill = Brush(surface, 0.8);
    visual->front.Fill(visual->fill);
    visual->front.Stroke(foreground);
    visual->front.StrokeThickness(1.5);
    visual->front.StrokeLineJoin(PenLineJoin::Round);
    visual->badge.RenderTransform(visual->badge_offset);
    visual->root.Children().Append(visual->back);
    visual->root.Children().Append(visual->front);
    visual->root.Children().Append(visual->badge);
    SetFolderSymbol(visual, icon, foreground);
    PresentFolder(visual, expanded, false);
    HideFolderVisual(visual->root);
    const auto weak = std::weak_ptr<FolderVisual>(visual);
    visual->root.Unloaded([weak](auto&&, auto&&) {
      if (const auto current = weak.lock())
        PresentFolder(current, current->expanded, false);
    });
    return visual;
  }

  static void UpdateFolder(const std::shared_ptr<FolderVisual>& visual,
                           const std::wstring& icon,
                           bool expanded,
                           const SolidColorBrush& foreground,
                           Windows::UI::Color surface,
                           bool animate) {
    SetFolderSymbol(visual, icon, foreground);
    surface.A = Byte(0.8);
    visual->fill.Color(surface);
    PresentFolder(visual, expanded, animate);
  }

  static void PresentFolder(const std::shared_ptr<FolderVisual>& visual,
                            bool expanded,
                            bool animate) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    if (animate && visual->expanded == expanded)
      return;
    const auto targets = FolderPoints(*visual);
    const auto points = FolderFront(expanded);
    try {
      std::array<Windows::Foundation::Point, 13> from;
      for (size_t i = 0; i < targets.size(); ++i)
        from[i] = unbox_value<Windows::Foundation::Point>(
            std::get<0>(targets[i]).GetValue(std::get<1>(targets[i])));
      const double opacity = visual->back.Opacity();
      const double offset = visual->badge_offset.Y();
      visual->Stop();
      visual->expanded = expanded;
      for (size_t i = 0; i < targets.size(); ++i)
        std::get<0>(targets[i])
            .SetValue(std::get<1>(targets[i]), box_value(points[i]));
      visual->back.Opacity(expanded ? 0.55 : 1);
      visual->badge_offset.Y(expanded ? 3 : 2);
      if (!animate || !SidebarAnimationsEnabled())
        return;
      visual->motion = Storyboard();
      visual->motion.FillBehavior(FillBehavior::Stop);
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      for (size_t i = 0; i < targets.size(); ++i) {
        if (from[i] == points[i])
          continue;
        PointAnimation animation;
        animation.From(box_value(from[i])
                           .as<Windows::Foundation::IReference<
                               Windows::Foundation::Point>>());
        animation.To(box_value(points[i])
                         .as<Windows::Foundation::IReference<
                             Windows::Foundation::Point>>());
        animation.Duration(
            {std::chrono::milliseconds(180), DurationType::TimeSpan});
        animation.EnableDependentAnimation(true);
        animation.EasingFunction(ease);
        Storyboard::SetTarget(animation, std::get<0>(targets[i]));
        Storyboard::SetTargetProperty(animation, std::get<2>(targets[i]));
        visual->motion.Children().Append(animation);
      }
      const auto scalar = [&](const DependencyObject& target,
                              const wchar_t* property, double from, double to) {
        if (from == to)
          return;
        DoubleAnimation animation;
        animation.From(
            box_value(from).as<Windows::Foundation::IReference<double>>());
        animation.To(
            box_value(to).as<Windows::Foundation::IReference<double>>());
        animation.Duration(
            {std::chrono::milliseconds(180), DurationType::TimeSpan});
        animation.EasingFunction(ease);
        Storyboard::SetTarget(animation, target);
        Storyboard::SetTargetProperty(animation, property);
        visual->motion.Children().Append(animation);
      };
      scalar(visual->back, L"Opacity", opacity, expanded ? 0.55 : 1);
      scalar(visual->badge_offset, L"Y", offset, expanded ? 3 : 2);
      visual->motion.Begin();
    } catch (const hresult_error&) {
      visual->Stop();
    } catch (...) {
      visual->Stop();
      throw;
    }
  }

  static void FreezeFolder(const std::shared_ptr<FolderVisual>& source,
                           const std::shared_ptr<FolderVisual>& snapshot) {
    const auto from = FolderPoints(*source);
    const auto to = FolderPoints(*snapshot);
    for (size_t i = 0; i < from.size(); ++i)
      std::get<0>(to[i]).SetValue(
          std::get<1>(to[i]),
          std::get<0>(from[i]).GetValue(std::get<1>(from[i])));
    snapshot->back.Opacity(source->back.Opacity());
    snapshot->badge_offset.Y(source->badge_offset.Y());
  }

  template <typename Validate>
  bool Replace(std::span<const SidebarFaviconDisplay> rows, Validate valid) {
    std::map<Key, std::shared_ptr<Entry>> next;
    std::vector<std::pair<Key, std::shared_ptr<Entry>>> decode;
    size_t total = 0;
    auto generation = state_->generation;
    for (const auto& row : rows) {
      if (!row.id || (!*row.id && !row.tab_token) || !valid(row) ||
          row.live_size > kImageBytes || row.saved_size > kImageBytes ||
          (row.live_size && !row.live) || (row.saved_size && !row.saved))
        return false;
      total += row.live_size + row.saved_size;
      if (total > 64 * kImageBytes)
        return false;
      Key key(row.id, row.tab_token, row.ticket);
      if (next.contains(key))
        return false;
      auto entry = std::make_shared<Entry>();
      entry->custom = row.custom_icon ? row.custom_icon : L"";
      if (row.live_size)
        entry->live.assign(row.live, row.live + row.live_size);
      if (row.saved_size)
        entry->saved.assign(row.saved, row.saved + row.saved_size);
      const auto old = state_->entries.find(key);
      if (old != state_->entries.end() &&
          old->second->custom == entry->custom &&
          old->second->live == entry->live &&
          old->second->saved == entry->saved) {
        next.emplace(std::move(key), old->second);
        continue;
      }
      if (generation == std::numeric_limits<uint64_t>::max())
        return false;
      entry->generation = ++generation;
      const auto first = state_->entries.lower_bound(
          Key(std::get<0>(key), std::get<1>(key), 0));
      for (auto previous_row = first;
           previous_row != state_->entries.end() &&
           std::get<0>(previous_row->first) == std::get<0>(key) &&
           std::get<1>(previous_row->first) == std::get<1>(key);
           ++previous_row) {
        const auto& previous = previous_row->second;
        if (previous->bitmap && previous->custom == entry->custom &&
            ((previous->live == entry->live &&
              previous->saved == entry->saved) ||
             (previous->live.empty() && previous->saved == entry->live &&
              entry->live == entry->saved))) {
          entry->bitmap = previous->bitmap;
          entry->palette = previous->palette;
          break;
        }
      }
      if (!entry->bitmap && entry->custom.empty() &&
          (!entry->live.empty() || !entry->saved.empty())) {
        decode.emplace_back(key, entry);
      }
      next.emplace(std::move(key), std::move(entry));
    }
    state_->generation = generation;
    state_->entries = std::move(next);
    for (const auto& [key, entry] : decode)
      Decode(state_, key, entry);
    return true;
  }

  void Clear() { state_->entries.clear(); }
  void OnDecoded(std::function<void()> changed) {
    state_->changed = std::move(changed);
  }
  static std::span<const essential::RGB> Palette(const Visual& visual) {
    return visual.entry && visual.text.empty()
               ? std::span<const essential::RGB>(visual.entry->palette)
               : std::span<const essential::RGB>();
  }

  // The admitted key still chooses data; retained views grant no action or
  // decoding authority. Only a current Entry may publish an async result.
  Grid Refresh(Visual& visual,
               const std::string& id,
               uintptr_t token,
               uint64_t ticket,
               const std::wstring& custom,
               double size,
               const SolidColorBrush& foreground) const {
    const auto found = state_->entries.find(Key(id, token, ticket));
    const auto entry = found == state_->entries.end() ? nullptr : found->second;
    const Key key(id, token, ticket);
    const bool same_row = visual.key && std::get<0>(*visual.key) == id &&
                          std::get<1>(*visual.key) == token;
    if (!entry && visual.root && same_row && visual.size == size &&
        (custom.empty() || custom == visual.text)) {
      // Native publishes rows before their current favicon batch. Keep only
      // already-displayed decoration; detach the old Entry's pending view.
      // The fresh admitted payload later decides same bytes, replacement or
      // explicit empty. No old Entry is retagged to the new ticket.
      if (*visual.key != key && visual.entry) {
        std::erase_if(visual.entry->views, [&](const auto& view) {
          const auto image = view.image.get();
          uint32_t index = 0;
          return !image || visual.root.Children().IndexOf(image, index);
        });
      }
      visual.key = key;
      return visual.root;
    }
    const std::wstring text = !custom.empty() ? custom
                              : entry         ? entry->custom
                                              : L"";
    const auto empty = [](const auto& value) {
      return !value || (value->live.empty() && value->saved.empty());
    };
    const bool same =
        visual.root && same_row && visual.size == size && visual.text == text &&
        (!text.empty() || (empty(entry) && empty(visual.entry)) ||
         (entry && visual.entry && entry->live == visual.entry->live &&
          entry->saved == visual.entry->saved));
    if (!same) {
      visual.root =
          Make(id, token, ticket, custom, size, foreground, visual.root)
              .as<Grid>();
    } else if (entry && entry != visual.entry && text.empty()) {
      // A new admitted ticket with identical bytes may keep the same Image.
      // Re-register its weak view under the NEW Entry, never retag the old one.
      const auto children = visual.root.Children();
      if (children.Size() == 2) {
        const auto image = children.GetAt(1).try_as<Image>();
        const auto fallback = children.GetAt(0).try_as<FontIcon>();
        if (image && fallback) {
          if (entry->bitmap) {
            if (image.Source() != entry->bitmap)
              image.Source(entry->bitmap);
            fallback.Visibility(Visibility::Collapsed);
          } else {
            std::erase_if(entry->views,
                          [](const auto& view) { return !view.image.get(); });
            entry->views.push_back({make_weak(image), make_weak(visual.root)});
          }
        }
      }
    }
    visual.entry = entry;
    visual.key = key;
    visual.text = text;
    visual.size = size;
    return visual.root;
  }

  FrameworkElement Make(const std::string& id,
                        uintptr_t token,
                        uint64_t ticket,
                        const std::wstring& custom,
                        double size,
                        const SolidColorBrush& fallback_foreground = nullptr,
                        const Grid& target = nullptr) const {
    Grid icon = target ? target : Grid();
    if (!target) {
      icon.Width(size);
      icon.Height(size);
      icon.IsHitTestVisible(false);
      Automation::AutomationProperties::SetAccessibilityView(
          icon, Automation::Peers::AccessibilityView::Raw);
    }
    const auto found = state_->entries.find(Key(id, token, ticket));
    const auto entry = found == state_->entries.end() ? nullptr : found->second;
    const auto& text = !custom.empty() ? custom
                       : entry         ? entry->custom
                                       : custom;
    FrameworkElement decoration{nullptr};
    FontIcon fallback{nullptr};
    Image image{nullptr};
    if (!text.empty()) {
      decoration = SpaceIcon(text, fallback_foreground, size);
      decoration.HorizontalAlignment(HorizontalAlignment::Center);
      decoration.VerticalAlignment(VerticalAlignment::Center);
    } else {
      fallback = Glyph(L"\uE774", std::max(10.0, size - 2));
      if (fallback_foreground)
        fallback.Foreground(fallback_foreground);
      fallback.HorizontalAlignment(HorizontalAlignment::Center);
      fallback.VerticalAlignment(VerticalAlignment::Center);
      decoration = fallback;
      if (entry && (!entry->live.empty() || !entry->saved.empty())) {
        image = Image();
        image.Width(size);
        image.Height(size);
        image.Stretch(Microsoft::UI::Xaml::Media::Stretch::Uniform);
        const auto weak_icon = winrt::make_weak(icon);
        image.ImageOpened([weak_icon](const auto& sender, auto&&) {
          if (const auto glyph = FallbackForImage(
                  weak_icon.get(), sender.template try_as<Image>()))
            glyph.Visibility(Visibility::Collapsed);
        });
        image.ImageFailed([weak_icon](const auto& sender, auto&&) {
          if (const auto glyph = FallbackForImage(
                  weak_icon.get(), sender.template try_as<Image>()))
            glyph.Visibility(Visibility::Visible);
        });
        if (entry->bitmap) {
          fallback.Visibility(Visibility::Collapsed);
          image.Source(entry->bitmap);
        } else {
          std::erase_if(entry->views,
                        [](const auto& view) { return !view.image.get(); });
          entry->views.push_back({winrt::make_weak(image), weak_icon});
        }
      }
    }
    if (target)
      icon.Children().Clear();
    icon.Children().Append(decoration);
    if (image)
      icon.Children().Append(image);
    if (target) {
      icon.Width(size);
      icon.Height(size);
    }
    return icon;
  }

 private:
  friend struct SidebarSpacesTest;

  static void HideFolderVisual(const UIElement& element) {
    element.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        element, Automation::Peers::AccessibilityView::Raw);
    if (const auto panel = element.try_as<Panel>())
      for (const auto& child : panel.Children())
        HideFolderVisual(child);
  }

  static const wchar_t* FolderSymbol(const std::wstring& icon) {
    if (const auto preset = IconPreset(icon))
      return preset->symbol;
    if (icon == L"💻" || icon == L"👨‍💻")
      return L"chevron.left.forwardslash.chevron.right";
    if (icon == L"🔖")
      return L"bookmark.fill";
    if (icon == L"🛠️" || icon == L"🔧")
      return L"wrench.and.screwdriver.fill";
    if (icon == L"⚡" || icon == L"⚡️")
      return L"bolt.fill";
    if (icon == L"🎬")
      return L"film";
    if (icon == L"🎵")
      return L"music.note";
    if (icon == L"⭐" || icon == L"🌟")
      return L"star.fill";
    return nullptr;
  }

  static void SetFolderSymbol(const std::shared_ptr<FolderVisual>& visual,
                              const std::wstring& icon,
                              const SolidColorBrush& foreground) {
    if (visual->icon == icon)
      return;
    visual->icon = icon;
    visual->badge.Children().Clear();
    if (icon.empty() || icon == L"folder" || icon == L"📁" || icon == L"📂")
      return;
    if (const auto symbol = FolderSymbol(icon)) {
      auto glyph = NamedGlyph(symbol, 9, true);
      glyph.Foreground(foreground);
      visual->badge.Children().Append(glyph);
    } else {
      TextBlock emoji;
      emoji.Text(icon);
      emoji.FontSize(10);
      emoji.Foreground(foreground);
      emoji.HorizontalAlignment(HorizontalAlignment::Center);
      emoji.VerticalAlignment(VerticalAlignment::Center);
      visual->badge.Children().Append(emoji);
    }
    HideFolderVisual(visual->badge);
  }

  static std::array<Windows::Foundation::Point, 13> FolderFront(bool expanded) {
    const float open = expanded ? 1 : 0;
    const float left = 22 * (0.06f - open * 0.08f);
    const float right = 22 * (0.94f + open * 0.08f);
    const float top = 22 * (0.34f + open * 0.10f);
    const float bottom = 22 * 0.90f;
    const float radius = 2;
    return {{{left + radius, top},
             {right - radius, top},
             {right, top},
             {right, top + radius},
             {22 * 0.94f, bottom - radius},
             {22 * 0.94f, bottom},
             {22 * 0.94f - radius, bottom},
             {22 * 0.06f + radius, bottom},
             {22 * 0.06f, bottom},
             {22 * 0.06f, bottom - radius},
             {left, top + radius},
             {left, top},
             {left + radius, top}}};
  }

  static std::array<
      std::tuple<DependencyObject, DependencyProperty, const wchar_t*>,
      13>
  FolderPoints(const FolderVisual& visual) {
    return {{
        {visual.figure, PathFigure::StartPointProperty(), L"StartPoint"},
        {visual.top, LineSegment::PointProperty(), L"Point"},
        {visual.top_right, QuadraticBezierSegment::Point1Property(), L"Point1"},
        {visual.top_right, QuadraticBezierSegment::Point2Property(), L"Point2"},
        {visual.right, LineSegment::PointProperty(), L"Point"},
        {visual.bottom_right, QuadraticBezierSegment::Point1Property(),
         L"Point1"},
        {visual.bottom_right, QuadraticBezierSegment::Point2Property(),
         L"Point2"},
        {visual.bottom, LineSegment::PointProperty(), L"Point"},
        {visual.bottom_left, QuadraticBezierSegment::Point1Property(),
         L"Point1"},
        {visual.bottom_left, QuadraticBezierSegment::Point2Property(),
         L"Point2"},
        {visual.left, LineSegment::PointProperty(), L"Point"},
        {visual.top_left, QuadraticBezierSegment::Point1Property(), L"Point1"},
        {visual.top_left, QuadraticBezierSegment::Point2Property(), L"Point2"},
    }};
  }

  // The Grid's exact current children bind decoration, including unrooted
  // views. Pending registrations and image events retain only weak visual
  // references.
  static FontIcon FallbackForImage(const Grid& icon, const Image& image) {
    if (!icon || !image)
      return nullptr;
    const auto children = icon.Children();
    if (children.Size() != 2 || children.GetAt(1) != image)
      return nullptr;
    return children.GetAt(0).try_as<FontIcon>();
  }

  static constexpr size_t kImageBytes = 1 << 20;
  struct Entry {
    std::wstring custom;
    std::vector<uint8_t> live, saved;
    Microsoft::UI::Xaml::Media::Imaging::BitmapImage bitmap{nullptr};
    struct View {
      winrt::weak_ref<Image> image;
      winrt::weak_ref<Grid> root;
    };
    std::vector<View> views;
    uint64_t generation = 0;
    std::vector<essential::RGB> palette;
  };
  struct State {
    std::map<Key, std::shared_ptr<Entry>> entries;
    std::function<void()> changed;
    uint64_t generation = 0;
  };

  static bool Current(const std::weak_ptr<State>& owner,
                      const Key& key,
                      const std::shared_ptr<Entry>& entry) {
    const auto state = owner.lock();
    if (!state)
      return false;
    const auto current = state->entries.find(key);
    return current != state->entries.end() && current->second == entry &&
           current->second->generation == entry->generation;
  }

  static winrt::fire_and_forget Decode(std::weak_ptr<State> owner,
                                       Key key,
                                       std::shared_ptr<Entry> entry) {
    using namespace Windows::Storage::Streams;
    using Windows::Graphics::Imaging::BitmapDecoder;
    for (const auto* bytes : {&entry->live, &entry->saved}) {
      if (bytes->empty() || !Current(owner, key, entry))
        continue;
      try {
        winrt::com_ptr<IStream> stream;
        winrt::check_hresult(
            CreateStreamOnHGlobal(nullptr, TRUE, stream.put()));
        ULONG written = 0;
        winrt::check_hresult(stream->Write(
            bytes->data(), static_cast<ULONG>(bytes->size()), &written));
        if (written != bytes->size())
          continue;
        LARGE_INTEGER zero{};
        winrt::check_hresult(stream->Seek(zero, STREAM_SEEK_SET, nullptr));
        IRandomAccessStream random{nullptr};
        winrt::check_hresult(CreateRandomAccessStreamOverStream(
            stream.get(), BSOS_DEFAULT, winrt::guid_of<IRandomAccessStream>(),
            winrt::put_abi(random)));
        const auto decoder = co_await BitmapDecoder::CreateAsync(random);
        const uint64_t width = decoder.PixelWidth(),
                       height = decoder.PixelHeight();
        if (!width || !height || width > 4096 || height > 4096 ||
            width * height > 16 * 1024 * 1024 || !Current(owner, key, entry))
          continue;
        random.Seek(0);
        Microsoft::UI::Xaml::Media::Imaging::BitmapImage decoded;
        decoded.AutoPlay(false);
        decoded.DecodePixelType(
            Microsoft::UI::Xaml::Media::Imaging::DecodePixelType::Physical);
        if (width >= height)
          decoded.DecodePixelWidth(
              static_cast<int>(std::min<uint64_t>(width, 256)));
        else
          decoded.DecodePixelHeight(
              static_cast<int>(std::min<uint64_t>(height, 256)));
        co_await decoded.SetSourceAsync(random);
        if (!Current(owner, key, entry))
          co_return;
        // Read one bounded thumbnail from the already validated decoder.
        // Palette failure never prevents displaying a valid favicon.
        std::vector<essential::RGB> palette;
        try {
          Windows::Graphics::Imaging::BitmapTransform transform;
          transform.ScaledWidth(32);
          transform.ScaledHeight(32);
          const auto pixels = co_await decoder.GetPixelDataAsync(
              Windows::Graphics::Imaging::BitmapPixelFormat::Rgba8,
              Windows::Graphics::Imaging::BitmapAlphaMode::Straight, transform,
              Windows::Graphics::Imaging::ExifOrientationMode::
                  IgnoreExifOrientation,
              Windows::Graphics::Imaging::ColorManagementMode::
                  ColorManageToSRgb);
          const auto bytes = pixels.DetachPixelData();
          palette = essential::Sample(
              std::span<const uint8_t>(bytes.data(), bytes.size()));
        } catch (const hresult_error&) {
        }
        if (!Current(owner, key, entry))
          co_return;
        entry->palette = std::move(palette);
        entry->bitmap = decoded;
        const auto views = std::move(entry->views);
        for (const auto& view : views) {
          const auto image = view.image.get();
          const auto icon = view.root.get();
          const auto fallback = FallbackForImage(icon, image);
          if (!Current(owner, key, entry))
            co_return;
          if (!fallback)
            continue;
          fallback.Visibility(Visibility::Collapsed);
          if (FallbackForImage(icon, image) == fallback &&
              Current(owner, key, entry))
            image.Source(decoded);
        }
        if (Current(owner, key, entry)) {
          const auto state = owner.lock();
          if (state && state->changed)
            state->changed();
        }
        co_return;
      } catch (...) {
        // Corrupt/unsupported image data falls through to saved bytes or globe.
      }
    }
  }

  const std::shared_ptr<State> state_ = std::make_shared<State>();
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SIDEBAR_ICONS_H_
