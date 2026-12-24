#include "../chromium/page_share.h"

#include <wrl/implements.h>

#include <cassert>
#include <functional>
#include <iostream>
#include <thread>

using namespace aven::windows;
using namespace ABI::Windows::ApplicationModel::DataTransfer;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;
using Microsoft::WRL::Wrappers::HString;

namespace {

class Request final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::WinRt>,
          IDataRequest> {
  InspectableClass(L"Aven.PageShareRequestFixture", BaseTrust);

 public:
  ComPtr<PageShareData> data;
  HRESULT write_result = S_OK;
  unsigned writes = 0;
  HRESULT STDMETHODCALLTYPE get_Data(PageShareData** output) override {
    return data.CopyTo(output);
  }
  HRESULT STDMETHODCALLTYPE put_Data(PageShareData* value) override {
    ++writes;
    if (SUCCEEDED(write_result))
      data = value;
    return write_result;
  }
  HRESULT STDMETHODCALLTYPE
  get_Deadline(ABI::Windows::Foundation::DateTime*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE FailWithDisplayText(HSTRING) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE GetDeferral(IDataRequestDeferral**) override {
    return E_NOTIMPL;
  }
};

class Args final : public Microsoft::WRL::RuntimeClass<
                       Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::WinRt>,
                       PageShareEvent> {
  InspectableClass(L"Aven.PageShareArgsFixture", BaseTrust);

 public:
  ComPtr<Request> request = Make<Request>();
  HRESULT read_result = S_OK;
  std::function<void()> on_read;
  HRESULT STDMETHODCALLTYPE get_Request(IDataRequest** output) override {
    if (on_read)
      on_read();
    return FAILED(read_result) ? read_result : request.CopyTo(output);
  }
};

class Manager final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::WinRt>,
          PageShareManager> {
  InspectableClass(L"Aven.PageShareManagerFixture", BaseTrust);
  using TargetHandler = ABI::Windows::Foundation::ITypedEventHandler<
      DataTransferManager*,
      TargetApplicationChosenEventArgs*>;

 public:
  ComPtr<PageShareHandler> handler;
  unsigned adds = 0;
  unsigned removes = 0;
  HRESULT add_result = S_OK;
  std::function<void()> on_remove;
  HRESULT STDMETHODCALLTYPE
  add_DataRequested(PageShareHandler* value,
                    EventRegistrationToken* token) override {
    ++adds;
    if (FAILED(add_result))
      return add_result;
    assert(!handler);
    handler = value;
    token->value = 0;  // Zero is a valid opaque event token.
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE
  remove_DataRequested(EventRegistrationToken token) override {
    assert(token.value == 0);
    ++removes;
    handler.Reset();
    if (auto callback = std::exchange(on_remove, {}))
      callback();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE
  add_TargetApplicationChosen(TargetHandler*,
                              EventRegistrationToken*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE
  remove_TargetApplicationChosen(EventRegistrationToken) override {
    return E_NOTIMPL;
  }
  HRESULT Fire(Args* args) {
    const auto active = handler;
    return active ? active->Invoke(this, args) : S_FALSE;
  }
};

ComPtr<Manager> manager;
bool owner_alive = true;
HRESULT manager_result = S_OK;
HRESULT show_result = S_OK;
unsigned shows = 0;
std::function<void()> on_show;
HWND FixtureOwner() {
  return reinterpret_cast<HWND>(static_cast<uintptr_t>(1));
}
PageSharePlatform FixturePlatform() {
  return {[](HWND owner, PageShareManager** output) -> HRESULT {
            assert(owner == FixtureOwner());
            return FAILED(manager_result) ? manager_result
                                          : manager.CopyTo(output);
          },
          [](HWND owner) -> HRESULT {
            assert(owner == FixtureOwner());
            ++shows;
            if (auto callback = std::exchange(on_show, {}))
              callback();
            return show_result;
          },
          [](HWND owner) { return owner_alive && owner == FixtureOwner(); }};
}

void CheckData(PageShareData* data,
               const std::wstring& url,
               const std::wstring& title) {
  assert(data);
  ComPtr<IDataPackagePropertySet> properties;
  assert(SUCCEEDED(data->get_Properties(&properties)));
  HString label;
  assert(SUCCEEDED(properties->get_Title(label.GetAddressOf())));
  UINT32 length = 0;
  const auto* text = WindowsGetStringRawBuffer(label.Get(), &length);
  assert(std::wstring(text, length) == title);
  ComPtr<IDataPackageView> view;
  ComPtr<IDataPackageView2> links;
  assert(SUCCEEDED(data->GetView(&view)) && SUCCEEDED(view.As(&links)));
  using Uri = ABI::Windows::Foundation::Uri;
  using Operation = ABI::Windows::Foundation::IAsyncOperation<Uri*>;
  ComPtr<Operation> operation;
  assert(SUCCEEDED(links->GetWebLinkAsync(&operation)));
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  assert(ready);
  const auto completed = Microsoft::WRL::Callback<
      ABI::Windows::Foundation::IAsyncOperationCompletedHandler<Uri*>>(
      [ready](Operation*, AsyncStatus) {
        SetEvent(ready);
        return S_OK;
      });
  assert(SUCCEEDED(operation->put_Completed(completed.Get())));
  DWORD index = 0;
  assert(SUCCEEDED(CoWaitForMultipleHandles(
      COWAIT_DISPATCH_CALLS | COWAIT_DISPATCH_WINDOW_MESSAGES, 5000, 1, &ready,
      &index)));
  CloseHandle(ready);
  ComPtr<ABI::Windows::Foundation::IUriRuntimeClass> uri;
  assert(SUCCEEDED(operation->GetResults(&uri)));
  HString absolute;
  assert(SUCCEEDED(uri->get_AbsoluteUri(absolute.GetAddressOf())));
  text = WindowsGetStringRawBuffer(absolute.Get(), &length);
  assert(std::wstring(text, length) == url);
}

void Checks() {
  const std::u16string limit(32768, u'a');
  assert(CanSharePageText(limit, limit));
  assert(!CanSharePageText(limit + u"a", limit));
  assert(!CanSharePageText(limit, limit + u"a"));
  assert(!CanSharePageText(std::string("https://example.test/"),
                           std::u16string(1, u'\0')));
  assert(!CanSharePageText(std::wstring(1, L'\0'), std::wstring()));
  manager = Make<Manager>();
  WindowsPageShare share(FixtureOwner(), FixturePlatform());
  assert(!IsSystemPageShareOwner(nullptr));
  assert(!share.Share(L"", L"Fixture"));
  assert(!share.Share(std::wstring(32769, L'a'), L"Fixture"));
  assert(!share.Share(L"https://example.test/", std::wstring(32769, L'a')));
  assert(!share.Share(std::wstring(L"https://example.test/\0hidden", 28),
                      L"Fixture"));
  assert(!shows && !manager->adds);

  std::wstring url = L"https://example.test/first", title = L"First fixture";
  assert(share.Share(url, title));
  url = L"https://example.test/changed";
  title = L"Changed fixture";
  const auto first = manager->handler;
  auto args = Make<Args>();
  assert(SUCCEEDED(manager->Fire(args.Get())));
  assert(args->request->writes == 1 && !manager->handler);
  CheckData(args->request->data.Get(), L"https://example.test/first",
            L"First fixture");
  auto stale_args = Make<Args>();
  assert(SUCCEEDED(first->Invoke(manager.Get(), stale_args.Get())));
  assert(!stale_args->request->writes);

  const std::wstring space =
      L"Work\n\nOne\nhttps://one.test/\n\nTwo\nhttps://two.test/";
  assert(share.Share(space, L"Work", true));
  args = Make<Args>();
  assert(SUCCEEDED(manager->Fire(args.Get())));
  ComPtr<IDataPackageView> text;
  assert(SUCCEEDED(args->request->data->GetView(&text)));
  boolean contains = false;
  using Microsoft::WRL::Wrappers::HStringReference;
  assert(
      SUCCEEDED(text->Contains(HStringReference(L"Text").Get(), &contains)) &&
      contains);
  assert(SUCCEEDED(
             text->Contains(HStringReference(L"WebLink").Get(), &contains)) &&
         !contains);

  assert(share.Share(L"https://example.test/old", L"Old fixture"));
  const auto old = manager->handler;
  assert(share.Share(L"https://example.test/new", L""));
  assert(SUCCEEDED(old->Invoke(manager.Get(), stale_args.Get())));
  assert(!stale_args->request->writes);
  args = Make<Args>();
  assert(SUCCEEDED(manager->Fire(args.Get())));
  CheckData(args->request->data.Get(), L"https://example.test/new",
            L"https://example.test/new");

  assert(share.Share(L"https://example.test/cancel", L"Cancel fixture"));
  const auto canceled = manager->handler;
  share.Cancel();
  assert(!manager->handler);
  assert(SUCCEEDED(canceled->Invoke(manager.Get(), stale_args.Get())));
  assert(!stale_args->request->writes);
  show_result = E_FAIL;
  assert(!share.Share(L"https://example.test/failure", L"Failure fixture"));
  assert(!manager->handler);
  show_result = S_OK;
  manager_result = E_FAIL;
  assert(!share.Share(L"https://example.test/failure", L"Failure fixture"));
  manager_result = S_OK;
  manager->add_result = E_FAIL;
  assert(!share.Share(L"https://example.test/failure", L"Failure fixture"));
  assert(!manager->handler);
  manager->add_result = S_OK;

  assert(share.Share(L"https://example.test/read-failure", L"Read failure"));
  args = Make<Args>();
  args->read_result = E_FAIL;
  assert(FAILED(manager->Fire(args.Get())));
  assert(!manager->handler && !args->request->writes);
  assert(share.Share(L"https://example.test/write-failure", L"Write failure"));
  args = Make<Args>();
  args->request->write_result = E_FAIL;
  assert(FAILED(manager->Fire(args.Get())));
  assert(!manager->handler && !args->request->data);

  owner_alive = false;
  assert(!share.Share(L"https://example.test/retired", L"Retired fixture"));
  owner_alive = true;
  assert(share.Share(L"https://example.test/retired", L"Retired fixture"));
  owner_alive = false;
  args = Make<Args>();
  assert(FAILED(manager->Fire(args.Get())));
  assert(!manager->handler && !args->request->writes);
  owner_alive = true;

  assert(share.Share(L"https://example.test/thread", L"Thread fixture"));
  const auto wrong_thread = manager->handler;
  args = Make<Args>();
  std::thread worker([&] {
    assert(SUCCEEDED(wrong_thread->Invoke(manager.Get(), args.Get())));
  });
  worker.join();
  assert(!args->request->writes && manager->handler);
  share.Cancel();

  assert(share.Share(L"https://example.test/reentrant", L"Reentrant fixture"));
  args = Make<Args>();
  args->on_read = [&] { share.Cancel(); };
  assert(FAILED(manager->Fire(args.Get())));
  assert(!args->request->writes && !manager->handler);
  assert(share.Share(L"https://example.test/replaced", L"Replaced fixture"));
  manager->on_remove = [&] {
    assert(share.Share(L"https://example.test/replacement",
                       L"Replacement fixture"));
  };
  args = Make<Args>();
  assert(SUCCEEDED(manager->Fire(args.Get())));
  assert(!args->request->writes && manager->handler);
  args = Make<Args>();
  assert(SUCCEEDED(manager->Fire(args.Get())));
  CheckData(args->request->data.Get(), L"https://example.test/replacement",
            L"Replacement fixture");

  ComPtr<PageShareHandler> retired;
  {
    WindowsPageShare owner(FixtureOwner(), FixturePlatform());
    assert(
        owner.Share(L"https://example.test/destructor", L"Destructor fixture"));
    retired = manager->handler;
  }
  assert(!manager->handler);
  assert(SUCCEEDED(retired->Invoke(manager.Get(), stale_args.Get())));
  assert(!stale_args->request->writes);

  auto owner =
      std::make_unique<WindowsPageShare>(FixtureOwner(), FixturePlatform());
  on_show = [&] { owner.reset(); };
  assert(!owner->Share(L"https://example.test/closed", L"Closed fixture"));
  assert(!manager->handler);
  assert(manager->adds ==
         manager->removes + 1);  // The failed add had no token.
  manager.Reset();
}

}  // namespace

int main() {
  const HRESULT initialized = RoInitialize(RO_INIT_SINGLETHREADED);
  if (FAILED(initialized))
    return 2;
  Checks();
  RoUninitialize();
  std::cout << "PAGE_SHARE_FIXTURE_PASS no_system_share_ui no_clipboard\n";
}
