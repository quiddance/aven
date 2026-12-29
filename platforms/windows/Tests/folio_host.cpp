// Windowless by default. Pass --render on Windows to exercise a hidden HWND.
// The caller supplies an empty disposable directory and removes it afterwards.
#include "../../desktop/prototype/folio_core_bridge.h"
#include "../../desktop/prototype/profile_settings_core_bridge.h"
#include "../../desktop/prototype/settings_shortcut_icon_core_bridge.h"

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <string_view>

#ifdef _WIN32
#include "../WinUI/FolioSurface.h"
#endif

namespace {
namespace fs = std::filesystem;

#define REQUIRE(condition)                                                 \
  do {                                                                     \
    if (!(condition)) {                                                    \
      std::cerr << "Folio check failed at " << __LINE__ << ": " #condition \
                << std::endl;                                              \
      std::exit(1);                                                        \
    }                                                                      \
  } while (false)

std::string Take(char* json) {
  REQUIRE(json);
  std::string result(json);
  aven_core_dispose_string(json);
  return result;
}

bool Has(const std::string& text, std::string_view part) {
  return text.find(part) != std::string::npos;
}

std::string Read(const fs::path& path) {
  std::ifstream file(path, std::ios::binary);
  REQUIRE(file.good());
  return std::string(std::istreambuf_iterator<char>(file), {});
}

std::string DocumentID(const std::string& info) {
  const auto offset = info.find("\"id\":\"");
  REQUIRE(offset != std::string::npos);
  const auto id = info.substr(offset + 6, 36);
  REQUIRE(id.size() == 36 &&
          id.find_first_not_of("0123456789ABCDEF-") == std::string::npos);
  return id;
}

std::string Identifier(AvenCoreFolio pane) {
  return DocumentID(Take(aven_core_folio_info(pane)));
}

void Shortcuts(AvenCoreWorkspaceHandle owner,
               AvenCoreFolio pane,
               AvenCoreFolio other) {
  const auto version = [](const std::string& info) {
    constexpr std::string_view field = "\"shortcutsVersion\":";
    const auto offset = info.find(field);
    REQUIRE(offset != std::string::npos);
    return std::stoul(info.substr(offset + field.size()));
  };
  const auto initial = Take(aven_core_folio_info(pane));
  REQUIRE(Has(initial, "\"shortcuts\":["));
  REQUIRE(Has(initial, "\"action\":\"group\"") &&
          Has(initial, "\"display\":\"Ctrl+G\""));
  REQUIRE(Has(initial, "\"action\":\"ungroup\"") &&
          Has(initial, "\"display\":\"Ctrl+Shift+G\""));
  REQUIRE(Has(initial, "\"display\":\"Backspace\"") &&
          Has(initial, "\"display\":\"Delete\""));
  REQUIRE(Has(initial, "\"display\":\"Ctrl+Y\"") &&
          Has(initial, "\"display\":\"Ctrl+Shift+Z\""));
  REQUIRE(Has(initial, "\"action\":\"addFile\"") &&
          Has(initial, "\"display\":\"I\"") &&
          !Has(initial, "\"action\":\"addLink\""));
  REQUIRE(version(initial) == version(Take(aven_core_folio_info(other))));
  // The disposable workspace starts with no custom shortcuts. A Settings
  // edit replaces both aliases on already-open panes in regular windows.
  REQUIRE(aven_core_workspace_set_shortcut(owner, "{}", 0, "redo", "j",
                                           1u << 19, nullptr) == 0);
  const auto changed = Take(aven_core_folio_info(other));
  REQUIRE(version(changed) != version(initial));
  REQUIRE(Has(changed, "\"display\":\"Alt+J\"") &&
          !Has(changed, "\"display\":\"Ctrl+Y\"") &&
          !Has(changed, "\"display\":\"Ctrl+Shift+Z\""));
  REQUIRE(version(changed) == version(Take(aven_core_folio_info(pane))));
}

// The fixture uses simple titles and opaque tokens. Locate the target row
// by ID independently of key order and the order of other documents.
std::string Generation(AvenCoreWorkspaceHandle owner,
                       AvenCoreRegularWindowHandle child,
                       const std::string& id) {
  const auto list = Take(aven_core_folio_list(owner, child));
  const auto position = list.find("\"id\":\"" + id + "\"");
  REQUIRE(position != std::string::npos);
  const auto begin = list.rfind('{', position);
  const auto end = list.find('}', position);
  constexpr std::string_view prefix = "\"generation\":\"";
  const auto field = list.find(prefix, begin);
  REQUIRE(field < end);
  const auto start = field + prefix.size();
  const auto stop = list.find('"', start);
  REQUIRE(start < stop && stop < end);
  return list.substr(start, stop - start);
}

bool HasRows(AvenCoreRegularWindowHandle child) {
  bool visited = false;
  aven_core_regular_window_visit(
      child, &visited,
      [](void* context, int32_t, const char*, const char*, const char*,
         const char*, const char*, const char*,
         uint32_t) { *static_cast<bool*>(context) = true; });
  return visited;
}

uint32_t Edit(AvenCoreFolio pane,
              FolioEvent event,
              double x = 0,
              double y = 0,
              double factor = 1,
              std::string_view text = {}) {
  return aven_core_folio_edit(pane, event, x, y, factor,
                              reinterpret_cast<const uint8_t*>(text.data()),
                              static_cast<intptr_t>(text.size()));
}

#ifdef _WIN32
void Render(AvenCoreFolio pane) {
  const HINSTANCE instance = GetModuleHandleW(nullptr);
  const HWND parent = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0, 0, 800,
                                      600, nullptr, nullptr, instance, nullptr);
  REQUIRE(parent);
  const HWND target =
      CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE, 0, 0, 640, 480,
                      parent, nullptr, instance, nullptr);
  REQUIRE(target);
  {
    aven::winui::FolioSurface view(pane, target);
    REQUIRE(view.Paint());
    REQUIRE(view.Pointer(FolioZoom, 160, 120, 1.25) == 1);
    REQUIRE(MoveWindow(target, 0, 0, 720, 520, FALSE));
    REQUIRE(view.Paint());
  }
  {
    aven::winui::FolioSurface rebound(pane, target);
    REQUIRE(rebound.Paint());
  }
  REQUIRE(DestroyWindow(target));
  REQUIRE(DestroyWindow(parent));
  std::cout << "Folio HWND attach, zoom, resize, detach and reattach passed"
            << std::endl;
}
#endif

