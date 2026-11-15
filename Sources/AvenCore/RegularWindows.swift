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

    private enum CodingKeys: String, CodingKey {
        case id, placement = "frame", spaceID, selections
    }

    package init(id: UUID, placement: WindowPlacement?, workspace: Workspace, keepSelection: Bool = true) {
        self.id = id
        self.placement = placement
        let selection = RegularWindowSelection(workspace: workspace, keepSelection: keepSelection)
        spaceID = selection.spaceID
        selections = selection.tabs
    }

    package func applying(to workspace: Workspace) -> Workspace {
        RegularWindowSelection(spaceID: spaceID, tabs: selections).applying(to: workspace)
    }
}

package struct RegularWindowSelection {
    package private(set) var spaceID: UUID
    fileprivate var tabs: [UUID: UUID]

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

    package mutating func selectSpace(_ id: UUID, in workspace: Workspace) -> Bool {
        guard workspace.spaceIndex(id) != nil else { return false }
        spaceID = id
        return true
    }

    package mutating func selectTab(_ id: UUID, in workspace: inout Workspace, visitedAt date: Date) -> Bool {
        guard let location = workspace.tabLocation(id) else { return false }
        spaceID = workspace.spaces[location.space].id
        tabs[spaceID] = id
        workspace.spaces[location.space].tabs[location.tab].lastVisitedAt = date
        return true
    }

    package func selectedTab(in space: AvenSpace) -> UUID? {
        guard let id = tabs[space.id], space.tabs.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    package func applying(to workspace: Workspace) -> Workspace {
        var result = workspace
        if workspace.spaces.contains(where: { $0.id == spaceID }) { result.selectedSpaceID = spaceID }
        for index in result.spaces.indices {
            result.spaces[index].selectedTabID = selectedTab(in: result.spaces[index])
        }
        return result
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
