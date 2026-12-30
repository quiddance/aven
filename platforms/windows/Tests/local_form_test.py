"""Run local form ownership and Chromium handoff paths against isolated peers."""

import subprocess
import tempfile
import unittest
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]
NATIVE = ROOT / "platforms/windows/chromium"
SHARED = ROOT / "platforms/desktop/chromium/local_form_policy.h"


def run_fixture(source: Path, methods: str = "") -> None:
    with tempfile.TemporaryDirectory(prefix="aven-local-form-") as directory:
        if methods:
            (Path(directory) / "local_form_methods.inc").write_text(methods)
        binary = Path(directory) / "fixture"
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", "-I", directory, str(source), "-o", str(binary)],
            timeout=60,
            check=True,
        )
        subprocess.run([str(binary)], timeout=20, check=True)


class LocalFormTest(unittest.TestCase):
    def test_offer_ownership(self):
        window = (NATIVE / "window.cc").read_text()
        start = window.index("WindowsWindow::LocalFormSession::LocalFormSession(")
        end = window.index("std::map<void*, std::shared_ptr<WindowsWindow::PinnedGlanceController>>&", start)
        pretranslate = body(window, "bool PreTranslate(const MSG& message)")
        keyboard = body(window, "\n  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(")
        self.assertIn("web_prompt_.id() || LocalFormSession::IsPresenting(*this)", " ".join(pretranslate.split()))
        self.assertLess(pretranslate.index("prompt_key_("), pretranslate.index("const bool prompt_visible"))
        self.assertLess(
            keyboard.index("LocalFormSession::IsPresenting(*this)"), keyboard.index("PreTranslateSplitShortcut(")
        )
        run_fixture(Path(__file__).with_suffix(".cc"), window[start:end])

    def test_password_decision_rechecks_owner_after_close(self):
        window = (NATIVE / "window.cc").read_text()
        run = body(window, "void RunPasswordPrompt(")
        code = r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <optional>
