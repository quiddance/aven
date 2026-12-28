"""Windows Private Space transitions with synthetic UI, SDK and file peers."""

import unittest

import links_settings_test as peers

WINDOWS = peers.ROOT / "platforms/windows"


def function(source, signature):
    start = source.index(signature)
    return source[start : source.index("\n}", start) + 2]


class ProtectionRecoveryTests(unittest.TestCase):
    def test_populated_copy_needs_catalog_and_readable_final_profile(self):
        vault = (WINDOWS / "chromium/vault.h").read_text()
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
namespace windows::space_vault {
std::wstring IoPath(const std::wstring& path) { return path; }
}
namespace windows::vault_files {
struct Entry {
  unsigned identity;
  std::string streams;
  int attributes = 0;
  bool operator==(const Entry&) const = default;
};
using Tree = std::map<std::wstring, Entry>;
bool SameContents(const Tree& a, const Tree& b, bool identities = false) {
  if (identities) return a == b;
  if (a.size() != b.size()) return false;
  for (auto& [name, entry] : a)
    if (!b.contains(name) || b.at(name).streams != entry.streams) return false;
  return true;
}
}
using windows::vault_files::Tree;
constexpr int CUSTOS_SEALING = 1, CUSTOS_LOCKED = 2, FILE_ATTRIBUTE_DIRECTORY = 4;
constexpr int READ_CONTROL = 1, GENERIC_READ = 2, WRITE_DAC = 4, FILE_LIST_DIRECTORY = 8;
constexpr int FILE_SHARE_READ = 1, FILE_SHARE_WRITE = 2, FILE_SHARE_DELETE = 4, MOVEFILE_WRITE_THROUGH = 8;
struct PrivateSecurity { bool AllowClosedStubRemoval(unsigned*) { return true; } };
struct WindowsVault {
  struct Client {
    int state = CUSTOS_SEALING;
    int status() { return state; }
    bool owns_mount() { return false; }
    bool RelocateClosedAlias(const std::wstring&) { return true; }
  } client;
  Client *client_ = &client, *backend_ = &client;
  std::wstring mounted_root_ = L"source", removal_ = L"stage", temporary_ = L"stub", data_ = L"data";
  struct { std::wstring value() const { return L"target"; } } profile_path_;
  Tree source{{L"", {1, "root", FILE_ATTRIBUTE_DIRECTORY}}, {L"Bookmarks", {2, "items"}},
              {L"History", {3, "history"}}, {L"AvenDownloads.sqlite", {4, "index"}}};
  Tree stage, target, removal_source_tree_, removal_tree_, retired_tree_;
  uint64_t removal_token_ = 0;
  unsigned removal_id_ = 0, alias_id_ = 7;
  std::unique_ptr<unsigned> ordinary_;
  std::string phase_;
  std::wstring control_ = L"control";
  unsigned control_id_ = 12;
  std::u16string error_;
  bool publication_attempted_ = false, removal_published_ = false, removal_discard_only_ = false;
  bool ordinary_usable_ = false, removal_committed_ = false;
  bool interrupted = false, stale = false, unreadable = false;
  bool ValidateRetainedMount() { return true; }
  std::optional<Tree> ProfileSnapshot(const std::wstring& path) {
    if (path == mounted_root_) return source;
    if (path == removal_) return stage;
    assert(path == profile_path_.value());
    if (unreadable) return {};
    return target;
  }
  bool SavePrivateTree(const wchar_t*, const Tree&) { return true; }
  bool Directory(const std::wstring&) { return true; }
  std::unique_ptr<unsigned> OpenNode(const std::wstring& path, int, int = 0) {
    return std::make_unique<unsigned>(path == profile_path_.value() && target.empty() ? alias_id_ : 11);
  }
  std::optional<unsigned> FileIdentity(unsigned* node) { return *node; }
  bool PrivateACL(unsigned*) { return true; }
  int CopyOmissions() { return 0; }
  bool Copy(const std::wstring&, const std::wstring&, const Tree& tree, int) {
    stage = tree;
    for (auto& [name, entry] : stage) entry.identity += 10;
    if (interrupted) stage.erase(L"History");
    return !interrupted;
  }
  bool Fail(const char16_t*) { return false; }
  void BuildRebindings(const Tree&, const Tree&) {}
  bool SaveRemovalReceipt(const std::wstring&, std::string_view phase) { phase_ = phase; return true; }
  bool ReadRemovalReceipt(const std::wstring&) { return !phase_.empty(); }
  bool SameOwnedDirectory(const std::wstring& path, unsigned id) {
    return path == control_ ? id == 12 : id == 11;
  }
  std::wstring Join(const std::wstring& a, std::wstring_view b) { return a + std::wstring(b); }
  bool Ordinary(unsigned*, bool) { return true; }
  bool Seal() { client.state = CUSTOS_LOCKED; return true; }
  std::optional<Tree> Snapshot(const std::wstring&) { return source; }
  bool MoveFileExW(const wchar_t* from, const wchar_t*, int) {
    if (from == removal_) {
      target = stage;
      if (stale) target.at(L"History").streams = "changed";
    }
    return true;
  }
  bool PrepareRemoval(uint64_t);
  bool AcceptRemovalIndexCopy();
  bool PublishRemoval();
  bool PreserveRemovalPublication();
};
"""
        for name in ("PrepareRemoval", "AcceptRemovalIndexCopy", "PublishRemoval", "PreserveRemovalPublication"):
            fixture += function(vault, "inline bool WindowsVault::" + name + "(") + "\n"
        recovery = function(vault, "inline std::unique_ptr<WindowsVault> WindowsVault::RecoverOrdinary(")
        fixture += "WindowsVault* Resume(WindowsVault* result) {\n"
        fixture += recovery[recovery.index("  if (!result->ReadRemovalReceipt") :]
        fixture += r"""
