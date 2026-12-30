#ifndef AVEN_WINDOWS_WINUI_FOLIO_CANVAS_H_
#define AVEN_WINDOWS_WINUI_FOLIO_CANVAS_H_

#include <windows.h>
#include <commctrl.h>
#include <imm.h>
#include <shellapi.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.Collections.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <deque>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

#include "../chromium/folio_bridge.h"
#include "../chromium/pinned_library_bridge.h"
#include "FolioDrop.h"
#include "FolioImages.h"
#include "FolioLinkPoster.h"
#include <atomic>
#include "FolioSurface.h"

#pragma comment(lib, "shell32.lib")

#pragma comment(lib, "imm32.lib")

namespace aven::winui {

// The panel owns the pane. A callback can synchronously retire the panel
// (even from SetFocus), so each dispatch pins only this attachment. A retired
// attachment can never acquire the next pane or submit another operation.
class FolioCanvas {
 public:
  using WorldPoint = std::array<double, 2>;

 private:
  struct Session : std::enable_shared_from_this<Session> {
    using Json = winrt::Windows::Data::Json::JsonObject;
    enum class Drag {
      kNone,
      kObject,
      kTransform,
      kHand,
      kText,
      kConnection,
      kPinch
    };

    Session(const FolioApi& api,
            AvenCoreFolio pane,
            std::function<void(uint32_t)> edited,
            std::function<void()> back,
            std::function<void(bool)> tab)
        : api(api),
          pane(pane),
          edited(std::move(edited)),
          back(std::move(back)),
          tab(std::move(tab)) {}

    const FolioApi api;
    AvenCoreFolio pane;
    std::function<void(uint32_t)> edited;
    std::function<void()> back;
    std::function<void(bool)> tab;
    std::function<void()> activate_pane;
    std::function<bool(bool)> focus_formatting;
    std::function<bool()> formatting_focused;
    std::function<bool(WPARAM)> toggle_style;
    std::function<bool(WPARAM)> claims_shortcut;
    std::function<bool(WPARAM, bool)> shortcut;
    std::function<bool()> paste_image;
    std::function<bool()> edit_image;
    std::function<void(std::wstring, WorldPoint)> drop_image;
    FolioDrop drops;
    std::function<bool(FolioDrop::Payload, WorldPoint)> drop_bytes;
    std::function<bool()> accepts_drop;
    FolioLinkActions links{};
    void* link_context = nullptr;
    bool highlighting = false;
    uint64_t pending = 0;
    std::function<bool()> cancel_image;
    std::function<void(Session&)> deferred;
    static constexpr UINT kResumeDrop = WM_APP + 0x26A;
    WorldPoint drop_point{};
    std::string destination;
    HWND window = nullptr;
    std::optional<FolioSurface> surface;
    std::shared_ptr<FolioImages::Prepared> preview_image;
    FolioEvent tool = FolioSelect;
    bool smooth = false;
    std::optional<POINT> hover;
    uint32_t preview = 0;
    double style_preview = 0;
    Drag drag = Drag::kNone;
    POINT last{}, second{};
    std::optional<POINT> copy_start;
    std::optional<POINT> hold_origin;
    bool recognized = false;
    UINT_PTR pencil_timer = 0;
    ULONGLONG morph_start = 0;
    UINT32 first_id = 0, second_id = 0;
    bool middle = false, space = false;
    bool painting = false;

    static bool Down(int key) { return GetKeyState(key) < 0; }

    static POINT Point(LPARAM position) {
      return {static_cast<short>(LOWORD(position)),
              static_cast<short>(HIWORD(position))};
    }

    bool Ready() const {
      return pane && window && surface && surface->scale() &&
             IsWindowVisible(window) && IsWindowEnabled(window);
    }

    void Redraw() const {
      if (window && surface)
        InvalidateRect(window, nullptr, FALSE);
    }

    bool CancelDrop() {
      const bool link = std::exchange(pending, 0) != 0;
      destination.clear();
      deferred = {};
      return (cancel_image && cancel_image()) || link;
    }

    bool Navigating() const {
      // A first touch can still turn into a pinch. A single-contact edit
      // cancels the drop at commit, before the posted resume can run.
      return drag == Drag::kHand || drag == Drag::kPinch ||
             (first_id && (drag == Drag::kObject || drag == Drag::kTransform));
    }

    void Notify(uint32_t result, bool preserve_drop = false) {
      // A late response must not replace a newer edit or selection.
      if (!preserve_drop)
        CancelDrop();
      Redraw();
      if (pane && edited)
        edited(result);
    }

    uint32_t Edit(FolioEvent event,
                  double factor = 1,
                  double x = 0,
                  double y = 0,
                  const std::string* value = nullptr) {
      const auto* bytes =
          value ? reinterpret_cast<const uint8_t*>(value->c_str()) : nullptr;
      return pane ? api.edit(pane, event, x, y, factor, bytes,
                             value ? static_cast<intptr_t>(value->size()) : 0)
                  : 0;
    }

    bool Paint() {
      if (!surface || painting)
        return false;
      painting = true;
      const auto image = std::exchange(preview_image, {});
      FolioImages::Painting using_image(image.get());
      // A flip-model Direct3D surface owns the client pixels. Supply the
      // native highlight only for this presentation, never in the drawing.
      const auto child = window;
      constexpr wchar_t prop[] = L"Aven.FolioDropAccent";
      const bool marked =
          highlighting && child &&
          SetPropW(child, prop,
                   reinterpret_cast<HANDLE>(
                       static_cast<uintptr_t>(GetSysColor(COLOR_HIGHLIGHT)) |
                       (static_cast<uintptr_t>(std::clamp(
                            MulDiv(3, GetDpiForWindow(child), 96), 2, 12))
                        << 24)));
      const bool ok = surface->Paint();
      if (marked)
        RemovePropW(child, prop);
      if (ok && api.images() && api.images_pending(pane))
        Redraw();
      painting = false;
      if (ok && editor)
        PositionCaret();
      return ok;
    }

    bool Place(RECT bounds) {
      RECT parent{};
      if (!pane || !window || !GetClientRect(GetParent(window), &parent) ||
          bounds.left < 0 || bounds.top < 0 || bounds.right > parent.right ||
          bounds.bottom > parent.bottom || bounds.right - bounds.left < 2 ||
          bounds.bottom - bounds.top < 2) {
        Hide();
        return false;
      }
      if (!SetWindowPos(window, HWND_TOP, bounds.left, bounds.top,
                        bounds.right - bounds.left, bounds.bottom - bounds.top,
                        SWP_NOACTIVATE | SWP_SHOWWINDOW) ||
          !pane || !window)
        return false;
      if (!surface) {
        surface.emplace(pane, window, api.paint_windows, api.detach, api.edit);
        if (api.images() &&
            (!api.set_image_decoder(pane, FolioImages::Decoder) ||
             (api.links() && !api.set_link_poster(pane, FolioLinkPoster)))) {
          Hide();
          return false;
        }
      }
      if (Paint())
        return true;
      Hide();
      return false;
    }

    void Hide() {
      CancelDrop();
      highlighting = false;
      Cancel();
      Disarm();
      ClearPreview();
      EndText();
      surface.reset();
      preview_image.reset();
      space = false;
      if (window)
        ShowWindow(window, SW_HIDE);
    }

    void Detach() {
      drops.Detach();
      Hide();
      pane = nullptr;
      if (auto child = std::exchange(window, nullptr)) {
        RemovePropW(child, L"Aven.FolioCanvas");
        RemoveWindowSubclass(child, Procedure, 1);
        DestroyWindow(child);
      }
    }

    void StopPencilTimer() {
      if (pencil_timer && window)
        KillTimer(window, pencil_timer);
      pencil_timer = 0;
    }

    void ResetDraft() {
      StopPencilTimer();
      hold_origin.reset();
      recognized = false;
      copy_start.reset();
    }

