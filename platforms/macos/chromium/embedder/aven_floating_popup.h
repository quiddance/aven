#ifndef AVEN_EMBEDDER_AVEN_FLOATING_POPUP_H_
#define AVEN_EMBEDDER_AVEN_FLOATING_POPUP_H_

#include "ui/gfx/native_ui_types.h"

inline constexpr int kAvenFloatingPopupGap = 20;
inline constexpr int kAvenFloatingPopupControlInset = 16;

void AvenInstallFloatingPopup(gfx::NativeWindow window,
                              bool drag_over_content = false);
void AvenRestoreFloatingPopup(gfx::NativeWindow window);
void AvenToggleFloatingPopupSize(gfx::NativeWindow window);
bool AvenCanVideoPopupTakeKeyboardFocus();

#endif  // AVEN_EMBEDDER_AVEN_FLOATING_POPUP_H_
