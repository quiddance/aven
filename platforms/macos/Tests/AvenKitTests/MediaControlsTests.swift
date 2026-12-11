import AvenBridge
import XCTest

@testable import AvenKit

final class MediaControlsTests: XCTestCase {
    @MainActor
    func testMeetingsLoseSidebarActionsButKeepTheirMeetingPictureInPictureRoute() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com/call")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(store.pages[tab.id] as? TestPage)
        page.mediaKind = .video
        page.mediaPlaying = true
        page.canTogglePlayback = true
        page.canGoToNextTrack = true
        page.canFloatMeeting = true
        XCTAssertEqual(store.mediaTabs.map(\.id), [tab.id])

        page.meeting = true
        store.pageDidChange(page.identifier)
        XCTAssertTrue(store.mediaTabs.isEmpty)
        XCTAssertFalse(store.mediaPresentation(for: tab).available)
        store.performMediaCommand(.togglePlayback, tabID: tab.id)
        store.performMediaCommand(.next, tabID: tab.id)
        store.dismissMediaControls(tab.id)
        XCTAssertTrue(page.actions.isEmpty, "Removing a meeting card must not pause or end the call")
        XCTAssertTrue(store.dismissedMedia.isEmpty)
        XCTAssertTrue(store.canFloatMedia(tab.id))
        store.toggleMediaPictureInPicture(tab.id)
        XCTAssertEqual(page.actions, [.pictureInPicture])

