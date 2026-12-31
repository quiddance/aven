import Foundation
@testable import AvenCoreDesktopBridge

// Synthetic, one-way output. The peer returns one ASCII intent per frame.
func check() throws -> Bool {
    let fixture = try ToolbarFixture()
    let output = FileHandle.standardOutput
    try output.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    for index in 0..<5 {
        let expected = fixture.prepare(index)
        var frame = Data()
        guard
            fixture.binding.present(send: {
                frame = $0; return true
            })
        else { return false }
        frame.append(10)
        try output.write(contentsOf: frame)
        guard let line = readLine(), line.utf8.count <= 88 else { return false }
        let event = Data(line.utf8)
        guard fixture.binding.resolve(event) == expected, fixture.binding.resolve(event) == nil else { return false }
    }
    return true
}

exit((try? check()) == true ? 0 : 1)