// Manage a child window's document from the primary. Only a successful
// transition may retire the writer. Restoring never reactivates old handles.
std::string ManageLibrary(AvenCoreWorkspaceHandle owner,
                          const fs::path& storage) {
  auto child = aven_core_regular_window_open(owner, nullptr);
  REQUIRE(child);
  auto pane = aven_core_folio_open(owner, child, nullptr, 0);
  REQUIRE(pane && aven_core_folio_rename(pane, "Outline") == 2);
  REQUIRE(Edit(pane, FolioNote) == 2);
  const auto id = Identifier(pane);
  const auto file = storage / (id + ".folio");
  const auto trash = storage / (id + ".trashed");
  const auto snapshot = Read(file);
  const auto token = Generation(owner, nullptr, id);
  const auto manage = [&](int action, const std::string& generation) {
    return Take(aven_core_folio_manage(owner, nullptr, action, id.c_str(),
                                       generation.c_str()));
  };
  REQUIRE(Has(manage(2, Generation(owner, child, id)), "stale"));
  REQUIRE(Has(manage(4, token), "stale"));
  const auto copy = DocumentID(manage(1, token));
  REQUIRE(copy != id && Read(file) == snapshot);
  auto other = aven_core_folio_open(owner, nullptr, copy.c_str(), 0);
  REQUIRE(other && Has(Take(aven_core_folio_info(other)), "Outline (Copy)"));
  REQUIRE(Has(Take(aven_core_folio_info(other)), "\"count\":1"));
  REQUIRE(Edit(other, FolioNote) == 2 && Read(file) == snapshot);
  std::ofstream(trash, std::ios::binary) << "conflict";
  REQUIRE(Has(manage(2, token), "storage"));
  REQUIRE(Read(trash) == "conflict" && Read(file) == snapshot);
  REQUIRE(Identifier(pane) == id);
  fs::rename(trash, storage / "conflict");
  REQUIRE(DocumentID(manage(2, token)) == id);
  REQUIRE(!fs::exists(file) && Read(trash) == snapshot);
  REQUIRE(!aven_core_folio_info(pane) && Edit(pane, FolioNote) == 0);
  REQUIRE(!aven_core_folio_open(owner, nullptr, id.c_str(), 0));
  const auto removed = Generation(owner, nullptr, id);
  REQUIRE(DocumentID(manage(3, removed)) == id);
  REQUIRE(Edit(pane, FolioNote) == 0 && Has(manage(2, token), "stale"));
  auto fresh = aven_core_folio_open(owner, nullptr, id.c_str(), 0);
  REQUIRE(fresh && aven_core_folio_close(pane) == 1);
  REQUIRE(!aven_core_folio_open(owner, child, id.c_str(), 0));
  REQUIRE(aven_core_folio_close(fresh) == 1);
  REQUIRE(DocumentID(manage(2, Generation(owner, nullptr, id))) == id);
  REQUIRE(Has(manage(4, removed), "stale") && Read(trash) == snapshot);
  REQUIRE(Identifier(other) == copy && aven_core_folio_close(other) == 1);
  aven_core_regular_window_close(child);
  return id;
}