int main() {
  const auto original = WindowsVault{}.source;
  WindowsVault interrupted;
  interrupted.interrupted = true;
  assert(!interrupted.PrepareRemoval(9) && !interrupted.PublishRemoval());
  assert(interrupted.target.empty() && interrupted.source == original && !interrupted.ordinary_usable_);
  WindowsVault pending;
  assert(pending.PrepareRemoval(10));
  assert(!pending.PublishRemoval() && pending.target.empty());
  pending.stage.erase(L"AvenDownloads.sqlite");
  assert(!pending.AcceptRemovalIndexCopy() && !pending.PublishRemoval());
  assert(pending.source == original && pending.target.empty());
  for (int fault : {1, 2, 0}) {
    WindowsVault vault;
    vault.unreadable = fault == 1;
    vault.stale = fault == 2;
    assert(vault.PrepareRemoval(11));
    vault.stage.at(L"AvenDownloads.sqlite").streams = "rebound";
    assert(vault.AcceptRemovalIndexCopy());
    if (fault) {
      assert(!vault.PublishRemoval() && !vault.ordinary_usable_);
      assert(!vault.PreserveRemovalPublication() && !vault.publication_attempted_);
    } else {
      assert(vault.PublishRemoval() && vault.ordinary_usable_);
      assert(vault.PreserveRemovalPublication() && vault.phase_ == "workspace-publishing");
      assert(!vault.PreserveRemovalPublication());
      assert(vault.target.at(L"History").streams == "history");
      assert(vault.target.at(L"AvenDownloads.sqlite").streams == "rebound");
      // Replay the startup decision after Core reports ordinary ownership.
      WindowsVault reopened;
      reopened.target = vault.target;
      reopened.phase_ = "copy-ready";
      reopened.removal_id_ = vault.removal_id_;
      assert(!Resume(&reopened)->ordinary_usable_);
      reopened.phase_ = vault.phase_;
      ++reopened.removal_id_;
      assert(!Resume(&reopened)->ordinary_usable_);
      reopened.removal_id_ = vault.removal_id_;
      assert(Resume(&reopened)->ordinary_usable_ && reopened.removal_committed_);
      assert(reopened.target.at(L"Bookmarks").streams == "items");
    }
    assert(vault.source == original && !vault.removal_committed_);
  }
}
"""
        peers.LinksSettingsTests.compile_run(self, fixture)

    def test_interrupted_form_clears_input_and_ignores_old_success(self):
        source = (WINDOWS / "WinUI/SpacesManager.h").read_text()
        reset = source[source.index("    if (reset_unlock &&") : source.index("    // A terminal refusal")]
        result = source[
            source.index("    if (active_request_ && result.request == active_request_)") : source.index(
                "    if (dialog_ && (guarded_form_ticket_"
            )
        ]
        fixture = (
            r"""
