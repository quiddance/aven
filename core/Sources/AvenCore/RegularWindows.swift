import Foundation

public struct WindowPlacement: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    // Preserve the existing CGRect representation of [[x, y], [width, height]].
    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        var origin = try values.nestedUnkeyedContainer()
        var size = try values.nestedUnkeyedContainer()
        x = try origin.decode(Double.self)
        y = try origin.decode(Double.self)
        width = try size.decode(Double.self)
        height = try size.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        var origin = values.nestedUnkeyedContainer()
        try origin.encode(x)
        try origin.encode(y)
        var size = values.nestedUnkeyedContainer()
        try size.encode(width)
        try size.encode(height)
    }
}

public struct RegularWindowState: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let placement: WindowPlacement?
    package let spaceID: UUID
    package let selections: [UUID: UUID]
    public var tabIDs: [UUID]?

    private enum CodingKeys: String, CodingKey {
        case id, placement = "frame", spaceID, selections, tabIDs
    }

    package init(id: UUID, placement: WindowPlacement?, workspace: Workspace, keepSelection: Bool = true) {
        self.init(
            id: id, placement: placement,
            selection: RegularWindowSelection(workspace: workspace, keepSelection: keepSelection))
    }

    package init(id: UUID, placement: WindowPlacement?, selection: RegularWindowSelection) {
        self.id = id
        self.placement = placement
        spaceID = selection.spaceID
        selections = selection.tabs
        tabIDs = nil
    }

    package func applying(to workspace: Workspace) -> Workspace {
        RegularWindowSelection(spaceID: spaceID, tabs: selections).applying(to: workspace)
    }

    package func updating(from previous: Workspace, to workspace: Workspace) -> Self {
        let selection = RegularWindowSelection(spaceID: spaceID, tabs: selections)
        var result = Self(
            id: id, placement: placement,
            selection: selection.updating(from: previous, to: workspace))
        result.tabIDs = tabIDs
        return result
    }

    package func replacingSelection(_ tab: UUID, with replacement: UUID) -> Self {
        guard selections.values.contains(tab) || tabIDs?.contains(tab) == true else { return self }
        var selection = RegularWindowSelection(spaceID: spaceID, tabs: selections)
        selection.replace(tab, with: replacement)
        var result = Self(id: id, placement: placement, selection: selection)
        result.tabIDs = tabIDs?.map { $0 == tab ? replacement : $0 }
        return result
    }
}

package struct RegularWindowSelection {
    let spaceID: UUID
    private(set) var tabs: [UUID: UUID]

    init(spaceID: UUID, tabs: [UUID: UUID]) {
        self.spaceID = spaceID
        self.tabs = tabs
    }

    package init(workspace: Workspace, keepSelection: Bool = true) {
        spaceID = workspace.selectedSpaceID
        tabs =
            keepSelection
            ? Dictionary(
                uniqueKeysWithValues: workspace.spaces.compactMap { space in
                    space.selectedTabID.map { (space.id, $0) }
                }) : [:]
    }

    package func updating(
        from previous: Workspace, to workspace: Workspace, incoming: Self? = nil, restorePrimaryDefault: Bool = false
    ) -> Self {
        var result = incoming ?? self
        for space in previous.spaces {
            guard space.protection?.storageVersion == 1,
                !previous.unsealedSpaces.contains(space.id) || !workspace.unsealedSpaces.contains(space.id)
            else { continue }
            guard let current = workspace.spaces.first(where: { $0.id == space.id }),
                ProtectedSpaceIdentity(current) == ProtectedSpaceIdentity(space)
            else {
                if incoming == nil { result.tabs[space.id] = nil }
                continue
            }
            if let tab = tabs[space.id],
                !workspace.unsealedSpaces.contains(space.id) || current.tabs.contains(where: { $0.id == tab })
            {
                result.tabs[space.id] = tab
            } else if !previous.unsealedSpaces.contains(space.id), workspace.unsealedSpaces.contains(space.id) {
                result.tabs[space.id] = nil
                if restorePrimaryDefault, tabs[space.id] == nil, let tab = current.selectedTabID,
                    current.tabs.contains(where: { $0.id == tab })
                {
                    result.tabs[space.id] = tab
                }
            } else if incoming == nil {
                result.tabs[space.id] = nil
            }
        }
        return result
    }

    package func applying(to workspace: Workspace) -> Workspace {
        var result = workspace
        if workspace.spaces.contains(where: { $0.id == spaceID }) { result.selectedSpaceID = spaceID }
        for index in result.spaces.indices {
            let id = tabs[result.spaces[index].id]
            result.spaces[index].selectedTabID = result.spaces[index].tabs.contains(where: { $0.id == id }) ? id : nil
        }
        return result
    }

    mutating func replace(_ tab: UUID, with replacement: UUID?) {
        for space in tabs.keys.filter({ tabs[$0] == tab }) { tabs[space] = replacement }
    }
}

package struct WindowPageVisibility {
    private let tabs: [UUID]
    private let preview: UUID?
    private let reader: UUID?
    private let browsing: Bool

    package init(tabs: [UUID], preview: UUID?, reader: UUID?, browsing: Bool) {
        self.tabs = tabs
        self.preview = preview
        self.reader = reader
        self.browsing = browsing
    }

    package func displays(_ id: UUID) -> Bool {
        browsing && reader != id && (tabs.contains(id) || preview == id)
    }
}

package enum WindowPageRouting {
    package static func displayHost<ID>(
        focused: ID?, focusedDisplaysPage: Bool, visibleHosts: some Sequence<ID>
    ) -> ID? {
        focusedDisplaysPage ? focused : visibleHosts.first { _ in true }
    }

    package static func eventHost<ID>(display: ID?, focused: ID?, primary: ID) -> ID {
        display ?? focused ?? primary
    }
}

extension Workspace {
    package func isTabSelected(_ id: UUID) -> Bool { spaces.contains { $0.selectedTabID == id } }

    package mutating func replaceSelection(_ id: UUID, with replacement: UUID?) {
        for index in spaces.indices where spaces[index].selectedTabID == id {
            spaces[index].selectedTabID = replacement
        }
    }
}