    void Release() {
      ResetDraft();
      first_id = second_id = 0;
      drag = Drag::kNone;
      if (window && deferred && !PostMessageW(window, kResumeDrop, 0, 0))
        CancelDrop();
      middle = false;
      if (window && GetCapture() == window)
        ReleaseCapture();
    }

    void Cancel() {
      if (drag == Drag::kNone)
        return;
      if (drag == Drag::kObject || drag == Drag::kTransform)
        Edit(FolioCancel);
      Release();
      Redraw();
    }

    void Leave() {
      if (!hover)
        return;
      hover.reset();
      Edit(FolioConnectionHover, 0);
      Redraw();
    }

    void Hover(POINT pt) {
      if (tool != FolioArmConnection || !Ready() || drag != Drag::kNone ||
          (hover && hover->x == pt.x && hover->y == pt.y))
        return;
      if (!hover) {
        TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
        TrackMouseEvent(&track);
      }
      // Keep pointer traffic off the JSON/status and layout paths. Multiple
      // moves can share one WM_PAINT without losing the latest endpoint.
      hover = pt;
      surface->Pointer(FolioConnectionHover, pt.x, pt.y);
      Redraw();
    }

    void RefreshHover() {
      // Canvas stores the target in world coordinates. Re-project a still
      // pointer after navigation even if no new mouse message arrives.
      if (hover && Ready())
        surface->Pointer(FolioConnectionHover, hover->x, hover->y);
    }

    void Disarm() {
      if (tool != FolioArmConnection)
        return;
      tool = FolioSelect;
      hover.reset();
      Edit(FolioCancel);
    }

    static uint32_t Selection(const Json& status) {
      if (!status.HasKey(L"selection") ||
          status.GetNamedValue(L"selection").ValueType() !=
              winrt::Windows::Data::Json::JsonValueType::Number)
        return 0;
      const auto value = status.GetNamedNumber(L"selection");
      return value > 0 && value <= UINT32_MAX ? static_cast<uint32_t>(value)
                                              : 0;
    }

    static uint32_t SelectedLink(const Json& info) {
      if (!info)
        return 0;
      const auto status = info.GetNamedObject(L"status");
      if (!status.HasKey(L"link") ||
          status.GetNamedValue(L"link").ValueType() !=
              winrt::Windows::Data::Json::JsonValueType::Object)
        return 0;
      return Selection(status);
    }

    void ClearPreview() {
      if (const auto id = std::exchange(style_preview, 0.)) {
        Edit(FolioPreviewStyle, 1, 0, id);
        Redraw();
      }
      if (const auto id = std::exchange(preview, 0u)) {
        Edit(FolioConnectionPreview, 1, 0, id);
        Redraw();
      }
    }

    bool ConnectionStyle(uint32_t id, const std::string& json, bool temporary) {
      if (!id)
        return false;
      if (temporary && json.empty()) {
        if (preview == id)
          ClearPreview();
        return true;
      }
      if (!Ready() || tool != FolioSelect || editor || drag != Drag::kNone ||
          json.empty() || (preview != id && SelectedLink(Info()) != id))
        return false;
      const auto result =
          Edit(temporary ? FolioConnectionPreview : FolioConnectionStyle, 1, 0,
               id, &json);
      if (!result)
        ClearPreview();
      else
        preview = temporary ? id : 0;
      if (temporary)
        Redraw();
      else
        Notify(result);
      return result != 0;
    }

    void Tool(FolioEvent event) {
      if (event != FolioSelect && event != FolioPan &&
          (event < FolioPlaceNote || event > FolioArrow))
        return;
      Cancel();
      Disarm();
      ClearPreview();
      EndText();
      const bool navigation =
          event == FolioPan || (tool == FolioPan && event == FolioSelect);
      tool = event;
      Notify(1, navigation);
    }

    bool PreviewStyle(double id, const std::string& json) {
      if (id <= 0 || !pane ||
          (!json.empty() && (!Ready() || tool != FolioSelect || composing ||
                             drag != Drag::kNone)))
        return false;
      // Canvas holds the draft outside its document history. Keep the
      // inspector's saved style until a single FolioFormat commits it.
      const auto result =
          Edit(FolioPreviewStyle, 1, 0, id, json.empty() ? nullptr : &json);
      if (result)
        style_preview = json.empty() ? 0 : id;
      Redraw();
      return result != 0;
    }

    bool Format(double x, double y, const std::string& json) {
      if (!Ready() || composing || drag != Drag::kNone || json.empty() ||
          tool == FolioArmConnection)
        return false;
      const auto result = Edit(FolioFormat, 1, x, y, &json);
      if (result)
        style_preview = 0;
      if (editor && (result == 2 || result == 4)) {
        Remember(undo);
        redo.clear();
        Selection(from, to, false);
      }
      Notify(result);
      return result != 0;
    }

    bool ZoomKey(WPARAM key) {
      if (!Ready() || !Down(VK_CONTROL) || Down(VK_MENU) ||
          drag != Drag::kNone || composing)
        return false;
      if (key == '0' || key == VK_NUMPAD0) {
        const auto result = Edit(FolioSetZoom);
        RefreshHover();
        Notify(result, true);
        return true;
      }
      const bool plus = key == VK_OEM_PLUS || key == VK_ADD;
      if (!plus && key != VK_OEM_MINUS && key != VK_SUBTRACT)
        return false;
      RECT bounds{};
      if (GetClientRect(window, &bounds)) {
        const auto result = surface->Pointer(
            FolioZoom, bounds.right * .5, bounds.bottom * .5, plus ? 1.25 : .8);
        RefreshHover();
        Notify(result, true);
      }
      return true;
    }

    bool StyleKey(WPARAM key, LPARAM flags) {
      if (!toggle_style || !Down(VK_CONTROL) || Down(VK_MENU) ||
          (Down(VK_SHIFT) ? key != 'X'
                          : (key != 'B' && key != 'I' && key != 'U')))
        return false;
      return (flags & (1L << 30)) || toggle_style(key);
    }

    bool Invoke(FolioEvent event, double factor) {
      if (!Ready() || composing)
        return false;
      if (event == FolioArmConnection) {
        const auto info = Info();
        if (!info ||
            info.GetNamedObject(L"status").GetNamedNumber(L"count", 0) < 2)
          return false;
      }
      Cancel();
      ClearPreview();
      EndText();
      if (!Ready())
        return false;
      uint32_t result = 0;
      if (event == FolioUndo || event == FolioRedo) {
        const auto info = Info();
        if (info && !info.GetNamedObject(L"status").GetNamedBoolean(
                        event == FolioUndo ? L"canUndo" : L"canRedo", false))
          return false;
      }
      // Re-arming only changes the route. Canvas retains the source,
      // including an explicitly picked socket, until commit or cancellation.
      if (event == FolioArmConnection) {
        result = Edit(event, factor);
        if (result) {
          smooth = factor != 0;
          tool = FolioArmConnection;
        }
      } else if (event == FolioZoom) {
        RECT bounds{};
        if (GetClientRect(window, &bounds))
          result = surface->Pointer(event, bounds.right * .5,
                                    bounds.bottom * .5, factor);
      } else {
        if (event != FolioFit && event != FolioSetZoom &&
            event != FolioRecenter && event != FolioPan && event != FolioGrid)
          Disarm();
        result = Edit(event, factor);
      }
      if (event != FolioArmConnection && event != FolioGrid)
        RefreshHover();
      Notify(result, event == FolioPan || event == FolioZoom ||
                         event == FolioFit || event == FolioSetZoom ||
                         event == FolioRecenter);
      return result != 0;
    }

    void ConnectAt(POINT pt) {
      const auto result = surface->Pointer(FolioConnect, pt.x, pt.y);
      // Canvas reports transient for both a miss and a first endpoint.
      // A pending save is still a completed connection in this document.
      if (result == 2 || result == 4) {
        tool = FolioSelect;
        hover.reset();
      }
      Notify(result);
    }