#include <cassert>
#include <memory>
#include <string>
#include <vector>
struct Field {
  std::shared_ptr<std::wstring> text = std::make_shared<std::wstring>(L"draft");
  auto Password() const { return *text; }
  void Password(const wchar_t* value) const { *text = value; }
};
struct Dialog {
  bool open = true;
  explicit operator bool() const { return open; }
  void Hide() { open = false; }
};
struct Result { unsigned request; bool busy, succeeded; const wchar_t* message; };
struct Form {
  unsigned active_request_ = 42, guarded_form_ticket_ = 0, form_generation_ = 1;
  bool form_result_busy_ = true;
  std::vector<Field> form_secrets_{2};
  std::shared_ptr<int> lifetime_ = std::make_shared<int>();
  bool bound() { return true; }
  Dialog dialog_;
  std::string pending_space_ = "space";
  std::wstring form_error_;
  void SetStatus(std::wstring& status, const wchar_t* value) { status = value; }
"""
            + peers.method(source, "  void ClearFormSecrets()")
            + "\n  bool Update(bool reset_unlock, Result result) {\n"
            + reset
            + result
            + r"""
    return true;
  }
};
int main() {
  Form form;
  assert(form.Update(false, {42, true, false, nullptr}));
  assert(!form.form_error_.empty() && form.form_result_busy_ && form.dialog_.open);
  assert(form.Update(false, {42, true, false, L"Specific reason"}));
  assert(form.form_error_ == L"Specific reason");
  assert(form.Update(true, {}));
  assert(!form.form_result_busy_ && !form.active_request_ && !form.form_error_.empty());
  for (const auto& field : form.form_secrets_) assert(field.Password().empty());
  assert(form.Update(false, {42, false, true, nullptr}) && form.dialog_.open);
  form.active_request_ = 43;
  assert(form.Update(false, {43, false, false, L"Proof declined"}));
  assert(form.dialog_.open && !form.active_request_ && form.form_error_ == L"Proof declined");
  form.active_request_ = 44;
  assert(form.Update(true, {44, false, true, nullptr}) && !form.dialog_.open);
}
"""
        )
        peers.LinksSettingsTests.compile_run(self, fixture)

    def test_recovery_picker_cancel_and_changed_owner_stop_before_storage(self):
        native = (WINDOWS / "chromium/spaces_manager_native.h").read_text()
        start = function(native, "void StartNativeSpacesPassword(")
        picker = start[start.index("  std::wstring error;") : start.index("  weak->OpenWindowsPrivateSpace(")]
        fixture = (
            r"""
