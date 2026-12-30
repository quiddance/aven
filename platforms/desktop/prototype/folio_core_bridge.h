#ifndef AVEN_DESKTOP_FOLIO_CORE_BRIDGE_H_
#define AVEN_DESKTOP_FOLIO_CORE_BRIDGE_H_

#include "aven_core_bridge.h"

#ifdef __cplusplus
extern "C" {
#endif
// Same events and payloads as the native Canvas client. The bridge alone
// links Canvas. Never pass one of these panes to a raw Canvas function.
#include "../../macos/Sources/CAvenFolio/Folio.h"

typedef struct AvenCoreFolioPane* AvenCoreFolio;

// Optional local-only ABI, owning UI thread only. Supply a regular workspace
// and its child window (null for primary). Never pass private window handles.
// Free JSON results with aven_core_dispose_string. A null result is a refusal.
// Listing: {rows: [{id,name,recovery,generation?}], failure?: string,
// trash: [{id,name,generation}]}. Recovery rows have no generation.
char* aven_core_folio_list(AvenCoreWorkspaceHandle workspace,
                           AvenCoreRegularWindowHandle child);
// Optional tab extension. Action 0 selects, 1 closes, 2 closes if selected
// (tab UUID). 3 opens, 4 adds a split (document UUID, optional row generation).
// 5 and 6 validate display of a visible or selected tab, respectively, against
// the supplied document UUID. 7 and 8 check Open and Split availability.
// 9 detaches a pane, 10 cycles the layout and 11 rotates the panes.
// 12 checks the current writer in this window and Space.
// 13 checks whether a different split layout exists.
bool aven_core_folio_tab(AvenCoreWorkspaceHandle workspace,
                         AvenCoreRegularWindowHandle child,
                         int32_t action,
                         const char* id,
                         const char* expected);
// Optional even on builds with the editor. Use the opaque generation from
// this window's listing. 1 duplicate, 2 move to Trash, 3 restore, 4 delete
// permanently. Results: {id} or {error: "stale"|"busy"|"shared"|"storage"}.
// Duplicate returns the new ID. After moving an open Folio to Trash, close
// its retired pane as usual. Restoring the document needs a new pane.
char* aven_core_folio_manage(AvenCoreWorkspaceHandle workspace,
                             AvenCoreRegularWindowHandle child,
                             int32_t action,
                             const char* id,
                             const char* generation);
// Null id creates a new document. Recovery requires an id and opens a copy.
AvenCoreFolio aven_core_folio_open(AvenCoreWorkspaceHandle workspace,
                                   AvenCoreRegularWindowHandle child,
                                   const char* id,
                                   int32_t recovery);
// {id,title,unsaved,status,shortcutsVersion?,shortcuts?}. Status is the
// current Canvas status object. Each focused Windows binding is an
// {action,key,modifiers,display} row, in hint order for that action.
// Disabled actions have no rows. Cache bindings until the version changes.
char* aven_core_folio_info(AvenCoreFolio pane);
// Optional. Read (-1) or remember an accepted 24-bit RGB value. Supply
// eight entries. Returns the number written, newest first.
intptr_t aven_core_folio_colors(AvenCoreFolio pane,
                                int32_t rgb,
                                uint32_t* output,
                                intptr_t capacity);
// Edit/rename return 0 for refusal, 1 for transient or unchanged, 2 for a
// saved edit, 3 for a Canvas interaction and 4 for an edit pending retry.
// Coordinates use logical points. Text and titles are UTF-8.
uint32_t aven_core_folio_edit(AvenCoreFolio pane,
                              uint32_t event,
                              double x,
                              double y,
                              double factor,
                              const uint8_t* bytes,
                              intptr_t length);
uint32_t aven_core_folio_rename(AvenCoreFolio pane, const char* title);
// Optional local images. The decoder calls sink once, synchronously, with
// tightly packed, upright, premultiplied RGBA8 (at most 2048 per side).
// Never retain the borrowed buffers or context or reenter the pane.
typedef bool (*AvenCoreFolioImageSink)(void* context,
                                       uint32_t width,
                                       uint32_t height,
                                       const uint8_t* rgba,
                                       size_t length);
typedef bool (*AvenCoreFolioImageDecoder)(const uint8_t* bytes,
                                          size_t length,
                                          uint32_t max_side,
                                          void* context,
                                          AvenCoreFolioImageSink sink);
// Register a static decoder before presenting each surface. Null clears it.
// Explicit detach and close (including a vetoed close) clear the callback.
bool aven_core_folio_set_image_decoder(AvenCoreFolio pane,
                                       AvenCoreFolioImageDecoder decoder);
// Optional page cards. As with the image decoder, the poster and its sink
// borrow all arguments for a single synchronous call. The strings are UTF-8
// (summary can be empty). The preview may be null. Width and height are the
// current card proportions. Fit within max_side before calling sink.
typedef bool (*AvenCoreFolioLinkPoster)(const char* url,
                                        const char* title,
                                        const char* summary,
                                        const uint8_t* preview,
                                        size_t length,
                                        uint32_t width,
                                        uint32_t height,
                                        uint32_t max_side,
                                        void* context,
                                        AvenCoreFolioImageSink sink);
bool aven_core_folio_set_link_poster(AvenCoreFolio pane,
                                     AvenCoreFolioLinkPoster poster);
bool aven_core_folio_link_allowed(const char* url);
// Skip capture for recognized media services.
bool aven_core_folio_link_is_provider(const char* url);
// Original destination, optional title and optional JPEG/PNG pane still.
// Coordinates are world points. Returns 0, 2 or 4 as for insert_image.
uint32_t aven_core_folio_insert_link(AvenCoreFolio pane,
                                     const char* url,
                                     const char* title,
                                     const uint8_t* preview,
                                     size_t length,
                                     double x,
                                     double y);
// Only the current single selection can supply a destination. The caller
// must release a non-null result with aven_core_dispose_string.
char* aven_core_folio_selected_link(AvenCoreFolio pane, uint32_t id);
// Paint another frame when there are more visible thumbnails to load.
bool aven_core_folio_images_pending(AvenCoreFolio pane);
// Convert local logical points to world coordinates before reading a file.
bool aven_core_folio_drop_point(AvenCoreFolio pane, double xy[2]);
// Pass a decoded-and-validated PNG or JPEG original (up to 32 MiB, 40 MP)
// and upright pixel dimensions. Drop coordinates are world points.
// Otherwise insert at the viewport center. Returns 0, 2 or 4 as for edit.
uint32_t aven_core_folio_insert_image(AvenCoreFolio pane,
                                      const uint8_t* bytes,
                                      size_t length,
                                      uint32_t width,
                                      uint32_t height,
                                      bool drop,
                                      double x,
                                      double y);
// Begin one draft for the selected local image. Copy or decode the original
// synchronously. Do not reenter the pane or retain its pointer. Returning false
// refuses the draft. The frame describes only the editable display properties.
typedef bool (*AvenCoreFolioOriginal)(void* context,
                                      const uint8_t* bytes,
                                      size_t length);
bool aven_core_folio_begin_image(AvenCoreFolio pane,
                                 uint32_t id,
                                 void* context,
                                 AvenCoreFolioOriginal receive,
                                 AvenFolioImage* frame);
// Raster build only. Step the caller's draft using upright source dimensions.
// 0..5 presets, 6/7 turn left/right, 8 flip, 9 reset, 10 toggle proportions,
// 11/12 set width/height to x. For 20..28 supply the drag-start frame and
// normalized x/y deltas for grips in reading order (24 moves). 30..35 query
// preset selection and 40 queries validity. Only finish can save the draft.
bool aven_core_folio_image_step(AvenFolioImage* frame,
                                uint32_t width,
                                uint32_t height,
                                bool* locked,
                                uint32_t command,
                                double x,
                                double y);
// Finish once with the same ID. A null frame cancels. Returns 0 on refusal,
// 1 on cancel or no change, 2 on save, or 4 when the edit needs a save retry.
// Edits, selection changes, detach and close invalidate an outstanding draft.
uint32_t aven_core_folio_finish_image(AvenCoreFolio pane,
                                      uint32_t id,
                                      const AvenFolioImage* frame);
// Transient inline selection and composition, using Canvas UTF-16 offsets.
// Pass UTF-8 content only during composition. Neither input nor hit testing
// records a document edit. The frame in info is in logical canvas points.
bool aven_core_folio_input(AvenCoreFolio pane,
                           const size_t ranges[4],
                           const uint8_t* composition,
                           size_t length,
                           bool reveal,
                           bool upstream);
// After painting, both caret and hit positions use text-frame coordinates.
bool aven_core_folio_caret(AvenCoreFolio pane, double rect[4]);
bool aven_core_folio_text_hit(AvenCoreFolio pane,
                              double x,
                              double y,
                              size_t clicks,
                              size_t result[3]);
// Pass live UI-thread HINSTANCE and HWND and the physical client extent.
// A failed presentation drops the surface. Keep the document for retry.
int32_t aven_core_folio_paint_windows(AvenCoreFolio pane,
                                      void* instance,
                                      void* window,
                                      uint16_t width,
                                      uint16_t height,
                                      double scale);
// Detach before destroying or moving a target, even after a close veto.
void aven_core_folio_detach(AvenCoreFolio pane);
int32_t aven_core_folio_flush(AvenCoreFolio pane);
// Close retries pending writes. Only success (1) consumes the handle. Keep
// the pane alive on failure (0) and offer Retry. Closing the workspace revokes
// presentation and edits. Only a pending write retains the exclusive file
// lock until a successful flush or close. Always release the pane afterward.
int32_t aven_core_folio_close(AvenCoreFolio pane);

#ifdef __cplusplus
}
#endif
#endif