    void Begin(POINT pt, UINT32 id, bool hand, bool twice) {
      if (!Ready() || composing || drag != Drag::kNone ||
          (GetCapture() && GetCapture() != window))
        return;
      ClearPreview();
      const bool pan = hand || tool == FolioPan || space;
      const bool text = editor && !pan && SelectText(pt, twice ? 2 : 1);
      if (text) {
        SetFocus(editor);
      } else {
        EndText();
        if (!Ready())
          return;
        SetFocus(window);
      }
      if (!Ready())
        return;
      if (tool == FolioArmConnection) {
        if (!pan && !Down(VK_SHIFT)) {
          if (!id) {
            ConnectAt(pt);
          } else {
            // The first contact may become a pinch. Even the very first
            // endpoint must stay untouched until a single pointer lifts.
            Leave();
            first_id = id;
            last = pt;
            drag = Drag::kConnection;
          }
          return;
        }
        Leave();
      }
      if (!id) {
        SetCapture(window);
        if (!Ready() || GetCapture() != window)
          return;
      }
      middle = hand;
      first_id = id;
      last = pt;
      if (text) {
        drag = Drag::kText;
      } else if (pan) {
        drag = Drag::kHand;
      } else if (tool == FolioSelect && !Down(VK_CONTROL) &&
                 surface->Pointer(FolioBeginTransform, pt.x, pt.y) == 3) {
        drag = Drag::kTransform;
      } else if (Down(VK_SHIFT)) {
        drag = Drag::kHand;
      } else {
        const bool additive = tool == FolioSelect && Down(VK_CONTROL);
        uint32_t result = surface->Pointer(
            tool, pt.x, pt.y, tool == FolioSelect && !additive ? 0 : 1);
        if (result == 3)
          drag = Drag::kObject;
        else
          Release();
        const bool alt = Down(VK_MENU);
        if (tool == FolioSelect && !additive && result && (twice || alt)) {
          const auto info = Info();
          if (SelectedLink(info)) {
            // Select starts a tentative segment, bend, label or endpoint
            // drag. Discard it before asking Canvas to hit-test the bend.
            Cancel();
            if (!Ready())
              return;
            result = surface->Pointer(FolioBend, pt.x, pt.y, alt ? 2 : 3);
          } else if (alt && result == 3) {
            // Latch Alt at press. Empty-space marquees and transform handles
            // keep their own gestures even when the modifier is held.
            if (!info ||
                !info.GetNamedObject(L"status").HasKey(L"movingObjects")) {
              Cancel();
              result = 0;
            } else if (info.GetNamedObject(L"status").GetNamedBoolean(
                           L"movingObjects")) {
              copy_start = pt;
            }
          } else if (twice) {
            Cancel();
            if (!Ready() || OpenLink())
              return;
            if (edit_image && info &&
                info.GetNamedObject(L"status").GetNamedBoolean(L"movingObjects",
                                                               false)) {
              Notify(result);
              if (!Ready() || edit_image())
                return;
            }
            BeginText();
          }
        }
        Notify(result, Navigating());
      }
    }

    void StartPencilTimer(UINT interval) {
      // KillTimer leaves queued WM_TIMER messages in place. A fresh ID
      // keeps an old hold from recognizing the next stroke or its next leg.
      static thread_local UINT_PTR serial = 0;
      const auto id = ++serial;
      pencil_timer = SetTimer(window, id, interval, nullptr) ? id : 0;
    }

    uint32_t DrawPencil(POINT pt) {
      // Measure from a fixed point so gradual drift restarts the hold.
      if (hold_origin &&
          std::hypot(pt.x - hold_origin->x, pt.y - hold_origin->y) <=
              4 * surface->scale())
        return recognized ? 1 : surface->Pointer(FolioMove, pt.x, pt.y);
      StopPencilTimer();
      recognized = false;
      hold_origin = pt;
      const auto result = surface->Pointer(FolioMove, pt.x, pt.y);
      if (result)
        StartPencilTimer(600);
      return result;
    }

    void PencilTick() {
      if (!Ready() || drag != Drag::kObject || tool != FolioPen ||
          (!first_id && GetCapture() != window)) {
        StopPencilTimer();
        Cancel();
        return;
      }
      if (!recognized) {
        StopPencilTimer();
        if (Edit(FolioRecognize) != 3)
          return;
        recognized = true;
        // Canvas already shows the fitted vector. Only rewind the preview
        // when animation is enabled and a clock is available to finish it.
        BOOL animate = FALSE;
        if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0) &&
            animate) {
          morph_start = GetTickCount64();
          StartPencilTimer(16);
          if (pencil_timer && Edit(FolioMorph, 0) != 3)
            StopPencilTimer();
        }
      } else {
        const double t = std::min(1., (GetTickCount64() - morph_start) / 180.);
        const double eased = 1 - (1 - t) * (1 - t) * (1 - t);
        if (Edit(FolioMorph, eased) != 3 || t >= 1)
          StopPencilTimer();
      }
      Redraw();
    }

    void Move(POINT pt) {
      if (drag == Drag::kNone || (pt.x == last.x && pt.y == last.y))
        return;
      if (!Ready() || (!first_id && GetCapture() != window)) {
        Cancel();
        return;
      }
      uint32_t result = 1;
      if (drag == Drag::kText) {
        SelectText(pt, 1, true);
      } else if (drag == Drag::kHand) {
        result = surface->Pointer(FolioPan, pt.x - last.x, pt.y - last.y);
      } else if (drag == Drag::kTransform) {
        result = surface->Pointer(FolioMoveTransform, pt.x, pt.y,
                                  Down(VK_SHIFT) + 2 * Down(VK_MENU));
      } else if (tool == FolioPen) {
        result = DrawPencil(pt);
      } else {
        if (copy_start) {
          const auto start = *copy_start;
          if (std::hypot(pt.x - start.x, pt.y - start.y) < 3 * surface->scale())
            return;
          if (surface->Pointer(FolioBeginCopy, start.x, start.y) != 3) {
            // Never fall back to moving the originals on a refused copy.
            Cancel();
            Notify(1);
            return;
          }
          copy_start.reset();
        }
        result = surface->Pointer(FolioMove, pt.x, pt.y);
      }
      last = pt;
      if (!result) {
        Cancel();
        Notify(0);
        return;
      }
      Redraw();
    }

    void Finish(POINT pt) {
      Move(pt);
      if (!Ready()) {
        Cancel();
        return;
      }
      const auto before = drag;
      const bool converted = recognized;
      Release();
      if (before == Drag::kText)
        Notify(1);
      if (before != Drag::kObject && before != Drag::kTransform)
        return;
      const auto result = Edit(FolioCommit);
      const bool edit_text = tool == FolioPlaceNote || tool == FolioPlaceText;
      if (tool != FolioPen || converted)
        tool = FolioSelect;
      if (edit_text && (result == 2 || result == 4))
        BeginText();
      Notify(result);
    }

    void EndPointer() {
      const bool zoomed = drag == Drag::kPinch;
      Cancel();
      if (zoomed)
        Notify(1, true);
    }