int Run(const fs::path& directory, bool render) {
  REQUIRE(directory.is_absolute() && fs::is_directory(directory) &&
          fs::is_empty(directory));
  const auto workspace = directory / "Workspace.json";
  const auto storage = directory / "Workspace.json.folios";
  const auto path = workspace.u8string();
  const auto open = [&] {
    int32_t status = -1;
    auto owner = aven_core_workspace_open(
        reinterpret_cast<const char*>(path.c_str()), &status, nullptr);
    REQUIRE(owner && status == 0);
    return owner;
  };
  auto owner = open();
#ifdef _WIN32
  auto setup = [&](int32_t action, int32_t expected) {
    return aven_core_workspace_onboarding(owner, action, expected, 0, 0,
                                          nullptr, nullptr, nullptr);
  };
  REQUIRE(setup(0, 0) == 1);
  REQUIRE(!aven_core_folio_open(owner, nullptr, nullptr, 0));
  const int32_t page = setup(1, 0);
  REQUIRE(page > 0 && setup(7, page) == 0);
#else
  REQUIRE(!render);
#endif
  REQUIRE(Has(Take(aven_core_folio_list(owner, nullptr)), "\"rows\":[]"));
  REQUIRE(!aven_core_folio_open(owner, nullptr, "invalid", 0));
  REQUIRE(!aven_core_folio_open(owner, nullptr, nullptr, 1));
  auto pane = aven_core_folio_open(owner, nullptr, nullptr, 0);
  REQUIRE(pane);
  const auto id = Identifier(pane);
  const auto file = storage / (id + ".folio");
  REQUIRE(fs::is_regular_file(file));
  REQUIRE(aven_core_folio_rename(pane, "Field notes") == 2);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), R"("name":"Field notes")"));
  REQUIRE(Edit(pane, FolioSize, 640, 480) == 1);
  REQUIRE(Edit(pane, FolioPasteText, 0, 0, 1, "tea \xF0\x9F\x8D\xB5") == 2);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), "tea "));
  const size_t input[] = {6, 6, 0, 0};  // tea followed by a surrogate pair.
  const size_t reversed[] = {3, 1, 0, 0};
  const auto before_input = Read(file);
  REQUIRE(!aven_core_folio_input(pane, input, nullptr, 0, true, false));
  REQUIRE(Edit(pane, FolioInline) == 1);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), "\"textFrame\":"));
  REQUIRE(!aven_core_folio_input(pane, reversed, nullptr, 0, true, false));
  REQUIRE(!aven_core_folio_input(pane, input, nullptr, 1, true, false));
  const size_t marked[] = {7, 7, 6, 7};
  const uint8_t composing[] = "tea \xF0\x9F\x8D\xB5!";
  REQUIRE(aven_core_folio_input(pane, marked, composing, sizeof(composing) - 1,
                                true, false));
  REQUIRE(aven_core_folio_input(pane, input, nullptr, 0, true, false));
  REQUIRE(Edit(pane, FolioInline, 0, 0, 0) == 1);
  REQUIRE(!Has(Take(aven_core_folio_info(pane)), "\"textFrame\":"));
  REQUIRE(Read(file) == before_input);
  REQUIRE(Edit(pane, FolioNote) == 2);
  REQUIRE(Edit(pane, FolioUndo) == 2);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), "\"count\":1"));
  REQUIRE(Edit(pane, FolioRedo) == 2);
  REQUIRE(Edit(pane, FolioPen, 20, 30) == 3);
  REQUIRE(Edit(pane, FolioMove, 80, 90) == 1);
  REQUIRE(Edit(pane, FolioCommit) == 2);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), "\"count\":3"));
  const auto committed = Read(file);
  const auto backup = storage / (id + ".recovery") / "previous.json";
  const auto previous = Read(backup);
  REQUIRE(previous != committed);
  REQUIRE(aven_core_folio_rename(pane, "Field notes") == 1);
  REQUIRE(Read(file) == committed && Read(backup) == previous);
  REQUIRE(Edit(pane, FolioZoom, 320, 240, 1.5) == 1);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), R"("zoom":1.5)"));
  REQUIRE(Edit(pane, FolioPen, 35, 45) == 3);
  REQUIRE(Edit(pane, FolioCancel) == 1);
  REQUIRE(Edit(pane, FolioDropMedia) == 0);
  REQUIRE(Read(file) == committed);
  auto child = aven_core_regular_window_open(owner, nullptr);
  REQUIRE(child);
  REQUIRE(!aven_core_folio_open(owner, child, id.c_str(), 0));
  auto other = aven_core_folio_open(owner, child, nullptr, 0);
  REQUIRE(other && Identifier(other) != id);
  Shortcuts(owner, pane, other);
  aven_core_regular_window_close(child);
  REQUIRE(!aven_core_folio_info(other));
  REQUIRE(Edit(other, FolioNote) == 0);
  REQUIRE(aven_core_folio_close(other) == 1);
  REQUIRE(!Has(Read(workspace), id) && !Has(Read(workspace), "Field notes"));
  // Clean panes must not pin a closed workspace or keep its children active.
  child = aven_core_regular_window_open(owner, nullptr);
  REQUIRE(child && HasRows(child));
  other = aven_core_folio_open(owner, child, nullptr, 0);
  REQUIRE(other);
  aven_core_workspace_close(owner);
  REQUIRE(!HasRows(child));
  REQUIRE(!aven_core_folio_info(pane) && !aven_core_folio_info(other));
  REQUIRE(Edit(pane, FolioNote) == 0 && Edit(other, FolioNote) == 0);
  size_t hit[3]{};
  double caret[4]{};
  REQUIRE(!aven_core_folio_input(pane, input, nullptr, 0, true, false));
  REQUIRE(!aven_core_folio_caret(pane, caret));
  REQUIRE(!aven_core_folio_text_hit(pane, 0, 0, 1, hit));
  REQUIRE(aven_core_folio_rename(pane, "stale") == 0);
  owner = open();
  REQUIRE(!aven_core_folio_list(owner, child));
  REQUIRE(aven_core_folio_close(pane) == 1);
  REQUIRE(aven_core_folio_close(other) == 1);
  aven_core_regular_window_close(child);
  REQUIRE(Read(file) == committed && Read(backup) == previous);
  REQUIRE(Has(Take(aven_core_folio_list(owner, nullptr)), "Field notes"));
  pane = aven_core_folio_open(owner, nullptr, id.c_str(), 0);
  REQUIRE(pane);
  const auto restored = Take(aven_core_folio_info(pane));
  REQUIRE(Has(restored, "\"count\":3") && Has(restored, "\"canUndo\":false"));
