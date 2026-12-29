#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Independent export handles are single-use and may run on a worker thread.
// Inputs live for the call. Copy read results before mutating/freeing the
// handle.
typedef struct AvenFile AvenFile;
typedef struct {
  const uint8_t* ptr;
  size_t count;
} AvenFileBytes;
typedef struct {
  AvenFileBytes name, url, summary, data;
} AvenFilePart;
AvenFile* aven_file_new(void);
void aven_file_free(AvenFile* file);
uint32_t aven_file_unpack(AvenFile* file, AvenFileBytes input);
size_t aven_file_missing(const AvenFile* file);
bool aven_file_read(const AvenFile* file, size_t index, AvenFilePart* output);
uint32_t aven_file_add(AvenFile* file,
                       AvenFilePart part,
                       uint32_t id,
                       uint32_t width,
                       uint32_t height);
uint32_t aven_file_export(AvenFile* file,
                          uint32_t format,
                          AvenFileBytes title,
                          AvenFileBytes drawing);

// Native canvas ABI v1. All calls are serialized on the main thread.
// Null input creates a new document. Otherwise the input is borrowed for the
// call.
typedef struct AvenFolio AvenFolio;
typedef struct AvenFolioSurface AvenFolioSurface;
AvenFolio* aven_folio_open(const uint8_t* bytes, size_t count);
void aven_folio_close(AvenFolio* folio);
// Copy before the next call on this document.
const uint8_t* aven_folio_bytes(AvenFolio* folio, bool status, size_t* count);
// Read the in-progress visual page without touching saved state or history.
const uint8_t* aven_folio_live_page(AvenFolio* folio, size_t* count);
typedef enum : uint32_t {
  FolioNote = 1,
  FolioCard,
  FolioDelete,
  // Nonzero y restores focus on this inline editor after undo or redo.
  FolioUndo,
  FolioRedo,
  // Factor 2 supplies the replaced UTF-16 range in x,y.
  FolioText,
  FolioBegin,
  FolioMove,
  FolioCommit,
  FolioCancel,
  FolioPan,
  FolioZoom,
  FolioFit,
  FolioConnect,
  FolioSize,
  FolioGrid,
  FolioPlaceNote,
  FolioPlaceCard,
  FolioPlaceText,
  FolioRectangle,
  FolioEllipse,
  FolioDiamond,
  FolioPen,
  FolioArrow,
  FolioFormat,
  FolioInline,
  // y is the selected object ID. A zero factor clears the transient size.
  FolioPreviewSize,
  // y is the selected object ID. Empty data clears the transient style.
  FolioPreviewStyle,
  // A zero y inserts at the viewport center. Otherwise y is the selected image
  // ID.
  FolioMediaChange,
  // Factor selects right angles (0) or smooth (1). Hover uses 0 on exit.
  FolioArmConnection,
  FolioConnectionHover,
  // y identifies the selected connection. Empty preview clears the draft.
  FolioConnectionStyle,
  FolioConnectionPreview,
  // Factor is 1 to add at center, -1 to remove last, 0 to reset,
  // 2 to remove a point at x,y or 3 to add a bend at x,y.
  FolioBend,
  FolioBeginTransform,
  // Factor bits are 1 for Shift and 2 for Option.
  FolioMoveTransform,
  FolioRecenter,
  // Factor is the absolute zoom at the center of the viewport.
  FolioSetZoom,
  // Returns 3 for a recognized draft and 1 if it stays freehand.
  FolioRecognize,
  // Select at x,y. A nonzero factor toggles membership or extends a marquee.
  FolioSelect,
  // Positive groups the selection. Negative ungroups it.
  FolioSetGroup,
  FolioClearSelection,
  // Factor moves a recognized preview from the original ink (0) to the
  // exact vector (1). Returns 3 while the recognized draft is available.
  FolioMorph,
  // Switch the active object drag to copies. x,y is the original grab point.
  FolioBeginCopy,
  // Add local media centered at the supplied world coordinates.
  FolioDropMedia,
  // Add clipboard text as one editable object at the viewport center.
  FolioPasteText,
  // Inline selection start and exclusive end in UTF-16 code units.
  // Factor 1 ends the typing group on explicit selection changes.
  FolioTextSelection
} FolioEvent;
uint32_t aven_folio_event(AvenFolio* folio,
                          FolioEvent event,
                          double x,
                          double y,
                          double factor,
                          const uint8_t* bytes,
                          size_t count);
// UTF-8 provider descriptor JSON. Pass an empty kind to normalize pasted
// input or the stored kind for strict playback. Zero means no player.
size_t aven_folio_provider(const uint8_t* input,
                           size_t length,
                           const uint8_t* kind,
                           size_t kind_length,
                           uint8_t* output,
                           size_t capacity);
// Rebase [base, local, committed] schema-2 data. Zero indicates conflict.
size_t aven_folio_rebase(const uint8_t* input,
                         size_t length,
                         uint8_t* output,
                         size_t capacity);
