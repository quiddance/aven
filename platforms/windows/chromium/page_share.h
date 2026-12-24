#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_SHARE_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_SHARE_H_

#include <windows.h>
#include <roapi.h>
#include <ShObjIdl.h>
#include <windows.applicationmodel.datatransfer.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>

#include <cstdint>
#include <limits>
#include <memory>
#include <string>
#include <utility>

namespace aven::windows {

using PageShareManager =
    ABI::Windows::ApplicationModel::DataTransfer::IDataTransferManager;
using PageShareData =
    ABI::Windows::ApplicationModel::DataTransfer::IDataPackage;
using PageShareEvent =
    ABI::Windows::ApplicationModel::DataTransfer::IDataRequestedEventArgs;
using PageShareHandler = ABI::Windows::Foundation::ITypedEventHandler<
    ABI::Windows::ApplicationModel::DataTransfer::DataTransferManager*,
    ABI::Windows::ApplicationModel::DataTransfer::DataRequestedEventArgs*>;

struct PageSharePlatform {
  HRESULT (*manager)(HWND, PageShareManager**) = nullptr;
  HRESULT (*show)(HWND) = nullptr;
  bool (*owner_is_current)(HWND) = nullptr;
};

inline bool IsSystemPageShareOwner(HWND owner) {
  DWORD process = 0;
  return owner && IsWindow(owner) &&
         GetWindowThreadProcessId(owner, &process) == GetCurrentThreadId() &&
         process == GetCurrentProcessId();
}
inline HRESULT GetSystemPageShareManager(HWND owner,
                                         PageShareManager** output) {
  Microsoft::WRL::ComPtr<IDataTransferManagerInterop> interop;
  const HRESULT activated = RoGetActivationFactory(
      Microsoft::WRL::Wrappers::HStringReference(
          RuntimeClass_Windows_ApplicationModel_DataTransfer_DataTransferManager)
          .Get(),
      IID_PPV_ARGS(&interop));
  if (FAILED(activated))
    return activated;
  return interop->GetForWindow(owner, __uuidof(PageShareManager),
                               reinterpret_cast<void**>(output));
}
inline HRESULT ShowSystemPageShare(HWND owner) {
  Microsoft::WRL::ComPtr<IDataTransferManagerInterop> interop;
  const HRESULT activated = RoGetActivationFactory(
      Microsoft::WRL::Wrappers::HStringReference(
          RuntimeClass_Windows_ApplicationModel_DataTransfer_DataTransferManager)
          .Get(),
      IID_PPV_ARGS(&interop));
  return FAILED(activated) ? activated : interop->ShowShareUIForWindow(owner);
}
inline PageSharePlatform SystemPageSharePlatform() {
  return {GetSystemPageShareManager, ShowSystemPageShare,
          IsSystemPageShareOwner};
}

// Check the same bounded strings before advertising Share and before WinRT
// constructs a package. Page Actions passes an ASCII GURL and UTF-16 title.
template <typename Address, typename Title>
bool CanSharePageText(const Address& url,
                      const Title& title,
                      bool text = false) {
  return !url.empty() && url.size() <= (text ? 2147483647u : 32768u) &&
         title.size() <= 32768 &&
         url.find(typename Address::value_type{}) == Address::npos &&
         title.find(typename Title::value_type{}) == Title::npos;
}

inline HRESULT MakePageShareData(const std::wstring& url,
                                 const std::wstring& title,
                                 PageShareData** output,
                                 bool text = false) {
  using Microsoft::WRL::ComPtr;
  using Microsoft::WRL::Wrappers::HStringReference;
  using namespace ABI::Windows::ApplicationModel::DataTransfer;
  if (!output)
    return E_POINTER;
  *output = nullptr;
  if (!CanSharePageText(url, title, text))
    return E_INVALIDARG;
  HRESULT result;
  ComPtr<IInspectable> instance;
  result = RoActivateInstance(
      HStringReference(
          RuntimeClass_Windows_ApplicationModel_DataTransfer_DataPackage)
          .Get(),
      &instance);
  if (FAILED(result))
    return result;
  ComPtr<PageShareData> data;
  ComPtr<IDataPackagePropertySet> properties;
  if (FAILED(result = instance.As(&data)) ||
      FAILED(result = data->get_Properties(&properties)))
    return result;
  const HStringReference value(url.c_str(), static_cast<unsigned>(url.size()));
  if (text) {
    if (FAILED(result = data->SetText(value.Get())))
      return result;
  } else {
    ComPtr<ABI::Windows::Foundation::IUriRuntimeClassFactory> factory;
    ComPtr<ABI::Windows::Foundation::IUriRuntimeClass> uri;
    ComPtr<IDataPackage2> links;
    if (FAILED(result = RoGetActivationFactory(
                   HStringReference(RuntimeClass_Windows_Foundation_Uri).Get(),
                   IID_PPV_ARGS(&factory))) ||
        FAILED(result = factory->CreateUri(value.Get(), &uri)) ||
        FAILED(result = data.As(&links)) ||
        FAILED(result = links->SetWebLink(uri.Get())))
      return result;
  }
  const auto& label = title.empty() ? url : title;
  result = properties->put_Title(
      HStringReference(label.c_str(), static_cast<unsigned>(label.size()))
          .Get());
  return FAILED(result) ? result : data.CopyTo(output);
}

// Owned and used on the window's UI sequence. The caller admits and captures
// the immutable export before opening system UI; this helper never reads a
// page.
class WindowsPageShare {
 public:
  explicit WindowsPageShare(
      HWND owner,
      PageSharePlatform platform = SystemPageSharePlatform());
  ~WindowsPageShare();
  WindowsPageShare(const WindowsPageShare&) = delete;
  WindowsPageShare& operator=(const WindowsPageShare&) = delete;