#ifdef _WIN32
  if (render)
    Render(pane);
#endif

  // An external replacement must survive both autosave and a failed close.
  const auto saved = storage / "saved";
  fs::rename(file, saved);
  std::ofstream(file, std::ios::binary) << "external";
  REQUIRE(Edit(pane, FolioNote) == 4);
  REQUIRE(aven_core_folio_close(pane) == 0);
  REQUIRE(Has(Take(aven_core_folio_info(pane)), "\"unsaved\":true"));
  REQUIRE(Read(file) == "external");
  fs::rename(file, storage / "external");
  fs::rename(saved, file);
  REQUIRE(aven_core_folio_rename(pane, "Field notes") == 4);
  REQUIRE(Read(file) == committed && Read(backup) == previous);
  // A dirty pane retains only the file lock until retry succeeds.
  child = aven_core_regular_window_open(owner, nullptr);
  REQUIRE(child && HasRows(child));
  aven_core_workspace_close(owner);
  REQUIRE(!HasRows(child));
  REQUIRE(!aven_core_folio_info(pane) && Edit(pane, FolioNote) == 0);
  int32_t busy = -1;
  REQUIRE(!aven_core_workspace_open(reinterpret_cast<const char*>(path.c_str()),
                                    &busy, nullptr));
  REQUIRE(busy == AVEN_WORKSPACE_BUSY);
  REQUIRE(aven_core_folio_flush(pane) == 1);
  owner = open();
  REQUIRE(aven_core_folio_close(pane) == 1);
  aven_core_regular_window_close(child);
  pane = aven_core_folio_open(owner, nullptr, id.c_str(), 0);
  REQUIRE(pane && Has(Take(aven_core_folio_info(pane)), "\"count\":4"));
  REQUIRE(aven_core_folio_close(pane) == 1);
  aven_core_workspace_close(owner);

  owner = open();
  const auto removed = ManageLibrary(owner, storage);
  const auto expired = Generation(owner, nullptr, removed);
  aven_core_workspace_close(owner);
  owner = open();
  const auto generation = Generation(owner, nullptr, removed);
  const auto purge = [&](const std::string& token) {
    return Take(aven_core_folio_manage(owner, nullptr, 4, removed.c_str(),
                                       token.c_str()));
  };
  const auto trash = storage / (removed + ".trashed");
  REQUIRE(Has(purge(expired), "stale") && fs::is_regular_file(trash));
  const auto recovery = storage / (removed + ".recovery");
  fs::create_directories(recovery);

  const auto foreign = recovery / "unrelated";
  std::ofstream(foreign, std::ios::binary) << "keep";
  REQUIRE(Has(purge(generation), "storage") && Read(foreign) == "keep");
  fs::rename(foreign, storage / "kept");
  REQUIRE(DocumentID(purge(generation)) == removed);
  REQUIRE(!fs::exists(trash) && !fs::exists(recovery));
  REQUIRE(Has(Take(aven_core_folio_list(owner, nullptr)), "Outline (Copy)"));
  aven_core_workspace_close(owner);
  std::cout << "Folio copy, cross-window trash, restore, stale confirmation "
               "and removal passed"
            << std::endl;

  // Damage the fixture's primary. Recovery creates a distinct private copy.
  std::ofstream(file, std::ios::binary) << "damaged";
  owner = open();
  const auto listing = Take(aven_core_folio_list(owner, nullptr));
  REQUIRE(Has(listing, R"("recovery":true)"));
  REQUIRE(Has(listing, R"("recoveryReason":"unreadable")"));
  REQUIRE(Has(listing, R"("recoveryDate":)"));
  REQUIRE(!aven_core_folio_open(owner, nullptr, id.c_str(), 0));
  pane = aven_core_folio_open(owner, nullptr, id.c_str(), 1);
  REQUIRE(pane && Identifier(pane) != id);
  const auto recovered = Take(aven_core_folio_info(pane));
  REQUIRE(Has(recovered, "Field notes (Recovered)") &&
          Has(recovered, "\"count\":3"));
  REQUIRE(Read(file) == "damaged");
  REQUIRE(aven_core_folio_close(pane) == 1);
  aven_core_workspace_close(owner);
  std::cout << "Folio local editing, reopen, window isolation, close veto, "
               "retry and recovery passed"
            << std::endl;
  return 0;
}
}  // namespace

#ifdef _WIN32
int wmain(int argc, wchar_t** argv) {
  REQUIRE(argc == 2 ||
          (argc == 3 && std::wstring_view(argv[2]) == L"--render"));
#else
int main(int argc, char** argv) {
  REQUIRE(argc == 2);
#endif
  return Run(argv[1], argc == 3);
}
