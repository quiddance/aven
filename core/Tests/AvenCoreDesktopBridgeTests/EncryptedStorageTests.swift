import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

#if os(Linux)
    import Glibc

    final class DesktopEncryptedStorageTests: XCTestCase {
        private func root() throws -> URL {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("Default"), withIntermediateDirectories: true)
            XCTAssertEqual(chmod(root.path, 0o700), 0)
            return root
        }

        func testPlainDirectoryCannotBeAdmittedAndUnprovedUnlockCannotGrant() throws {
            let root = try root()
            defer { try? FileManager.default.removeItem(at: root) }
            let path = root.appendingPathComponent("Default/Workspace.json")
            let owner = try DesktopWorkspace(path: path.path, supportsProtection: true, encrypted: true)
            try owner.enableProtection()
            let plan = try owner.prepareSpaceChange(
                in: nil, operation: .createPrivateSpace, space: nil, name: "Secret", method: .password)
            let descriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            defer { close(descriptor) }
            XCTAssertThrowsError(try owner.admitEncryptedMount(token: plan.token, descriptor: descriptor))
            XCTAssertThrowsError(
                try owner.finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true))
            XCTAssertFalse(owner.profileIsAccessible(plan.profile))
            XCTAssertFalse(try String(contentsOf: path, encoding: .utf8).contains("Secret"))
        }

        func testMountedPayloadSurvivesLockAndReopenWithoutPlaintextMetadata() throws {
            guard let helper = ProcessInfo.processInfo.environment["AVEN_VAULT_HELPER"] else {
                throw XCTSkip("Set AVEN_VAULT_HELPER to the architecture-matched Linux runtime")
            }
            let root = try root()
            let path = root.appendingPathComponent("Default/Workspace.json")
            var mounts: [Vault] = []
            defer {
                for vault in mounts { vault.close() }
                for child in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
                    ?? []
                {
                    if child.lastPathComponent.hasPrefix("Profile ") { chmod(child.path, 0o700) }
                }
                try? FileManager.default.removeItem(at: root)
            }
            var owner: DesktopWorkspace? = try DesktopWorkspace(
                path: path.path, supportsProtection: true, encrypted: true)
            try XCTUnwrap(owner).enableProtection()
            let plan = try XCTUnwrap(owner).prepareSpaceChange(
                in: nil, operation: .createPrivateSpace, space: nil, name: "Confidential marker 6b31", method: .password
            )
            let identity = try XCTUnwrap(owner?.spaceAuthentication?.identity)
            let vault = try Vault(helper: helper, root: root, identity: identity, create: true)
            mounts.append(vault)
            try XCTUnwrap(owner).admitEncryptedMount(token: plan.token, descriptor: vault.descriptor)
            _ = try XCTUnwrap(owner).finishSpaceChange(in: nil, token: plan.token, authenticated: true, commit: true)
            XCTAssertTrue(try XCTUnwrap(owner).profileIsAccessible(plan.profile))
            let tab = AvenTab(
                url: try XCTUnwrap(URL(string: "https://secret.example.test/marker")), title: "Secret title")
            try XCTUnwrap(owner).mutate { workspace in
                let index = try XCTUnwrap(workspace.spaceIndex(plan.space))
                workspace.spaces[index].tabs = [tab]
                workspace.spaces[index].selectedTabID = tab.id
            }
            let publicBytes = try String(contentsOf: path, encoding: .utf8)
            XCTAssertFalse(publicBytes.contains("Confidential marker"))
            XCTAssertFalse(publicBytes.contains("secret.example.test"))
            XCTAssertFalse(publicBytes.contains("Secret title"))
            try XCTUnwrap(owner).lockProtectedSpace(plan.space)
            XCTAssertFalse(try XCTUnwrap(owner).profileIsAccessible(plan.profile))
            XCTAssertFalse(try XCTUnwrap(owner?.rawSnapshot).unsealedSpaces.contains(plan.space))
            owner?.file.encryptedStorage?.retire(plan.profile)
            try vault.seal()
            owner = nil
            owner = try DesktopWorkspace(path: path.path, supportsProtection: true, encrypted: true)
            try XCTUnwrap(owner).enableProtection()
            let unproved = try XCTUnwrap(owner).beginSpaceAuthentication(in: nil, space: plan.space)
            XCTAssertThrowsError(
                try XCTUnwrap(owner).finishSpaceAuthentication(in: nil, token: unproved.token, authenticated: true))
            XCTAssertFalse(try XCTUnwrap(owner).profileIsAccessible(plan.profile))
            let request = try XCTUnwrap(owner).beginSpaceAuthentication(in: nil, space: plan.space)
            let reopened = try Vault(helper: helper, root: root, identity: identity, create: false)
            mounts.append(reopened)
            try XCTUnwrap(owner).admitEncryptedMount(token: request.token, descriptor: reopened.descriptor)
            XCTAssertFalse(try XCTUnwrap(owner).profileIsAccessible(plan.profile))
            try XCTUnwrap(owner).finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            let restored = try XCTUnwrap(owner?.snapshot?.spaces.first { $0.id == plan.space })
            XCTAssertEqual(restored.name, "Confidential marker 6b31")
            XCTAssertEqual(restored.tabs.first?.url, tab.url)
            try XCTUnwrap(owner).lockProtectedSpace(plan.space)
            owner?.file.encryptedStorage?.retire(plan.profile)
            try reopened.seal()
            owner = nil
        }

        private final class Vault {
            let process = Process()
            let input = Pipe()
            let output = Pipe()
            var descriptor: Int32 = -1
            var recovery: URL?

            init(helper: String, root: URL, identity: ProtectedSpaceIdentity, create: Bool) throws {
                process.executableURL = URL(fileURLWithPath: helper)
                let control = root.appendingPathComponent("Aven Vaults/" + identity.protection.credentialID.uuidString)
                if create {
                    try FileManager.default.createDirectory(at: control, withIntermediateDirectories: true)
                    XCTAssertEqual(chmod(control.deletingLastPathComponent().path, 0o700), 0)
                    XCTAssertEqual(chmod(control.path, 0o700), 0)
                }
                recovery = root.deletingLastPathComponent().appendingPathComponent(
                    identity.protection.credentialID.uuidString + ".avenkey")
                process.arguments = [
                    create ? "create" : "open", control.path,
                    root.appendingPathComponent("Profile " + identity.profile.uuidString).path,
                    identity.protection.credentialID.uuidString,
                    "Aven Linux vault 2\n\(identity.space.uuidString)\n\(identity.profile.uuidString)\n\(identity.protection.credentialID.uuidString)\n",
                    recovery!.path, root.path,
                ]
                process.standardInput = input
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                try process.run()
                let secret = Data("Fixture passphrase 29cc".utf8)
                try input.fileHandleForWriting.write(contentsOf: Data([0, UInt8(secret.count)]) + secret)
                guard try line() == "READY" else { close(); throw WorkspaceStatus.ioError }
                descriptor = open(
                    root.appendingPathComponent("Profile " + identity.profile.uuidString).path,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard descriptor >= 0 else { close(); throw WorkspaceStatus.ioError }
            }

            func line() throws -> String {
                var data = Data()
                while data.count < 32 {
                    guard let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty else {
                        throw WorkspaceStatus.ioError
                    }
                    if byte == Data([10]) { return String(decoding: data, as: UTF8.self) }
                    data.append(byte)
                }
                throw WorkspaceStatus.invalid
            }

            func seal() throws {
                if descriptor >= 0 { Glibc.close(descriptor); descriptor = -1 }
                try input.fileHandleForWriting.write(contentsOf: Data([83]))
                XCTAssertEqual(try line(), "SEALED")
                close()
                XCTAssertEqual(process.terminationStatus, 0)
            }

            func close() {
                if descriptor >= 0 { Glibc.close(descriptor); descriptor = -1 }
                try? input.fileHandleForWriting.close()
                if process.isRunning { process.waitUntilExit() }
            }

            deinit {
                close()
                if let recovery { try? FileManager.default.removeItem(at: recovery) }
            }
        }
    }
#endif
