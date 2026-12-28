"""Exercise actual WinUI live-status and prompt transitions against synthetic host peers."""

import unittest
from pathlib import Path

import links_settings_test

UI = Path(__file__).resolve().parents[1] / "WinUI"


class SidebarAutomationTests(unittest.TestCase):
    def check_peer(self, filename, signature, fixture):
        code = links_settings_test.method((UI / filename).read_text(), signature)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("METHOD", code))

    def test_prompt_names_before_focus_and_after_dismissal(self):
        self.check_peer(
            "PageActions.h",
            "void RefreshHeader()",
            r"""
#include <cassert>
#include <string>
enum class Visibility { Visible, Collapsed };
enum class FocusState { Programmatic };
enum class Section { kOverview, kTools };
struct Element {
    std::wstring name, focused, tooltip;
    void Visibility(::Visibility) {}
    void Focus(FocusState) { focused = name; }
};
using hstring = std::wstring;
void Name(Element& e, const hstring& label) { e.name = label; }
hstring box_value(const hstring& label) { return label; }
namespace ToolTipService {
void SetToolTip(Element& e, const hstring& label) { e.tooltip = label; }
}
struct Panel {
    bool open_ = true, read_only_ = false, has_tools_ = true;
    int permission_token_ = 0, password_token_ = 0;
    Element panel_, close_, icon_, permission_, connection_, normal_;
    Section section_ = Section::kTools;
    void ShowSection(Section s, bool) { section_ = s; }
    METHOD
};
int main() {
    Panel p;
    p.permission_token_ = 1;
    p.RefreshHeader();
    assert(p.close_.focused == L"Dismiss Site Permission Request");
    assert(p.close_.tooltip == p.close_.name);
    assert(p.panel_.name == L"Site Permission Request");
    p.permission_token_ = 0;
    p.password_token_ = 2;
    p.RefreshHeader();
    assert(p.close_.name == L"Dismiss Password Prompt");
    assert(p.close_.tooltip == p.close_.name);
    assert(p.panel_.name == L"Password Prompt");
    p.password_token_ = 0;
    p.RefreshHeader();
    assert(p.close_.name == L"Close Page Actions");
    assert(p.close_.tooltip == p.close_.name);
    assert(p.panel_.name == L"Page Actions panel");
}
""",
        )

    def test_first_status_without_a_peer_and_disconnected_listener(self):
        self.check_peer(
            "SidebarSpaces.h",
            "void ShowStatus(",
            r"""
#include <cassert>
#include <string>
enum class Visibility { Visible, Collapsed };
struct hresult_error {};
struct Status {
    std::wstring text;
    bool visible = false;
    void Text(const wchar_t* s) { text = s; }
    const auto& Text() const { return text; }
    void Visibility(::Visibility state) { visible = state == Visibility::Visible; }
};
namespace Automation::Peers {
enum class AutomationEvents { LiveRegionChanged };
struct FrameworkElementAutomationPeer {
    static inline bool exists = false, disconnect = false;
    static inline int events = 0, created = 0;
    bool active;
    explicit operator bool() const { return active; }
    static FrameworkElementAutomationPeer FromElement(Status&) { return {exists}; }
    static FrameworkElementAutomationPeer CreatePeerForElement(Status& s) {
        assert(s.visible && !s.text.empty());
        ++created;
        return {exists = true};
    }
    void RaiseAutomationEvent(AutomationEvents) {
        if (disconnect) throw hresult_error{};
        ++events;
    }
};
}
struct Sidebar {
    Status status_;
    void CancelDrag() {}
    void QueueScrollRefresh() {}
    METHOD
};
int main() {
    using Peer = Automation::Peers::FrameworkElementAutomationPeer;
    Sidebar s;
    s.ShowStatus(L"Retry");
    s.ShowStatus(L"Retry");
    assert(Peer::events == 1 && Peer::created == 1);
    s.ShowStatus(L"");
    assert(!s.status_.visible && Peer::events == 1);
    s.ShowStatus(L"Retry");
    assert(Peer::events == 2 && Peer::created == 1);
    Peer::disconnect = true;
    s.ShowStatus(L"Unavailable");
    assert(s.status_.visible && s.status_.text == L"Unavailable");
}
""",
        )
