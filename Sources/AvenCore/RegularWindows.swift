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
        spaceID = workspace.selectedSpaceID
        selections =
            keepSelection
            ? Dictionary(
                uniqueKeysWithValues: workspace.spaces.compactMap { space in
                    space.selectedTabID.map { (space.id, $0) }
                }) : [:]
    }

    package func applying(to workspace: Workspace) -> Workspace {
        var result = workspace
        if workspace.spaces.contains(where: { $0.id == spaceID }) { result.selectedSpaceID = spaceID }
        for index in result.spaces.indices {
            let id = selections[result.spaces[index].id]
            result.spaces[index].selectedTabID = result.spaces[index].tabs.contains(where: { $0.id == id }) ? id : nil
        }
        return result
    }
}
