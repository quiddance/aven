import Foundation
import XCTest

@testable import AvenCore

final class TrafficControlTests: XCTestCase {
    func testAllMatchModesAreCaseInsensitiveAndHostRespectsLabelBoundary() throws {
        let target = UUID()
        let url = try XCTUnwrap(URL(string: "https://Sub.Example.test/Path?q=Value"))
        let cases: [(TrafficMatch, String, Bool)] = [
            (.host, " EXAMPLE.TEST ", true), (.host, "ample.test", false),
            (.contains, "PATH?Q=value", true), (.prefix, "HTTPS://SUB.EXAMPLE.TEST/", true),
            (.equals, "HTTPS://SUB.EXAMPLE.TEST/Path?q=Value", true),
            (.equals, "https://sub.example.test/", false), (.contains, "  ", false),
        ]
        for (mode, pattern, expected) in cases {
            var rule = TrafficRule(pattern: pattern, spaceID: target)
            rule.match = mode
            XCTAssertEqual(rule.matches(url), expected, "\(mode): \(pattern)")
            rule.enabled = false
            XCTAssertFalse(rule.matches(url))
        }
        XCTAssertFalse(
            TrafficRule(pattern: "example", spaceID: target).matches(try XCTUnwrap(URL(string: "file:///example"))))
    }

    func testFirstEnabledRuleOutranksGlanceChordAndFallback() throws {
        var workspace = Workspace()
        let first = workspace.spaces[0].id
        let other = AvenSpace(name: "Other", profileID: workspace.profiles[0].id)
        workspace.spaces.append(other)
        var options = BrowserPreferences()
        options.externalLinksInGlance = true
        options.defaultLinkSpaceID = other.id
        options.trafficRules = [
            TrafficRule(pattern: "example", spaceID: first),
            TrafficRule(pattern: "example", spaceID: other.id),
        ]
        workspace.preferences = options
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        func destination(_ chord: Bool) -> UUID? {
            if case .space(let id) = workspace.externalDestination(for: url, glanceChord: chord) { return id }
            return nil
        }
        XCTAssertEqual(destination(true), first)
        workspace.preferences?.trafficRules[0].enabled = false
        XCTAssertEqual(destination(true), other.id)
        workspace.preferences?.trafficRules = []
        XCTAssertNil(destination(false))
        workspace.preferences?.externalLinksInGlance = false
        XCTAssertEqual(destination(false), other.id)
        XCTAssertNil(destination(true))
        workspace.preferences?.defaultLinkSpaceID = nil
        XCTAssertEqual(destination(false), first)
    }

    func testPreviewFollowsEffectiveFallbackAndRequiresAnHTTPHost() throws {
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.externalLinksInGlance = true
        preferences.defaultLinkSpaceID = workspace.selectedSpaceID
        workspace.preferences = preferences
        var draft = TrafficRulesDraft(workspace: workspace, locked: [])
        for input in ["https:", "http:missing-host", "https:///path", "file:///tmp/test", ""] {
            draft.testURL = input
            XCTAssertNil(draft.preview(in: workspace), input)
        }
        draft.testURL = "HTTPS://example.test/path"
        XCTAssertEqual(draft.preview(in: workspace), "Glance")
        preferences = try XCTUnwrap(draft.applying(in: workspace, locked: []))
        XCTAssertNil(preferences.defaultLinkSpaceID)
        XCTAssertTrue(preferences.externalLinksInGlance)
    }

