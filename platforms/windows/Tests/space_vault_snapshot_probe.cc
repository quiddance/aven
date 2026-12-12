#include "../chromium/vault_files.h"

#include <cstdio>

using namespace aven::windows;

namespace {
struct Probe {
  std::wstring root;
  size_t nodes = 0, directories = 0, files = 0, streams = 0;
  uint64_t bytes = 0;
  bool bounded = false;

  static std::wstring Label(std::wstring_view relative) {
    if (relative.empty())
      return L"<storage>";
    if (relative == L"cipher" || relative.starts_with(L"cipher\\")) {
      if (relative.find_first_not_of(
              L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
              L"0123456789-_.\\") == relative.npos)
        return std::wstring(relative);
      return L"<opaque-cipher-leaf>";
    }
    if (relative == L"key" || relative == L"state" ||
        relative == L"retirement" || relative == L"mount")
      return std::wstring(relative);
    return L"<unknown-root-leaf>";
  }
  bool Fail(const char* stage,
            std::wstring_view relative,
            DWORD error,
            bool directory = false,
            size_t stream_count = 0,
            bool named = false) {
    std::fprintf(stdout,
                 "PROBE stage=%s leaf=%ls path_units=%zu directory=%d "
                 "node_streams=%zu named=%d nodes=%zu dirs=%zu files=%zu "
                 "streams=%zu bytes=%llu error=%lu limit=%d\n",
                 stage, Label(relative).c_str(),
                 root.size() + (relative.empty() ? 0 : relative.size() + 1),
                 directory, stream_count, named, nodes, directories, files,
                 streams, static_cast<unsigned long long>(bytes), error,
                 bounded);
    std::fflush(stdout);
    SetLastError(error);
    return false;
  }
  bool Walk(const std::wstring& relative, unsigned depth) {
    using namespace vault_files;
    if (depth > 128 || nodes >= 4096) {
      bounded = true;
      return Fail("probe-node-limit", relative, ERROR_SUCCESS);
    }
    if (!relative.empty() && relative != L"cipher" &&
        !relative.starts_with(L"cipher\\") && relative != L"key" &&
        relative != L"state" && relative != L"retirement" &&
        relative != L"mount")
      return Fail("probe-unknown-root-leaf", relative, ERROR_SUCCESS);
    const auto path = relative.empty() ? root : Join(root, relative);
    auto file = OpenNode(path);
    if (!file)
      return Fail("open-node", relative, GetLastError());
    BY_HANDLE_FILE_INFORMATION info{};
    if (!GetFileInformationByHandle(file.get(), &info))
      return Fail("file-information", relative, GetLastError());
    const bool directory = info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY;
    if ((info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (!directory && info.nNumberOfLinks != 1))
      return Fail("ordinary-single-link", relative, ERROR_SUCCESS, directory);
    if (!ReferenceIdentity(file.get()))
      return Fail("reference-identity", relative, GetLastError(), directory);
    ++nodes;
    directory ? ++directories : ++files;
    std::set<std::wstring> names;
    WIN32_FIND_STREAM_DATA stream{};
    const HANDLE enumeration =
        FindFirstStreamW(path.c_str(), FindStreamInfoStandard, &stream, 0);
    if (enumeration != INVALID_HANDLE_VALUE) {
      bool valid = true;
      do {
        const std::wstring name(stream.cStreamName);
        const bool named = name != L"::$DATA";
        const auto failed = [&](const char* stage, DWORD error) {
          return Fail(stage, relative, error, directory, names.size(), named);
        };
        if (names.size() >= 64) {
          bounded = true;
          valid = failed("probe-stream-limit", ERROR_SUCCESS);
          break;
        }
        if (!name.starts_with(L":") || !name.ends_with(L":$DATA") ||
            name.find_first_of(L"\\/\r\n") != name.npos ||
            (named &&
             (name.size() <= 7 || name.substr(1, name.size() - 7).find(L':') !=
                                      std::wstring::npos))) {
          valid = failed("stream-name-shape", ERROR_SUCCESS);
          break;
        }
        if (directory && named) {
          valid = failed("directory-named-stream", ERROR_SUCCESS);
          break;
        }
        names.insert(name);
        ++streams;
        if (!directory) {
          auto data = OpenNode(path + (named ? name : L""));
          LARGE_INTEGER length{};
          if (!data || !GetFileSizeEx(data.get(), &length)) {
            valid = failed("stream-open-or-size", GetLastError());
            break;
          }
          if (length.QuadPart < 0 || length.QuadPart > 64 * 1024 * 1024 ||
              bytes + static_cast<uint64_t>(length.QuadPart) >
                  256 * 1024 * 1024) {
            bounded = true;
            valid = failed("probe-byte-limit", ERROR_SUCCESS);
            break;
          }
          bytes += static_cast<uint64_t>(length.QuadPart);
          if (!HashHandle(data.get())) {
            valid = failed("stream-hash", GetLastError());
            break;
          }
        }
      } while (FindNextStreamW(enumeration, &stream));
      const DWORD terminal = GetLastError();
      FindClose(enumeration);
      if (!valid) {
        SetLastError(terminal);
        return false;
      }
      if (terminal != ERROR_HANDLE_EOF)
        return Fail("stream-enumeration-terminal", relative, terminal,
                    directory, names.size());
    } else {
      const DWORD error = GetLastError();
      if (error != ERROR_HANDLE_EOF)
        return Fail("stream-enumeration-open", relative, error, directory);
    }
    if (!directory && !names.contains(L"::$DATA"))
      return Fail("missing-default-stream", relative, ERROR_SUCCESS);
    if (!directory)
      return true;
    WIN32_FIND_DATAW child{};
    const HANDLE search = FindFirstFileW(Join(path, L"*").c_str(), &child);
    if (search == INVALID_HANDLE_VALUE) {
      const DWORD error = GetLastError();
      return error == ERROR_FILE_NOT_FOUND ||
             Fail("child-enumeration-open", relative, error, true);
    }
    bool valid = true;
    do {
      const std::wstring name(child.cFileName);
      if (name == L"." || name == L"..")
        continue;
      if (!Leaf(name)) {
        valid = Fail("child-leaf-shape", relative, ERROR_SUCCESS, true);
        break;
      }
      if (!Walk(relative.empty() ? name : relative + L"\\" + name, depth + 1)) {
        valid = false;
        break;
      }
    } while (FindNextFileW(search, &child));
    const DWORD terminal = GetLastError();
    FindClose(search);
    if (!valid) {
      SetLastError(terminal);
      return false;
    }
    return terminal == ERROR_NO_MORE_FILES ||
           Fail("child-enumeration-terminal", relative, terminal, true);
  }
};
}  // namespace

int wmain(int count, wchar_t** arguments) {
  using namespace vault_files;
  if (count != 3)
    return 2;
  const std::wstring root(arguments[1]), encoded(arguments[2]);
  if (encoded.find_first_not_of(L"0123456789:") != encoded.npos)
    return 2;
  const auto expected =
      DecodeIdentity(std::string(encoded.begin(), encoded.end()));
  const auto separator = root.rfind(L'\\');
  const auto parent =
      separator == root.npos ? root.npos : root.rfind(L'\\', separator - 1);
  if (!expected || !expected->volume || separator == root.npos ||
      parent == root.npos ||
      root.substr(parent + 1, separator - parent - 1) != L"Aven Vaults" ||
      !space_vault::PlainDirectory(root, false))
    return 2;
  const auto credential = root.substr(separator + 1);
  if (credential.find_first_not_of(L"0123456789ABCDEF-") != credential.npos ||
      !space_vault::CanonicalId(
          std::string(credential.begin(), credential.end())))
    return 2;
  Probe probe{root};
  auto control = OpenNode(root, READ_CONTROL);
  if (!control) {
    probe.Fail("storage-read-control-open", L"", GetLastError());
    return 1;
  }
  const auto identity = FileIdentity(control.get());
  if (!identity) {
    probe.Fail("storage-read-control-file-id", L"", GetLastError());
    return 1;
  }
  if (*identity != *expected || !Ordinary(control.get(), true) ||
      !PrivateACL(control.get())) {
    probe.Fail("probe-root-identity-or-permissions", L"", GetLastError());
    return 1;
  }
  std::puts("PROBE storage-read-control-file-id=valid exact-root=1");
  if (!probe.Walk(L"", 0))
    return probe.bounded ? 3 : 1;
  std::printf(
      "PROBE snapshot-predicates=passed nodes=%zu dirs=%zu files=%zu "
      "streams=%zu bytes=%llu\n",
      probe.nodes, probe.directories, probe.files, probe.streams,
      static_cast<unsigned long long>(probe.bytes));
  return 0;
}
