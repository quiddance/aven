#ifndef AVEN_WINDOWS_CHROMIUM_NATIVE_COMMAND_PRESENTATION_H_
#define AVEN_WINDOWS_CHROMIUM_NATIVE_COMMAND_PRESENTATION_H_

#include <algorithm>
#include <array>
#include <cstdint>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "aven_desktop/command_presentation_bridge.h"
#include "aven_desktop/desktop.h"
#include "base/containers/span.h"
#include "base/functional/callback.h"
#include "base/numerics/byte_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "skia/ext/image_operations.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "third_party/skia/include/core/SkColor.h"
#include "ui/gfx/codec/png_codec.h"

namespace aven {

// Owns the authority snapshot separately from the callback's borrowed artwork.
// No icon URL, image, title match, or UI index can grant a browser action.
class NativeCommandPresentation {
 public:
  using IconResolver =
      base::RepeatingCallback<SidebarFaviconData(const CommandDecoration&,
                                                 CommandPresentationKind,
                                                 bool badge)>;

  explicit NativeCommandPresentation(bool private_mode = false);
  ~NativeCommandPresentation();

  bool Publish(std::wstring query,
               std::vector<CommandRow> rows,
               std::u16string provider,
               std::optional<CommandDecoration> provider_decoration,
               bool history_unavailable,
               const IconResolver& resolve,
               void* sink,
               CommandPresentationResults results) {
    if (delivering() || !results ||
        (!provider.empty() &&
         (!provider_decoration || provider_decoration->id.empty())))
      return false;
    if (private_mode_) {
      for (auto& row : rows) {
        if (row.decoration)
          row.decoration->saved.clear();
      }
      if (provider_decoration)
        provider_decoration->saved.clear();
    }
    std::vector<OwnedRow> owned;
    owned.reserve(rows.size());
    size_t remaining = 64 * 1024 * 1024;
    for (size_t index = 0; index < rows.size(); ++index) {
      const auto& row = rows[index];
      const auto kind = Kind(row.type);
      const bool local = kind == CommandPresentationKind::kAction ||
                         kind == CommandPresentationKind::kBrowse ||
                         kind == CommandPresentationKind::kFolio;
      if ((row.enabled && !row.decoration && !local) ||
          (local && (row.id.empty() || row.decoration)) ||
          (kind == CommandPresentationKind::kFolio &&
           (private_mode_ || !provider.empty())) ||
          (kind == CommandPresentationKind::kFrequent &&
           (private_mode_ || !query.empty() || !provider.empty() ||
            history_unavailable || row.selected)) ||
          (private_mode_ && (kind == CommandPresentationKind::kHistory ||
                             kind == CommandPresentationKind::kSuggestion)))
        return false;
      OwnedRow item;
      item.id = "row:" + std::to_string(static_cast<int>(kind)) + ":" +
                (row.id.empty()
                     ? "query:" + base::WideToUTF8(query) + ":url:" +
                           (row.decoration ? row.decoration->url.spec() : "") +
                           ":text:" + base::UTF16ToUTF8(row.title)
                     : row.id);
      item.title = base::UTF16ToWide(row.title);
      item.detail = base::UTF16ToWide(row.detail);
      item.action = kind == CommandPresentationKind::kSuggestion
                        ? L"Search"
                        : base::UTF16ToWide(row.action);
      item.kind = kind;
      item.selected = row.selected;
      item.enabled = row.enabled;
      if (row.decoration)
        item.icon = Icon(*row.decoration, kind, false, resolve, remaining);
      item.custom = base::UTF16ToWide(item.icon.custom_icon);
      owned.push_back(std::move(item));
    }
    // Core IDs are unique within a result kind. Refuse malformed duplicates
    // rather than aliasing retained UI rows or the image admission cache.
    std::set<std::string> identities;
    for (const auto& row : owned) {
      if (!identities.insert(row.id).second)
        return false;
    }
    SidebarFaviconData badge;
    std::wstring provider_name = base::UTF16ToWide(provider);
    std::string provider_id;
    if (provider_decoration && !provider.empty()) {
      provider_id = "badge:" + provider_decoration->id;
      badge = Icon(*provider_decoration, CommandPresentationKind::kProvider,
                   true, resolve, remaining);
    }
    const bool same = query_ == query && SameRows(rows_, rows) &&
                      provider_ == provider &&
                      SameDecoration(provider_decoration_, provider_decoration);
    if (!same || ticket_ == 0)
      Advance();
    query_ = std::move(query);
    rows_ = std::move(rows);
    provider_ = std::move(provider);
    provider_decoration_ = std::move(provider_decoration);
    const uint64_t ticket = ticket_;
    std::vector<CommandPresentationRow> display;
    display.reserve(owned.size());
    for (const auto& item : owned) {
      display.push_back({item.id.c_str(), item.kind, item.title.c_str(),
                         item.detail.c_str(), item.action.c_str(),
                         item.selected, item.enabled,
                         DisplayIcon(item.id, item.custom, item.icon, ticket)});
    }
    std::wstring no_custom;
    CommandPresentationProvider provider_display{};
    if (!provider_id.empty()) {
      provider_display.id = provider_id.c_str();
      provider_display.name = provider_name.c_str();
      provider_display.icon =
          DisplayIcon(provider_id, no_custom, badge, ticket);
      const auto& bytes = badge.live.empty() ? badge.saved : badge.live;
      if (provider_color_bytes_ != bytes) {
        provider_color_bytes_ = bytes;
        provider_color_ = Average(bytes);
      }
      if (provider_color_) {
        provider_display.has_color = true;
        provider_display.red = provider_color_->at(0);
        provider_display.green = provider_color_->at(1);
        provider_display.blue = provider_color_->at(2);
      }
    }
    const auto selected = std::ranges::find(rows_, true, &CommandRow::selected);
    const bool can_fill = selected != rows_.end() && selected->enabled &&
                          !selected->completion.empty();
    const auto completion = can_fill ? selected->completion : std::wstring();
    const CommandPresentation presentation{
        ticket,
        display.data(),
        display.size(),
        provider_id.empty() ? nullptr : &provider_display,
        history_unavailable,
        can_fill ? completion.c_str() : nullptr,
        can_fill && selected->preview};
    // The sink may synchronously retire this owner. Everything it borrows is
    // local, and no member is accessed after delivery.
    const auto delivery = delivery_;
    *delivery = true;
    results(sink, presentation);
    // The small gate outlives an owner retired by the synchronous callback.
    *delivery = false;
    return true;
  }

