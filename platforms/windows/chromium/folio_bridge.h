#ifndef AVEN_WINDOWS_CHROMIUM_FOLIO_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_FOLIO_BRIDGE_H_

#include <windows.h>

#include "../../desktop/prototype/folio_core_bridge.h"

namespace aven {

// Resolved from the workspace's already loaded bridge. Default builds do not
// export the optional Canvas ABI. Never mix calls from different libraries.
struct FolioApi {
  decltype(&aven_core_folio_list) list = nullptr;
  decltype(&aven_core_folio_open) open = nullptr;
  decltype(&aven_core_folio_info) info = nullptr;
  decltype(&aven_core_folio_edit) edit = nullptr;
  decltype(&aven_core_folio_rename) rename = nullptr;
  decltype(&aven_core_folio_paint_windows) paint_windows = nullptr;
  decltype(&aven_core_folio_detach) detach = nullptr;
  decltype(&aven_core_folio_flush) flush = nullptr;
  decltype(&aven_core_folio_close) close = nullptr;
  decltype(&aven_core_dispose_string) dispose = nullptr;
  decltype(&aven_core_folio_input) input = nullptr;
  decltype(&aven_core_folio_caret) caret = nullptr;
  decltype(&aven_core_folio_text_hit) text_hit = nullptr;

  // Libraries built before management still support editing.
  decltype(&aven_core_folio_manage) manage = nullptr;

  // Local images need both insertion and texture restoration.
  decltype(&aven_core_folio_set_image_decoder) set_image_decoder = nullptr;
  decltype(&aven_core_folio_insert_image) insert_image = nullptr;

  decltype(&aven_core_folio_images_pending) images_pending = nullptr;
  decltype(&aven_core_folio_drop_point) drop_point = nullptr;

  decltype(&aven_core_folio_begin_image) begin_image = nullptr;
  decltype(&aven_core_folio_finish_image) finish_image = nullptr;
  decltype(&aven_core_folio_image_step) image_step = nullptr;

  decltype(&aven_core_folio_colors) colors = nullptr;
  decltype(&aven_core_folio_tab) tab = nullptr;

  decltype(&aven_core_folio_link_allowed) link_allowed = nullptr;
  decltype(&aven_core_folio_link_is_provider) link_is_provider = nullptr;
  decltype(&aven_core_folio_insert_link) insert_link = nullptr;
  decltype(&aven_core_folio_selected_link) selected_link = nullptr;
  decltype(&aven_core_folio_set_link_poster) set_link_poster = nullptr;

  bool links() const {
    return images() && link_allowed && link_is_provider && insert_link &&
           selected_link && set_link_poster;
  }

  bool image_editor() const {
    return images() && begin_image && finish_image && image_step;
  }

  bool images() const {
    return set_image_decoder && insert_image && images_pending && drop_point;
  }

  explicit operator bool() const {
    return list && open && info && edit && rename && paint_windows && detach &&
           flush && close && dispose && input && caret && text_hit;
  }
};

inline FolioApi ResolveFolioApi(HMODULE module) {
  FolioApi api;
  if (!module)
    return api;
  api.list = reinterpret_cast<decltype(api.list)>(
      GetProcAddress(module, "aven_core_folio_list"));
  api.open = reinterpret_cast<decltype(api.open)>(
      GetProcAddress(module, "aven_core_folio_open"));
  api.info = reinterpret_cast<decltype(api.info)>(
      GetProcAddress(module, "aven_core_folio_info"));
  api.tab = reinterpret_cast<decltype(api.tab)>(
      GetProcAddress(module, "aven_core_folio_tab"));
  api.colors = reinterpret_cast<decltype(api.colors)>(
      GetProcAddress(module, "aven_core_folio_colors"));
  api.edit = reinterpret_cast<decltype(api.edit)>(
      GetProcAddress(module, "aven_core_folio_edit"));
  api.rename = reinterpret_cast<decltype(api.rename)>(
      GetProcAddress(module, "aven_core_folio_rename"));
  api.paint_windows = reinterpret_cast<decltype(api.paint_windows)>(
      GetProcAddress(module, "aven_core_folio_paint_windows"));
  api.detach = reinterpret_cast<decltype(api.detach)>(
      GetProcAddress(module, "aven_core_folio_detach"));
  api.flush = reinterpret_cast<decltype(api.flush)>(
      GetProcAddress(module, "aven_core_folio_flush"));
  api.close = reinterpret_cast<decltype(api.close)>(
      GetProcAddress(module, "aven_core_folio_close"));
  api.dispose = reinterpret_cast<decltype(api.dispose)>(
      GetProcAddress(module, "aven_core_dispose_string"));
  api.input = reinterpret_cast<decltype(api.input)>(
      GetProcAddress(module, "aven_core_folio_input"));
  api.caret = reinterpret_cast<decltype(api.caret)>(
      GetProcAddress(module, "aven_core_folio_caret"));
  api.text_hit = reinterpret_cast<decltype(api.text_hit)>(
      GetProcAddress(module, "aven_core_folio_text_hit"));
  api.manage = reinterpret_cast<decltype(api.manage)>(
      GetProcAddress(module, "aven_core_folio_manage"));
  api.set_image_decoder = reinterpret_cast<decltype(api.set_image_decoder)>(
      GetProcAddress(module, "aven_core_folio_set_image_decoder"));
  api.images_pending = reinterpret_cast<decltype(api.images_pending)>(
      GetProcAddress(module, "aven_core_folio_images_pending"));
  api.drop_point = reinterpret_cast<decltype(api.drop_point)>(
      GetProcAddress(module, "aven_core_folio_drop_point"));
  api.insert_image = reinterpret_cast<decltype(api.insert_image)>(
      GetProcAddress(module, "aven_core_folio_insert_image"));
  api.begin_image = reinterpret_cast<decltype(api.begin_image)>(
      GetProcAddress(module, "aven_core_folio_begin_image"));
  api.finish_image = reinterpret_cast<decltype(api.finish_image)>(
      GetProcAddress(module, "aven_core_folio_finish_image"));
  api.image_step = reinterpret_cast<decltype(api.image_step)>(
      GetProcAddress(module, "aven_core_folio_image_step"));
  api.link_allowed = reinterpret_cast<decltype(api.link_allowed)>(
      GetProcAddress(module, "aven_core_folio_link_allowed"));
  api.link_is_provider = reinterpret_cast<decltype(api.link_is_provider)>(
      GetProcAddress(module, "aven_core_folio_link_is_provider"));
  api.insert_link = reinterpret_cast<decltype(api.insert_link)>(
      GetProcAddress(module, "aven_core_folio_insert_link"));
  api.selected_link = reinterpret_cast<decltype(api.selected_link)>(
      GetProcAddress(module, "aven_core_folio_selected_link"));
  api.set_link_poster = reinterpret_cast<decltype(api.set_link_poster)>(
      GetProcAddress(module, "aven_core_folio_set_link_poster"));
  return api;
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_FOLIO_BRIDGE_H_
