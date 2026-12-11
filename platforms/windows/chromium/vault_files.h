#ifndef AVEN_WINDOWS_CHROMIUM_VAULT_FILES_H_
#define AVEN_WINDOWS_CHROMIUM_VAULT_FILES_H_

#include "space_vault_provider.h"

#if defined(AVEN_DESKTOP)
#include "base/compiler_specific.h"
#endif

// Native filesystem ownership lives in the bundled custos Windows adapter.
#include "custos_windows_files.h"

#endif
