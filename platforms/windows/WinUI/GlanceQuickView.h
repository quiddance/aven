#ifndef AVEN_WINDOWS_WINUI_GLANCE_QUICK_VIEW_H_
#define AVEN_WINDOWS_WINUI_GLANCE_QUICK_VIEW_H_
#include <memory>
#include "AvenPrompt.h"
#include "../chromium/settings_links_bridge.h"
#include "GlanceWindow.h"
#include "QuickView.h"
namespace aven::winui {
// Owns the existing component, not the Glance window. The real source key is
// checked by its registry on every call; no regular-owner admission is used.
class GlanceQuickView final
    : public std::enable_shared_from_this<GlanceQuickView> {
 public:
  GlanceQuickView(const std::shared_ptr<PinnedGlanceWindow>& source,
                  void* source_context,
                  PinnedGlanceKey key,
                  void* context,
                  GlanceQuickViewCallbacks callbacks)
      : source_(source),
        source_context_(source_context),
        context_(context),
        callbacks_(callbacks),
        // Retain the same live brushes updated by the parent on theme changes.
        view_(source->QuickViewStyle(), key.window),
        permission_(source->QuickViewStyle()) {
    key_.source = key;
    view_.BindGlancePermission(permission_.Anchor());
  }
  ~GlanceQuickView() { Close(); }
  Microsoft::UI::Xaml::XamlRoot QuitRoot() const {
    const auto source = source_.lock();
    return SourceCurrent() && !dialog_ && !prompt_ && source
               ? source->QuickViewRoot()
               : nullptr;
  }
  void* SourceContext() const { return source_context_; }
  GlanceQuickViewKey Key() const { return key_; }
  PinnedGlanceKey SourceKey() const { return key_.source; }
  bool SourceCurrent() const {
    const auto source = source_.lock();
    return source && source->Matches(source_context_, key_.source) &&
           IsWindow(key_.source.window);
  }
  bool Matches(void* context, GlanceQuickViewKey key) const {
    return context && context == context_ && key == key_ && key.view.window &&
           SourceCurrent();
  }
  GlanceQuickViewKey Open(uint64_t generation,
                          const RECT& source,
                          const POINT* origin) {
    const auto parent = source_.lock();
    RECT current{};
    if (!SourceCurrent() || !generation || !callbacks_.request_close ||
        !callbacks_.request_promote || !callbacks_.prompt_result ||
        !parent->Viewport(&current) || !EqualRect(&source, &current) ||
        !parent->SetQuickViewPresented(true))
      return {};
    const auto window = view_.Open(
        this,
        +[](void* value) {
          auto* self = static_cast<GlanceQuickView*>(value);
          const auto keep = self->shared_from_this();
          if (self->SourceCurrent())
            self->callbacks_.request_close(self->context_, self->key_);
        },
        source, true, true, origin);
    if (!window || !SourceCurrent()) {
      Close();
      return {};
    }
    key_.view = {key_.source.window, window, generation};
    view_.BindPromotion(
        this, +[](void* value) {
          auto* self = static_cast<GlanceQuickView*>(value);
          const auto keep = self->shared_from_this();
          if (self->SourceCurrent())
            self->callbacks_.request_promote(self->context_, self->key_);
        });
    return key_;
  }
  bool Layout(RECT* viewport) {
    const auto parent = source_.lock();
    RECT source{};
    if (!SourceCurrent() || !viewport || !parent->Viewport(&source))
      return false;
    view_.Position(source);
    return view_.Viewport(key_.view.window, *viewport);
  }
  bool Frame(PinnedQuickViewMotionFrame frame) {
    return SourceCurrent() && view_.Frame(frame);
  }
  bool Suspend(bool value) {
    return SourceCurrent() && view_.SetPromptPresentedWithoutActivation(value);
  }
  bool Settle() { return SourceCurrent() && view_.SettleMotion(); }
  bool Update(PinnedQuickViewDisplay display) {
    if (!SourceCurrent())
      return false;
    view_.SetOrigin(display.origin ? display.origin : L"Quick View");
    view_.UpdatePromotion(display.can_promote,
                          display.error ? display.error : L"");
    return true;
  }
  bool SetPermission(ShortcutRouteKey key,
                     const SitePermissionDisplay* display,
                     bool auto_open,
                     GlancePermissionCallback reply) {
    if (dialog_ || prompt_ || !SourceCurrent())
      display = nullptr;
    const bool result = permission_.Update(key, display, auto_open, reply);
    view_.UpdatePermissionInset();
    return result;
  }
  bool Prompt(uint64_t token, bool reload) {
    if (!SourceCurrent())
      return false;
    if (!token) {
      if (dialog_) {
        cancelled_ = true;
        dialog_.Hide();
      }
      return true;
    }
    const auto parent = source_.lock();
    if (dialog_ || prompt_ || !parent || !parent->QuickViewRoot() ||
        !view_.SetPromptPresentedWithoutActivation(true))
      return false;
    prompt_ = token;
    cancelled_ = false;
    try {
      ContentDialog dialog;
      dialog.XamlRoot(parent->QuickViewRoot());
      dialog.Title(box_value(L"This page may have unsaved changes."));
      winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
      dialog.PrimaryButtonText(reload ? L"Reload" : L"Leave Page");
      dialog.CloseButtonText(L"Stay on Page");
      dialog.DefaultButton(ContentDialogButton::Close);
      dialog_ = dialog;
      const auto weak = weak_from_this();
      auto result = dialog.ShowAsync();
      result.Completed([weak, token](const auto& complete, auto status) {
        const auto self = weak.lock();
        if (!self || self->prompt_ != token)
          return;
        bool allowed = false;
        try {
          allowed = status == Windows::Foundation::AsyncStatus::Completed &&
                    complete.GetResults() == ContentDialogResult::Primary;
        } catch (const hresult_error&) {
        }
        allowed &= !self->cancelled_ && self->SourceCurrent();
        self->dialog_ = nullptr;
        self->prompt_ = 0;
        const auto callbacks = self->callbacks_;
        const auto context = self->context_;
        const auto key = self->key_;
        if (self->SourceCurrent())
          self->view_.SetPromptPresentedWithoutActivation(false);
        if (callbacks.prompt_result)
          callbacks.prompt_result(context, key, token, allowed);
      });
      return true;
    } catch (const hresult_error&) {
      prompt_ = 0;
      dialog_ = nullptr;
      view_.SetPromptPresentedWithoutActivation(false);
      return false;
    }
  }
  void Close() {
    callbacks_ = {};
    context_ = nullptr;
    prompt_ = 0;
    if (auto dialog = std::exchange(dialog_, nullptr))
      dialog.Hide();
    view_.ClosePinned();
    if (auto source = source_.lock();
        source && source->Matches(source_context_, key_.source))
      source->SetQuickViewPresented(false);
    key_.view = {};
  }

 private:
  std::weak_ptr<PinnedGlanceWindow> source_;
  void* source_context_;
  void* context_;
  GlanceQuickViewCallbacks callbacks_;
  GlanceQuickViewKey key_{};
  QuickView view_;
  GlancePermission permission_;
  ContentDialog dialog_{nullptr};
  uint64_t prompt_ = 0;
  bool cancelled_ = false;
};
}  // namespace aven::winui
#endif
