import AvenBridge
import AvenCore
import Foundation

package typealias DeviceCapture = TabDeviceCapture<ObjectIdentifier>

extension AvenStore {
    package var deviceCaptures: [DeviceCapture] {
        workspace.deviceCaptures(windowTabs: windowTabIDs, isLocked: isSpaceLocked) { tab in
            guard let page = pages[tab.id], !page.accessLocked else { return nil }
            return DeviceCapture(
                tab: tab, page: ObjectIdentifier(page), documentURL: page.committedURL,
                camera: page.capturingCamera == true, microphone: page.capturingMicrophone == true)
        }
    }

    private func currentCapturePage(_ source: DeviceCapture) -> AVPage? {
        guard deviceCaptures.contains(where: source.matches) else { return nil }
        return pages[source.id]
    }

    package func selectCapture(_ source: DeviceCapture) {
        guard currentCapturePage(source) != nil else { return }
        let owner = regularWindows?.detachedOwner(of: source.id) ?? self
        owner.commandBarPresented = false
        owner.librarySection = nil
        selectTab(source.id)
    }

    package func stopCapture(_ source: DeviceCapture) {
        currentCapturePage(source)?.perform(.stopDeviceCapture)
    }
}
