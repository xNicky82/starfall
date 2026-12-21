import XCTest
@testable import Starfall

final class BasicsTests: XCTestCase {
    func testPushAuthorization() {
        XCTAssertFalse(Social.allowsPush(.notDetermined))
        XCTAssertFalse(Social.allowsPush(.denied))
        XCTAssertTrue(Social.allowsPush(.authorized))
        XCTAssertTrue(Social.allowsPush(.provisional))
    }

    func testMessageNotificationRoute() {
        let id = UUID()
        XCTAssertEqual(AppDelegate.messageThread(["kind": "message", "thread": id.uuidString]), id)
        XCTAssertNil(AppDelegate.messageThread(["kind": "message", "thread": "invalid"]))
        XCTAssertNil(AppDelegate.messageThread(["kind": "friend", "thread": id.uuidString]))
    }

    func testNowLineFollowsStatus() {
        var b = Basics()
        XCTAssertNil(b.now)
        b.status = .working; b.job = "Designer"; b.company = "Shopify"
        XCTAssertEqual(b.now, "Working · Designer at Shopify")
        b.status = .studying; b.program = "Architecture"; b.school = "TMU"
        XCTAssertEqual(b.now, "Studying Architecture at TMU")
        b.status = .travelling; b.place = "Lisbon"
        XCTAssertEqual(b.now, "Travelling in Lisbon")
        XCTAssertEqual(b.educationLine, "Studied Architecture at TMU", "past tense once you're not studying")
    }

    func testBlanksAreBlank() {
        var b = Basics()
        b.job = "   "; b.company = "Shopify"
        XCTAssertEqual(b.work, "Shopify")
        b.company = nil
        XCTAssertNil(b.work)
        b.age = 27; b.location = " Toronto "
        XCTAssertEqual(b.line, "27 · Toronto")
    }

    func testOldSavesStillLoad() throws {
        let old = #"{"age":30,"sex":"Man","location":"Toronto","education":"Bachelor's"}"#
        let b = try JSONDecoder().decode(Basics.self, from: Data(old.utf8))
        XCTAssertEqual(b.age, 30)
        XCTAssertNil(b.status)
    }

    func testDemoFriendsHaveDetailsAndStableIDs() {
        let f = SoulFactory.field()
        XCTAssert(f.allSatisfy { $0.basics?.age != nil && $0.basics?.status != nil })
        XCTAssertEqual(f.map(\.id), SoulFactory.field().map(\.id))
        XCTAssertEqual(f[0].nameAndAge, "\(f[0].name), \(f[0].basics!.age!)")
    }
}