int foreground;
int GetForegroundWindow(){return foreground;}
struct PasswordPage : std::enable_shared_from_this<PasswordPage> {
 int decisions=0;
 uint64_t id=9;
 bool ready=true,current=true;
 static PasswordPage* Get(PasswordPage* page){return page;}
 bool Current(){return current;}
 bool CanSave(){return ready;}
 uint64_t token(){return id;}
 auto GetWeakPtr(){return shared_from_this();}
 void Respond(bool){++decisions;}
};
struct Target{std::shared_ptr<PasswordPage> page;int document=1;};
struct Window {
 std::shared_ptr<PasswordPage> pinned_password_=std::make_shared<PasswordPage>();
 std::optional<Target> pinned_page_action_target_=Target{pinned_password_};
 std::optional<Target> selected=pinned_page_action_target_;
 uint64_t pinned_password_token_=9;
 int host_=1,change=0;
 Window* pinned_page_actions_=this;
 struct { bool GetWeakPtr(){return true;} } weak_factory_;
 int PresentationContext(){return 0;}
 bool can_act(int,int){return true;}
 auto CurrentPinnedPanelTarget(){return selected;}
 bool (*can_use_page_history_)(int)=[](int){return true;};
 static bool SamePinnedPageActionTarget(const Target& a,const Target& b){
   return a.page==b.page&&a.document==b.document;
 }
 void ClosePinnedPageActions(bool){
   pinned_page_action_target_.reset();
   if(change==1)selected.reset();
   if(change==2)selected->document++;
   if(change==3)selected->page=std::make_shared<PasswordPage>();
   if(change==4)pinned_password_->id++;
   if(change==5)foreground=2;
   if(change==6)can_use_page_history_=nullptr;
   if(change==7)pinned_page_action_target_=selected;
 }
 void UpdatePinnedPageActions(){}
 RUN_DECISION
};
int main(){
 for(int i=0;i<10;++i){
  Window owner; owner.change=i;foreground=1;
  if(i==8)owner.pinned_password_->ready=false;
  owner.RunPasswordPrompt(i==9?10:9,true);
  assert(owner.pinned_password_->decisions==(i==0));
 }
 Window close;close.pinned_password_->ready=false;close.RunPasswordPrompt(9,false);
 assert(close.pinned_password_->decisions==1);
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-offer-decision-") as directory:
            source = Path(directory) / "test.cc"
            source.write_text(code.replace("RUN_DECISION", run))
            run_fixture(source)

    def test_candidate_replacement_and_security_code(self):
        patch = (NATIVE / "local_form_offers.patch").read_text()
        client = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        self.assertNotIn("IsCvcSavingSupported", patch)
        policy = body(client, "bool ChromePaymentsAutofillClient::UsesCardOnlySavePrompt()")
        default = body(client, "bool PaymentsAutofillClient::UsesCardOnlySavePrompt()")
        manager = patch.split("--- a/components/autofill/core/browser/payments/credit_card_save_manager.cc")[1]
        source = "\n".join(line[1:] for line in manager.splitlines() if line.startswith(("+", " ")))
        replacement = "  local_offer_factory_.InvalidateWeakPtrs();\n#endif\n  card_save_candidate_ = card;"
        self.assertEqual(source.count(replacement), 4)
        invalidation = replacement.replace("#endif", "")
        clear = source[
            source.index("const bool card_only =") : source.index("card_save_candidate_.clear_cvc();")
            + len("card_save_candidate_.clear_cvc();")
        ]
        receiver = source[
            source.index("auto receiver =") : source.index("    payments_autofill_client().ShowSaveCreditCardLocally(")
        ]
        self.assertIn("OnUserDidDecideOnLocalSave,\n                       receiver));", source)
        code = r"""
#include <cassert>
#include <memory>
#define BUILDFLAG(x) 1
namespace aven {struct PasswordPage{static bool* Get(bool* page){return page;}};}
struct PaymentsAutofillClient {virtual bool UsesCardOnlySavePrompt()const;};
DEFAULT_POLICY
struct ChromePaymentsAutofillClient:PaymentsAutofillClient{
 bool owned=true;
 bool* web_contents()const{static bool page;return owned?&page:nullptr;}
 bool UsesCardOnlySavePrompt()const override;
};
CVC_POLICY
struct Factory{
 std::shared_ptr<int> id=std::make_shared<int>(0);
 std::weak_ptr<int> GetWeakPtr(){return id;}
 void InvalidateWeakPtrs(){id=std::make_shared<int>(0);}
};
struct Card{
 int number;
 bool has_security_code;
 void clear_cvc(){has_security_code=false;}
};
struct Manager{
 Factory local_offer_factory_,weak_ptr_factory_;
 ChromePaymentsAutofillClient client;
 PaymentsAutofillClient& payments_autofill_client(){return client;}
 Card card_save_candidate_{};
 auto Offer(Card card,bool supported=true){
   INVALIDATE
   if(!supported)return std::weak_ptr<int>();
   CLEAR
   RECEIVER
   return receiver;
 }
};
int main(){
 assert(!PaymentsAutofillClient().UsesCardOnlySavePrompt());
 for(bool supported:{false,true}){
  Manager manager;
  auto first=manager.Offer({1,true});
  assert(!first.expired()&&!manager.card_save_candidate_.has_security_code);
  auto second=manager.Offer({2,true},supported);
  assert(first.expired()&&second.expired()!=supported);
  if(supported)assert(manager.card_save_candidate_.number==2&&!manager.card_save_candidate_.has_security_code);
 }
 Manager other;other.client.owned=false;
 auto normal=other.Offer({3,true});
 assert(!normal.expired()&&other.card_save_candidate_.has_security_code);
 other.local_offer_factory_.InvalidateWeakPtrs();assert(!normal.expired());
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-card-consent-") as directory:
            fixture = Path(directory) / "candidate.cc"
            fixture.write_text(
                code.replace("CVC_POLICY", policy)
                .replace("DEFAULT_POLICY", default)
                .replace("INVALIDATE", invalidation)
                .replace("CLEAR", clear)
                .replace("RECEIVER", receiver)
            )
            run_fixture(fixture)

    def test_relayout_allows_only_the_active_form_panel_for_paint(self):
        ui = NATIVE.parent / "WinUI"
        view = (ui / "AvenView.h").read_text()
        overlay = (ui / "AvenPromptUi.h").read_text()
        methods = "\n".join(
            body(view, marker)
            for marker in (
                "bool BrowsingSurfaceAvailable(",
                "bool BrowsingFocusAvailable(",
                "bool PageFocusAvailable(",
                "bool CanUsePageHistory(",
                "bool CanPresentRegularPages()",
                "void RenderSidebarFrame()",
                "bool DeferSidebarLayout(",
                "bool RetryDeferredSidebarLayout(",
                "bool CanSwipeSpace()",
            )
        )
        code = r"""
#include <cassert>
#include <map>
#include <memory>
#include <vector>
#include "MOTION_HEADER"
using namespace aven::winui;
using HWND=int;
using XamlRoot=int;
struct UIElement{
 int id;
 bool operator==(const UIElement&)const=default;
 explicit operator bool()const{return id;}
 template<class T>bool try_as()const{return false;}
};
struct Overlay{int root;UIElement panel;};
struct Source{int window,root;};
int ApplicationQuitRoot(Source source){return source.root;}
struct Session{Overlay* overlay;Source source;bool local_form,cancelled;};
std::map<int,Session> active_prompts;
OWNERSHIP
struct Popup{UIElement child;auto Child()const{return child;}};
std::vector<Popup> popups;
namespace Media {struct VisualTreeHelper{static auto GetOpenPopupsForXamlRoot(int){return popups;}};}
struct ToolTip{};
enum class Visibility{Visible,Collapsed};
int GetForegroundWindow(){return 1;}
bool IsWindowEnabled(HWND){return true;}
bool IsWindowVisible(HWND owner){return owner==1;}
bool IsIconic(HWND){return false;}
bool GetCapture(){return false;}
struct Peer{
 bool IsLoaded()const{return true;}
 int XamlRoot()const{return 2;}
 bool OwnsPopup(UIElement)const{return false;}
 bool OwnsReader(UIElement)const{return false;}
 bool FolderOwnsPopup(UIElement child)const{return child.id==5;}
 bool TabMenuOwnsPopup(UIElement child)const{return child.id==6;}
 bool OwnsMediaPreviewPopup(UIElement)const{return false;}
 bool OwnsSpaceEditorPopup(UIElement child)const{return child.id==8;}
 bool covers_page()const{return false;}
 bool presented()const{return false;}
 bool open()const{return false;}
 bool media_open()const{return false;}
 bool blocks_page()const{return false;}
 bool composing()const{return false;}
 bool FolderEditing()const{return false;}
 bool click=false,swipe=false;
 bool FolderYieldsToClick()const{return click;}
 bool FolderHoverCanYield()const{return swipe;}
 bool DragActive()const{return false;}
 bool sidebar_visible()const{return true;}
 bool revealed=false;
 bool sidebar_revealed()const{return revealed;}
 Peer LockedSpaceRoot()const{return {};}
 auto Visibility()const{return ::Visibility::Collapsed;}
 bool InlineTabRenameActive()const{return false;}
};
struct View{
 int native_=1;
 Peer root_,command_bar_,spaces_,library_,page_actions_,toast_,split_board_,split_resize_;
 struct OverlayPeer:Peer{
   UIElement panel_{};
   struct {
     bool shown=false;
     bool IsOpen()const{return shown;}
     explicit operator bool()const{return true;}
   } popup_;
 };
 struct Recent:OverlayPeer{
   bool open()const{return popup_.shown;}
   RECENT_POPUP
 } recent_tabs_;
 struct Find:OverlayPeer{
   FIND_POPUP
 } find_bar_;
 Peer store_,space_editor_;
 struct {
   bool active=false;
   bool selected()const{return active;}
 } release_;
 struct {bool OwnsPopup(UIElement child) const {return child.id==91;}} website;
 bool pinned_sidebar_pointer_=true,resizing_=false,application_quit_key_=false;
 std::shared_ptr<int> sidebar_motion_lifetime_=std::make_shared<int>();
 int sidebar_motion_generation_=0, layouts=0, stops=0;
 std::optional<SidebarSlide> sidebar_motion_;
 double sidebar_motion_width_=326;
 bool sidebar_motion_left_=true;
 struct {void Opacity(double){}} sidebar_;
 struct {void X(double){}} sidebar_offset_;
 bool sidebar_layout_pending_=false,unload_prompt_presented_=false,naming_presented_=false;
 bool SidebarEditorOpen()const{return false;}
 int clips=0,hides=0;
 void LayoutPage(bool same_source=true){
   if(DeferSidebarLayout(has_page_,same_source))return;
   ++clips;++layouts;
   if(!has_page_)++hides;
 }
 void StopSidebarMotion(){++stops;sidebar_motion_.reset();LayoutPage();}
 bool find_open_=false,has_page_=true;
 bool HasCompetingCommandSurface(bool, bool)const{return false;}
 decltype(&OwnsLocalFormPopup) owns_form_popup_=&OwnsLocalFormPopup;
 METHODS
};
int main(){
 View view;
 assert(view.CanPresentRegularPages()&&view.CanUsePageHistory());
 // Release notes keep the underlying page from taking focus or navigating.
 assert(view.PageFocusAvailable(false));
 view.release_.active=true;
 assert(!view.PageFocusAvailable(false)&&!view.CanUsePageHistory());
 view.release_.active=false;
 assert(view.PageFocusAvailable(false)&&view.CanUsePageHistory());
 // A held chooser above Find can keep painting without granting navigation.
 view.find_open_=true;
 view.find_bar_.panel_={94};
 view.find_bar_.popup_.shown=true;
 popups.push_back({{94}});
 assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory());
 view.recent_tabs_.panel_={95};
 view.recent_tabs_.popup_.shown=true;
 popups.push_back({{95}});
 assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory());
 view.find_open_=false;
 assert(!view.CanPresentRegularPages());
 popups.erase(popups.begin());
 assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory());
 popups.push_back({{96}});
 assert(!view.CanPresentRegularPages());
 popups.clear();
 view.recent_tabs_.popup_.shown=view.find_bar_.popup_.shown=false;
 // Only the browser-owned fullscreen exit can coexist with page paint.
 popups.push_back({{91}});
 assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory());
 popups.push_back({{92}});
 assert(!view.CanPresentRegularPages());
 popups.clear();
 // No special permission for a menu, nested popup or unknown child.
 // The last admitted frame stays painted until all blockers leave.
 for (bool dock : {false,true}) {
   const auto target=SidebarFrame::For(326,true,dock);
   view.sidebar_motion_.emplace(SidebarFrame{},target);
   view.RenderSidebarFrame();
   view.sidebar_motion_->current=SidebarFrame::For(178,true,dock);
   const auto before=view.sidebar_motion_->current;
   const int layouts=view.layouts,stops=view.stops;
   popups.push_back({{9}});
   view.LayoutPage(); // Ordinary loading update before first blocked render tick.
   assert(view.sidebar_layout_pending_ && view.clips==layouts);
   view.RenderSidebarFrame();
   view.LayoutPage(); // Title update between blocked ticks.
   assert(view.clips==layouts && !view.RetryDeferredSidebarLayout());
   assert(!view.CanPresentRegularPages()&&!view.CanUsePageHistory()&&!view.CanSwipeSpace());
   assert(view.sidebar_motion_ && view.sidebar_motion_->deferred);
   popups.push_back({{10}});
   view.sidebar_motion_->start=SidebarSlide::Clock::time_point{};
   view.RenderSidebarFrame();
   popups.pop_back();
   view.RenderSidebarFrame();
   assert(view.layouts==layouts && view.stops==stops && view.sidebar_motion_);
   assert(view.sidebar_motion_->current.inset==before.inset &&
          view.sidebar_motion_->current.clip==before.clip);
   popups.clear();
   // Even when eligibility returns before the deadline, settle immediately.
   view.sidebar_motion_->start=SidebarSlide::Clock::now();
   view.RenderSidebarFrame();
   assert(!view.sidebar_motion_ && view.layouts==layouts+1 && view.stops==stops+1);
   assert(view.CanPresentRegularPages()&&view.CanUsePageHistory());
 }
 view.store_.revealed=true;
 const int before=view.layouts;
 popups.push_back({{9}});
 view.LayoutPage();
 assert(view.sidebar_layout_pending_ && view.clips==before && !view.RetryDeferredSidebarLayout());
 popups.clear();
 assert(view.RetryDeferredSidebarLayout() && view.layouts==before+1 && !view.sidebar_layout_pending_);
 popups.push_back({{9}});
 view.LayoutPage();
 view.has_page_=false;
 view.LayoutPage();
 assert(view.hides==1 && !view.sidebar_layout_pending_);
 view.has_page_=true;
 view.LayoutPage();
 view.LayoutPage(false); // Replaced selected page, invalidate pending publication.
 assert(!view.sidebar_layout_pending_);
 view.LayoutPage();
 view.native_=0;
 view.LayoutPage();
 assert(!view.sidebar_layout_pending_);
 view.native_=1;
 view.store_.revealed=false;
 popups.clear();
 assert(!view.RetryDeferredSidebarLayout());
 popups.push_back({{6}});
 assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory());
 popups.push_back({{7}});assert(!view.CanPresentRegularPages());
 popups.clear();
 Overlay overlay{2,{3}};
 active_prompts[42]={&overlay,{1,2},true,false};
 auto& session=active_prompts.at(42);
 popups.push_back({{3}});
 for(int i=0;i<3;++i)assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory());
 popups.push_back({{4}});assert(!view.CanPresentRegularPages());popups.pop_back();
 session.local_form=false;assert(!view.CanPresentRegularPages());session.local_form=true;
 session.source.window=4;assert(!view.CanPresentRegularPages());session.source.window=1;
 session.source.root=4;assert(!view.CanPresentRegularPages());session.source.root=2;
 overlay.root=4;assert(!view.CanPresentRegularPages());overlay.root=2;
 session.cancelled=true;assert(!view.CanPresentRegularPages());
 active_prompts.clear();assert(!view.CanPresentRegularPages());
 popups.clear();assert(view.CanPresentRegularPages()&&view.CanUsePageHistory());
 assert(view.CanSwipeSpace());
 popups.push_back({{8}});
 assert(view.CanPresentRegularPages()&&!view.CanUsePageHistory()&&!view.CanSwipeSpace());
 popups.push_back({{4}});
 assert(!view.CanPresentRegularPages()); popups.clear();
 popups.push_back({{5}});
 assert(!view.CanUsePageHistory(true));
 view.spaces_.click=true;
 assert(view.CanUsePageHistory(true)&&!view.CanUsePageHistory()&&!view.CanSwipeSpace());
 view.spaces_.swipe=true;
 assert(view.CanSwipeSpace()&&!view.CanUsePageHistory());
 popups.push_back({{4}});
 assert(!view.CanUsePageHistory(true)&&!view.CanSwipeSpace());
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-form-layout-") as directory:
            fixture = Path(directory) / "layout.cc"
            fixture.write_text(
                code.replace("OWNERSHIP", body(overlay, "bool OwnsLocalFormPopup("))
                .replace("RECENT_POPUP", body((ui / "RecentTabs.h").read_text(), "bool OwnsPopup("))
                .replace("FIND_POPUP", body((ui / "PageFindBar.h").read_text(), "bool OwnsPopup("))
                .replace("METHODS", methods)
                .replace("MOTION_HEADER", str(ui / "SidebarMotion.h"))
            )
            run_fixture(fixture)

    def test_payment_options_and_profile_menu(self):
        patch = (NATIVE / "local_form_offers.patch").read_text()
        client = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        start = client.rindex("#if", 0, client.index("const auto suffix"))
        local = body(client[start:], "if (aven::PasswordPage")
        cloud = body(client[client.index(local) + len(local) :], "if (aven::PasswordPage")
        hide = body(SHARED.read_text(), "inline void DismissPasswordSuggestions")
        code = r"""
#include <cassert>
#include <memory>
#include <string>
#include <utility>
struct Profile {};
namespace content {
struct WebContents {
 Profile* profile;
 bool retired=false;
 bool IsBeingDestroyed(){return retired;}
 auto* GetBrowserContext(){return profile;}
};
}
namespace autofill {
enum class FillingProduct {kPassword};
enum class SuggestionHidingReason {kStaleData};
struct ChromeAutofillClient {
 static inline int hidden=0;
 static auto* FromWebContents(content::WebContents*){static ChromeAutofillClient client;return &client;}
 void HideSuggestions(SuggestionHidingReason,FillingProduct){++hidden;}
};
}
namespace base {
template<class F,class T>
auto BindOnce(F function,T argument){return [=](auto d){function(argument,d);};}
template<class F,class T>
auto BindRepeating(F function,T argument){return [=]{return function(argument);};}
}
namespace aven {
enum class LocalFormType {kCard};
enum class LocalFormDecision {kAccept,kDecline,kIgnore};
struct PasswordPage { static bool Get(int owned){return !!owned;} };
int shown=0;
LocalFormDecision choice;
void OfferLocalForm(int,LocalFormType,const std::u16string& summary,auto reply,auto pending){
 assert(summary==u"Fixture •••• 1234"&&pending());++shown;reply(choice);
}
}
enum class SaveCardOfferUserDecision { kAccepted,kDeclined,kIgnored };
enum class CardSaveType { kCardSaveOnly,kOther };
struct Options {
 bool show_prompt=true,should_request_name_from_user=false,should_request_expiration_date_from_user=false;
 CardSaveType card_save_type=CardSaveType::kCardSaveOnly;
};
struct Card {
 std::u16string suffix=u"1234";
 auto LastFourDigits()const{return suffix;}
 auto NetworkAndLastFourDigits()const{return u"Fixture •••• "+suffix;}
};
int calls,owned=1,unowned;
auto web_contents(){return owned;}
SaveCardOfferUserDecision outcome;
struct LocalSaveCardPromptCallback {
 bool is_null()const{return false;}
 bool IsCancelled()const{return false;}
 void Run(SaveCardOfferUserDecision d,int=0){assert(++calls==1);outcome=d;}
};
void Local(Card card,Options options,LocalSaveCardPromptCallback callback){
 LOCAL_OFFER
 ++unowned;
}
void Cloud(LocalSaveCardPromptCallback callback){
 CLOUD_OFFER
 ++unowned;
}
DISMISS
int main(){
 Profile work,personal;
 content::WebContents a{&work},b{&personal};
 DismissPasswordSuggestions(&b,&work);
 DismissPasswordSuggestions(nullptr,&work);
 DismissPasswordSuggestions(&a,&work);
 a.retired=true;DismissPasswordSuggestions(&a,&work);
 assert(autofill::ChromeAutofillClient::hidden==1);
 using Result=SaveCardOfferUserDecision;
 for(int i=0;i<9;++i){
  Card card;Options options;calls=aven::shown=0;
  if(i==0)options.show_prompt=false;
  if(i==1)options.should_request_name_from_user=true;
  if(i==2)options.should_request_expiration_date_from_user=true;
  if(i==3)options.card_save_type=CardSaveType::kOther;
  if(i==4)card.suffix=u"234";
  if(i==5)card.suffix=u"abc4";
  if(i==6)aven::choice=aven::LocalFormDecision::kAccept;
  if(i==7)aven::choice=aven::LocalFormDecision::kDecline;
  if(i==8)aven::choice=aven::LocalFormDecision::kIgnore;
  Local(card,options,{});assert(calls==1&&aven::shown==(i>=6));
  assert(outcome==(i==6?Result::kAccepted:i==7?Result::kDeclined:Result::kIgnored));
 }
 calls=aven::shown=0;Cloud({});assert(calls==1&&!aven::shown&&outcome==Result::kIgnored);
 owned=0;calls=0;Local({}, {}, {});Cloud({});assert(unowned==2&&!calls);
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-payment-") as directory:
            source = Path(directory) / "test.cc"
            source.write_text(code.replace("LOCAL_OFFER", local).replace("CLOUD_OFFER", cloud).replace("DISMISS", hide))
            run_fixture(source)


if __name__ == "__main__":
    unittest.main()