    // Touch and pen receive implicit pointer capture. A second touch
    // cancels the tentative mark before any two-finger navigation.
    void Pointer(UINT message, WPARAM key, LPARAM position) {
      const auto id = GET_POINTERID_WPARAM(key);
      POINT pt = Point(position);
      if (IS_POINTER_CANCELED_WPARAM(key) || !ScreenToClient(window, &pt)) {
        if (id == first_id || id == second_id)
          EndPointer();
        return;
      }
      if (message == WM_POINTERUPDATE && drag == Drag::kNone &&
          !IS_POINTER_INCONTACT_WPARAM(key)) {
        Hover(pt);
        return;
      }
      if (message == WM_POINTERDOWN) {
        if (drag == Drag::kNone) {
          Begin(pt, id, false, false);
        } else if (first_id && id != first_id && !second_id) {
          if (drag == Drag::kObject || drag == Drag::kTransform)
            Edit(FolioCancel);
          ResetDraft();
          drag = Drag::kPinch;
          second = pt;
          second_id = id;
          Redraw();
        }
        return;
      }
      if (id != first_id && id != second_id)
        return;
      if (drag == Drag::kConnection) {
        if (message == WM_POINTERUP) {
          Release();
          RECT bounds{};
          if (Ready() && tool == FolioArmConnection &&
              GetClientRect(window, &bounds) && PtInRect(&bounds, pt))
            ConnectAt(pt);
        } else {
          last = pt;
        }
        return;
      }
      if (drag == Drag::kPinch) {
        if (message == WM_POINTERUP || !Ready()) {
          EndPointer();
          return;
        }
        const auto center = [&] {
          return POINT{(last.x + second.x) / 2, (last.y + second.y) / 2};
        };
        const auto span = [&] {
          return std::hypot(last.x - second.x, last.y - second.y);
        };
        const auto start = center();
        const auto distance = span();
        (id == first_id ? last : second) = pt;
        const auto end = center();
        surface->Pointer(FolioPan, end.x - start.x, end.y - start.y);
        if (distance > 1 && span() > 1)
          surface->Pointer(FolioZoom, end.x, end.y, span() / distance);
        Redraw();
      } else if (message == WM_POINTERUP) {
        Finish(pt);
      } else {
        Move(pt);
      }
    }

    void Wheel(UINT message, WPARAM key, LPARAM position) {
      POINT pt = Point(position);
      if (!Ready() || drag != Drag::kNone || composing ||
          !ScreenToClient(window, &pt))
        return;
      const double delta = GET_WHEEL_DELTA_WPARAM(key) / double(WHEEL_DELTA);
      if (message == WM_MOUSEHWHEEL || Down(VK_SHIFT)) {
        Edit(FolioPan, 1, delta * (message == WM_MOUSEHWHEEL ? -36 : 36), 0);
        RefreshHover();
        Redraw();
      } else {
        const auto result =
            surface->Pointer(FolioZoom, pt.x, pt.y, std::pow(1.15, delta));
        RefreshHover();
        Notify(result, true);
      }
    }

    // EDIT is the keyboard, clipboard, IME and accessibility client. An
    // empty region keeps Windows from drawing a second set of glyphs. Eidos
    // renders text, composition, wrapping and selection exactly once.
    HWND editor = nullptr;
    HWND cursor = nullptr;
    bool composing = false, applying = false, committed_ime = false;
    size_t anchor = 0, anchor_end = 0, from = 0, to = 0;
    uint32_t object = 0;
    struct TextSpan {
      size_t start, end;
    };
    std::deque<TextSpan> undo, redo;
    void Remember(std::deque<TextSpan>& spans) {
      // Content and style history live in Canvas. Keep only this editor's
      // selection offsets, bounded to the same depth as the native document.
      if (spans.size() >= 64)
        spans.pop_front();
      spans.push_back({from, to});
    }
    bool typing = false;
    std::wstring value;
    double frame[5]{}, angle = 0;
    static constexpr UINT kFinish = WM_APP + 4;
    static constexpr int kTextLimit = 1024 * 1024;

    static std::wstring WindowsText(std::wstring_view text) {
      std::wstring native;
      for (auto c : text) {
        if (c == L'\n' && (native.empty() || native.back() != L'\r'))
          native += L'\r';
        native += c;
      }
      return native;
    }

    static std::wstring Text(std::wstring_view native) {
      std::wstring text;
      for (size_t i = 0; i < native.size(); ++i) {
        if (native[i] != L'\r' || i + 1 == native.size() ||
            native[i + 1] != L'\n')
          text += native[i];
      }
      return text;
    }

