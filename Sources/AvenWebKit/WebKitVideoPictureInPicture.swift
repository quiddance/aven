#if os(iOS)
    import Foundation
    import WebKit

    extension WebKitPage {
        package func prepareVideoPictureInPicture() async -> UUID? {
            let token = UUID()
            let prepared = try? await view.callAsyncJavaScript(
                Self.pictureInPictureEligibility + """
                    globalThis.avenVideoPictureInPicture = undefined;
                    if (!document.pictureInPictureEnabled || document.pictureInPictureElement) return false;
                    const videos = eligibleVideos();
                    if (videos.length !== 1) return false;
                    const video = videos[0];
                    globalThis.avenVideoPictureInPicture = {
                        token, video: new WeakRef(video), url: location.href, source: video.currentSrc,
                        stream: video.srcObject ? new WeakRef(video.srcObject) : null,
                    };
                    return true;
                    """,
                arguments: ["token": token.uuidString], in: nil, contentWorld: .defaultClient)
            return (prepared as? Bool) == true ? token : nil
        }

        package func startVideoPictureInPicture(_ token: UUID) async -> Bool {
            let entered = try? await view.callAsyncJavaScript(
                Self.pictureInPictureEligibility + """
                    const bookmark = globalThis.avenVideoPictureInPicture;
                    if (bookmark?.token !== token) return false;
                    globalThis.avenVideoPictureInPicture = undefined;
                    const video = bookmark.video.deref();
                    const stream = bookmark.stream ? bookmark.stream.deref() : null;
                    if (!document.pictureInPictureEnabled || document.pictureInPictureElement
                        || location.href !== bookmark.url || !video
                        || video.currentSrc !== bookmark.source || video.srcObject !== stream) {
                        return false;
                    }
                    const videos = eligibleVideos();
                    if (videos.length !== 1 || videos[0] !== video) return false;
                    await video.requestPictureInPicture();
                    return document.pictureInPictureElement === video;
                    """,
                arguments: ["token": token.uuidString], in: nil, contentWorld: .defaultClient)
            return (entered as? Bool) == true
        }

        private static let pictureInPictureEligibility = """
            const isEligible = video => video.isConnected && video.ownerDocument === document
                && !video.paused && !video.ended
                && video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA && video.videoWidth > 0
                && !video.disablePictureInPicture && typeof video.requestPictureInPicture === 'function'
                && video.webkitSupportsPresentationMode?.('picture-in-picture') !== false;
            const eligibleVideos = () => Array.from(document.querySelectorAll('video')).filter(isEligible);

            """
    }
#endif
