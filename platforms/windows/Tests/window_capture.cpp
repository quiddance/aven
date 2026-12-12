#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <limits>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

namespace {
using namespace winrt;
using namespace winrt::Windows::Graphics::Capture;

bool OwnsWindow(HWND window, DWORD expected_pid) {
  DWORD owner = 0;
  GetWindowThreadProcessId(window, &owner);
  return expected_pid && owner == expected_pid &&
         GetAncestor(window, GA_ROOT) == window && IsWindowVisible(window) &&
         !IsIconic(window);
}

void VerifyPath(HANDLE process, const wchar_t* expected) {
  wchar_t path[32768];
  DWORD size = std::size(path);
  check_bool(QueryFullProcessImageNameW(process, 0, path, &size));
  if (_wcsicmp(path, expected) != 0)
    throw hresult_error(E_ACCESSDENIED, L"Unexpected process image");
}

void WriteBytes(HANDLE file, const void* bytes, DWORD count) {
  DWORD written = 0;
  check_bool(WriteFile(file, bytes, count, &written, nullptr));
  if (written != count)
    throw hresult_error(E_FAIL, L"Could not save capture output");
}

constexpr uint64_t kDeliveredMotionBytes = UINT64_C(512) * 1024 * 1024;

constexpr bool FitsDeliveredBudget(uint64_t written, uint64_t frame_bytes) {
  return frame_bytes && written <= kDeliveredMotionBytes &&
         frame_bytes <= kDeliveredMotionBytes - written;
}

static_assert(FitsDeliveredBudget(0, kDeliveredMotionBytes) &&
              !FitsDeliveredBudget(0, 0) &&
              !FitsDeliveredBudget(kDeliveredMotionBytes, 1) &&
              !FitsDeliveredBudget(kDeliveredMotionBytes + 1, 1) &&
              !FitsDeliveredBudget(1, UINT64_MAX));

// Zero is invalid; only the caller's canonical positive int64 plus LF is read.
constexpr int64_t ParseActionEnd(std::string_view bytes) {
  if (bytes.size() < 2 || bytes.size() > 20 || bytes.back() != '\n' ||
      bytes.front() < '1' || bytes.front() > '9')
    return 0;
  int64_t value = 0;
  for (size_t i = 0; i + 1 < bytes.size(); ++i) {
    if (bytes[i] < '0' || bytes[i] > '9')
      return 0;
    const int64_t digit = bytes[i] - '0';
    if (value > (std::numeric_limits<int64_t>::max() - digit) / 10)
      return 0;
    value = value * 10 + digit;
  }
  return value;
}

static_assert(ParseActionEnd("1\n") == 1 &&
              ParseActionEnd("9007199254740993\n") ==
                  INT64_C(9007199254740993) &&
              ParseActionEnd("9223372036854775807\n") ==
                  std::numeric_limits<int64_t>::max() &&
              ParseActionEnd("9223372036854775808\n") == 0 &&
              ParseActionEnd("10000000000000000000\n") == 0 &&
              ParseActionEnd("") == 0 && ParseActionEnd("0\n") == 0 &&
              ParseActionEnd("01\n") == 0 && ParseActionEnd("-1\n") == 0 &&
              ParseActionEnd("+1\n") == 0 && ParseActionEnd(" 1\n") == 0 &&
              ParseActionEnd("1\r\n") == 0 && ParseActionEnd("1") == 0 &&
              ParseActionEnd("1\nx") == 0 &&
              ParseActionEnd(std::string_view("1\0\n", 3)) == 0);

bool ReadActionEnd(const std::filesystem::path& output,
                   const BY_HANDLE_FILE_INFORMATION& directory_identity,
                   handle& completion,
                   int64_t& action_end) {
  if (completion)
    return true;
  const HANDLE opened = CreateFileW(
      (output / L"action-end.qpc").c_str(), GENERIC_READ, FILE_SHARE_READ,
      nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (opened == INVALID_HANDLE_VALUE) {
    const auto error = GetLastError();
    if (error == ERROR_FILE_NOT_FOUND)
      return false;
    throw hresult_error(HRESULT_FROM_WIN32(error));
  }
  handle candidate{opened};
  BY_HANDLE_FILE_INFORMATION file{};
  check_bool(GetFileInformationByHandle(candidate.get(), &file));
  if ((file.dwFileAttributes &
       (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) ||
      file.nNumberOfLinks != 1 || file.nFileSizeHigh || file.nFileSizeLow < 2 ||
      file.nFileSizeLow > 20 ||
      file.dwVolumeSerialNumber != directory_identity.dwVolumeSerialNumber)
    throw hresult_error(E_ACCESSDENIED,
                        L"Action completion is not a plain bounded file");
  const HANDLE parent = CreateFileW(
      output.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
      nullptr, OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (parent == INVALID_HANDLE_VALUE)
    throw_last_error();
  handle retained_parent{parent};
  BY_HANDLE_FILE_INFORMATION current_directory{};
  check_bool(
      GetFileInformationByHandle(retained_parent.get(), &current_directory));
  if (!(current_directory.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
      (current_directory.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
      current_directory.dwVolumeSerialNumber !=
          directory_identity.dwVolumeSerialNumber ||
      current_directory.nFileIndexHigh != directory_identity.nFileIndexHigh ||
      current_directory.nFileIndexLow != directory_identity.nFileIndexLow)
    throw hresult_error(E_ACCESSDENIED, L"Action completion directory changed");
  char bytes[20];
  DWORD read = 0;
  check_bool(
      ReadFile(candidate.get(), bytes, file.nFileSizeLow, &read, nullptr));
  const auto value = ParseActionEnd(std::string_view(bytes, read));
  if (read != file.nFileSizeLow || !value)
    throw hresult_error(E_INVALIDARG,
                        L"Action completion is not canonical int64 LF");
  action_end = value;
  completion = std::move(candidate);  // Keep the token immutable through exit.
  return true;
}

struct GhostScene {
  HWND window = nullptr;
  uintptr_t generation = 0;
  bool operator==(const GhostScene& other) const {
    return window == other.window && generation == other.generation;
  }
};

GhostScene OwnedDragScene(HWND owner, DWORD pid, const RECT& owner_bounds) {
  RECT bounds{};
  wchar_t name[128];
  DWORD owner_pid = 0;
  const auto thread = GetWindowThreadProcessId(owner, &owner_pid);
  if (!thread || owner_pid != pid || GetForegroundWindow() != owner ||
      !IsWindowEnabled(owner) || !GetWindowRect(owner, &bounds) ||
      !EqualRect(&bounds, &owner_bounds) ||
      !GetClassNameW(owner, name, std::size(name)) ||
      std::wcscmp(name, L"AvenPrimaryIslandWindow") != 0)
    throw hresult_error(E_ACCESSDENIED, L"Drag capture owner changed");
  GhostScene scene;
  std::vector<HWND> seen;
  for (auto next = GetWindow(owner, GW_HWNDPREV); next;
       next = GetWindow(next, GW_HWNDPREV)) {
    if (seen.size() == 256 ||
        std::find(seen.begin(), seen.end(), next) != seen.end())
      throw hresult_error(E_ACCESSDENIED, L"Secondary scene was truncated");
    seen.push_back(next);
    if (!IsWindowVisible(next))
      continue;
    RECT secondary{}, intersection{};
    if (!GetWindowRect(next, &secondary))
      throw_last_error();
    const auto style = GetWindowLongPtrW(next, GWL_STYLE);
    const auto extended = GetWindowLongPtrW(next, GWL_EXSTYLE);
    // Conservatively qualify every intersecting secondary above the owner;
    // never assume an intervening window makes a foreign popup safe to capture.
    if (!IntersectRect(&intersection, &secondary, &owner_bounds) ||
        !((style & WS_POPUP) || (extended & WS_EX_TOOLWINDOW)))
      continue;
    DWORD secondary_pid = 0;
    const auto secondary_thread =
        GetWindowThreadProcessId(next, &secondary_pid);
    constexpr auto inert =
        WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT;
    const auto generation = reinterpret_cast<uintptr_t>(
        GetPropW(next, L"AvenSidebarDragGhostGeneration"));
    if (scene.window || secondary_pid != pid || secondary_thread != thread ||
        GetWindow(next, GW_OWNER) != owner ||
        GetAncestor(next, GA_ROOT) != next || (style & WS_CHILD) ||
        (extended & inert) != inert || !generation ||
        GetPropW(next, L"AvenSidebarDragGhostOwner") != owner ||
        !GetClassNameW(next, name, std::size(name)) ||
        std::wcscmp(name, L"AvenSidebarDragGhost") != 0) {
      wchar_t after_refusal_class[128]{};
      const auto after_refusal_class_read = GetClassNameW(
          next, after_refusal_class, std::size(after_refusal_class));
      const auto after_refusal_owner = GetWindow(next, GW_OWNER);
      std::fwprintf(
          stderr,
          L"AVEN_CAPTURE_SECONDARY_REFUSAL hwnd=%llu pid=%lu thread=%lu "
          L"style=%llu extended=%llu rect=%ld,%ld,%ld,%ld generation=%llu "
          L"scene=%llu scene_generation=%llu expected_owner=%llu "
          L"expected_pid=%lu expected_thread=%lu after_refusal_nonatomic=1 "
          L"class_read=%d class=%ls owner=%llu\n",
          static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(next)),
          secondary_pid, secondary_thread,
          static_cast<unsigned long long>(style),
          static_cast<unsigned long long>(extended), secondary.left,
          secondary.top, secondary.right, secondary.bottom,
          static_cast<unsigned long long>(generation),
          static_cast<unsigned long long>(
              reinterpret_cast<uintptr_t>(scene.window)),
          static_cast<unsigned long long>(scene.generation),
          static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(owner)),
          pid, thread, after_refusal_class_read, after_refusal_class,
          static_cast<unsigned long long>(
              reinterpret_cast<uintptr_t>(after_refusal_owner)));
      throw hresult_error(E_ACCESSDENIED,
                          L"Unqualified secondary window in drag capture");
    }
    scene = {next, generation};
  }
  return scene;
}

void SaveFrame(const Direct3D11CaptureFrame& frame,
               const com_ptr<ID3D11Device>& device,
               const com_ptr<ID3D11DeviceContext>& context,
               const std::filesystem::path& output,
               bool exclusive = false) {
  const auto texture = frame.Surface()
                           .as<::Windows::Graphics::DirectX::Direct3D11::
                                   IDirect3DDxgiInterfaceAccess>();
  com_ptr<ID3D11Texture2D> source;
  check_hresult(texture->GetInterface(IID_PPV_ARGS(source.put())));
  D3D11_TEXTURE2D_DESC source_desc{};
  source->GetDesc(&source_desc);
  const auto size = frame.ContentSize();
  if (size.Width <= 0 || size.Height <= 0 ||
      static_cast<UINT>(size.Width) > source_desc.Width ||
      static_cast<UINT>(size.Height) > source_desc.Height)
    throw hresult_error(E_FAIL, L"Capture size changed");

  auto staging_desc = source_desc;
  staging_desc.Usage = D3D11_USAGE_STAGING;
  staging_desc.BindFlags = staging_desc.MiscFlags = 0;
  staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  com_ptr<ID3D11Texture2D> staging;
  check_hresult(device->CreateTexture2D(&staging_desc, nullptr, staging.put()));
  context->CopyResource(staging.get(), source.get());
  D3D11_MAPPED_SUBRESOURCE mapping{};
  check_hresult(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &mapping));
  const auto stride = static_cast<size_t>(size.Width) * 4;
  std::vector<char> pixels(stride * size.Height);
  for (int line = 0; line < size.Height; ++line) {
    const auto* source_row =
        static_cast<const char*>(mapping.pData) + line * mapping.RowPitch;
    memcpy(pixels.data() + line * stride, source_row, stride);
  }
  context->Unmap(staging.get(), 0);

  BITMAPFILEHEADER file_header{};
  BITMAPINFOHEADER bitmap_header{};
  file_header.bfType = 0x4d42;
  file_header.bfOffBits = sizeof(file_header) + sizeof(bitmap_header);
  file_header.bfSize =
      file_header.bfOffBits + static_cast<DWORD>(pixels.size());
  bitmap_header.biSize = sizeof(bitmap_header);
  bitmap_header.biWidth = size.Width;
  bitmap_header.biHeight = -size.Height;
  bitmap_header.biPlanes = 1;
  bitmap_header.biBitCount = 32;
  if (exclusive) {
    const HANDLE opened =
        CreateFileW(output.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                    CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (opened == INVALID_HANDLE_VALUE)
      throw_last_error();
    handle file{opened};
    WriteBytes(file.get(), &file_header, sizeof(file_header));
    WriteBytes(file.get(), &bitmap_header, sizeof(bitmap_header));
    WriteBytes(file.get(), pixels.data(), static_cast<DWORD>(pixels.size()));
  } else {
    std::ofstream file(output, std::ios::binary);
    file.write(reinterpret_cast<const char*>(&file_header),
               sizeof(file_header));
    file.write(reinterpret_cast<const char*>(&bitmap_header),
               sizeof(bitmap_header));
    file.write(pixels.data(), pixels.size());
    if (!file)
      throw hresult_error(E_FAIL, L"Could not save the captured bitmap");
  }
  std::wprintf(L"Window frame %d x %d\n", size.Width, size.Height);
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  const bool owned_drag =
      argc == 6 && std::wcscmp(argv[5], L"--motion-owned-drag") == 0;
  const bool delivered_motion =
      argc == 6 && std::wcscmp(argv[5], L"--motion-delivered") == 0;
  const bool motion = owned_drag || delivered_motion ||
                      (argc == 6 && std::wcscmp(argv[5], L"--motion") == 0);
  if (argc != 5 && !motion)
    return 2;
  const auto window =
      reinterpret_cast<HWND>(std::wcstoull(argv[1], nullptr, 10));
  const auto pid = std::wcstoul(argv[2], nullptr, 10);
  if (!OwnsWindow(window, pid))
    return 3;
  try {
    struct RestoreDpi {
      DPI_AWARENESS_CONTEXT previous;
      ~RestoreDpi() {
        if (previous)
          SetThreadDpiAwarenessContext(previous);
      }
    } dpi{owned_drag ? SetThreadDpiAwarenessContext(
                           DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
                     : nullptr};
    if (owned_drag && !dpi.previous)
      throw_last_error();
    RECT owner_bounds{};
    if (owned_drag)
      check_bool(GetWindowRect(window, &owner_bounds));
    handle process{OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,
                               FALSE, pid)};
    if (!process)
      throw_last_error();
    VerifyPath(process.get(), argv[3]);
    const std::filesystem::path output(argv[4]);
    handle directory;
    handle timeline;
    handle scenes;
    BY_HANDLE_FILE_INFORMATION owned_directory_identity{};
    if (motion) {
      // The caller supplies a fresh directory on the shared host test volume.
      if (!output.is_absolute())
        throw hresult_error(E_INVALIDARG, L"Motion output must be absolute");
      check_bool(CreateDirectoryW(output.c_str(), nullptr));
      const HANDLE opened = CreateFileW(
          output.c_str(), FILE_READ_ATTRIBUTES,
          FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
          FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
      if (opened == INVALID_HANDLE_VALUE)
        throw_last_error();
      directory = handle{opened};
      FILE_ATTRIBUTE_TAG_INFO attributes{};
      check_bool(GetFileInformationByHandleEx(directory.get(),
                                              FileAttributeTagInfo, &attributes,
                                              sizeof(attributes)));
      if (!(attributes.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
          (attributes.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT))
        throw hresult_error(E_ACCESSDENIED,
                            L"Motion output must be a plain directory");
      const HANDLE manifest = CreateFileW(
          (output / L"frames.csv").c_str(), GENERIC_WRITE, FILE_SHARE_READ,
          nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (manifest == INVALID_HANDLE_VALUE)
        throw_last_error();
      timeline = handle{manifest};
      constexpr char header[] =
          "frame,compositor_qpc_100ns,elapsed_us,width,height\n";
      WriteBytes(timeline.get(), header, sizeof(header) - 1);
      if (owned_drag) {
        check_bool(GetFileInformationByHandle(directory.get(),
                                              &owned_directory_identity));
        if (!(owned_directory_identity.nFileIndexHigh ||
              owned_directory_identity.nFileIndexLow))
          throw hresult_error(E_ACCESSDENIED,
                              L"Owned output directory identity unavailable");
        const HANDLE manifest = CreateFileW(
            (output / L"scenes.csv").c_str(), GENERIC_WRITE, FILE_SHARE_READ,
            nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (manifest == INVALID_HANDLE_VALUE)
          throw_last_error();
        scenes = handle{manifest};
        constexpr char scene_header[] =
            "frame,ghost_before,generation_before,ghost_during,"
            "generation_during,ghost_after,generation_after\n";
        WriteBytes(scenes.get(), scene_header, sizeof(scene_header) - 1);
      }
    }
    init_apartment(apartment_type::multi_threaded);
    if (!GraphicsCaptureSession::IsSupported()) {
      if (owned_drag) {
        std::fwprintf(stderr, L"UNVERIFIED: Windows capture unavailable\n");
        return 5;
      }
      return 4;
    }
    const auto factory = get_activation_factory<GraphicsCaptureItem,
                                                IGraphicsCaptureItemInterop>();
    GraphicsCaptureItem item{nullptr};
    check_hresult(factory->CreateForWindow(
        window, guid_of<GraphicsCaptureItem>(), put_abi(item)));

    com_ptr<ID3D11Device> device;
    com_ptr<ID3D11DeviceContext> context;
    check_hresult(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                                    D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr,
                                    0, D3D11_SDK_VERSION, device.put(), nullptr,
                                    context.put()));
    winrt::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice
        direct_device{nullptr};
    check_hresult(CreateDirect3D11DeviceFromDXGIDevice(
        device.as<IDXGIDevice>().get(),
        reinterpret_cast<::IInspectable**>(put_abi(direct_device))));
    auto pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
        direct_device,
        winrt::Windows::Graphics::DirectX::DirectXPixelFormat::
            B8G8R8A8UIntNormalized,
        2, item.Size());
    auto session = pool.CreateCaptureSession(item);
    if (owned_drag) {
      if (!winrt::Windows::Foundation::Metadata::ApiInformation::
              IsPropertyPresent(
                  L"Windows.Graphics.Capture.GraphicsCaptureSession",
                  L"IncludeSecondaryWindows")) {
        std::fwprintf(stderr,
                      L"UNVERIFIED: IncludeSecondaryWindows unavailable\n");
        return 5;
      }
      session.IncludeSecondaryWindows(true);
    }
    // Keep the OS border. Only drag mode includes its qualified owned ghost;
    // every mode uses the same WGC texture, with no monitor
    // capture/compositing.
    std::wprintf(L"Capture border required: %d\n", session.IsBorderRequired());
    session.IsCursorCaptureEnabled(false);
    session.StartCapture();
    const size_t kMotionFrames =
        delivered_motion ? 32 : (owned_drag ? 128 : 48);
    const auto kMotionDuration = std::chrono::seconds(owned_drag ? 6 : 3);
    const auto kMotionInterval =
        std::chrono::milliseconds(delivered_motion ? 0 : 50);
    const auto started = std::chrono::steady_clock::now();
    const auto deadline =
        started + (motion ? kMotionDuration : std::chrono::seconds(5));
    size_t count = 0;
    uint64_t delivered_bytes = 0;
    size_t stable_ghost_frames = 0;
    GhostScene observed_ghost;
    int64_t previous_time = -1;
    int64_t first_time = -1;
    int64_t action_end = -1;
    handle completion;
    bool completed = false;
    const auto action_complete = [&] {
      if (!ReadActionEnd(output, owned_directory_identity, completion,
                         action_end))
        return false;
      if (first_time < 0 || action_end <= first_time)
        throw hresult_error(E_INVALIDARG,
                            L"Action completion preceded its before-frame");
      return count >= 2 && stable_ghost_frames && previous_time > action_end;
    };
    const auto verify = [&] {
      if (!OwnsWindow(window, pid) ||
          WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT)
        throw hresult_error(E_ACCESSDENIED, L"Capture ownership was lost");
      VerifyPath(process.get(), argv[3]);
      const auto scene =
          owned_drag ? OwnedDragScene(window, pid, owner_bounds) : GhostScene{};
      if (scene.window) {
        if (observed_ghost.window && !(scene == observed_ghost))
          throw hresult_error(E_ACCESSDENIED,
                              L"Drag ghost identity changed during capture");
        observed_ghost = scene;
      }
      return scene;
    };
    verify();
    if (motion) {
      std::wprintf(L"READY\n");
      std::fflush(stdout);
    }
    auto next_sample = started;
    while (std::chrono::steady_clock::now() < deadline &&
           (!motion || count < kMotionFrames)) {
      if (owned_drag && action_complete()) {
        completed = true;
        break;
      }
      const auto before = verify();
      if (auto frame = pool.TryGetNextFrame()) {
        const auto captured = frame.SystemRelativeTime().count();
        const auto now = std::chrono::steady_clock::now();
        if (motion && (captured <= previous_time || now < next_sample)) {
          frame.Close();
          std::this_thread::sleep_for(
              std::chrono::milliseconds(delivered_motion ? 1 : 5));
          continue;
        }
        wchar_t name[32];
        std::swprintf(name, std::size(name), L"frame-%04zu.bmp", count);
        const auto during = owned_drag ? verify() : GhostScene{};
        if (delivered_motion) {
          const auto size = frame.ContentSize();
          if (size.Width <= 0 || size.Height <= 0)
            throw hresult_error(E_FAIL, L"Capture size changed");
          const auto bytes =
              static_cast<uint64_t>(size.Width) * size.Height * 4 +
              sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER);
          if (!FitsDeliveredBudget(delivered_bytes, bytes))
            throw hresult_error(E_OUTOFMEMORY,
                                L"Delivered motion output budget exceeded");
          delivered_bytes += bytes;
        }
        SaveFrame(frame, device, context, motion ? output / name : output,
                  motion);
        const auto after = verify();
        if (!motion) {
          frame.Close();
          session.Close();
          pool.Close();
          return 0;
        }
        const auto size = frame.ContentSize();
        const auto row =
            std::to_string(count) + "," + std::to_string(captured) + "," +
            std::to_string(
                std::chrono::duration_cast<std::chrono::microseconds>(now -
                                                                      started)
                    .count()) +
            "," + std::to_string(size.Width) + "," +
            std::to_string(size.Height) + "\n";
        WriteBytes(timeline.get(), row.data(), static_cast<DWORD>(row.size()));
        if (owned_drag) {
          const auto identity = [](const GhostScene& scene) {
            return std::to_string(reinterpret_cast<uintptr_t>(scene.window)) +
                   "," + std::to_string(scene.generation);
          };
          const auto row = std::to_string(count) + "," + identity(before) +
                           "," + identity(during) + "," + identity(after) +
                           "\n";
          WriteBytes(scenes.get(), row.data(), static_cast<DWORD>(row.size()));
          if (before.window && before == during && during == after)
            ++stable_ghost_frames;
        }
        if (!count)
          first_time = captured;
        previous_time = captured;
        ++count;
        next_sample = now + kMotionInterval;
        frame.Close();
        if (owned_drag && action_complete()) {
          completed = true;
          break;
        }
      }
      std::this_thread::sleep_for(
          std::chrono::milliseconds(delivered_motion ? 1 : (motion ? 5 : 20)));
    }
    session.Close();
    pool.Close();
    if (owned_drag && !stable_ghost_frames)
      throw hresult_error(E_FAIL, L"No stable owned ghost scene was observed");
    if (owned_drag && !completed && !action_complete())
      throw hresult_error(
          HRESULT_FROM_WIN32(ERROR_TIMEOUT),
          L"Owned action completion or trailing frame unavailable");
    if (motion && count >= 2) {
      std::wprintf(L"DONE %zu\n", count);
      return 0;
    }
    throw hresult_error(HRESULT_FROM_WIN32(ERROR_TIMEOUT),
                        motion
                            ? L"Motion capture produced fewer than two frames"
                            : L"No window frame arrived");
  } catch (const hresult_error& error) {
    std::fwprintf(stderr, L"Capture failed 0x%08lX: %ls\n",
                  static_cast<unsigned long>(error.code().value),
                  error.message().c_str());
    return 1;
  }
}