    func testPreviewSkipsRemovedTargetLikeExternalRoutingAndRejectsStaleFallback() throws {
        var workspace = Workspace()
        let other = AvenSpace(name: "Second", profileID: workspace.profiles[0].id)
        workspace.spaces.append(other)
        var preferences = BrowserPreferences()
        preferences.trafficRules = [
            TrafficRule(pattern: "example", spaceID: other.id),
            TrafficRule(pattern: "example", spaceID: workspace.selectedSpaceID),
        ]
        workspace.preferences = preferences
        var draft = TrafficRulesDraft(workspace: workspace, locked: [])
        draft.testURL = "https://example.test/"
        draft.fallback = other.id.uuidString
        workspace.spaces.removeLast()
        XCTAssertFalse(draft.isValid(in: workspace))
        XCTAssertEqual(draft.preview(in: workspace), workspace.spaces[0].name)
        draft.rules.removeFirst()
        XCTAssertFalse(draft.isValid(in: workspace))
        draft.rules.removeAll()
        XCTAssertEqual(draft.preview(in: workspace), "Current Space")
    }

    private func protectedWorkspace(_ names: [String] = ["One", "Two"]) -> Workspace {
        var workspace = Workspace()
        for name in names {
            let profile = AvenProfile(name: name)
            let space = AvenSpace(name: name, profileID: profile.id)
            workspace.profiles.append(profile)
            workspace.spaces.append(space)
            XCTAssertTrue(
                workspace.setSpaceProtection(.password, space: space.id, profile: profile.id, storageVersion: 2))
            workspace.unsealedSpaces.insert(space.id)
        }
        workspace.preferences = BrowserPreferences()
        return workspace
    }

