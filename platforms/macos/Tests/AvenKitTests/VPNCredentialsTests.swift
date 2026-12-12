import XCTest

@testable import AvenKit

final class VPNCredentialsTests: XCTestCase {
    func testBothLoginFieldsRequireTheExactConnectionAndGatewayScope() throws {
        let id = UUID()
        let scope = VPNCredentialScope(gateway: "https://vpn.invalid/realm", vpnProtocol: "anyconnect", realm: "staff")
        let login = VPNLogin(username: "fixture-user", password: "dummy-password")
        let data = try KeychainVPNCredentials.encode(login, connectionID: id, scope: scope)
        XCTAssertEqual(try KeychainVPNCredentials.decode(data, connectionID: id, scope: scope), login)
        XCTAssertNil(try KeychainVPNCredentials.decode(data, connectionID: UUID(), scope: scope))
        for changed in [
            VPNCredentialScope(gateway: "https://other.invalid/realm", vpnProtocol: "anyconnect", realm: "staff"),
            VPNCredentialScope(gateway: scope.gateway, vpnProtocol: "gp", realm: "staff"),
            VPNCredentialScope(gateway: scope.gateway, vpnProtocol: "anyconnect", realm: "other"),
        ] {
            XCTAssertNil(try KeychainVPNCredentials.decode(data, connectionID: id, scope: changed))
        }
        XCTAssertFalse(String(describing: login).contains(login.username))
        XCTAssertFalse(String(reflecting: login).contains(login.password))
    }

    func testInvalidLoginsScopesAndCorruptedRecordsAreRejected() throws {
        let id = UUID()
        let scope = VPNCredentialScope(gateway: "https://vpn.invalid", vpnProtocol: "anyconnect", realm: "")
        for login in [
            VPNLogin(username: "", password: "dummy"), VPNLogin(username: "fixture", password: ""),
            VPNLogin(username: "fixture\0", password: "dummy"),
        ] {
            XCTAssertThrowsError(try KeychainVPNCredentials.encode(login, connectionID: id, scope: scope))
        }
        for gateway in [
            "http://vpn.invalid", "https://user:password@vpn.invalid", "https://vpn.invalid?token=secret",
            "https://vpn.invalid#fragment", "https://vpn.invalid:0", "https://vpn.invalid:/realm",
            "https://vpn.invalid/%00",
        ] {
            XCTAssertFalse(VPNCredentialScope(gateway: gateway, vpnProtocol: "anyconnect", realm: "").isValid, gateway)
        }
        XCTAssertThrowsError(try KeychainVPNCredentials.decode(Data("invalid".utf8), connectionID: id, scope: scope))
        XCTAssertThrowsError(try KeychainVPNCredentials.decode(Data(count: 131073), connectionID: id, scope: scope))
    }
}
