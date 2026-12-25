// Included inside WindowsWindow. Only a normal installed, regular owner can
// attach to the shared workspace's local reporter. No endpoint is selected.
struct DiagnosticInstall {
  std::string version;
  std::string marker;
};

static std::optional<DiagnosticInstall> InspectDiagnosticInstall() {
  base::FilePath executable;
  if (!base::PathService::Get(base::FILE_EXE, &executable) ||
      !IsInstalledAvenPath(executable.value()))
    return std::nullopt;
  const auto root = executable.DirName();
  std::string json;
  if (!base::PathExists(root.AppendASCII("aven-updater.exe")) ||
      !base::ReadFileToStringWithMaxSize(root.AppendASCII("AvenUpdate.json"),
                                         &json, 8192))
    return std::nullopt;
  const auto metadata = base::JSONReader::ReadDict(json, base::JSON_PARSE_RFC);
  const auto* version = metadata ? metadata->FindString("version") : nullptr;
  if (!version || version->find('\0') != std::string::npos)
    return std::nullopt;

  base::win::ScopedHandle file(CreateFileW(
      executable.value().c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
  BY_HANDLE_FILE_INFORMATION info{};
  if (!file.is_valid() || !GetFileInformationByHandle(file.get(), &info) ||
      (info.dwFileAttributes &
       (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)))
    return std::nullopt;
  const uint64_t number =
      (uint64_t{info.nFileIndexHigh} << 32) | info.nFileIndexLow;
  const auto digest =
      ::crypto::hash::Sha256(*version + "/" + base::NumberToString(number));
  return DiagnosticInstall{*version, base::HexEncodeLower(digest)};
}

void StartDiagnostics() {
  if (!diagnostics_api_ || !IsPinnedRegularOwner())
    return;
  wchar_t disabled[2] = {};
  if (GetEnvironmentVariableW(L"AVEN_DISABLE_DIAGNOSTICS", disabled, 2) == 1 &&
      disabled[0] == L'1')
    return;
  const auto* command = base::CommandLine::ForCurrentProcess();
  if (command->HasSwitch("incognito") || command->HasSwitch("guest") ||
      command->HasSwitch("headless"))
    return;
  for (const auto& flag : command->GetSwitches()) {
    if (flag.first.starts_with("aven-smoke") ||
        flag.first.starts_with("aven-test") ||
        flag.first.starts_with("aven-preview"))
      return;
  }
  base::FilePath local;
  if (!base::PathService::Get(base::DIR_LOCAL_APP_DATA, &local) ||
      local.Append(kInstalledDataFolder).AppendASCII("User Data") !=
          g_browser_process->profile_manager()->user_data_dir())
    return;
  auto finish = BeginDiagnosticsProbe();
  if (!finish)
    return;
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(&WindowsWindow::InspectDiagnosticInstall),
      base::BindOnce(
          [](DiagnosticsProbe finish,
             base::RepeatingCallback<std::vector<base::WeakPtr<Desktop>>()>
                 dispatch,
             std::optional<DiagnosticInstall> install) {
            if (!install ||
                !std::move(finish).Run(install->version, install->marker))
              return;
            // The originating window may have retired. Resolve the current
            // Settings owners only after the workspace accepts the result.
            for (const auto& owner : dispatch.Run()) {
              if (owner)
                static_cast<WindowsWindow*>(owner.get())->BindDiagnostics();
            }
          },
          std::move(finish), RegularWindowDispatcher()));
}

void BindDiagnostics() {
  if (!diagnostics_api_ || !pinned_settings_focus_ || !IsPinnedRegularOwner() ||
      !DiagnosticsRequest(static_cast<int32_t>(DiagnosticsAction::kRead)))
    return;
  diagnostics_api_->bind(host_, PinnedSettingsContext(),
                         IsRegularChild()
                             ? ControlDiagnostics<WindowPresentationContext>
                             : ControlDiagnostics<WindowsWindow>);
}

template <typename Context>
static bool ControlDiagnostics(void* context,
                               HWND settings,
                               DiagnosticsAction action,
                               void* sink,
                               void (*visit)(void*, const char*)) {
  auto* owner = context ? CallbackWindow<Context>(context) : nullptr;
  if (!owner || !sink || !visit || action < DiagnosticsAction::kRead ||
      action > DiagnosticsAction::kClear || !owner->diagnostics_api_ ||
      !owner->IsPinnedRegularOwner() ||
      owner->PinnedSettingsContext() != context ||
      !owner->OwnsPinnedGeneralSettings(settings) ||
      !owner->diagnostics_api_->admit(owner->host_, context, settings,
                                      action != DiagnosticsAction::kRead))
    return false;
  const auto state = owner->DiagnosticsRequest(static_cast<int32_t>(action));
  if (!state)
    return false;
  visit(sink, state->c_str());
  return true;
}