  // A click acts on its displayed row, even if the keyboard selection
  // differs. The caller first validates the ticket against the current rows.
  static bool HasEnabledTarget(const std::vector<CommandRow>& rows,
                               size_t index,
                               bool use_index) {
    if (use_index)
      return index < rows.size() && rows[index].enabled;
    const auto selected = std::ranges::find(rows, true, &CommandRow::selected);
    return selected != rows.end() && selected->enabled;
  }

  bool Matches(
      uint64_t ticket,
      const std::vector<CommandRow>& fresh_rows,
      const std::u16string& fresh_provider,
      const std::optional<CommandDecoration>& fresh_provider_decoration) const {
    return !delivering() && ticket && ticket == ticket_ &&
           SameRows(rows_, fresh_rows) && provider_ == fresh_provider &&
           SameDecoration(provider_decoration_, fresh_provider_decoration);
  }

  void Clear() {
    Advance();
    query_.clear();
    rows_.clear();
    provider_.clear();
    provider_decoration_.reset();
    provider_color_bytes_.clear();
    provider_color_.reset();
  }
  bool delivering() const { return *delivery_; }
  const std::vector<CommandRow>& rows() const { return rows_; }
  const std::wstring& query() const { return query_; }
  uint64_t ticket() const { return ticket_; }

 private:
  struct OwnedRow {
    std::string id;
    std::wstring title, detail, action, custom;
    CommandPresentationKind kind;
    bool selected = false, enabled = false;
    SidebarFaviconData icon;
  };

  static CommandPresentationKind Kind(CommandRowType type) {
    switch (type) {
      case CommandRowType::kProvider:
        return CommandPresentationKind::kProvider;
      case CommandRowType::kNavigation:
        return CommandPresentationKind::kNavigation;
      case CommandRowType::kOpenTab:
        return CommandPresentationKind::kOpenTab;
      case CommandRowType::kClosedTab:
        return CommandPresentationKind::kClosedTab;
      case CommandRowType::kHistory:
        return CommandPresentationKind::kHistory;
      case CommandRowType::kFolio:
        return CommandPresentationKind::kFolio;
      case CommandRowType::kFrequent:
        return CommandPresentationKind::kFrequent;
      case CommandRowType::kAction:
        return CommandPresentationKind::kAction;
      case CommandRowType::kBrowse:
        return CommandPresentationKind::kBrowse;
      case CommandRowType::kSuggestion:
        return CommandPresentationKind::kSuggestion;
    }
  }

