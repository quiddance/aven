import AvenBridge
import AvenCore
import Foundation

package struct ExtensionPanel {
    package typealias Target = ExtensionPanelTarget<ObjectIdentifier>
    package let view: AVExtensionPopup
    package let name: String
    let identifier: String
    let target: Target
}

extension AvenStore {
    package var extensionPanelTarget: ExtensionPanel.Target? {
        guard !isShutDown, browsingContentVisible, let tab = selectedTab, displaysPage(tab.id),
            let page = pageForDisplay(tab.id), !page.accessLocked
        else { return nil }
        return .init(
            space: workspace.selectedSpaceID, profile: selectedProfileID, tab: tab.id, page: ObjectIdentifier(page))
    }

    package func toggleExtensionPanel(
        _ view: AVExtensionPopup, id: String, name: String, from target: ExtensionPanel.Target
    ) {
        guard !view.closed, view.sidePanel == true else { view.close(); return }
        switch target.toggle(
            id, current: extensionPanelTarget, openTarget: extensionPanel?.target, openID: extensionPanel?.identifier)
        {
        case .discard:
            view.close()
        case .dismiss:
            view.close()
            closeExtensionPanel(focus: true)
        case .present:
            presentExtensionPanel(view, id: id, name: name, target: target)
        }
    }

    public func routeExtensionPanel(
        _ view: AVExtensionPopup, id: String, name: String, page: AVPage, open: Bool
    ) -> Bool {
        let owner = regularWindows?.eventStore(for: page.identifier) ?? self
        guard !id.isEmpty, !view.closed, view.sidePanel == true,
            let target = owner.extensionPanelTarget, target.page == ObjectIdentifier(page)
        else { return false }
        if let panel = owner.extensionPanel, panel.view === view {
            guard panel.target == target, panel.identifier == id else { return false }
            // A close request can originate inside the panel renderer itself.
            if !open { owner.closeExtensionPanel(focus: true, afterNavigation: true) }
            return true
        }
        guard open else { return false }
        owner.presentExtensionPanel(view, id: id, name: name, target: target)
        return true
    }

    private func presentExtensionPanel(
        _ view: AVExtensionPopup, id: String, name: String, target: ExtensionPanel.Target
    ) {
        closeExtensionPanel()
        view.stateChanged = { [weak self, weak view] in
            DispatchQueue.main.async {
                guard let self, let view, view.closed, self.extensionPanel?.view === view else { return }
                self.closeExtensionPanel()
            }
        }
        extensionPanel = ExtensionPanel(view: view, name: name, identifier: id, target: target)
    }

    package func reconcileExtensionPanel() {
        guard let panel = extensionPanel else { return }
        if panel.target != extensionPanelTarget || panel.view.closed { closeExtensionPanel() }
    }

    package func closeExtensionPanel(focus: Bool = false, afterNavigation: Bool = false) {
        guard let panel = extensionPanel else { return }
        extensionPanel = nil
        panel.view.stateChanged = nil
        if afterNavigation {
            panel.view.setVisible(false)
            DispatchQueue.main.async { if !panel.view.closed { panel.view.close() } }
        } else if !panel.view.closed {
            panel.view.close()
        }
        if focus, panel.target == extensionPanelTarget { selectedPage?.focus() }
    }
}