#include <cassert>
#include <string>
namespace base { using FilePath = std::string; }
struct Proof { int token; };
struct Owner {
  Proof authentication{5};
  struct { int generation; bool busy; Proof* authentication; int request; } native_spaces_{3, true, &authentication, 7};
  int host_ = 1, storage = 0, cancelled = 0;
  std::string destination;
  bool current = true, retired = false;
  Owner* spaces_manager_api_ = this;
  bool NativeSpacesOwner() { return current; }
  int PinnedLibraryContext() { return 2; }
  bool can_invoke(int, int, int request) { return request == 7; }
  std::string ChooseNativeSpaceRecovery(int, std::wstring& error) {
    if (destination.empty()) error = L"Cancelled";
    if (retired) ++native_spaces_.generation;
    return destination;
  }
  void CompleteNativeSpacesAuthentication(int generation, bool accepted, std::wstring error) {
    assert(generation == native_spaces_.generation && !accepted && !error.empty());
    ++cancelled;
  }
  void Submit() {
    auto* weak = this;
    bool enrollment = true;
    const int generation = native_spaces_.generation;
"""
            + picker
            + r"""
    ++storage;
  }
};
int main() {
  Owner owner;
  owner.Submit();
  assert(!owner.storage && owner.cancelled == 1);
  owner.destination = "synthetic-selection";
  owner.current = false;
  owner.Submit();
  assert(!owner.storage && owner.cancelled == 2);
  owner.current = true;
  owner.retired = true;
  owner.Submit();
  assert(!owner.storage && owner.cancelled == 2);
  owner.retired = false;
  owner.Submit();
  assert(owner.storage == 1 && owner.cancelled == 2);
}
"""
        )
        peers.LinksSettingsTests.compile_run(self, fixture)

    def test_failed_recovery_export_and_denied_live_proof_stop_the_change(self):
        vault = (WINDOWS / "chromium/vault.h").read_text()
        desktop = (WINDOWS.parent / "desktop/chromium/desktop.cc").read_text()
        export = vault[
            vault.index("    std::vector<uint8_t> readback;") : vault.index("    client_->DiscardPrepared();")
        ]
        opening = function(desktop, "void Desktop::OpenWindowsPrivateSpace(")
        proof = opening[
            opening.index("              const bool current") : opening.index("              auto complete")
        ]
        fixture = (
            r"""
#include <cassert>
#include <cstdint>
#include <string>
#include <vector>
namespace custos::windows {
struct Storage {
  static bool SaveRecoveryKit(int path, int, int, std::vector<uint8_t>& readback) {
    readback = {1};
    return path == 1;
  }
};
}
constexpr int CUSTOS_OK = 0, CUSTOS_CONFIRM_RECOVERY = 1, CUSTOS_AUTHENTICATION = 2;
struct WindowsVault {
  static std::u16string FailureMessage(int, int) { return u"Rejected"; }
  std::u16string error() { return {}; }
  struct { int bytes() { return 0; } } kit;
  struct { int path; int value() { return path; } bool empty() { return !path; } } recovery;
  int forbidden_roots = 0, result = 0, creates = 0;
  WindowsVault* client_ = this;
  bool creation_attempted_ = false;
  std::u16string error_;
  void SecureZeroMemory(uint8_t*, size_t) {}
  int Create(const std::vector<uint8_t>& input) {
    assert(input.size() == 1 && recovery.path == 1);
    ++creates;
    return CUSTOS_OK;
  }
  bool Export(int path) {
    recovery.path = path;
"""
            + export
            + r"""
    return true;
  }
};
struct Owner {
  bool opening_encrypted_profile_ = true, closing_ = false;
  int encrypted_generation_ = 4, cancelled = 0, drains = 0;
  struct { int token = 9; } request;
  void FinishSpaceAuthentication(int token, bool accepted) { assert(token == 9 && !accepted); ++cancelled; }
  struct Reply {
    void Run(std::u16string error, bool) { assert(!error.empty()); }
  };
  void Prove(int result, int generation) {
    Owner *root = this, *initiator = this;
    WindowsVault live;
    auto* vault = &live;
    int credential = 1;
    Reply done;
"""
            + proof
            + r"""
    ++drains;
  }
};
int main() {
  WindowsVault vault;
  assert(!vault.Export(0) && !vault.Export(2) && !vault.creation_attempted_ && !vault.creates);
  assert(vault.Export(1) && vault.creation_attempted_ && vault.creates == 1);
  Owner owner;
  owner.Prove(CUSTOS_AUTHENTICATION, 4);
  assert(!owner.opening_encrypted_profile_ && owner.cancelled == 1 && !owner.drains);
  owner.Prove(CUSTOS_OK, 3);
  assert(owner.cancelled == 2 && !owner.drains);
  owner.Prove(CUSTOS_OK, 4);
  assert(owner.cancelled == 2 && owner.drains == 1);
}
"""
        )
        peers.LinksSettingsTests.compile_run(self, fixture)