void aven_folio_copy_camera(AvenFolio* target, const AvenFolio* source);
// Convert a pair of screen coordinates to world coordinates in place.
bool aven_folio_world(const AvenFolio* folio, double* point);
// Selected shape handle at a canvas point. 0 is none, 1 through 4 are
// resize axes clockwise from horizontal in 45 degree steps. 5 through 12
// are the outward directions for rotation cursors in the same steps.
// 13 is a vector line endpoint.
uint32_t aven_folio_handle(const AvenFolio* folio, double x, double y);
// Resolve Fit, Recenter or SetZoom without changing the visible camera.
// Returns the destination zoom, or zero on failure.
double aven_folio_start_navigation(AvenFolio* folio,
                                   FolioEvent event,
                                   double zoom);
bool aven_folio_step_navigation(AvenFolio* folio, double progress);
// Zoom and a direction to content in screen points, zero when hidden.
bool aven_folio_navigation(const AvenFolio* folio, double values[3]);
// Writes the inset text area (x, y, width, height) in logical points and zoom.
bool aven_folio_text_frame(const AvenFolio* folio, double values[5]);
// Selection and marked ranges are pairs of UTF-16 offsets (start, end).
// Pass the temporary UTF-8 string only while composing. Never stored.
bool aven_folio_input(AvenFolio* folio,
                      const size_t ranges[4],
                      const uint8_t* composition,
                      size_t length,
                      bool reveal,
                      bool upstream);
// Geometry from the most recent paint, relative to the inset text area.
bool aven_folio_caret(const AvenFolio* folio, double rect[4]);
// Returns UTF-16 location, length and upstream affinity.
bool aven_folio_text_hit(const AvenFolio* folio,
                         double x,
                         double y,
                         size_t clicks,
                         size_t result[3]);
// Same layout for an unobscured media object, including its drag preview.
bool aven_folio_media_frame(const AvenFolio* folio,
                            uint32_t id,
                            double values[5]);
double aven_folio_media_angle(const AvenFolio* folio, uint32_t id);
// Unrotated control frame in screen points (x, y, width, height), then radians.
bool aven_folio_player_controls(const AvenFolio* folio, double values[5]);
// Premultiplied RGBA8. A null buffer with zero dimensions releases the texture.
bool aven_folio_image(AvenFolioSurface* surface,
                      uint32_t id,
                      uint32_t width,
                      uint32_t height,
                      const uint8_t* pixels,
                      size_t count);
// The Eidos host owns the platform target until detach.
AvenFolioSurface* aven_folio_attach(uint32_t kind, void* display, void* window);

// Eidos surfaces own UI state. The host owns each returned application.
typedef struct AvenFolioUI AvenFolioUI;
AvenFolioUI* aven_folio_choices_create(uint8_t kind,
                                       const uint8_t* options,
                                       size_t count);
AvenFolioUI* aven_folio_size_entry_create(uint8_t original, bool preset);
AvenFolioUI* aven_folio_color_create(void);
AvenFolioUI* aven_folio_context_create(bool compact);
AvenFolioUI* aven_folio_image_create(void);
AvenFolioUI* aven_folio_link_form_create(void);
typedef struct {
  double x, y, width, height;
} AvenFolioCrop;
AvenFolioCrop aven_folio_crop_preset(double target, double aspect);
AvenFolioCrop aven_folio_crop_drag(AvenFolioCrop crop,
                                   uint8_t grip,
                                   double dx,
                                   double dy);
typedef struct {
  AvenFolioCrop crop;
  uint32_t width, height;
  uint8_t turns;
  bool flipped;
} AvenFolioImage;
AvenFolioImage aven_folio_image_transform(AvenFolioImage frame, uint8_t action);
#ifdef _WIN32
// Windows raster adapter for the same draft rules as the macOS inspector.
bool aven_folio_image_step(AvenFolioImage* frame,
                           uint32_t source_width,
                           uint32_t source_height,
                           bool* locked,
                           uint32_t command,
                           double x,
                           double y);
#endif
AvenFolioUI* aven_folio_slider_create(void);
AvenFolioUI* aven_folio_sharing_create(bool published);
uint8_t aven_folio_slider_measure(uint8_t low,
                                  uint8_t high,
                                  uint8_t original,
                                  double start,
                                  double x,
                                  double width);
AvenFolioUI* aven_folio_navigation_create(void);
AvenFolioUI* aven_folio_direction_create(void);
double aven_folio_zoom_step(double zoom, bool increase);
double aven_folio_direction_coordinate(double dx,
                                       double dy,
                                       double width,
                                       double height,
                                       double tools_height,
                                       bool vertical);
AvenFolioUI* aven_folio_inspector_create(uint8_t kind, uint8_t layout);
AvenFolioUI* aven_folio_line_create(uint8_t page);
uint16_t aven_folio_inspector_size(uint8_t kind, uint8_t layout, bool height);
void aven_folio_detach(AvenFolioSurface* surface);
bool aven_folio_draw(AvenFolio* folio,
                     AvenFolioSurface* surface,
                     uint16_t width,
                     uint16_t height,
                     double scale);
