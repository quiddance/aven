#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_PLAYBACK_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_PLAYBACK_H_

#include <memory>
#include <span>
#include "PageActions.h"

namespace aven::winui {

// Keep each strip and its focused control alive across title, favicon,
// session capability and playback updates. Only the document owns a token.
class SidebarPlayback {
  using Command = PlaybackCommand;
  struct Strip : std::enable_shared_from_this<Strip> {
    uint64_t token;
    void* owner;
    PlaybackAction send;
    StackPanel card;
    Grid details, controls;
    Button source{nullptr}, previous{nullptr}, toggle{nullptr}, next{nullptr},
        mute{nullptr}, title{nullptr}, picture{nullptr}, dismiss{nullptr};
    TextBlock caption;
    bool hovered = false, keyboard = false, expanded = false;
    bool playing = false, muted = false, floating = false;
    std::vector<uint8_t> favicon;
    Microsoft::UI::Dispatching::DispatcherQueueTimer timer{nullptr};

    void Layout(double amount) {
      details.Height(32 * amount);
      details.Opacity(amount);
      if (!amount)
        details.Visibility(Visibility::Collapsed);
    }
    void Reveal() {
      const bool show = hovered || keyboard;
      if (show == expanded)
        return;
      expanded = show;
      details.IsHitTestVisible(show);
      if (show)
        details.Visibility(Visibility::Visible);
      if (timer)
        timer.Stop();
      if (!SidebarAnimationsEnabled()) {
        Layout(show ? 1 : 0);
        return;
      }
      const double initial = details.Opacity();
      const auto start = std::chrono::steady_clock::now();
      timer = card.DispatcherQueue().CreateTimer();
      timer.Interval(std::chrono::milliseconds(16));
      timer.Tick([weak = weak_from_this(), initial, start, show](
                     auto const& clock, auto&&) {
        auto row = weak.lock();
        if (!row || row->timer != clock) {
          clock.Stop();
          return;
        }
        const double t =
            std::min(1.0, std::chrono::duration<double>(
                              std::chrono::steady_clock::now() - start)
                                  .count() /
                              .14);
        const double tail = (1 - t) * (1 - t);
        row->Layout(show ? 1 - (1 - initial) * tail : initial * tail);
        if (t >= 1)
          clock.Stop();
      });
      timer.Start();
    }
    static void Label(const Button& button,
                      const wchar_t* label,
                      const wchar_t* glyph) {
      Name(button, label);
      ToolTipService::SetToolTip(button, box_value(hstring(label)));
      if (glyph)
        button.Content(NamedGlyph(glyph, 15));
    }
    static void Enable(const Button& button, bool enabled) {
      button.IsEnabled(enabled);
      button.Opacity(enabled ? 1 : .35);
    }
    void Build(const SidebarStyle& style) {
      card.Background(style.row_hover());
      card.CornerRadius(Radius(10));
      card.Padding({6, 6, 6, 6});
      card.Children().Append(details);
      card.Children().Append(controls);
      details.Visibility(Visibility::Collapsed);
      Layout(0);
      const auto weak = weak_from_this();
      card.PointerEntered([weak](auto&&, auto&&) {
        if (auto row = weak.lock()) {
          row->hovered = true;
          row->Reveal();
        }
      });
      card.PointerExited([weak](auto&&, auto&&) {
        if (auto row = weak.lock()) {
          row->hovered = false;
          row->Reveal();
        }
      });
      card.GotFocus([weak](auto&&, auto&&) {
        if (auto row = weak.lock()) {
          auto root = row->card.XamlRoot();
          if (!root)
            return;
          auto focus = Input::FocusManager::GetFocusedElement(root)
                           .template try_as<Control>();
          const auto state = focus ? focus.FocusState() : FocusState::Unfocused;
          row->keyboard = state == FocusState::Keyboard ||
                          state == FocusState::Programmatic;
          row->Reveal();
        }
      });
      card.LostFocus([weak](auto&&, auto&&) {
        if (auto row = weak.lock()) {
          row->card.DispatcherQueue().TryEnqueue([weak] {
            if (auto row = weak.lock()) {
              auto root = row->card.XamlRoot();
              if (!root)
                return;
              auto focus = Input::FocusManager::GetFocusedElement(root);
              for (auto button :
                   {row->source, row->previous, row->toggle, row->next,
                    row->mute, row->title, row->picture, row->dismiss})
                if (focus == button)
                  return;
              row->keyboard = false;
              row->Reveal();
            }
          });
        }
      });
      auto add = [&](const Grid& line, const wchar_t* label,
                     const wchar_t* icon, Command action, bool wide = false) {
        ColumnDefinition column;
        column.Width(line == controls || wide
                         ? GridLength{1, GridUnitType::Star}
                         : GridLength{32, GridUnitType::Pixel});
        auto button = style.MakeButton(label, true);
        button.MinWidth(0);
        button.MinHeight(0);
        button.Height(30);
        button.Foreground(style.primary());
        if (wide) {
          button.ClearValue(FrameworkElement::WidthProperty());
          button.HorizontalAlignment(HorizontalAlignment::Stretch);
          button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
          button.Padding({6, 0, 4, 0});
        } else
          button.Width(30);
        if (icon)
          button.Content(NamedGlyph(icon, 15));
        button.Click([weak, action](auto&&, auto&&) {
          auto row = weak.lock();
          if (!row)
            return;
          auto cmd = action;
          if (cmd == Command::kPlay && row->playing)
            cmd = Command::kPause;
          if (cmd == Command::kMute && row->muted)
            cmd = Command::kUnmute;
          if (cmd == Command::kPicture && row->floating)
            cmd = Command::kExitPicture;
          row->send(row->owner, row->token, cmd);
        });
        Grid::SetColumn(button, line.ColumnDefinitions().Size());
        line.ColumnDefinitions().Append(column);
        line.Children().Append(button);
        return button;
      };
      title =
          add(details, L"Switch to Media Tab", nullptr, Command::kReturn, true);
      caption.FontSize(12);
      caption.FontWeight(Windows::UI::Text::FontWeights::Medium());
      caption.TextTrimming(TextTrimming::CharacterEllipsis);
      title.Content(caption);
      picture =
          add(details, L"Picture in Picture", L"pip.enter", Command::kPicture);
      dismiss = add(details, L"Dismiss Media", L"xmark", Command::kDismiss);
      source =
          add(controls, L"Switch to Media Tab", L"globe", Command::kReturn);
      previous = add(controls, L"Previous Track", L"backward.end.fill",
                     Command::kPrevious);
      toggle = add(controls, L"Play", L"play.fill", Command::kPlay);
      next = add(controls, L"Next Track", L"forward.end.fill", Command::kNext);
      mute = add(controls, L"Mute Tab", L"speaker.wave.2.fill", Command::kMute);
    }
    void Update(const PlaybackRow& row) {
      if (caption.Text() != row.title) {
        caption.Text(row.title);
        Label(title, row.title, nullptr);
        Label(source, (std::wstring(L"Switch to ") + row.title).c_str(),
              nullptr);
      }
      std::span<const uint8_t> image(row.favicon, row.favicon_size);
      if (!std::ranges::equal(favicon, image)) {
        favicon.assign(image.begin(), image.end());
        source.Content(PageActions::MediaArtwork(favicon));
      }
      if (playing != row.playing) {
        playing = row.playing;
        Label(toggle, playing ? L"Pause" : L"Play",
              playing ? L"pause.fill" : L"play.fill");
      }
      if (muted != row.muted) {
        muted = row.muted;
        Label(mute, muted ? L"Unmute Tab" : L"Mute Tab",
              muted ? L"speaker.slash.fill" : L"speaker.wave.2.fill");
      }
      if (floating != row.picture) {
        floating = row.picture;
        Label(picture,
              floating ? L"Exit Picture in Picture" : L"Picture in Picture",
              floating ? L"pip" : L"pip.enter");
      }
      Enable(previous, row.previous);
      Enable(toggle, row.toggle);
      Enable(next, row.next);
      Enable(picture, row.video || row.picture);
    }
  };
  std::vector<std::shared_ptr<Strip>> strips_;
  ScrollViewer scroll_;
  StackPanel stack_;

