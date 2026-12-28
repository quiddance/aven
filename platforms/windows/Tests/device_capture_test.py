"""Host-only tests of the actual Chromium guards, capture actions and WinUI routing."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    request = (ROOT / "platforms/desktop/chromium/device_capture_request.h").read_text()
    window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
    rows = (ROOT / "platforms/windows/WinUI/DeviceCaptureList.h").read_text()
    shell = (ROOT / "platforms/windows/WinUI/window.cpp").read_text()
    abi = (ROOT / "platforms/windows/chromium/device_capture_bridge.h").read_text()
    assert "AvenGetPinnedDeviceCaptureApi1" in shell and "AvenGetPinnedDeviceCaptureApi1" in abi
    assert "StopDeviceCapture(page)" in body(desktop, "bool Desktop::SetProtectedPageSurfacesLocked(")
    assert "StopDeviceCapture(page)" in body(desktop, "void Desktop::BeforeUnloadFired(")
    assert "Grid::SetRow(captures_.Root(), 2)" in view and "Grid::SetRow(playback_.Root(), 3)" in view
    assert "Grid::SetRow(footer_, 6)" in view
    assert "DeviceCaptureAction::kStop" in rows and "DeviceCaptureAction::kSelect" in rows
    assert "std::min(2u, children.Size())" in rows and ".Focus(" not in rows
    harness = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>
#define BUILDFLAG(x) 1
namespace base {
std::wstring UTF16ToWide(const std::u16string& text){return {text.begin(),text.end()};}
std::u16string UTF8ToUTF16(std::string text){return {text.begin(),text.end()};}
struct SupportsUserData {struct Data {virtual ~Data()=default;};};
template<class T> struct WeakPtr {
  T* value = nullptr;
  explicit operator bool() const {return value;}
  T* get() const {return value;}
  T* operator->() const {return value;}
};
template<class F,class... Args> auto BindOnce(F fn,Args... args) {
  return [=](auto&&... rest) mutable {
    fn(std::move(args)...,std::forward<decltype(rest)>(rest)...);
  };
}
}
namespace blink::mojom {
enum class MediaStreamType {NO_SERVICE, DEVICE_AUDIO_CAPTURE, DEVICE_VIDEO_CAPTURE, DISPLAY_VIDEO_CAPTURE};
enum class MediaStreamRequestResult {OK,PERMISSION_DENIED};
struct StreamDevicesSet {};
}
using Type=blink::mojom::MediaStreamType;
using Result=blink::mojom::MediaStreamRequestResult;
namespace url {struct Origin {int id=1; bool opaque() const{return id==0;} bool operator==(const Origin&)const=default;};}
namespace content {
using InvalidateTypes=int;
enum { INVALIDATE_TYPE_TAB=1, INVALIDATE_TYPE_TITLE=2, INVALIDATE_TYPE_URL=4 };
struct MediaStreamRequest {Type audio_type,video_type;int render_process_id=1,render_frame_id=2;url::Origin url_origin{};};
struct MediaStreamUI {};
struct MediaResponseCallback {
  int* result;
  void Run(const blink::mojom::StreamDevicesSet&,Result value,std::unique_ptr<MediaStreamUI> ui){
    assert(*result==-1); *result=value==Result::OK && ui;
  }
};
struct RenderFrameHost;
struct WeakDocumentPtr {
 RenderFrameHost* frame; int serial;
 RenderFrameHost* AsRenderFrameHostIfValid() const;
};
struct WebContents;
struct RenderFrameHost {
 WebContents* owner; RenderFrameHost* top=this; bool active=true,live=true,error=false;int serial=1;
 url::Origin origin;
 bool IsActive(){return active;} bool IsRenderFrameLive(){return live;}
 bool IsErrorDocument(){return error;} auto GetLastCommittedOrigin(){return origin;}
 auto GetMainFrame(){return top;} WeakDocumentPtr GetWeakDocumentPtr(){return {this,serial};}
 static inline RenderFrameHost* requester=nullptr;
 static RenderFrameHost* FromID(int,int){return requester;}
};
RenderFrameHost* WeakDocumentPtr::AsRenderFrameHostIfValid()const{return serial==frame->serial ? frame:nullptr;}
enum class Visibility {VISIBLE,HIDDEN};
struct WebContents {
 std::unique_ptr<base::SupportsUserData::Data> data;
 auto GetUserData(const void*){return data.get();}
 void SetUserData(const void*,std::unique_ptr<base::SupportsUserData::Data> d){data=std::move(d);}
 RenderFrameHost main{this,this_main(),true,true,false,1,{}};
 RenderFrameHost* this_main(){return &main;}
 void* delegate=nullptr;
 void* GetDelegate(){return delegate;}
 bool destroyed=false,otr=false,capture=true,display=true,playback=true,closed=false;
 Visibility visibility=Visibility::VISIBLE;
 static auto FromRenderFrameHost(RenderFrameHost* frame){return frame->owner;}
 auto GetPrimaryMainFrame(){return &main;} bool IsBeingDestroyed(){return destroyed;}
 auto GetVisibility(){return visibility;} auto GetBrowserContext(){return this;}bool IsOffTheRecord(){return otr;}
 auto GetWeakPtr(){return base::WeakPtr<WebContents>{this};}
 void ClosePage(){closed=true;}
};
}
using Page=content::WebContents;
struct MediaStreamCaptureIndicator {
 static constexpr int kUserMedia=1;
 int stops=0;
 bool IsCapturingUserMedia(Page* page){return page->capture;}
 std::function<void(Page*)> on_stop;
 void StopMediaCapturing(Page* page,int mask){assert(mask==1); ++stops; if(on_stop)on_stop(page);}
};
struct MediaCaptureDevicesDispatcher {
 static auto GetInstance(){static MediaCaptureDevicesDispatcher dispatcher;return &dispatcher;}
 MediaStreamCaptureIndicator indicator;
 auto GetMediaStreamCaptureIndicator(){return &indicator;}
 std::function<void(const blink::mojom::StreamDevicesSet&,Result,std::unique_ptr<content::MediaStreamUI>)> pending;
 template<class F> void ProcessMediaAccessRequest(Page*,const content::MediaStreamRequest&,F fn){pending=fn;}
};
REQUEST
struct Desktop {static void StopDeviceCapture(Page*);};
STOP
APPROVED
using hstring=std::wstring;
struct Label {std::wstring text; void Text(const wchar_t* value){text=value;}void Visibility(int){}};
struct Visibility {enum {Visible,Collapsed};};
struct DeviceCaptureDisplay {uint64_t ticket; const wchar_t *title,*host,*devices;int32_t bits;};
void Name(std::wstring& button,hstring name){button=name;}
auto box_value(hstring s){return s;}
struct ToolTipService { static void SetToolTip(hstring& button,hstring tip){assert(button==tip);} };
struct Row {Label title,host; hstring select,stop; DESCRIBE };
struct View {
 struct Panel {
  bool saved=true;bool FlushFolios() const{return saved;}
  bool visible=false;bool open(){return visible;}bool presented(){return visible;}
  bool FolderEditing(){return false;}void Dismiss(bool focus){assert(!focus); visible=false;}
 } command_bar_,library_,recent_tabs_,spaces_;
 std::shared_ptr<int> sidebar_motion_lifetime_=std::make_shared<int>();
 bool HasCompetingCommandSurface(){return false;}bool CanShowRecentTabs(){return !command_bar_.visible;}
 void CloseLibrary(bool focus){assert(!focus);library_.visible=false;}
 PREPARE
};
enum class DeviceCaptureAction {kSelect,kStop};
struct SitePermissionPage {static bool Get(Page* page){return page;}};
int GetForegroundWindow(){return 7;}bool IsWindowEnabled(int){return true;}
struct WindowsWindow: Desktop {
 struct PinnedPageActionTarget {base::WeakPtr<Page> page;content::WeakDocumentPtr doc;};
 struct DeviceCapture {uint64_t ticket;base::WeakPtr<Page> page;std::u16string title,host,devices;int32_t bits;};
 struct RegularWindow {std::unique_ptr<int> handle;};
 struct WindowPresentationContext {};
 template<class T> static WindowsWindow* CallbackWindow(void* context){return static_cast<WindowsWindow*>(context);}
 static constexpr int AVEN_WORKSPACE_OK=0;
 int workspace_=0;
 using Query=int32_t(*)(void*, const char*, const char**, const char**);
 using Visit=void(*)(void*,const char*,uint64_t,const char*,const char*,const char*,int32_t);
 std::function<int(int,int*,void*,Query,Visit)> visit_captures_=
   [this](int,int*,void* data,Query query,Visit emit) {
     for (size_t i=0;i<tabs_.size();++i) {
       const char *url=nullptr,*doc=nullptr;
       const auto id=std::to_string(i);
       int bits=query(data,id.c_str(),&doc,&url);
       if(!bits || (failure==2 && i==1))continue;
       emit(data,failure==3?"0":id.c_str(),failure==4?8:8+i,"Preview","call.test","Microphone",bits);
     }
     return failure==1?1:0;
   };
 SNAPSHOT
 PROJECT
 struct Factory{WindowsWindow* owner;auto GetWeakPtr(){return base::WeakPtr<WindowsWindow>{owner};}} weak_factory_{this};
 View view;
 int host_=7,selected=0;
 bool active=true,locked=false,closing=false,pinned_close_queued_=false,pinned_retire_failed_=false;
 bool capture_ui_ready_=true,set_pinned_site_permission_=true,available=true;
 std::vector<std::unique_ptr<Page>> tabs_;
 Page& AddPage(){
   auto& tab=tabs_.emplace_back(std::make_unique<Page>());
   tab->delegate=this;
   return *tab;
 }
 Page& page=AddPage();
 bool primary_ready_=false,regular_child_ready_=false,capture_ui_populated_=false;
 bool capture_ui_stopping_=false,capture_ui_updating_=false;
 int failure=0;
 bool update(int,void*,const DeviceCaptureDisplay*,size_t,
             void(*)(void*,uint64_t,DeviceCaptureAction)){
   ++publications;
   if(failure==5)DeviceCaptureChanged();
   return failure!=5;
 }
 WindowsWindow* device_capture_ui_=this;
 Factory weak_{this};
 int publications=0;
 void SaveTab(Page*){}
 void Update(){++publications;}
 bool IsPinnedRegularOwner(){return true;}
 bool WindowClosePending(){return closing;}
 bool RegularWindowHasForeground()const{return active;}
 bool RegularPageMounted(Page*)const{return active;}
 bool InActiveSpace(Page*)const{return active;}
 bool SupportsDeviceCaptures()const{return available;}
 bool CanRetainDeviceCapture(Page* p)const{return !locked && !closing && p==&page && !p->otr;}
 void* PresentationContext(){return this;}
 bool prepare_selection(int,void*){return view.PrepareCaptureSelection();}
 bool PrepareSpaceSwitch(){return true;}
 void SelectCapture(uint64_t ticket){assert(ticket==8);++selected;}
 std::optional<std::vector<DeviceCapture>> DeviceCaptures(){
   if (!available) return std::nullopt;
   CaptureSnapshot snapshot;
   for (size_t i=0;i<tabs_.size();++i) {
     auto& p=*tabs_[i];
     if(p.capture && p.delegate==this && !p.otr && !locked)
       snapshot.live.emplace(std::to_string(i),CaptureSnapshot::Live{{&p},"doc","url",2});
   }
   if(!ProjectDeviceCaptures(nullptr,snapshot))return std::nullopt;
   return snapshot.rows;
 }
 std::optional<PinnedPageActionTarget> CurrentPinnedPageActionTarget(){
   if(!active) return std::nullopt;
   return PinnedPageActionTarget{{&page},page.main.GetWeakDocumentPtr()};
 }
 static bool SamePinnedPageActionTarget(const PinnedPageActionTarget& a,const PinnedPageActionTarget& b){
   return a.doc.AsRenderFrameHostIfValid()==b.doc.AsRenderFrameHostIfValid();
 }
 OWNED
 METHODS
 NAVIGATION
};
int main(){
 auto* dispatcher=MediaCaptureDevicesDispatcher::GetInstance();
 for(int test=0;test<14;++test){
  WindowsWindow w;
  auto& page=w.page;
  auto sub=page.main;
  content::RenderFrameHost::requester=&sub;
  content::MediaStreamRequest request{Type::DEVICE_AUDIO_CAPTURE,Type::DEVICE_VIDEO_CAPTURE};
  if(test==1)request.video_type=Type::DISPLAY_VIDEO_CAPTURE;
  if(test==2)sub.origin.id=9;
  if(test==3)page.otr=true;
  if(test==4)w.capture_ui_ready_=false;
  if(test==5)sub.top=&sub;
  if(test==6)page.visibility=content::Visibility::HIDDEN;
  int result=-1;
  w.RequestMediaAccessPermission(&page,request,{&result});
  if(test>=1 && test<=6){assert(result==0);continue;}
  assert(result==-1);
  if(test==7)w.locked=true;
  if(test==8)w.closing=true;
  if(test==9)++sub.serial;
  if(test==10)++page.main.serial;
  if(test==11)w.active=false;
  dispatcher->pending({},test==12?Result::PERMISSION_DENIED:Result::OK,
                      test>=12?nullptr:std::make_unique<content::MediaStreamUI>());
  assert(result==(test==0));
 }
 {
  WindowsWindow w;
  auto& page=w.page;
  auto first=page.main, sibling=page.main;
  content::MediaStreamRequest request{Type::NO_SERVICE,Type::DEVICE_VIDEO_CAPTURE};
  content::RenderFrameHost::requester=&first;
  int original=-1, second=-1;
  w.RequestMediaAccessPermission(&page,request,{&original});
  content::RenderFrameHost::requester=&sibling;
  w.RequestMediaAccessPermission(&page,request,{&second});
  assert(original==-1 && second==0);
  assert(!BeginDeviceRequest(&page)); // the same WebContents moved to another window
  dispatcher->pending({},Result::PERMISSION_DENIED,nullptr);
  assert(original==0);
  int cancelled=-1;
  w.RequestMediaAccessPermission(&page,request,{&cancelled});
  assert(cancelled==-1);
  dispatcher->pending={}; // Chromium abandons a pending prompt
  assert(BeginDeviceRequest(&page));
 }
 Row row;
 row.Describe({8,L"Preview",L"call.test",L"Microphone",2});
 assert(row.stop.find(L"Stop")!=hstring::npos && row.stop!=row.select);
 for(auto label:{row.stop,row.select})
   for(auto part:{L"Preview",L"call.test",L"Microphone"})assert(label.find(part)!=hstring::npos);
 WindowsWindow w;
 w.view.command_bar_.visible=w.view.library_.visible=true;
 for(int test=0;test<5;++test){
  w.locked=test==0;w.capture_ui_ready_=test!=1;w.pinned_close_queued_=test==2;w.closing=test==3;
  w.RunDeviceCaptureAction(test==4?7:8,DeviceCaptureAction::kStop);
 }
 assert(dispatcher->indicator.stops==0);
 w.RunDeviceCaptureAction(8,DeviceCaptureAction::kStop);
 assert(dispatcher->indicator.stops==1 && w.page.capture && w.page.display && w.page.playback && !w.selected);
 assert(w.view.command_bar_.visible && w.view.library_.visible);
 w.view.library_.saved=false;
 w.RunDeviceCaptureAction(8,DeviceCaptureAction::kSelect);
 assert(!w.selected && w.view.library_.visible);
 w.view.library_.saved=true;
 w.RunDeviceCaptureAction(8,DeviceCaptureAction::kSelect);
 assert(w.selected==1 && !w.view.command_bar_.visible && !w.view.library_.visible);
 w.page.capture=false;
 w.RunDeviceCaptureAction(8,DeviceCaptureAction::kStop);
 assert(dispatcher->indicator.stops==1);
 w.page.capture=true;
 w.active=false;
 w.NavigationStateChanged(&w.page,content::INVALIDATE_TYPE_TAB);
 assert(dispatcher->indicator.stops==1 && w.publications==1);
 w.locked=true;
 w.NavigationStateChanged(&w.page,content::INVALIDATE_TYPE_TAB);
 assert(dispatcher->indicator.stops==2);
 w.locked=false; w.closing=true;
 w.NavigationStateChanged(&w.page,content::INVALIDATE_TYPE_TAB);
 assert(dispatcher->indicator.stops==3);
 CloseApprovedPage({&w.page});
 assert(w.page.closed && dispatcher->indicator.stops==4);
 // After initial binding, simulate error status, dropped row, duplicate ID,
 // duplicate ticket, failed UI, unavailable Core, missing UI, and stale action.
 for(int failure=1;failure<=8;++failure){
   WindowsWindow owner;
   auto& next=owner.AddPage();
   auto& moved=owner.AddPage();
   auto& private_page=owner.AddPage();
   private_page.otr=true;
   owner.capture_ui_ready_=false;
   owner.DeviceCaptureChanged();
   assert(owner.capture_ui_ready_ && owner.capture_ui_populated_);
   const int initial=dispatcher->indicator.stops;
   owner.closing=true;
   owner.DeviceCaptureChanged();
   owner.closing=false;
   assert(dispatcher->indicator.stops==initial && owner.capture_ui_ready_);
   owner.failure=failure;
   if(failure==6 || failure==8)owner.available=false;
   if(failure==7)owner.device_capture_ui_=nullptr;
   dispatcher->indicator.on_stop=[&](Page* stopped){
     assert(stopped==&owner.page || stopped==&next);
     moved.delegate=&w; // ownership changed before the next Stop
     assert(!owner.capture_ui_ready_);
     owner.DeviceCaptureChanged(); // synchronous engine invalidation
   };
   if(failure==8)owner.RunDeviceCaptureAction(8,DeviceCaptureAction::kStop);
   else owner.DeviceCaptureChanged();
   dispatcher->indicator.on_stop={};
   assert(dispatcher->indicator.stops==initial+2 && !owner.capture_ui_ready_);
   assert(!owner.capture_ui_stopping_ && owner.publications<=2);
   assert(owner.page.playback && owner.page.display && !owner.selected);
   owner.failure=0;
   owner.available=true;
   owner.device_capture_ui_=&owner;
   owner.page.capture=next.capture=false;
   owner.DeviceCaptureChanged();
   assert(owner.capture_ui_ready_ && !owner.capture_ui_populated_);
 }
}
"""
    methods = "\n".join(
        body(window, marker).replace(" override", "")
        for marker in (
            "bool MayRequestDevices(",
            "void RequestMediaAccessPermission(",
            "void RunDeviceCaptureAction(",
            "void DeviceCaptureUnavailable(",
            "void DeviceCaptureChanged(",
        )
    )
    pieces = {
        "REQUEST": request[request.index("struct DeviceRequestGate") : request.index("// Chromium can coalesce")]
        + body(request, "inline std::shared_ptr<const int> BeginDeviceRequest(")
        + "\n"
        + body(request, "inline bool IsDeviceRequest(")
        + "\n"
        + body(request, "inline bool IsDeviceRequester("),
        "STOP": body(desktop, "void Desktop::StopDeviceCapture("),
        "APPROVED": body(desktop, "void CloseApprovedPage("),
        "PREPARE": body(view, "bool PrepareCaptureSelection("),
        "DESCRIBE": body(rows, "void Describe("),
        "SNAPSHOT": body(desktop, "struct CaptureSnapshot {") + ";",
        "PROJECT": body(desktop, "bool ProjectDeviceCaptures("),
        "OWNED": body(desktop, "void Desktop::StopOwnedDeviceCaptures(").replace("Desktop::", ""),
        "METHODS": methods,
        "NAVIGATION": body(desktop, "void Desktop::NavigationStateChanged(").replace("Desktop::", ""),
    }
    for marker, code in pieces.items():
        harness = harness.replace(marker, code)
    with tempfile.TemporaryDirectory(prefix="aven-capture-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Device access, document lifetime, scoped Stop, selection, WinUI labels and capture failure handling PASS")


if __name__ == "__main__":
    main()