  static bool SameDecoration(const std::optional<CommandDecoration>& left,
                             const std::optional<CommandDecoration>& right) {
    if (left.has_value() != right.has_value())
      return false;
    return !left || (left->profile == right->profile && left->id == right->id &&
                     left->tab == right->tab && left->url == right->url);
  }
  static bool SameRows(const std::vector<CommandRow>& left,
                       const std::vector<CommandRow>& right) {
    if (left.size() != right.size())
      return false;
    for (size_t index = 0; index < left.size(); ++index) {
      const auto& a = left[index];
      const auto& b = right[index];
      if (a.id != b.id || a.type != b.type || a.title != b.title ||
          a.detail != b.detail || a.action != b.action ||
          a.selected != b.selected || a.enabled != b.enabled ||
          !SameDecoration(a.decoration, b.decoration))
        return false;
    }
    return true;
  }

  SidebarFaviconData Icon(const CommandDecoration& source,
                          CommandPresentationKind kind,
                          bool badge,
                          const IconResolver& resolve,
                          size_t& remaining) const {
    SidebarFaviconData result;
    if (!resolve.is_null() && (!badge || !source.tab.empty()))
      result = resolve.Run(source, kind, badge);
    if (!private_mode_ && (!badge || !source.tab.empty()) &&
        result.saved.empty())
      result.saved = source.saved;
    if (private_mode_)
      result.saved.clear();
    if (badge || (kind != CommandPresentationKind::kOpenTab &&
                  kind != CommandPresentationKind::kClosedTab))
      result.custom_icon.clear();
    else
      result.custom_icon = source.custom_icon;
    for (auto* bytes : {&result.live, &result.saved}) {
      if (bytes->size() > (1 << 20) || bytes->size() > remaining)
        bytes->clear();
      remaining -= bytes->size();
    }
    return result;
  }

  static SidebarFaviconDisplay DisplayIcon(const std::string& id,
                                           const std::wstring& custom,
                                           const SidebarFaviconData& icon,
                                           uint64_t ticket) {
    return {id.c_str(),
            0,
            ticket,
            custom.c_str(),
            icon.live.data(),
            icon.live.size(),
            icon.saved.data(),
            icon.saved.size()};
  }

  static std::optional<std::array<uint8_t, 3>> Average(
      const std::vector<uint8_t>& bytes) {
    // House live/saved favicons are PNG. Check their dimensions before decode;
    // malformed or unsupported artwork simply keeps the neutral badge.
    constexpr std::array<uint8_t, 8> signature{137, 80, 78, 71, 13, 10, 26, 10};
    const base::span<const uint8_t> input(bytes);
    if (input.size() < 24 || input.size() > (1 << 20) ||
        !std::ranges::equal(input.first<8>(), signature) ||
        base::U32FromBigEndian(input.subspan<12, 4>()) != 0x49484452)
      return std::nullopt;
    const auto width = base::U32FromBigEndian(input.subspan<16, 4>());
    const auto height = base::U32FromBigEndian(input.subspan<20, 4>());
    if (!width || !height || width > 4096 || height > 4096 ||
        static_cast<uint64_t>(width) * height > 16 * 1024 * 1024)
      return std::nullopt;
    const auto bitmap = gfx::PNGCodec::Decode(input);
    if (bitmap.empty())
      return std::nullopt;
    const auto sample = skia::ImageOperations::Resize(
        bitmap, skia::ImageOperations::RESIZE_BEST, 16, 16);
    if (sample.empty())
      return std::nullopt;
    uint64_t alpha = 0, red = 0, green = 0, blue = 0;
    for (int y = 0; y < 16; ++y) {
      for (int x = 0; x < 16; ++x) {
        const auto color = sample.getColor(x, y);
        const uint64_t weight = SkColorGetA(color);
        alpha += weight;
        red += weight * SkColorGetR(color);
        green += weight * SkColorGetG(color);
        blue += weight * SkColorGetB(color);
      }
    }
    if (!alpha)
      return std::nullopt;
    return std::array<uint8_t, 3>{
        static_cast<uint8_t>((red + alpha / 2) / alpha),
        static_cast<uint8_t>((green + alpha / 2) / alpha),
        static_cast<uint8_t>((blue + alpha / 2) / alpha)};
  }

  void Advance() {
    ++ticket_;
    if (!ticket_)
      ++ticket_;
  }

  const bool private_mode_;
  const std::shared_ptr<bool> delivery_ = std::make_shared<bool>(false);
  uint64_t ticket_ = 0;
  std::wstring query_;
  std::vector<CommandRow> rows_;
  std::u16string provider_;
  std::optional<CommandDecoration> provider_decoration_;
  std::vector<uint8_t> provider_color_bytes_;
  std::optional<std::array<uint8_t, 3>> provider_color_;
};

inline NativeCommandPresentation::NativeCommandPresentation(bool private_mode)
    : private_mode_(private_mode) {}

inline NativeCommandPresentation::~NativeCommandPresentation() = default;

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_NATIVE_COMMAND_PRESENTATION_H_