 public:
  SidebarPlayback() {
    scroll_.Visibility(Visibility::Collapsed);
    scroll_.MaxHeight(240);
    scroll_.Margin({12, 4, 12, 6});
    scroll_.HorizontalScrollMode(ScrollMode::Disabled);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    stack_.Spacing(4);
    scroll_.Content(stack_);
  }
  ScrollViewer Root() const { return scroll_; }
  void Update(const SidebarStyle& style,
              void* owner,
              PlaybackAction send,
              std::span<const PlaybackRow> rows) {
    for (size_t i = 0; i < rows.size(); ++i) {
      const auto& row = rows[i];
      while (i < strips_.size() && strips_[i]->token != row.token) {
        stack_.Children().RemoveAt(i);
        strips_.erase(strips_.begin() + i);
      }
      if (i == strips_.size()) {
        auto strip = std::make_shared<Strip>();
        strip->token = row.token;
        strip->Build(style);
        stack_.Children().Append(strip->card);
        strips_.push_back(strip);
      }
      strips_[i]->owner = owner;
      strips_[i]->send = send;
      strips_[i]->Update(row);
    }
    while (strips_.size() > rows.size()) {
      stack_.Children().RemoveAtEnd();
      strips_.pop_back();
    }
    scroll_.Visibility(rows.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
  }
};
}  // namespace aven::winui
#endif