  bool Share(std::wstring url, std::wstring title, bool text = false);
  void Cancel();

 private:
  struct State {
    HWND owner = nullptr;
    DWORD thread = GetCurrentThreadId();
    PageSharePlatform platform;
    Microsoft::WRL::ComPtr<PageShareManager> manager;
    Microsoft::WRL::ComPtr<PageShareData> data;
    EventRegistrationToken token{};
    uint64_t generation = 0;
    bool registered = false;
    bool alive = true;
  };
  static bool IsCurrent(const std::shared_ptr<State>& state,
                        uint64_t generation);
  static void ClearRequest(const std::shared_ptr<State>& state);
  static void CancelRequest(const std::shared_ptr<State>& state);
  std::shared_ptr<State> state_;
};

inline WindowsPageShare::WindowsPageShare(HWND owner,
                                          PageSharePlatform platform)
    : state_(std::make_shared<State>()) {
  state_->owner = owner;
  state_->platform = platform;
}
inline WindowsPageShare::~WindowsPageShare() {
  state_->alive = false;
  Cancel();
}
inline bool WindowsPageShare::IsCurrent(const std::shared_ptr<State>& state,
                                        uint64_t generation) {
  return state->alive && state->generation == generation &&
         state->thread == GetCurrentThreadId() &&
         state->platform.owner_is_current &&
         state->platform.owner_is_current(state->owner);
}
inline void WindowsPageShare::ClearRequest(
    const std::shared_ptr<State>& state) {
  const auto manager = std::move(state->manager);
  const bool registered = std::exchange(state->registered, false);
  const auto token = std::exchange(state->token, EventRegistrationToken{});
  state->data.Reset();
  if (manager && registered)
    manager->remove_DataRequested(token);
}
inline void WindowsPageShare::CancelRequest(
    const std::shared_ptr<State>& state) {
  if (state->generation != std::numeric_limits<uint64_t>::max())
    ++state->generation;
  else
    state->alive = false;
  ClearRequest(state);
}
inline void WindowsPageShare::Cancel() {
  CancelRequest(state_);
}
inline bool WindowsPageShare::Share(std::wstring url,
                                    std::wstring title,
                                    bool text) {
  const auto state = state_;
  CancelRequest(state);
  const auto generation = state->generation;
  if (!IsCurrent(state, generation) || !state->platform.manager ||
      !state->platform.show)
    return false;
  Microsoft::WRL::ComPtr<PageShareData> data;
  if (FAILED(MakePageShareData(url, title, &data, text)) ||
      !IsCurrent(state, generation))
    return false;
  Microsoft::WRL::ComPtr<PageShareManager> manager;
  if (FAILED(state->platform.manager(state->owner, &manager)) || !manager ||
      !IsCurrent(state, generation))
    return false;
  const auto weak = std::weak_ptr<State>(state);
  const auto handler = Microsoft::WRL::Callback<PageShareHandler>(
      [weak, generation](PageShareManager*, PageShareEvent* args) -> HRESULT {
        const auto current = weak.lock();
        if (!current || !current->alive || current->generation != generation ||
            current->thread != GetCurrentThreadId() || !current->registered ||
            !current->data)
          return S_OK;
        if (!IsCurrent(current, generation)) {
          CancelRequest(current);
          return E_ABORT;
        }
        const auto captured = current->data;
        ClearRequest(current);
        if (!IsCurrent(current, generation))
          return S_OK;
        if (!args)
          return E_POINTER;
        Microsoft::WRL::ComPtr<
            ABI::Windows::ApplicationModel::DataTransfer::IDataRequest>
            request;
        const HRESULT result = args->get_Request(&request);
        if (FAILED(result) || !request || !IsCurrent(current, generation))
          return FAILED(result) ? result : E_ABORT;
        return request->put_Data(captured.Get());
      });
  EventRegistrationToken token{};
  if (FAILED(manager->add_DataRequested(handler.Get(), &token)))
    return false;
  if (!IsCurrent(state, generation)) {
    manager->remove_DataRequested(token);
    return false;
  }
  state->manager = manager;
  state->data = data;
  state->token = token;
  state->registered = true;
  if (FAILED(state->platform.show(state->owner))) {
    if (state->generation == generation)
      CancelRequest(state);
    return false;
  }
  return IsCurrent(state, generation);
}

}  // namespace aven::windows
#endif  // AVEN_WINDOWS_CHROMIUM_PAGE_SHARE_H_
