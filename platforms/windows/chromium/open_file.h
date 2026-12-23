// Included in WindowsWindow alongside the regular browser commands.
bool file_picker_open_ = false;

bool CanPickFile(ShortcutRouteKey key,
                 const std::string& selected,
                 const std::string& space) const {
  return key.scope == 0 && key.window == host_ && IsPinnedRegularOwner() &&
         !IsDetachedWindow() && !ApplicationQuitPending() &&
         !WindowClosePending() && !command_open_ && !pinned_library_ &&
         !pinned_close_queued_ && !pinned_quick_view_surface_ &&
         !native_spaces_.open && !pinned_permission_ && !pinned_password_ &&
         !pinned_page_action_target_ && !pinned_recent_ &&
         GetForegroundWindow() == host_ && IsWindowEnabled(host_) &&
         CanTraversePageFocus() &&
         CurrentShortcutRoute() == std::optional(key) &&
         Sidebar().space_id == space && ShortcutSelected(key) == selected;
}

static HRESULT ChooseLocalFile(HWND owner, base::FilePath& path) {
  Microsoft::WRL::ComPtr<IFileOpenDialog> dialog;
  FILEOPENDIALOGOPTIONS options = 0;
  const COMDLG_FILTERSPEC types[] = {
      {L"Browser files",
       L"*.html;*.htm;*.txt;*.md;*.xml;*.json;*.css;*.js;*.svg;*.png;*.webp;*."
       L"gif;*.jpg;*.jpeg;*.pdf;*.mp3;*.wav;*.ogg;*.mp4;*.webm"}};
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog))) ||
      FAILED(dialog->GetOptions(&options)) ||
      FAILED(dialog->SetOptions((options & ~FOS_ALLOWMULTISELECT) |
                                FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST |
                                FOS_FILEMUSTEXIST | FOS_DONTADDTORECENT |
                                FOS_NOCHANGEDIR | FOS_NODEREFERENCELINKS)) ||
      FAILED(dialog->SetTitle(L"Open File")) ||
      FAILED(dialog->SetFileTypes(1, types)))
    return E_FAIL;
  {
    base::CurrentThread::ScopedAllowApplicationTasksInNativeNestedLoop allow;
    const HRESULT result = dialog->Show(owner);
    if (FAILED(result))
      return result;
  }
  Microsoft::WRL::ComPtr<IShellItem> item;
  PWSTR raw = nullptr;
  if (FAILED(dialog->GetResult(&item)) ||
      FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &raw)) || !raw)
    return E_FAIL;
  path = base::FilePath(raw);
  CoTaskMemFree(raw);
  const auto& name = path.value();
  if (!path.IsAbsolute() || path.ReferencesParent() || name.size() < 4 ||
      name[1] != L':' || name[2] != L'\\' ||
      name.find(L':', 2) != std::wstring::npos)
    return E_INVALIDARG;
  const auto drive = GetDriveTypeW(name.substr(0, 3).c_str());
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE &&
      drive != DRIVE_CDROM && drive != DRIVE_RAMDISK)
    return E_INVALIDARG;
  // The dialog also accepts explicitly typed names outside the display filter.
  for (const auto& pattern : base::SplitStringPiece(
           std::wstring_view(types[0].pszSpec), L";", base::KEEP_WHITESPACE,
           base::SPLIT_WANT_NONEMPTY)) {
    if (path.MatchesFinalExtension(pattern.substr(1)))
      return S_OK;
  }
  return E_INVALIDARG;
}

void PickLocalFile(ShortcutRouteKey key,
                   std::string selected,
                   std::string space,
                   std::string profile) {
  if (file_picker_open_ || !CanPickFile(key, selected, space))
    return;
  file_picker_open_ = true;
  const auto weak = weak_factory_.GetWeakPtr();
  base::FilePath path;
  const HRESULT result = ChooseLocalFile(host_, path);
  if (!weak)
    return;
  file_picker_open_ = false;
  if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED) ||
      !CanPickFile(key, selected, space))
    return;
  if (SUCCEEDED(result) && OpenPickedFile(path, space, profile))
    return;
  if (weak && show_pinned_toast_)
    show_pinned_toast_(host_, PresentationContext(),
                       result == E_INVALIDARG
                           ? L"Choose a supported file on a local drive"
                           : L"Could not open the file",
                       PinnedToastSymbol::kPage);
}
