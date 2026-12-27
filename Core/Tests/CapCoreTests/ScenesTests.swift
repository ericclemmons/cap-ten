import XCTest
@testable import CapCore

/// The household's stories, told with the whole app on both phones.
final class ScenesTests: XCTestCase {
    private func play(_ title: String, file: StaticString = #filePath, line: UInt = #line, _ scene: (World) -> Void) {
        let w = World()
        scene(w)
        XCTAssertNil(w.broken, "\(title)\n\(w.story.joined(separator: "\n"))", file: file, line: line)
    }

    func testAlexThenSamBackToBack() {
        play("the everyday routine") { w in
            w.capOn(); w.start(.alex); w.wait(625)
            XCTAssertEqual(w.count(.alex), 1)
            XCTAssertNil(w.holder, "Alex's phone must let go of the cap")
            w.capOff(); w.wait(20); w.capOn()
            w.start(.sam); w.wait(10)
            XCTAssertEqual(w.phase(.sam), .running)
            w.wait(615)
            XCTAssertEqual(w.count(.sam), 1)
            XCTAssertEqual(w.count(.alex), 1)
        }
    }

    func testStuckRecordIsNotCreditedToTheNextPerson() {
        play("Alex's finished session is stuck on the cap when Sam connects") { w in
            w.cap.dropsRecordTransfer = true
            w.capOn(); w.start(.alex); w.wait(640)
            XCTAssertEqual(w.count(.alex), 1)
            XCTAssertNotNil(w.cap.storedRecord)
            w.cap.dropsRecordTransfer = false
            w.start(.sam); w.wait(10)
            XCTAssertEqual(w.count(.sam), 0)
            XCTAssertEqual(w.phase(.sam), .running)
            w.wait(620)
            XCTAssertEqual(w.count(.sam), 1)
            XCTAssertEqual(w.count(.alex), 1)
        }
    }

    func testAlexStopsEarlyAndSamTakesOver() {
        for skips in [false, true] {
            play("2026-12-26: the cap restarts Alex's leftover time on Sam's head") { w in
                w.capOn(); w.start(.alex); w.wait(65)
                w.pause(.alex); w.wait(3); w.end(.alex); w.capOff(); w.wait(30)
                w.cap.skipsChallenge = skips
                w.capOn(); w.wait(12); w.start(.sam); w.wait(12)
                XCTAssertEqual(w.phase(.sam), .running)
                XCTAssertEqual(w.cap.written.filter { $0 == Data("T600".utf8) }.count, 3, "two for Alex's normal start, one for Sam")
                w.wait(620)
                XCTAssertEqual(w.count(.sam), 1)
                XCTAssertEqual(w.count(.alex), 0)
            }
        }
    }

    func testCapComesOffAndGoesBackOn() {
        play("scratching an itch") { w in
            w.capOn(); w.start(.sam); w.wait(100)
            w.capOff(); w.wait(20)
            XCTAssertEqual(w.phase(.sam), .paused(.capOff))
            w.capOn(); w.wait(5)
            XCTAssertEqual(w.phase(.sam), .running)
            w.wait(530)
            XCTAssertEqual(w.count(.sam), 1)
        }
    }

    func testStartTappedBeforePuttingTheCapOn() {
        play("tap first, cap second") { w in
            w.capOff(); w.start(.sam); w.wait(10)
            XCTAssertNotEqual(w.phase(.sam), .running)
            w.capOn(); w.wait(10)
            XCTAssertEqual(w.phase(.sam), .running)
        }
    }

    func testPauseTappedJustAsTheCapComesOff() {
        play("found by testAnyDayAtAll") { w in
            w.capOn(); w.start(.alex); w.wait(100)
            w.pause(.alex); w.capOff(); w.wait(10); w.capOn(); w.wait(10)
            XCTAssertEqual(w.phase(.alex), .paused(.user))
            XCTAssertFalse(w.cap.running)
            w.resume(.alex); w.wait(515)
            XCTAssertEqual(w.count(.alex), 1)
        }
    }

    func testPhoneWandersOffAndComesBack() {
        play("phone left in the kitchen") { w in
            w.capOn(); w.start(.sam); w.wait(120)
            w.inRange = false; w.losesLink(); w.wait(90)
            XCTAssertTrue(w[.sam].reconnecting)
            w.inRange = true; w.wait(6)
            XCTAssertEqual(w.phase(.sam), .running)
            w.wait(420)
            XCTAssertEqual(w.count(.sam), 1)
        }
    }

    func testSessionFinishesWhileThePhoneIsAway() {
        play("finished out of range, then Start is tapped again") { w in
            w.capOn(); w.start(.sam); w.wait(300)
            w.inRange = false; w.losesLink(); w.wait(310)
            w.inRange = true; w.wait(30)
            XCTAssertEqual(w.count(.sam), 1)
            XCTAssertFalse(w.cap.running, "no second dose")
        }
    }

    func testAppKilledMidSession() {
        play("app killed") { w in
            w.capOn(); w.start(.sam); w.wait(200); w.relaunch(.sam); w.wait(10)
            XCTAssertEqual(w.phase(.sam), .running)
            w.wait(420)
            XCTAssertEqual(w.count(.sam), 1)
        }
    }

    func testForgottenPhoneReleasesTheCap() {
        play("Alex connects, never starts, and Sam still gets the cap") { w in
            w.capOff(); w.start(.alex); w.wait(120)
            XCTAssertNil(w.holder)
            w.capOn(); w.start(.sam); w.wait(12)
            XCTAssertEqual(w.phase(.sam), .running)
        }
    }

    /// The cap says it paused but keeps the lights on. The screen must not go on claiming a pause.
    func testCapThatIgnoresPauseIsShownAsRunning() {
        let w = World()
        w.cap.ignoresPause = true
        w.capOn(); w.start(.alex); w.wait(30)
        w.pause(.alex); w.wait(65)
        XCTAssertEqual(w.phase(.alex), .running, w.story.joined(separator: "\n"))
        XCTAssertNil(w.broken)
    }

    /// Found by the random days: each quick on-and-off used to keep an old Start tap alive.
    func testOldStartTapDoesNotLightTheCapLater() {
        let w = World()
        w.capOff(); w.start(.alex); w.wait(70)
        w.capOn(); w.capOff(); w.wait(80)
        // The cap lights by itself if it still holds time. What matters is that the app asks for nothing.
        let sent = w.cap.written.count
        w.capOn(); w.wait(20)
        XCTAssertEqual(w.cap.written.count, sent, w.story.joined(separator: "\n"))
        XCTAssertNotEqual(w.phase(.alex), .starting)
        XCTAssertNil(w.broken)
    }

    /// Found by the random days: Alex's phone took Sam's session for its own unfinished one,
    /// because the time left happened to fit, and got the credit for it.
    func testAlexsPhoneDoesNotClaimSamsSession() {
        let w = World()
        w.capOn(); w.start(.alex); w.wait(10); w.capOff(); w.wait(1); w.losesLink()
        w.start(.sam); w.capOn(); w.wait(610)
        XCTAssertEqual(w.count(.sam), 1)
        w.start(.sam); w.wait(10)
        w.relaunch(.sam); w.start(.alex); w.wait(610)
        XCTAssertLessThanOrEqual(w.count(.alex) + w.count(.sam), w.cap.finishes, w.story.joined(separator: "\n"))
        XCTAssertNil(w.broken)
    }
}