    func testRulePrecedenceSurvivesColdRestoreInEitherUnlockOrder() throws {
        var workspace = protectedWorkspace()
        let ordinary = workspace.selectedSpaceID
        let first = workspace.spaces[1].id
        let second = workspace.spaces[2].id
        let targets = [second, first, ordinary, first, ordinary, second]
        let rules = targets.map { TrafficRule(pattern: $0 == ordinary ? "example" : "private.example", spaceID: $0) }
        workspace.preferences?.trafficRules = rules
        let payloads = try [first, second].map { id in
            let payload = try ProtectedSpacePayload(workspace: workspace, space: id)
            return try JSONDecoder().decode(ProtectedSpacePayload.self, from: JSONEncoder().encode(payload))
        }
        let sealed = try workspace.sealingSpaces([first, second])
        let bytes = try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(text.contains("private.example"))
        for rule in rules where rule.spaceID != ordinary { XCTAssertFalse(text.contains(rule.id.uuidString)) }
        let url = try XCTUnwrap(URL(string: "https://private.example.test/"))
        for order in [[0, 1], [1, 0]] {
            var restored = try WorkspaceSnapshot.decode(bytes).workspace
            for index in order {
                restored = try payloads[index].restoring(in: restored)
                let expected = restored.unsealedSpaces.contains(second) ? second : first
                XCTAssertEqual(restored.trafficSpace(for: url)?.id, expected)
                let saved = try ProtectedSpacePayload(workspace: restored, space: payloads[index].space.id)
                XCTAssertEqual(saved.trafficPositions, payloads[index].trafficPositions)
            }
            XCTAssertEqual(restored.preferences?.trafficRules, rules)
            let relocked = try restored.sealingSpaces([second])
            XCTAssertEqual(try payloads[1].restoring(in: relocked).preferences?.trafficRules, rules)
        }

        var legacy = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(payloads[0])) as? [String: Any])
        legacy.removeValue(forKey: "trafficPositions")
        let old = try JSONDecoder().decode(
            ProtectedSpacePayload.self, from: JSONSerialization.data(withJSONObject: legacy))
        let prior = try old.restoring(in: sealed)
        XCTAssertEqual(prior.preferences?.trafficRules, rules.filter { $0.spaceID == ordinary } + old.trafficRules)
        legacy["trafficPositions"] = []
        let invalid = try JSONDecoder().decode(
            ProtectedSpacePayload.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertThrowsError(try invalid.restoring(in: sealed))
    }

    func testAppendingWhileAnotherSpaceIsSealedKeepsTheOriginalWinnerAfterEitherUnlockOrder() throws {
        var workspace = protectedWorkspace()
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let rules = spaces.map { TrafficRule(pattern: "overlap", spaceID: $0) }
        workspace.preferences?.trafficRules = rules
        let originals = try spaces.map { try ProtectedSpacePayload(workspace: workspace, space: $0) }
        let sealed = try workspace.sealingSpaces(Set(spaces))
        let url = try XCTUnwrap(URL(string: "https://overlap.test/"))
        for index in spaces.indices {
            var partial = try originals[index].restoring(in: sealed)
            var draft = TrafficRulesDraft(workspace: partial, locked: [spaces[1 - index]])
            let appended = TrafficRule(pattern: "overlap", spaceID: spaces[index])
            draft.rules.append(appended)
            XCTAssertTrue(draft.isValid(in: partial))
            partial.preferences = try XCTUnwrap(draft.applying(in: partial, locked: [spaces[1 - index]]))
            let saved = try ProtectedSpacePayload(workspace: partial, space: spaces[index])
            XCTAssertEqual(saved.trafficPositions?.first, originals[index].trafficPositions?.first)
            var payloads = originals
            payloads[index] = try JSONDecoder().decode(
                ProtectedSpacePayload.self, from: JSONEncoder().encode(saved))
            let snapshot = try WorkspaceSnapshot.encode(
                partial.sealingSpaces(Set(spaces)), includeSessionHistory: true)
            for order in [[0, 1], [1, 0]] {
                var loaded = try WorkspaceSnapshot.decode(snapshot).workspace
                for next in order { loaded = try payloads[next].restoring(in: loaded) }
                XCTAssertEqual(loaded.preferences?.trafficRules, rules + [appended])
                XCTAssertEqual(loaded.trafficSpace(for: url)?.id, spaces[0])
            }
        }
    }

    func testRemovedOrdinaryPredecessorPreservesBothRanksThroughPartialSaveAndRestart() throws {
        var workspace = protectedWorkspace()
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let ordinary = TrafficRule(pattern: "ordinary", spaceID: workspace.selectedSpaceID)
        let rules = spaces.map { TrafficRule(pattern: "overlap", spaceID: $0) }
        workspace.preferences?.trafficRules = [ordinary] + rules
        let originals = try spaces.map { try ProtectedSpacePayload(workspace: workspace, space: $0) }
        var sealed = try workspace.sealingSpaces(Set(spaces))
        sealed.preferences?.trafficRules.removeAll()
        let url = try XCTUnwrap(URL(string: "https://overlap.test/"))

        for index in spaces.indices {
            let partial = try originals[index].restoring(in: sealed)
            let saved = try ProtectedSpacePayload(workspace: partial, space: spaces[index])
            XCTAssertEqual(saved.trafficPositions?.first?.ordinaryBefore, 0)
            XCTAssertEqual(
                saved.trafficPositions?.first?.privateBefore, originals[index].trafficPositions?.first?.privateBefore)
            XCTAssertEqual(try originals[index].rebasedForRecovery(in: partial), saved)
            let live = try originals[1 - index].restoring(in: partial)
            XCTAssertEqual(live.preferences?.trafficRules, rules)
            XCTAssertEqual(live.trafficSpace(for: url)?.id, spaces[0])

            var payloads = originals
            payloads[index] = try JSONDecoder().decode(
                ProtectedSpacePayload.self, from: JSONEncoder().encode(saved))
            let snapshot = try WorkspaceSnapshot.encode(
                partial.sealingSpaces(Set(spaces)), includeSessionHistory: true)
            for order in [[0, 1], [1, 0]] {
                var loaded = try WorkspaceSnapshot.decode(snapshot).workspace
                for next in order { loaded = try payloads[next].restoring(in: loaded) }
                XCTAssertEqual(loaded.preferences?.trafficRules, rules)
                XCTAssertEqual(loaded.trafficSpace(for: url)?.id, spaces[0])
                XCTAssertEqual(
                    try originals[index].rebasedForRecovery(in: loaded).trafficPositions?.first?.ordinaryBefore, 0)
            }
        }
    }

    func testRemovedOrdinaryRulesKeepPrivateWinnersAheadOfSurvivingOrdinaryRules() throws {
        var workspace = protectedWorkspace()
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let ordinary = workspace.selectedSpaceID
        let before = TrafficRule(pattern: "before", spaceID: ordinary)
        let between = TrafficRule(pattern: "between", spaceID: ordinary)
        let after = TrafficRule(pattern: "after", spaceID: ordinary)
        var rules = spaces.map { TrafficRule(pattern: "overlap", spaceID: $0) }
        rules.sort { $0.id.uuidString > $1.id.uuidString }
        let url = try XCTUnwrap(URL(string: "https://overlap.test/"))
        for middle in [[], [between]] {
            workspace.preferences?.trafficRules = [before, rules[0]] + middle + [rules[1], after]
            let originals = try spaces.map { try ProtectedSpacePayload(workspace: workspace, space: $0) }
            for index in spaces.indices {
                var partial = try workspace.sealingSpaces([spaces[index]])
                partial.preferences?.trafficRules.removeAll { $0.id == before.id || $0.id == between.id }
                let expected = rules + [after]
                let live = try originals[index].restoring(in: partial)
                XCTAssertEqual(live.preferences?.trafficRules, expected)
                XCTAssertEqual(live.trafficSpace(for: url)?.id, rules[0].spaceID)
                var payloads = originals
                payloads[1 - index] = try ProtectedSpacePayload(workspace: partial, space: spaces[1 - index])
                let bytes = try WorkspaceSnapshot.encode(
                    partial.sealingSpaces(Set(spaces)), includeSessionHistory: true)
                let text = String(decoding: bytes, as: UTF8.self)
                XCTAssertFalse(text.contains("overlap"))
                for rule in rules { XCTAssertFalse(text.contains(rule.id.uuidString)) }
                for order in [[0, 1], [1, 0]] {
                    var loaded = try WorkspaceSnapshot.decode(bytes).workspace
                    for next in order { loaded = try payloads[next].restoring(in: loaded) }
                    XCTAssertEqual(loaded.preferences?.trafficRules, expected)
                    XCTAssertEqual(loaded.trafficSpace(for: url)?.id, rules[0].spaceID)
                }
            }
        }
    }

    func testFirstVisiblePrivateAppendRanksAfterASealedWinnerBeforeAndAfterRestart() throws {
        var workspace = protectedWorkspace()
        let spaces = workspace.spaces.dropFirst().map(\.id)
        var winner = TrafficRule(pattern: "overlap", spaceID: spaces[0])
        var appended = TrafficRule(pattern: "overlap", spaceID: spaces[1])
        if winner.id.uuidString < appended.id.uuidString { swap(&winner.id, &appended.id) }
        workspace.preferences?.trafficRules = [winner]
        let saved = try ProtectedSpacePayload(workspace: workspace, space: spaces[0])
        var partial = try workspace.sealingSpaces([spaces[0]])
        partial.preferences?.trafficRules.append(appended)
        let second = try ProtectedSpacePayload(workspace: partial, space: spaces[1])
        let live = try saved.restoring(in: partial)
        let url = try XCTUnwrap(URL(string: "https://overlap.test/"))
        XCTAssertEqual(live.preferences?.trafficRules, [winner, appended])
        XCTAssertEqual(live.trafficSpace(for: url)?.id, spaces[0])
        let bytes = try WorkspaceSnapshot.encode(partial.sealingSpaces(Set(spaces)), includeSessionHistory: true)
        for order in [[saved, second], [second, saved]] {
            var loaded = try WorkspaceSnapshot.decode(bytes).workspace
            for payload in order { loaded = try payload.restoring(in: loaded) }
            XCTAssertEqual(loaded.preferences?.trafficRules, live.preferences?.trafficRules)
            XCTAssertEqual(loaded.trafficSpace(for: url)?.id, spaces[0])
        }
    }

    func testIndependentPrivateAppendsKeepTheirRanksAcrossOrdinaryGapsInEveryUnlockOrder() throws {
        var workspace = protectedWorkspace(["A", "B", "C"])
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let ordinary = TrafficRule(pattern: "ordinary", spaceID: workspace.selectedSpaceID)
        workspace.preferences?.trafficRules = [ordinary]
        let sealed = try workspace.sealingSpaces(Set(spaces))
        let url = try XCTUnwrap(URL(string: "https://overlap.test/"))
        // C wins its tie with B. A sorts after C and may have a second,
        // higher rank, but neither rule before the ordinary row competes.
        let ids = (0..<4).map { _ in UUID() }.sorted { $0.uuidString < $1.uuidString }
        var b = TrafficRule(pattern: "overlap", spaceID: spaces[1])
        var c = TrafficRule(pattern: "overlap", spaceID: spaces[2])
        b.id = ids[1]
        c.id = ids[0]
        for count in [1, 2] {
            let before = (0..<count).map { index in
                var a = TrafficRule(pattern: "before", spaceID: spaces[0])
                a.id = ids[2 + index]
                return a
            }
            let sessions = [before + [ordinary], [ordinary, b], [ordinary, c]]
            let payloads = try spaces.indices.map { index in
                var partial = try workspace.sealingSpaces(Set(spaces).subtracting([spaces[index]]))
                partial.preferences?.trafficRules = sessions[index]
                let saved = try ProtectedSpacePayload(workspace: partial, space: spaces[index])
                XCTAssertEqual(saved.trafficPositions?.first?.privateBefore, Int.max / 2)
                return try JSONDecoder().decode(ProtectedSpacePayload.self, from: JSONEncoder().encode(saved))
            }
            for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
                var loaded = sealed
                for index in order {
                    loaded = try payloads[index].restoring(in: loaded)
                    if loaded.unsealedSpaces.count < spaces.count {
                        for visible in spaces.indices where loaded.unsealedSpaces.contains(spaces[visible]) {
                            let saved = try ProtectedSpacePayload(workspace: loaded, space: spaces[visible])
                            XCTAssertEqual(saved.trafficPositions, payloads[visible].trafficPositions)
                        }
                    }
                }
                XCTAssertEqual(loaded.preferences?.trafficRules, before + [ordinary, c, b])
                XCTAssertEqual(loaded.trafficSpace(for: url)?.id, spaces[2])
                let ranks = try [0, 2, 1].flatMap { index in
                    try ProtectedSpacePayload(workspace: loaded, space: spaces[index]).trafficPositions ?? []
                }
                XCTAssertEqual(ranks.map(\.privateBefore), Array(0..<(count + 2)))
            }
        }
    }

    func testDeletingOrdinaryRuleRetainsPayloadOrderAndAllowsExactRecovery() throws {
        let workspace = protectedWorkspace()
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let ordinary = TrafficRule(pattern: "ordinary", spaceID: workspace.selectedSpaceID)
        let ids = (0..<3).map { _ in UUID() }.sorted { $0.uuidString > $1.uuidString }
        let privateRules = ids.map { id in
            var rule = TrafficRule(pattern: "overlap", spaceID: spaces[0])
            rule.id = id
            return rule
        }
        for count in [1, 2] {
            var partial = try workspace.sealingSpaces([spaces[1]])
            let expected = Array(privateRules.prefix(count)) + [privateRules[2]]
            partial.preferences?.trafficRules = Array(expected.prefix(count)) + [ordinary, privateRules[2]]
            let saved = try ProtectedSpacePayload(workspace: partial, space: spaces[0])
            let ranks = try XCTUnwrap(saved.trafficPositions?.map(\.privateBefore))
            XCTAssertTrue(zip(ranks, ranks.dropFirst()).allSatisfy(<))

            // An earlier partial save could restart ranks after an ordinary row.
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
            var positions = try XCTUnwrap(json["trafficPositions"] as? [[String: Any]])
            positions[count]["privateBefore"] = Int.max / 2
            json["trafficPositions"] = positions
            let prior = try JSONDecoder().decode(
                ProtectedSpacePayload.self, from: JSONSerialization.data(withJSONObject: json))
            var sealed = try partial.sealingSpaces([spaces[0]])
            sealed.preferences?.trafficRules.removeAll()
            let snapshot = try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true)
            for payload in [saved, prior] {
                var restored = try payload.restoring(in: WorkspaceSnapshot.decode(snapshot).workspace)
                XCTAssertEqual(restored.preferences?.trafficRules, expected)
                let rebased = try payload.rebasedForRecovery(in: restored)
                XCTAssertEqual(rebased.trafficRules, expected)
                XCTAssertEqual(rebased, try ProtectedSpacePayload(workspace: restored, space: spaces[0]))
                restored.preferences?.trafficRules[0].pattern = "unrelated edit"
                XCTAssertThrowsError(try payload.rebasedForRecovery(in: restored))
            }
        }
    }

    func testPartialReorderAcrossOrdinaryRuleSurvivesDeletionAndRestart() throws {
        var workspace = protectedWorkspace(["A", "B", "C"])
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let ordinary = TrafficRule(pattern: "ordinary", spaceID: workspace.selectedSpaceID)
        let a = TrafficRule(pattern: "overlap", spaceID: spaces[0])
        let b = TrafficRule(pattern: "overlap", spaceID: spaces[1])
        workspace.preferences?.trafficRules = [b, ordinary, a]
        let sealedC = try ProtectedSpacePayload(workspace: workspace, space: spaces[2])
        var partial = try workspace.sealingSpaces([spaces[2]])
        var draft = TrafficRulesDraft(workspace: partial, locked: [spaces[2]])
        draft.rules = [a, ordinary, b]
        partial.preferences = try XCTUnwrap(draft.applying(in: partial, locked: [spaces[2]]))
        let payloads = try spaces.prefix(2).map { try ProtectedSpacePayload(workspace: partial, space: $0) } + [sealedC]
        var sealed = try partial.sealingSpaces(Set(spaces.prefix(2)))
        sealed.preferences?.trafficRules.removeAll()
        let snapshot = try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true)
        let url = try XCTUnwrap(URL(string: "https://overlap.test/"))
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            var loaded = try WorkspaceSnapshot.decode(snapshot).workspace
            for next in order { loaded = try payloads[next].restoring(in: loaded) }
            XCTAssertEqual(loaded.preferences?.trafficRules, [a, b])
            XCTAssertEqual(loaded.trafficSpace(for: url)?.id, spaces[0])
        }
    }

    func testEqualPrivateRanksResolveByStableIdentityInEveryUnlockOrder() throws {
        var workspace = protectedWorkspace(["One", "Two", "Three"])
        let spaces = workspace.spaces.dropFirst().map(\.id)
        let rules = spaces.map { TrafficRule(pattern: "overlap", spaceID: $0) }
        let payloads = try rules.map { rule in
            workspace.preferences?.trafficRules = [rule]
            return try ProtectedSpacePayload(workspace: workspace, space: rule.spaceID)
        }
        let sealed = try workspace.sealingSpaces(Set(spaces))
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            var loaded = sealed
            for next in order { loaded = try payloads[next].restoring(in: loaded) }
            XCTAssertEqual(loaded.preferences?.trafficRules, rules.sorted { $0.id.uuidString < $1.id.uuidString })
        }
    }

    func testSharedDraftCannotExposeOrApplyProtectedContentAfterLockOrAStaleEdit() throws {
        var workspace = protectedWorkspace()
        let target = workspace.spaces[1].id
        let rule = TrafficRule(pattern: "private.example", spaceID: target)
        workspace.preferences?.trafficRules = [rule]
        var draft = TrafficRulesDraft(workspace: workspace, locked: [])
        draft.testURL = "https://private.example.test/"
        XCTAssertNotNil(draft.preview(in: workspace))
        XCTAssertNil(draft.applying(in: workspace, locked: [target]))
        let hidden = draft.refreshed(in: workspace, locked: [target])
        for blocked in [hidden, TrafficRulesDraft(workspace: workspace, locked: [target])] {
            XCTAssertNotNil(blocked.unavailable)
            XCTAssertTrue(blocked.rules.isEmpty)
            XCTAssertTrue(blocked.testURL.isEmpty)
            XCTAssertNil(blocked.preview(in: workspace))
            XCTAssertNil(blocked.refreshed(in: workspace, locked: []).applying(in: workspace, locked: []))
        }
        workspace.preferences?.trafficRules = []
        XCTAssertNil(draft.applying(in: workspace, locked: []))
        var unsaved = TrafficRulesDraft(workspace: workspace, locked: [])
        unsaved.fallback = target.uuidString
        XCTAssertNil(unsaved.applying(in: workspace, locked: [target]))
        workspace.preferences?.trafficRules = [rule]
        XCTAssertNil(unsaved.applying(in: workspace, locked: []))
    }

    func testWithdrawnPayloadCanRebaseAfterOrdinaryRuleRemovalWithoutAcceptingOtherChanges() throws {
        var workspace = protectedWorkspace(["Private"])
        let target = workspace.spaces[1].id
        workspace.preferences?.trafficRules = [
            TrafficRule(pattern: "ordinary", spaceID: workspace.selectedSpaceID),
            TrafficRule(pattern: "private", spaceID: target),
        ]
        let disk = try ProtectedSpacePayload(workspace: workspace, space: target)
        workspace.preferences?.trafficRules[1].pattern = "newer private"
        let retained = try ProtectedSpacePayload(workspace: workspace, space: target)
        var sealed = try workspace.sealingSpaces([target])
        sealed.preferences?.trafficRules.removeAll()
        var restored = try retained.restoring(in: sealed)
        let rebased = try retained.rebasedForRecovery(in: restored)
        XCTAssertNotEqual(retained, disk)
        XCTAssertNotEqual(rebased, retained)
        XCTAssertEqual(rebased.trafficPositions?.first?.ordinaryBefore, 0)
        XCTAssertEqual(rebased.trafficRules, retained.trafficRules)
        XCTAssertEqual(rebased, try ProtectedSpacePayload(workspace: restored, space: target))
        XCTAssertThrowsError(try disk.rebasedForRecovery(in: restored))
        restored.spaces[1].name = "Unrelated change"
        XCTAssertThrowsError(try retained.rebasedForRecovery(in: restored))
    }

    func testDraftFiltersMissingRulesValidatesDisabledAndReordersWithoutWriting() throws {
        var workspace = Workspace()
        let current = workspace.spaces[0].id
        var preferences = BrowserPreferences()
        preferences.trafficRules = [
            TrafficRule(pattern: "first", spaceID: current), TrafficRule(pattern: "stale", spaceID: UUID()),
            TrafficRule(pattern: "second", spaceID: current),
        ]
        workspace.preferences = preferences
        let original = workspace
        var draft = TrafficRulesDraft(workspace: workspace, locked: [])
        XCTAssertEqual(draft.rules.map(\.pattern), ["first", "second"])
        draft.move(draft.rules[0].id, by: 1)
        XCTAssertEqual(draft.rules.map(\.pattern), ["second", "first"])
        draft.rules[0].enabled = false
        draft.rules[0].pattern = " \n "
        XCTAssertFalse(draft.isValid(in: workspace))
        draft.rules[0].pattern = "example"
        draft.testURL = "https://example.test/"
        draft.fallback = "current"
        XCTAssertEqual(draft.preview(in: workspace), "Current Space")
        draft.testURL = "file:///example"
        XCTAssertNil(draft.preview(in: workspace))
        XCTAssertEqual(workspace, original)
        preferences = try XCTUnwrap(draft.applying(in: workspace, locked: []))
        XCTAssertEqual(preferences.trafficRules, draft.rules)
        XCTAssertFalse(preferences.externalLinksInGlance)
        XCTAssertNil(preferences.defaultLinkSpaceID)
    }
}
