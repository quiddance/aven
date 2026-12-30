import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class FixtureScripts(HTMLParser):
    def __init__(self):
        super().__init__()
        self.scripts = []
        self.in_script = False

    def handle_starttag(self, tag, attrs):
        if tag == "script":
            self.in_script = True
            self.scripts.append("")

    def handle_data(self, data):
        if self.in_script:
            self.scripts[-1] += data

    def handle_endtag(self, tag):
        if tag == "script":
            self.in_script = False


class MeetingPictureInPictureTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("c++"), "Requires a C++ compiler")
    def test_document_pip_inherits_space_route_before_handoff(self):
        source = (ROOT / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
        start = source.index("    if (disposition == WindowOpenDisposition::kNewPictureInPicture) {")
        end = source.index("    if (!user_gesture)", start)
        branch = source[start:end]
        program = (
            r"""
#include <cassert>
#include <memory>
#include <optional>
struct Contents {
  int route = 0;
  bool options = true;
  std::optional<int> GetPictureInPictureOptions() { return options ? std::optional(1) : std::nullopt; }
  int GetLastCommittedURL() { return 1; }
};
Contents opener;
Contents* web_contents() { return &opener; }
enum class WindowOpenDisposition { kNewPictureInPicture };
struct PictureInPictureWindowManager {
  bool supported = true;
  std::unique_ptr<Contents> owned;
  static PictureInPictureWindowManager* GetInstance() { static PictureInPictureWindowManager manager; return &manager; }
  bool IsSupportedForDocumentPictureInPicture(int) { return supported; }
  void EnterStandaloneDocumentPictureInPicture(Contents* source, std::unique_ptr<Contents> contents, int, bool) {
    assert(contents->route == source->route);
    owned = std::move(contents);
  }
};
void AvenInheritNetworkSpace(Contents* target, Contents* source) { target->route = source->route; }
Contents* open(std::unique_ptr<Contents> contents, bool* blocked) {
  auto disposition = WindowOpenDisposition::kNewPictureInPicture;
  bool user_gesture = true;
"""
            + branch
            + r"""
  return nullptr;
}
int main() {
  bool blocked = false;
  opener.route = 42;
  auto* manager = PictureInPictureWindowManager::GetInstance();
  auto* result = open(std::make_unique<Contents>(), &blocked);
  assert(result && !blocked && result == manager->owned.get() && result->route == 42);
  manager->owned.reset();
  auto missing = std::make_unique<Contents>(); missing->options = false;
  assert(!open(std::move(missing), &blocked) && blocked && !manager->owned);
  blocked = false; manager->supported = false;
  assert(!open(std::make_unique<Contents>(), &blocked) && blocked && !manager->owned);
}
"""
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "document-pip-test"
            compiled = subprocess.run(
                ["c++", "-std=c++20", "-x", "c++", "-o", str(executable), "-"],
                input=program,
                text=True,
                capture_output=True,
                timeout=60,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(sys.platform == "darwin" and shutil.which("c++"), "Requires macOS Objective-C++")
    def test_actual_meeting_dispatch_uses_registered_handler_without_media_fallback(self):
        source = (ROOT / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
        shared = (ROOT / "platforms/desktop/chromium/picture_in_picture.h").read_text()
        handler = shared[
            shared.index("inline content::MediaSessionImpl* PictureHandler") : shared.index("// Chromium's default")
        ]
        dispatch = shared[shared.index("inline bool AutomaticPictureAllowed") : shared.index("// A solo or muted call")]
        methods = []
        for signature in ("- (BOOL)canFloatMeeting", "- (void)enterPictureInPictureAutomatically:(BOOL)automatic"):
            match = re.search(r"^" + re.escape(signature) + r" \{.*?^\}", source, re.MULTILINE | re.DOTALL)
            self.assertIsNotNone(match)
            methods.append(match.group())
        program = (
            r"""
#import <Foundation/Foundation.h>
#include <cassert>
#include <memory>
namespace media_session::mojom {
enum class MediaSessionAction { kEnterPictureInPicture };
}
struct GURL {};
struct Frame {
  bool primary = true;
  bool IsActive() const { return true; }
};
struct Contents;
namespace content {
struct MediaSession {
  static MediaSession* GetIfExists(Contents*);
  virtual ~MediaSession() = default;
  int manual = 0, automatic = 0;
  Frame frame;
  Frame* GetRoutedFrame() { return &frame; }
  void EnterPictureInPicture() { ++manual; }
  void EnterAutoPictureInPicture() { ++automatic; }
};
struct MediaSessionImpl : MediaSession {
  bool registered = false;
  bool ShouldRouteAction(media_session::mojom::MediaSessionAction) { return registered; }
};
}
struct Contents {
  content::MediaSessionImpl* session;
  bool muted = false;
  bool IsAudioMuted() const { return muted; }
  Frame* GetPrimaryMainFrame() { return session && session->frame.primary ? &session->frame : nullptr; }
  void* GetBrowserContext() { return nullptr; }
  GURL GetLastCommittedURL() { return {}; }
};
content::MediaSession* content::MediaSession::GetIfExists(Contents* contents) {
  return contents ? contents->session : nullptr;
}
namespace content { using WebContents = Contents; }
namespace aven {
"""
            + handler
            + r"""
}
struct Delegate {
  bool video_available = false;
  int fallback = 0;
  bool EnterPlayingVideoPictureInPicture() { ++fallback; return video_available; }
};
struct Profile {
  static Profile* FromBrowserContext(void*) { static Profile profile; return &profile; }
};
enum class ContentSettingsType { AUTO_PICTURE_IN_PICTURE };
constexpr int CONTENT_SETTING_BLOCK = 0;
struct Settings {
  bool blocked = false;
  int GetContentSetting(GURL, GURL, ContentSettingsType) { return blocked ? CONTENT_SETTING_BLOCK : 1; }
};
Settings settings;
struct HostContentSettingsMapFactory {
  static Settings* GetForProfile(Profile*) { return &settings; }
};
namespace aven {
"""
            + dispatch
            + r"""
}
@interface AVPageImpl : NSObject {
 @public
  std::unique_ptr<Contents> _contents;
  Delegate* _delegate;
  BOOL _closing, _accessLocked, _linkPreview, _pipDismissed, _pipAutomatic;
}
@property(nonatomic) BOOL meeting;
@property(nonatomic) BOOL pictureInPicture;
@property(nonatomic, readonly) BOOL canFloatMeeting;
- (void)enterPictureInPictureAutomatically:(BOOL)automatic;
@end
@implementation AVPageImpl
"""
            + "\n".join(methods)
            + r"""
@end
int main() {
  @autoreleasepool {
    AVPageImpl* page = [AVPageImpl new];
    content::MediaSessionImpl session;
    Delegate delegate;
    page->_delegate = &delegate;
    assert(!page.canFloatMeeting);
    page->_contents = std::make_unique<Contents>();
    page->_contents->session = &session;
    page.meeting = YES;
    delegate.video_available = true;
    assert(!page.canFloatMeeting);
    [page enterPictureInPictureAutomatically:NO];
    [page enterPictureInPictureAutomatically:YES];
    assert(!session.manual && !session.automatic && !delegate.fallback);
    session.registered = true;
    page->_contents->muted = true;
    assert(page.canFloatMeeting);
    [page enterPictureInPictureAutomatically:NO];
    [page enterPictureInPictureAutomatically:YES];
    assert(session.manual == 1 && session.automatic == 1 && page->_pipAutomatic);
    settings.blocked = true;
    [page enterPictureInPictureAutomatically:YES];
    [page enterPictureInPictureAutomatically:NO];
    assert(session.automatic == 1 && session.manual == 2);
    settings.blocked = false;
    session.frame.primary = false;
    [page enterPictureInPictureAutomatically:YES];
    [page enterPictureInPictureAutomatically:NO];
    assert(session.automatic == 1 && session.manual == 3);
    for (BOOL* guard : {&page->_closing, &page->_accessLocked, &page->_linkPreview}) {
      *guard = YES;
      assert(!page.canFloatMeeting);
      [page enterPictureInPictureAutomatically:NO];
      *guard = NO;
    }
    page.pictureInPicture = YES;
    [page enterPictureInPictureAutomatically:NO];
    page.pictureInPicture = NO;
    page->_pipDismissed = YES;
    [page enterPictureInPictureAutomatically:YES];
    assert(session.manual == 3 && session.automatic == 1);
    page->_pipDismissed = NO;
    page->_contents->session = nullptr;
    assert(!page.canFloatMeeting);
    [page enterPictureInPictureAutomatically:NO];
    assert(!delegate.fallback);
    page.meeting = NO;
    [page enterPictureInPictureAutomatically:YES];
    assert(!delegate.fallback); // Tab mute blocks automatic video, not meetings.
    [page enterPictureInPictureAutomatically:NO];
    assert(delegate.fallback == 1);
    page->_contents->session = &session;
    [page enterPictureInPictureAutomatically:NO];
    assert(session.manual == 3 && delegate.fallback == 2);
    page->_contents->muted = false;
    settings.blocked = true;
    [page enterPictureInPictureAutomatically:YES];
    assert(delegate.fallback == 2);
    settings.blocked = false;
    delegate.video_available = false;
    [page enterPictureInPictureAutomatically:YES];
    assert(session.manual == 3 && delegate.fallback == 3 && !page->_pipAutomatic);
  }
}
"""
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "meeting-pip-test"
            compiled = subprocess.run(
                [
                    "c++",
                    "-std=c++20",
                    "-fobjc-arc",
                    "-framework",
                    "Foundation",
                    "-x",
                    "objective-c++",
                    "-o",
                    str(executable),
                    "-",
                ],
                input=program,
                text=True,
                capture_output=True,
                timeout=60,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("node"), "Requires Node for the independently authored fixture")
    def test_compact_fixture_controls_closure_and_handler_removal(self):
        html = (ROOT / "tools/fixtures/pip.html").read_text()
        parser = FixtureScripts()
        parser.feed(html)
        parser.close()
        (script,) = parser.scripts
        program = (
            r"""
const assert = require('node:assert/strict');
const handlers = new Map(), panels = [];
global.document = {
  title: 'pip-ready', hidden: true, hasFocus: () => false,
  createElement: () => ({getContext: () => ({})})
};
global.video = {addEventListener() {}, pause() {}};
global.addEventListener = () => {};
global.setInterval = () => 0;
Object.defineProperty(global, 'navigator', {value: {
  mediaSession: {setActionHandler: (name, action) => handlers.set(name, action)},
  mediaDevices: {getUserMedia() { throw Error('PiP must not request devices'); }}
}});
global.window = {focus() { this.focused = true; }};
global.documentPictureInPicture = {requestWindow: async () => {
  const elements = new Map(), events = new Map();
  const panel = {
    document: {body: {}, getElementById(id) { if (!elements.has(id)) elements.set(id, {}); return elements.get(id); }},
    innerWidth: 420, innerHeight: 480,
    requestAnimationFrame: callback => queueMicrotask(callback),
    addEventListener: (name, action) => events.set(name, action),
    close() { this.closed = true; events.get('pagehide')?.(); }
  };
  panels.push(panel); return panel;
}};
"""
            + script
            + r"""
(async () => {
  playVideo = async () => { document.title = 'video-playing'; };
  await joinMeeting();
  assert.equal(document.title, 'meeting-connected');
  assert.equal(typeof handlers.get('hangup'), 'function');
  setMeetingPip(true);
  assert.equal(handlers.get('enterpictureinpicture'), openMeetingPip);
  await handlers.get('enterpictureinpicture')({enterPictureInPictureReason:'contentoccluded'});
  assert.equal(document.title, 'meeting-auto-pip');
  const panel = panels[0], control = id => panel.document.getElementById(id);
  assert.equal(control('previous').disabled, true);
  assert.match(control('grid').innerHTML, /Participant 1</);
  control('next').onclick(); assert.equal(document.title, 'meeting-grid:1');
  assert.match(control('grid').innerHTML, /Participant 7</);
  control('next').onclick(); assert.equal(control('next').disabled, true);
  control('next').onclick(); assert.equal(document.title, 'meeting-grid:2');
  control('previous').onclick(); control('previous').onclick(); control('previous').onclick();
  assert.equal(document.title, 'meeting-grid:0'); assert.equal(control('previous').disabled, true);
  control('mute').onclick(); assert.equal(document.title, 'meeting-muted');
  control('chat').oninput({target:{value:'draft'}}); assert.equal(document.title, 'chat-draft');
  control('report').onclick(); assert.equal(document.title, 'meeting-viewport:420:480');
  control('back').onclick(); assert.equal(window.focused, true); assert.equal(panel.closed, true);
  await openMeetingPip({enterPictureInPictureReason:'useraction'});
  assert.equal(document.title, 'meeting-manual-pip-1');
  panels[1].close();
  await openMeetingPip({enterPictureInPictureReason:'useraction'});
  assert.equal(document.title, 'meeting-manual-pip-2');
  panels[2].document.getElementById('hangup').onclick();
  assert.equal(document.title, 'meeting-ended'); assert.equal(panels[2].closed, true);
  assert.equal(handlers.get('enterpictureinpicture'), null);
  for (const [hidden, focused] of [[false, false], [true, true]]) {
    document.hidden = hidden;
    document.hasFocus = () => focused;
    await openMeetingPip({enterPictureInPictureReason:'contentoccluded'});
    assert.equal(document.title, 'meeting-pip-source-still-foreground');
    assert.equal(panels.at(-1).document.body.innerHTML, undefined);
    panels.at(-1).close();
  }
  documentPictureInPicture.requestWindow = async () => { throw Error('refused'); };
  await openMeetingPip({enterPictureInPictureReason:'useraction'}); assert.match(document.title, /^meeting-pip-error:/);
})().catch(error => { console.error(error); process.exitCode = 1; });
"""
        )
        result = subprocess.run(["node", "-"], input=program, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