    // Refuse isolated UTF-16 halves, including the intermediate EN_CHANGE
    // some keyboard layouts produce before the low surrogate arrives.
    static std::optional<std::string> Utf8(std::wstring_view text) {
      if (text.empty())
        return std::string();
      const auto size = static_cast<int>(text.size());
      const auto bytes =
          WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.data(), size,
                              nullptr, 0, nullptr, nullptr);
      if (!bytes)
        return std::nullopt;
      std::string result(bytes, '\0');
      if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.data(), size,
                              result.data(), bytes, nullptr, nullptr) != bytes)
        return std::nullopt;
      return result;
    }

    Json Info() {
      std::unique_ptr<char, decltype(api.dispose)> raw(
          pane ? api.info(pane) : nullptr, api.dispose);
      return raw ? Json::Parse(winrt::to_hstring(std::string_view(raw.get())))
                 : Json(nullptr);
    }

    bool Frame(const Json& info) {
      if (!info || !info.HasKey(L"textFrame"))
        return false;
      const auto box = info.GetNamedArray(L"textFrame");
      if (box.Size() != 5)
        return false;
      for (uint32_t i = 0; i < 5; ++i) {
        frame[i] = box.GetNumberAt(i);
        if (!std::isfinite(frame[i]))
          return false;
      }
      const auto status = info.GetNamedObject(L"status");
      angle = status.HasKey(L"angle") &&
                      status.GetNamedValue(L"angle").ValueType() ==
                          winrt::Windows::Data::Json::JsonValueType::Number
                  ? status.GetNamedNumber(L"angle")
                  : 0;
      return frame[2] > 0 && frame[3] > 0 && std::isfinite(angle);
    }

    // Canvas text hit points are measured in the unrotated inset box.
    bool SelectText(POINT pt, size_t clicks, bool extend = false) {
      if (!editor || !Ready() || composing)
        return false;
      const auto scale = surface->scale();
      const double x = pt.x / scale - frame[0] - frame[2] / 2;
      const double y = pt.y / scale - frame[1] - frame[3] / 2;
      const auto u = frame[2] / 2 + std::cos(angle) * x + std::sin(angle) * y;
      const auto v = frame[3] / 2 - std::sin(angle) * x + std::cos(angle) * y;
      if (!extend && (u < 0 || v < 0 || u > frame[2] || v > frame[3]))
        return false;
      size_t hit[3]{};
      if (!api.text_hit(pane, u, v, clicks, hit) || hit[0] > value.size() ||
          hit[1] > value.size() - hit[0])
        return false;
      const auto end = hit[0] + hit[1];
      if (!extend) {
        if (Down(VK_SHIFT))
          anchor = anchor_end = hit[0] < from ? to : from;
        else {
          anchor = hit[0];
          anchor_end = end;
        }
      }
      const auto start = std::min(anchor, hit[0]);
      const auto stop = std::max(anchor_end, end);
      const auto offset = [this](size_t i) {
        return WindowsText(std::wstring_view(value).substr(0, i)).size();
      };
      SendMessageW(editor, EM_SETSEL, offset(start), offset(stop));
      Selection(start, stop, false, hit[2] != 0);
      return true;
    }

    void PositionCaret() {
      if (!editor || !Ready())
        return;
      double box[4]{};
      if (!api.caret(pane, box) || !Frame(Info()) || GetFocus() != editor ||
          (!composing && from != to) || box[1] < 0 || box[1] >= frame[3] ||
          !std::isfinite(box[3]) || box[3] <= 0) {
        ShowWindow(cursor, SW_HIDE);
        return;
      }
      const auto scale = surface->scale();
      const auto local_x = box[0] - frame[2] / 2;
      const auto local_y = box[1] - frame[3] / 2;
      const auto x = (frame[0] + frame[2] / 2 + local_x * std::cos(angle) -
                      local_y * std::sin(angle)) *
                     scale;
      const auto y = (frame[1] + frame[3] / 2 + local_x * std::sin(angle) +
                      local_y * std::cos(angle)) *
                     scale;
      RECT bounds{};
      if (!GetClientRect(window, &bounds) ||
          !(x >= 0 && x < bounds.right && y >= 0 && y < bounds.bottom)) {
        ShowWindow(cursor, SW_HIDE);
        return;
      }
      const int h = std::max(
          1,
          static_cast<int>(std::min<double>(
              bounds.bottom - y, std::min(box[3], frame[3] - box[1]) * scale)));
      const int left = static_cast<int>(x), top = static_cast<int>(y);
      SetWindowPos(cursor, HWND_TOP, left, top,
                   std::max(1, int(std::round(scale))), h,
                   SWP_NOACTIVATE | SWP_SHOWWINDOW);
      // Let the native input service place its candidate UI at the drawn caret.
      if (const auto context = ImmGetContext(editor)) {
        CANDIDATEFORM candidate{};
        candidate.dwStyle = CFS_EXCLUDE;
        candidate.ptCurrentPos = {left, top + h};
        candidate.rcArea = {left, top, left + 2, top + h};
        ImmSetCandidateWindow(context, &candidate);
        ImmReleaseContext(editor, context);
      }
    }

    void Selection(size_t start,
                   size_t end,
                   bool after_typing,
                   bool upstream = false,
                   bool reveal = true) {
      if (!pane || !editor || composing)
        return;
      if (!after_typing)
        typing = false;
      from = start;
      to = end;
      const size_t ranges[]{from, to, 0, 0};
      Edit(FolioTextSelection, after_typing ? 0 : 1, from, to);
      api.input(pane, ranges, nullptr, 0, reveal, upstream);
      Redraw();
    }

    void EndText() {
      if (!editor)
        return;
      const auto input = std::exchange(editor, nullptr);
      composing = false;
      RemoveWindowSubclass(input, Procedure, 2);
      Edit(FolioInline, 0);
      if (auto caret = std::exchange(cursor, nullptr))
        DestroyWindow(caret);
      DestroyWindow(input);
      value.clear();
      Redraw();
    }

    bool LoadText(const Json& info,
                  bool initial,
                  std::optional<TextSpan> saved = std::nullopt) {
      if (!Frame(info))
        return false;
      const auto status = info.GetNamedObject(L"status");
      const auto selected = Selection(status);
      if (!selected || !status.HasKey(L"text"))
        return false;
      if (!initial && selected != object)
        return false;
      object = static_cast<uint32_t>(selected);
      value = status.GetNamedString(L"text");
      const auto native = WindowsText(value);
      if (native.size() > kTextLimit ||
          native.find(L'\0') != std::wstring::npos)
        return false;
      const auto span = saved && saved->end <= value.size()
                            ? *saved
                            : TextSpan{value.size(), value.size()};
      applying = true;
      const auto ok = SetWindowTextW(editor, native.c_str());
      if (ok && editor)
        SendMessageW(
            editor, EM_SETSEL,
            WindowsText(std::wstring_view(value).substr(0, span.start)).size(),
            WindowsText(std::wstring_view(value).substr(0, span.end)).size());
      applying = false;
      if (!ok || !editor)
        return false;
      Selection(span.start, span.end, false, false, !initial);
      return true;
    }

    void BeginText() {
      if (!Ready() || editor || !Edit(FolioInline))
        return;
      const auto info = Info();
      if (!Frame(info)) {
        Edit(FolioInline, 0);
        return;
      }
      RECT rect{};
      GetClientRect(window, &rect);
      editor = CreateWindowExW(
          0, L"EDIT", nullptr,
          WS_CHILD | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN, 0, 0,
          rect.right, rect.bottom, window, nullptr, GetModuleHandleW(nullptr),
          nullptr);
      if (!editor) {
        Edit(FolioInline, 0);
        Notify(0);
        return;
      }
      HRGN empty = CreateRectRgn(0, 0, 0, 0);
      if (!empty || !SetWindowRgn(editor, empty, FALSE)) {
        if (empty)
          DeleteObject(empty);
        EndText();
        Notify(0);
        return;
      }
      cursor =
          CreateWindowExW(WS_EX_TRANSPARENT, L"STATIC", nullptr,
                          WS_CHILD | WS_DISABLED | SS_BLACKRECT, 0, 0, 1, 1,
                          window, nullptr, GetModuleHandleW(nullptr), nullptr);
      undo.clear();
      redo.clear();
      SendMessageW(editor, EM_SETLIMITTEXT, kTextLimit, 0);
      if (!cursor || !LoadText(info, true) ||
          !SetWindowSubclass(editor, Procedure, 2,
                             reinterpret_cast<DWORD_PTR>(this))) {
        EndText();
        Notify(0);
        return;
      }
      ShowWindow(editor, SW_SHOWNOACTIVATE);
      if (editor)
        SetFocus(editor);
      Redraw();
    }

    void SyncText() {
      if (!editor || composing || applying || !Ready())
        return;
      const int count = GetWindowTextLengthW(editor);
      if (count < 0 || count > kTextLimit)
        return;
      std::wstring native(count + 1, L'\0');
      if (GetWindowTextW(editor, native.data(), count + 1) != count)
        return;
      native.resize(count);
      DWORD a = 0, b = 0;
      SendMessageW(editor, EM_GETSEL, reinterpret_cast<WPARAM>(&a),
                   reinterpret_cast<LPARAM>(&b));
      const auto start = Text(std::wstring_view(native).substr(0, a)).size();
      const auto end = Text(std::wstring_view(native).substr(0, b)).size();
      auto text = Text(native);
      if (value == text) {
        if (start != from || end != to) {
          Selection(start, end, false);
          Notify(1);
        }
        return;
      }
      const auto bytes = Utf8(text);
      if (!bytes)
        return;
      const auto result = Edit(FolioText, 2, from, to, &*bytes);
      if (result == 2 || result == 4) {
        if (!typing)
          Remember(undo);
        redo.clear();
        typing = true;
        value = std::move(text);
        Selection(start, end, true);
      } else if (!LoadText(Info(), false)) {
        EndText();
      }
      Notify(result);
    }

    void InlineHistory(bool forward) {
      auto& source = forward ? redo : undo;
      auto& destination = forward ? undo : redo;
      if (composing || source.empty())
        return;
      const auto result = Edit(forward ? FolioRedo : FolioUndo, 1, 0, object);
      if (result == 2 || result == 4) {
        const auto span = source.back();
        source.pop_back();
        Remember(destination);
        if (!LoadText(Info(), false, span))
          EndText();
      }
      Notify(result);
    }

    void Preedit() {
      if (!composing || !editor || !pane)
        return;
      const auto context = ImmGetContext(editor);
      if (!context)
        return;
      const LONG bytes =
          ImmGetCompositionStringW(context, GCS_COMPSTR, nullptr, 0);
      std::wstring marked;
      if (bytes > 0 && bytes <= kTextLimit * 2 && bytes % 2 == 0) {
        marked.resize(bytes / 2);
        if (ImmGetCompositionStringW(context, GCS_COMPSTR, marked.data(),
                                     bytes) != bytes)
          marked.clear();
      }
      const auto caret =
          ImmGetCompositionStringW(context, GCS_CURSORPOS, nullptr, 0);
      ImmReleaseContext(editor, context);
      const auto text = Utf8(value.substr(0, from) + marked + value.substr(to));
      if (!text)
        return;
      const auto pos =
          from +
          std::min(marked.size(), caret >= 0 ? size_t(caret) : marked.size());
      const size_t ranges[]{pos, pos, from, from + marked.size()};
      api.input(pane, ranges, reinterpret_cast<const uint8_t*>(text->c_str()),
                text->size(), true, false);
      Redraw();
    }

    LRESULT Editor(HWND child, UINT message, WPARAM key, LPARAM data) {
      if (message == WM_GETDLGCODE)
        return DLGC_WANTALLKEYS | DLGC_WANTCHARS | DLGC_WANTARROWS;
      if (message == WM_IME_STARTCOMPOSITION) {
        composing = true;
        committed_ime = false;
      }
      if (message == WM_IME_COMPOSITION) {
        if (data & GCS_RESULTSTR)
          committed_ime = true;
        if (data & GCS_COMPSTR)
          Preedit();
      }
      if (!composing && message == WM_KEYDOWN) {
        // A shape's formatting controls exist only during inline editing.
        if (key == VK_TAB && focus_formatting &&
            focus_formatting(Down(VK_SHIFT)))
          return 0;
        if (key == VK_TAB || key == VK_ESCAPE ||
            (key == VK_RETURN && Down(VK_CONTROL))) {
          EndText();
          if (pane && key == VK_TAB && tab)
            tab(Down(VK_SHIFT));
          else if (window)
            SetFocus(window);
          Notify(1);
          return 0;
        }
        if (ZoomKey(key) || StyleKey(key, data))
          return 0;
        if (Down(VK_CONTROL) && !Down(VK_MENU) && (key == 'Z' || key == 'Y')) {
          InlineHistory(key == 'Y' || Down(VK_SHIFT));
          return 0;
        }
      }
      if (!composing && message == WM_CHAR &&
          (key == '\t' || key == VK_ESCAPE || key == 26 || key == 25 ||
           key == 2 || key == 21 || (key == 24 && Down(VK_SHIFT))))
        return 0;
      if (message == WM_UNDO && !composing) {
        InlineHistory(false);
        return 0;
      }
      if (message == WM_NCDESTROY) {
        RemoveWindowSubclass(child, Procedure, 2);
        editor = nullptr;
      }
      const auto result = DefSubclassProc(child, message, key, data);
      if (!editor || child != editor || !pane)
        return result;
      if (message == WM_KILLFOCUS)
        PostMessageW(window, kFinish, reinterpret_cast<WPARAM>(child), 0);
      if (message == WM_IME_ENDCOMPOSITION && composing) {
        composing = false;
        if (!committed_ime) {
          applying = true;
          SetWindowTextW(child, WindowsText(value).c_str());
          SendMessageW(
              child, EM_SETSEL,
              WindowsText(std::wstring_view(value).substr(0, from)).size(),
              WindowsText(std::wstring_view(value).substr(0, to)).size());
          applying = false;
        }
        Selection(from, to, true);
        SyncText();
      } else if (message == WM_KEYDOWN || message == WM_CHAR ||
                 message == WM_PASTE || message == WM_CUT ||
                 message == WM_CLEAR) {
        SyncText();
      }
      return result;
    }

    bool CanImport() const {
      return api.images() && Ready() && !editor && !composing &&
             drag == Drag::kNone && !painting;
    }

    bool CanDrop() const {
      return Ready() && !pending && !composing && drag == Drag::kNone &&
             !painting && accepts_drop && accepts_drop();
    }

    bool FinishLink(uint64_t request, const uint8_t* bytes, size_t length) {
      if (!request || pending != request)
        return false;
      if (Navigating()) {
        std::vector<uint8_t> preview;
        if (bytes && length && length <= 1024 * 1024)
          preview.assign(bytes, bytes + length);
        deferred = [request, data = std::move(preview)](Session& session) {
          session.FinishLink(request, data.data(), data.size());
        };
        return true;
      }
      pending = 0;
      const auto url = std::exchange(destination, {});
      if (!CanDrop() || !CanImport())
        return false;
      const auto result = api.insert_link(pane, url.c_str(), nullptr, bytes,
                                          length, drop_point[0], drop_point[1]);
      if (!result)
        return false;
      ClearPreview();
      Disarm();
      tool = FolioSelect;
      Notify(result);
      return true;
    }

    bool Receive(FolioDrop::Payload payload, POINT point) {
      if (!CanDrop())
        return false;
      const bool link = payload.image.empty() && payload.path.empty();
      std::string url;
      if (link) {
        if (!links.open || !api.links() || payload.url.empty())
          return false;
        url = winrt::to_string(payload.url);
        if (!api.link_allowed(url.c_str()))
          return false;
      }
      const auto scale = surface->scale();
      WorldPoint world{point.x / scale, point.y / scale};
      EndText();
      if (!CanDrop() || !api.drop_point(pane, world.data()))
        return false;
      SetFocus(window);
      if (!CanDrop() || !CanImport())
        return false;
      if (!link)
        return drop_bytes && drop_bytes(std::move(payload), world);
      static std::atomic<uint64_t> next{0};
      const auto request = ++next;
      pending = request;
      destination = url;
      drop_point = world;
      if (links.capture && payload.source &&
          !api.link_is_provider(url.c_str()) &&
          links.capture(link_context, payload.source, url.c_str(), request))
        return true;
      return FinishLink(request, nullptr, 0);
    }

    bool OpenLink() {
      if (!Ready() || !api.links() || !links.open)
        return false;
      const auto info = Info();
      if (!info)
        return false;
      const auto id = Selection(info.GetNamedObject(L"status"));
      if (!id)
        return false;
      auto* address = api.selected_link(pane, id);
      if (!address)
        return false;
      const std::unique_ptr<char, decltype(api.dispose)> owned(address,
                                                               api.dispose);
      links.open(link_context, address);
      return true;
    }

    void Drop(HDROP files) {
      const auto finish =
          std::unique_ptr<std::remove_pointer_t<HDROP>, decltype(&DragFinish)>(
              files, DragFinish);
      POINT at{};
      RECT bounds{};
      if (!files || pending || !drop_image || !CanImport() ||
          !DragQueryPoint(files, &at) || !GetClientRect(window, &bounds) ||
          !PtInRect(&bounds, at) ||
          DragQueryFileW(files, UINT_MAX, nullptr, 0) != 1)
        return;
      const auto length = DragQueryFileW(files, 0, nullptr, 0);
      if (!length || length >= 32768)
        return;
      std::wstring path(length + 1, L'\0');
      if (DragQueryFileW(files, 0, path.data(), length + 1) != length)
        return;
      path.resize(length);
      const auto scale = surface->scale();
      WorldPoint world{at.x / scale, at.y / scale};
      if (api.drop_point(pane, world.data()))
        drop_image(std::move(path), world);
    }

    bool Insert(const std::shared_ptr<FolioImages::Prepared>& image,
                std::optional<WorldPoint> at) {
      if (!CanImport())
        return false;
      const auto result = api.insert_image(
          pane, image->bytes.data(), image->bytes.size(),
          image->pixels.source_width, image->pixels.source_height,
          at.has_value(), at ? at->at(0) : 0, at ? at->at(1) : 0);
      if (!result)
        return false;
      ClearPreview();
      Disarm();
      tool = FolioSelect;
      preview_image = image;
      Notify(result);
      return true;
    }

    bool CanPasteImage() {
      if (!CanImport() || space || tool == FolioArmConnection ||
          GetFocus() != window)
        return false;
      const auto info = Info();
      if (!info)
        return false;
      const auto status = info.GetNamedObject(L"status");
      const auto empty = [&](const wchar_t* key) {
        return !status.HasKey(key) ||
               status.GetNamedValue(key).ValueType() ==
                   winrt::Windows::Data::Json::JsonValueType::Null;
      };
      return status.GetNamedNumber(L"multiple", 0) == 0 &&
             !status.GetNamedBoolean(L"connecting", false) &&
             !status.GetNamedBoolean(L"movingObjects", false) &&
             empty(L"selection") && empty(L"link");
    }

    void Paste() {
      if (paste_image && CanPasteImage() && paste_image())
        return;
      if (!Ready() || editor || composing || drag != Drag::kNone ||
          GetFocus() != window || !IsClipboardFormatAvailable(CF_UNICODETEXT) ||
          !OpenClipboard(window))
        return;
      std::wstring data;
      try {
        const auto memory = GetClipboardData(CF_UNICODETEXT);
        const auto size = memory ? GlobalSize(memory) / sizeof(wchar_t) : 0;
        if (size && size <= kTextLimit + 1) {
          data.reserve(size);
          if (auto* raw = static_cast<const wchar_t*>(GlobalLock(memory))) {
            const auto end = std::find(raw, raw + size, L'\0');
            if (end != raw + size)
              data.assign(raw, end);
            GlobalUnlock(memory);
          }
        }
      } catch (...) {
        CloseClipboard();
        throw;
      }
      CloseClipboard();
      const auto bytes = Utf8(Text(data));
      if (Ready() && GetFocus() == window && !editor && bytes &&
          !bytes->empty()) {
        ClearPreview();
        Disarm();
        Notify(Edit(FolioPasteText, 1, 0, 0, &*bytes));
      }
    }

    bool Escape() {
      if (CancelDrop())
        return true;
      if (composing)
        return true;
      if (drag != Drag::kNone) {
        Cancel();
        Disarm();
        tool = FolioSelect;
        Notify(1);
      } else if (editor) {
        EndText();
        if (window)
          SetFocus(window);
        Notify(1);
      } else if (preview) {
        ClearPreview();
      } else if (tool != FolioSelect) {
        Tool(FolioSelect);
      } else {
        const auto info = Info();
        if (!info ||
            info.GetNamedObject(L"status").GetNamedNumber(L"multiple", 0) <= 1)
          return false;
        Notify(Edit(FolioClearSelection));
      }
      return true;
    }

    void Key(WPARAM key, LPARAM flags) {
      if (GetFocus() != window || !Ready())
        return;
      if (key == VK_SPACE && !Down(VK_CONTROL) && !Down(VK_MENU) &&
          !Down(VK_LWIN) && !Down(VK_RWIN))
        space = true;
      if (key == VK_ESCAPE) {
        if (!(flags & (1L << 30)) && !Escape() && back)
          back();
        return;
      }
      if (drag != Drag::kNone || composing || editor || space)
        return;
      // The panel resolves the active workspace bindings. Older bridges and
      // standalone canvases still have the original built-in controls.
      if (shortcut && shortcut(key, (flags & (1L << 30)) != 0))
        return;
      if (Down(VK_MENU) || Down(VK_LWIN) || Down(VK_RWIN))
        return;
      if (key == VK_TAB && tab) {
        tab(Down(VK_SHIFT));
        return;
      }
      if (key >= VK_LEFT && key <= VK_DOWN) {
        Edit(FolioPan, 1, 36 * ((key == VK_LEFT) - (key == VK_RIGHT)),
             36 * ((key == VK_UP) - (key == VK_DOWN)));
        RefreshHover();
        Redraw();
        return;
      }
      if (ZoomKey(key) || (flags & (1L << 30)))
        return;
      if (Down(VK_CONTROL)) {
        if (StyleKey(key, flags))
          return;
        if (key == 'V')
          Paste();
        else if (key == 'Z' || key == 'Y')
          Invoke(key == 'Y' || Down(VK_SHIFT) ? FolioRedo : FolioUndo, 1);
      } else if (!Down(VK_SHIFT) && !Down(VK_LWIN) && !Down(VK_RWIN) &&
                 (key == 'C' || key == 'V')) {
        if (key == 'C')
          Invoke(FolioArmConnection, smooth ? 1 : 0);
        else
          Tool(FolioSelect);
      } else if (key == VK_DELETE || key == VK_BACK) {
        Invoke(FolioDelete, 1);
      } else if (key == VK_RETURN && tool != FolioArmConnection) {
        if (tool == FolioSelect && (OpenLink() || (edit_image && edit_image())))
          return;
        BeginText();
        if (editor)
          Notify(1);
      }
    }

    LRESULT Dispatch(HWND child, UINT message, WPARAM key, LPARAM data) {
      switch (message) {
        case WM_TIMER:
          if (pencil_timer && key == pencil_timer) {
            PencilTick();
            return 0;
          }
          break;
        case kResumeDrop:
          if (deferred && drag == Drag::kNone) {
            auto resume = std::exchange(deferred, {});
            resume(*this);
          }
          return 0;
        case WM_PAINT: {
          PAINTSTRUCT paint{};
          const auto dc = BeginPaint(child, &paint);
          const bool failed = surface && !painting && !Paint();
          if (failed && dc)
            FillRect(dc, &paint.rcPaint, GetSysColorBrush(COLOR_WINDOW));
          EndPaint(child, &paint);
          if (failed) {
            Hide();
            Notify(0);
          }
          return 0;
        }
        case WM_ERASEBKGND:
          return 1;
        case WM_GETDLGCODE:
          return DLGC_WANTALLKEYS | DLGC_WANTCHARS | DLGC_WANTARROWS;
        case WM_SETCURSOR:
          if (LOWORD(data) == HTCLIENT) {
            auto shape = space || tool == FolioPan ? IDC_HAND
                         : tool == FolioSelect     ? IDC_ARROW
                         : tool == FolioPlaceText  ? IDC_IBEAM
                                                   : IDC_CROSS;
            SetCursor(LoadCursorW(nullptr, shape));
            return TRUE;
          }
          break;
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK:
        case WM_MBUTTONDOWN:
          Begin(Point(data), 0, message == WM_MBUTTONDOWN,
                message == WM_LBUTTONDBLCLK);
          return 0;
        case WM_MOUSEMOVE:
          // A layout or capture change can queue a hover move with no
          // button held. It must not extend a draft or restart its timer.
          if (!first_id && drag != Drag::kNone &&
              (key & (middle ? MK_MBUTTON : MK_LBUTTON)))
            Move(Point(data));
          else if (drag == Drag::kNone)
            Hover(Point(data));
          return 0;
        case WM_MOUSELEAVE:
        case WM_POINTERLEAVE:
          Leave();
          return 0;
        case WM_LBUTTONUP:
        case WM_MBUTTONUP:
          if (!first_id && drag != Drag::kNone &&
              middle == (message == WM_MBUTTONUP))
            Finish(Point(data));
          return 0;
        case WM_POINTERDOWN:
        case WM_POINTERUPDATE:
        case WM_POINTERUP:
          Pointer(message, key, data);
          return 0;
        case WM_POINTERCAPTURECHANGED:
          if (first_id && (first_id == GET_POINTERID_WPARAM(key) ||
                           second_id == GET_POINTERID_WPARAM(key)))
            EndPointer();
          return 0;
        case WM_MOUSEWHEEL:
        case WM_MOUSEHWHEEL:
          Wheel(message, key, data);
          return 0;
        case WM_CAPTURECHANGED:
          if (!first_id)
            Cancel();
          return 0;
        case WM_SETFOCUS:
          if (activate_pane)
            activate_pane();
          break;
        case WM_KILLFOCUS:
          space = false;
          Leave();
          Cancel();
          break;
        case WM_CANCELMODE:
        case WM_DPICHANGED_AFTERPARENT:
        case WM_SIZE:
          Leave();
          Cancel();
          Redraw();
          break;
        case WM_DROPFILES:
          Drop(reinterpret_cast<HDROP>(key));
          return 0;
        case WM_PASTE:
          Paste();
          return 0;
        case WM_SYSKEYUP:
          if (key != VK_SPACE)
            break;
          [[fallthrough]];
        case WM_KEYUP:
          if (key == VK_SPACE)
            space = false;
          return 0;
        case kFolioClaimsShortcut:
          return GetFocus() == window && Ready() && !editor && !composing &&
                 claims_shortcut && claims_shortcut(key);
        case WM_SYSKEYDOWN:
          if (!claims_shortcut || !claims_shortcut(key))
            break;
          [[fallthrough]];
        case WM_KEYDOWN:
          Key(key, data);
          return 0;
        case WM_COMMAND:
          if (editor && reinterpret_cast<HWND>(data) == editor &&
              HIWORD(key) == EN_CHANGE)
            SyncText();
          return 0;
        case kFinish:
          if (editor && reinterpret_cast<HWND>(key) == editor &&
              GetFocus() != editor) {
            Cancel();
            // A toolbar click transfers focus to the XAML island before its
            // command runs. Keep the selected span available for formatting.
            if (composing ||
                (from == to && !(formatting_focused && formatting_focused()))) {
              EndText();
              Notify(1);
            } else {
              Redraw();
            }
          }
          return 0;
        case WM_DESTROY:
          Cancel();
          Disarm();
          ClearPreview();
          EndText();
          surface.reset();
          break;
        case WM_NCDESTROY:
          drops.Detach();
          RemovePropW(child, L"Aven.FolioCanvas");
          RemoveWindowSubclass(child, Procedure, 1);
          window = nullptr;
          pane = nullptr;
          break;
      }
      return DefSubclassProc(child, message, key, data);
    }

    static LRESULT CALLBACK Procedure(HWND child,
                                      UINT message,
                                      WPARAM key,
                                      LPARAM data,
                                      UINT_PTR id,
                                      DWORD_PTR ptr) noexcept {
      const auto self =
          reinterpret_cast<Session*>(ptr)->weak_from_this().lock();
      if (!self)
        return DefSubclassProc(child, message, key, data);
      try {
        return id == 2 ? self->Editor(child, message, key, data)
                       : self->Dispatch(child, message, key, data);
      } catch (...) {
        try {
          self->Hide();
          self->Notify(0);
        } catch (...) {
        }
        return 0;
      }
    }
  };

 public:
  FolioCanvas() = default;
  FolioCanvas(const FolioCanvas&) = delete;
  FolioCanvas& operator=(const FolioCanvas&) = delete;
  ~FolioCanvas() { Detach(); }

  std::function<void(bool)> tab;
  std::function<void()> activate_pane;
  std::function<bool(bool)> focus_formatting;
  std::function<bool()> formatting_focused;
  std::function<bool(WPARAM)> toggle_style;
  std::function<bool(WPARAM)> claims_shortcut;
  std::function<bool(WPARAM, bool)> shortcut;
  std::function<bool()> paste_image;
  std::function<bool()> edit_image;
  std::function<void(std::wstring, WorldPoint)> drop_image;

  FolioLinkActions links{};
  void* link_context = nullptr;
  std::function<bool()> accepts_drop;
  std::function<bool(FolioDrop::Payload, WorldPoint)> drop_bytes;

  void CancelLink(uint64_t id) {
    if (session_ && id && session_->pending == id)
      session_->CancelDrop();
  }

  bool FinishLink(uint64_t id, const uint8_t* data, size_t length) {
    const auto session = session_;
    return session && session->FinishLink(id, data, length);
  }

  bool Attach(HWND parent,
              const FolioApi& api,
              AvenCoreFolio pane,
              std::function<void(uint32_t)> edited,
              std::function<void()> back,
              std::function<bool()> cancel_image = {}) {
    if (session_ || !parent || !api || !pane ||
        GetWindowThreadProcessId(parent, nullptr) != GetCurrentThreadId())
      return false;
    auto next = std::make_shared<Session>(api, pane, std::move(edited),
                                          std::move(back), tab);
    next->activate_pane = activate_pane;
    next->focus_formatting = focus_formatting;
    next->formatting_focused = formatting_focused;
    next->toggle_style = toggle_style;
    next->claims_shortcut = claims_shortcut;
    next->shortcut = shortcut;
    next->paste_image = paste_image;
    next->edit_image = edit_image;
    next->cancel_image = std::move(cancel_image);
    next->drop_image = drop_image;
    next->links = links;
    next->link_context = link_context;
    next->accepts_drop = accepts_drop;
    next->drop_bytes = drop_bytes;
    next->window = CreateWindowExW(
        0, L"STATIC", L"Folio canvas",
        WS_CHILD | WS_TABSTOP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS | SS_NOTIFY,
        0, 0, 1, 1, parent, nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!next->window)
      return false;
    if (!SetPropW(next->window, L"Aven.FolioCanvas", next->window) ||
        !SetWindowSubclass(next->window, Session::Procedure, 1,
                           reinterpret_cast<DWORD_PTR>(next.get()))) {
      RemovePropW(next->window, L"Aven.FolioCanvas");
      DestroyWindow(next->window);
      return false;
    }
    const std::weak_ptr<Session> weak = next;
    if (api.images() && next->drop_image &&
        (!next->drop_bytes || !next->drops.Attach(
                                  next->window,
                                  [weak] {
                                    const auto view = weak.lock();
                                    return view && view->CanDrop();
                                  },
                                  [weak](bool on) {
                                    if (const auto view = weak.lock()) {
                                      view->highlighting = on;
                                      view->Redraw();
                                    }
                                  },
                                  [weak](FolioDrop::Payload data, POINT pt) {
                                    const auto view = weak.lock();
                                    return view &&
                                           view->Receive(std::move(data), pt);
                                  },
                                  next->links.open && api.links())))
      DragAcceptFiles(next->window, TRUE);
    session_ = std::move(next);
    return true;
  }

  bool DeferImageDrop(std::function<void()> resume) {
    if (!session_ || !session_->Navigating())
      return false;
    session_->deferred = [resume = std::move(resume)](Session&) { resume(); };
    return true;
  }

  bool CanImport() const { return session_ && session_->CanImport(); }
  bool CanPasteImage() const {
    const auto session = session_;
    return session && session->CanPasteImage();
  }
  bool Insert(const std::shared_ptr<FolioImages::Prepared>& image,
              std::optional<WorldPoint> at) {
    const auto session = session_;
    return session && session->Insert(image, at);
  }
  // XAML focus can move between formatting controls without another
  // WM_KILLFOCUS in the native editor. Recheck after each transfer settles.
  void RecheckTextFocus() {
    if (const auto session = session_;
        session && session->editor && session->window)
      PostMessageW(session->window, Session::kFinish,
                   reinterpret_cast<WPARAM>(session->editor), 0);
  }
  bool composing() const { return session_ && session_->composing; }
  bool manipulating() const {
    // Touch and pen use implicit pointer capture, invisible to GetCapture.
    return session_ && (session_->drag != Session::Drag::kNone ||
                        (session_->window && GetCapture() == session_->window));
  }
  bool Escape() {
    const auto session = session_;
    return session && session->Escape();
  }
  bool Place(RECT bounds) {
    const auto session = session_;
    return session && session->Place(bounds);
  }
  void Hide() {
    if (const auto session = session_)
      session->Hide();
  }
  void Focus() {
    if (const auto session = session_; session && session->Ready())
      SetFocus(session->editor ? session->editor : session->window);
  }
  bool Paint() {
    const auto session = session_;
    return session && session->Paint();
  }
  void Detach() {
    if (auto session = std::exchange(session_, nullptr))
      session->Detach();
  }
  void Paste() {
    if (const auto session = session_)
      session->Paste();
  }
  HWND window() const { return session_ ? session_->window : nullptr; }
  void Tool(FolioEvent event) {
    if (const auto session = session_)
      session->Tool(event);
  }
  FolioEvent tool() const { return session_ ? session_->tool : FolioSelect; }
  bool smoothConnections() const { return session_ && session_->smooth; }
  bool ConnectionStyle(uint32_t id, const std::string& json, bool preview) {
    const auto session = session_;
    return session && session->ConnectionStyle(id, json, preview);
  }
  std::vector<uint32_t> RecentColors(int32_t rgb = -1) const {
    const auto session = session_;
    if (!session || !session->pane || !session->api.colors)
      return {};
    std::array<uint32_t, 8> values{};
    const auto count =
        session->api.colors(session->pane, rgb, values.data(), values.size());
    if (count <= 0 || static_cast<size_t>(count) > values.size())
      return {};
    return {values.begin(), values.begin() + count};
  }
  bool PreviewStyle(double id, const std::string& json) {
    const auto session = session_;
    return session && session->PreviewStyle(id, json);
  }
  bool Format(double x, double y, const std::string& json) {
    const auto session = session_;
    return session && session->Format(x, y, json);
  }
  bool Invoke(FolioEvent event, double factor = 1) {
    const auto session = session_;
    return session && session->Invoke(event, factor);
  }

 private:
  friend struct SidebarSpacesTest;
  std::shared_ptr<Session> session_;
};

}  // namespace aven::winui
#endif