        page.meeting = false
        store.pageDidChange(page.identifier)
        XCTAssertEqual(store.mediaTabs.map(\.id), [tab.id])
        page.mediaKind = .none
        XCTAssertTrue(store.mediaTabs.isEmpty)
        XCTAssertFalse(store.mediaPresentation(for: tab).available)
    }

    @MainActor
    func testVideoControlsUseCapabilitiesAndTargetTheBackgroundPage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com/video")
        let source = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(store.pages[source.id] as? TestPage)
        page.mediaKind = .video
        page.canTogglePlayback = true
        page.canGoToNextTrack = true
        store.addSpace(name: "Other", profileID: store.space.profileID)
        store.navigate("https://example.com/other")
        let selectedSpace = store.space.id, selectedTab = store.selectedTab?.id

        store.performMediaCommand(.previous, tabID: source.id)
        store.performMediaCommand(.togglePlayback, tabID: source.id)
        store.performMediaCommand(.next, tabID: source.id)
        store.toggleMediaPictureInPicture(source.id)
        page.pictureInPicture = true
        store.toggleMediaPictureInPicture(source.id)
        XCTAssertEqual(page.actions, [.togglePlayback, .nextTrack, .pictureInPicture, .exitPictureInPicture])
        XCTAssertEqual(store.space.id, selectedSpace)
        XCTAssertEqual(store.selectedTab?.id, selectedTab)

        page.accessLocked = true
        store.performMediaCommand(.togglePlayback, tabID: source.id)
        store.toggleMediaPictureInPicture(source.id)
        store.dismissMediaControls(source.id)
        XCTAssertEqual(page.actions.count, 4)
        XCTAssertTrue(store.mediaTabs.isEmpty)
        XCTAssertFalse(store.canFloatMedia(source.id))
        page.accessLocked = false
        page.pictureInPicture = false
        page.mediaKind = .none
        XCTAssertFalse(store.mediaPresentation(for: source).allows(.togglePlayback))
        XCTAssertFalse(store.canFloatMedia(source.id))
    }

    @MainActor
    func testDismissalWaitsForPauseThenReturnsOnPlaybackWithoutClosingTheTab() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com/audio")
        let source = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(store.pages[source.id] as? TestPage)
        page.mediaKind = .audio
        page.mediaPlaying = true
        page.canTogglePlayback = true
        store.addSpace(name: "Other", profileID: store.space.profileID)
        let selectedSpace = store.space.id

        store.dismissMediaControls(source.id)
        XCTAssertEqual(page.actions, [.togglePlayback])
        XCTAssertNotNil(store.tab(source.id))
        XCTAssertTrue(store.pages[source.id] === page)
        XCTAssertTrue(store.mediaTabs.isEmpty)
        store.pageDidChange(source.id.uuidString)
        XCTAssertTrue(store.mediaTabs.isEmpty, "An update before the pause acknowledgement must not reopen controls")
        page.mediaPlaying = false
        store.pageDidChange(source.id.uuidString)
        XCTAssertTrue(store.mediaTabs.isEmpty)
        page.mediaPlaying = true
        store.pageDidChange(source.id.uuidString)
        XCTAssertEqual(store.mediaTabs.map(\.id), [source.id])
        XCTAssertEqual(store.space.id, selectedSpace)

        page.mediaPlaying = false
        store.dismissMediaControls(source.id)
        XCTAssertEqual(page.actions, [.togglePlayback], "Dismissing an already paused tab must not start it")
        XCTAssertTrue(store.mediaTabs.isEmpty)
        page.mediaKind = .none
        store.pageDidChange(source.id.uuidString)
        page.mediaKind = .audio
        XCTAssertEqual(store.mediaTabs.map(\.id), [source.id], "A later media session starts with visible controls")
    }

    @MainActor
    func testDismissalDoesNotFollowAReplacementPageOrInventPauseSupport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com/media")
        let source = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(store.pages[source.id] as? TestPage)
        page.mediaKind = .audio
        page.mediaPlaying = true
        store.dismissMediaControls(source.id)
        XCTAssertTrue(page.actions.isEmpty)
        XCTAssertTrue(store.mediaTabs.isEmpty)
        let replacement = TestPage(source.id.uuidString)
        replacement.mediaKind = .video
        store.pages[source.id] = replacement
        XCTAssertEqual(store.mediaTabs.map(\.id), [source.id])
        store.dismissMediaControls(source.id)
        store.pages.removeValue(forKey: source.id)
        XCTAssertTrue(store.dismissedMedia.isEmpty)
    }

    @MainActor
    func testMediaTabsIncludePausedAndMutedPagesAcrossSpacesAndProfiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let firstSpace = store.space.id
        store.navigate("https://example.com/audio")
        let audio = try XCTUnwrap(store.selectedTab)
        let audioPage = try XCTUnwrap(store.pages[audio.id] as? TestPage)
        audioPage.mediaKind = .audio
        audioPage.mediaPlaying = false
        store.toggleMute(audio.id)
        store.placeTab(audio.id, in: .essentials)

        let profile = try XCTUnwrap(store.createProfile("Work"))
        store.addSpace(name: "Other", profileID: profile)
        let otherSpace = store.space.id
        store.navigate("https://example.com/video")
        let video = try XCTUnwrap(store.selectedTab)
        let videoPage = try XCTUnwrap(store.pages[video.id] as? TestPage)
        videoPage.mediaKind = .video
        videoPage.mediaPlaying = true
        store.navigate("https://example.com/silent")
        let silent = try XCTUnwrap(store.selectedTab)
        store.toggleMute(silent.id)

        XCTAssertEqual(store.mediaTabs.map(\.id), [audio.id, video.id])
        store.selectSpace(firstSpace)
        XCTAssertEqual(store.mediaTabs.map(\.id), [audio.id, video.id])
        store.selectSpace(otherSpace)
        XCTAssertEqual(store.mediaTabs.map(\.id), [audio.id, video.id])

        store.selectTab(audio.id)
        XCTAssertEqual(store.space.id, firstSpace)
        XCTAssertEqual(store.selectedTab?.id, audio.id)
        XCTAssertTrue(store.selectedPage === audioPage)

        videoPage.mediaKind = .none
        store.pageDidChange(video.id.uuidString)
        XCTAssertEqual(store.mediaTabs.map(\.id), [audio.id])
        store.pages.removeValue(forKey: audio.id)
        XCTAssertTrue(store.mediaTabs.isEmpty)
    }

    @MainActor
    func testBackgroundMediaActionsPreserveTheSelectedSpaceAndTab() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com/audio")
        let audio = try XCTUnwrap(store.selectedTab)
        let page = try XCTUnwrap(store.pages[audio.id] as? TestPage)
        page.mediaKind = .audio
        store.addSpace(name: "Other", profileID: store.space.profileID)
        store.navigate("https://example.com/other")
        let selectedSpace = store.space.id
        let selectedTab = store.selectedTab?.id

        store.toggleMute(audio.id)
        store.pages[audio.id]?.perform(.togglePlayback)
        store.pages[audio.id]?.perform(.nextTrack)
        store.pages[audio.id]?.perform(.previousTrack)

        XCTAssertTrue(page.audioMuted)
        XCTAssertEqual(page.actions, [.togglePlayback, .nextTrack, .previousTrack])
        XCTAssertEqual(store.space.id, selectedSpace)
        XCTAssertEqual(store.selectedTab?.id, selectedTab)
        XCTAssertEqual(store.mediaTabs.map(\.id), [audio.id])
    }
}
