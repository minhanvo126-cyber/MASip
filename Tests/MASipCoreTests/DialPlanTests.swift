import XCTest
@testable import MASipCore

final class DialPlanTests: XCTestCase {
    func testNormalizeDirtyCRMNumbersAndSchemes() {
        XCTAssertEqual(DialPlan.normalize(input: "+84 (090) 123-45.67\u{200B}"), "+840901234567")
        XCTAssertEqual(DialPlan.normalize(input: "  tel:+84-912 345 678  "), "+84912345678")
        XCTAssertEqual(DialPlan.normalize(input: "sip:101@pbx.cloud.vn;transport=tcp"), "sip:101@pbx.cloud.vn;transport=tcp")
        XCTAssertEqual(DialPlan.normalize(input: " *2 105 # "), "*2105#")
    }

    func testBuildTargetURIAppliesPrefixAndDomain() throws {
        var acc = SIPAccount.cloudVNTemplate(name: "CSKH", server: "pbx.vn:5060", domain: "pbx.vn", username: "101")
        acc.dialPrefix = "9"
        let uri = try DialPlan.buildTargetURI(rawInput: "0901 234 567", account: acc)
        XCTAssertEqual(uri, "sip:90901234567@pbx.vn")
        let transferURI = try DialPlan.buildTargetURI(rawInput: "99001", account: acc, applyDialPrefix: false)
        XCTAssertEqual(transferURI, "sip:99001@pbx.vn")
    }

    func testBuildTargetURIKeepsFullSIPURIAndRejectsEmpty() {
        let acc = SIPAccount.cloudVNTemplate(name: "CSKH", server: "pbx.vn", domain: "pbx.vn", username: "101")
        XCTAssertEqual(try DialPlan.buildTargetURI(rawInput: "sip:102@other.vn", account: acc), "sip:102@other.vn")
        XCTAssertThrowsError(try DialPlan.buildTargetURI(rawInput: "   ---  ", account: acc))
    }

    func testNormalizeHandlesZeroWidthCharsDotsAndUppercaseTelScheme() {
        let dirty = "\u{FEFF}TEL: (028) 3822.9999\u{200C}\u{200D}"
        XCTAssertEqual(DialPlan.normalize(input: dirty), "02838229999")
        XCTAssertEqual(DialPlan.normalize(input: " sips:105@secure.pbx.vn \u{200B}"), "sips:105@secure.pbx.vn")
    }

    func testBuildTargetURIAppendsTransportForTCPAndTLS() throws {
        var tcpAccount = SIPAccount.cloudVNTemplate(name: "TCP", server: "pbx.vn:5060", domain: "", username: "101")
        tcpAccount.transport = .tcp
        XCTAssertEqual(tcpAccount.effectiveDomain, "pbx.vn")
        XCTAssertEqual(
            try DialPlan.buildTargetURI(rawInput: "0909 888 777", account: tcpAccount),
            "sip:0909888777@pbx.vn;transport=tcp"
        )

        var tlsAccount = SIPAccount.cloudVNTemplate(name: "TLS", server: "pbx.vn:5061", domain: "sip.pbx.vn", username: "101")
        tlsAccount.transport = .tls
        XCTAssertEqual(
            try DialPlan.buildTargetURI(rawInput: "102", account: tlsAccount),
            "sip:102@sip.pbx.vn;transport=tls"
        )
    }
}
