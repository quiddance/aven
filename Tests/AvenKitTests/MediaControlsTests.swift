import AvenBridge
import XCTest

@testable import AvenKit

final class MediaControlsTests: XCTestCase {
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
