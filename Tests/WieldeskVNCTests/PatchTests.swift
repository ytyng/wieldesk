import XCTest
@testable import RoyalVNCKit
@testable import WieldeskVNC

/// The behaviour Wieldesk's patches to RoyalVNCKit add.
final class PatchTests: XCTestCase {
    /// With the small modulus 257 nearly every key starts with a zero byte,
    /// which is one time in a hundred or so with the 4096-bit keys of a Mac.
    func testKeysWithALeadingZeroByteKeepTheirFullWidth() throws {
        for _ in 0..<50 {
            let agreement = try XCTUnwrap(VNCProtocol.ARDAuthentication.DiffieHellmanKeyAgreement(
                prime: Data([0x01, 0x01]),
                generator: Data([0, 3]),
                peerKey: Data([0, 3]),
                keyLength: 2
            ))

            XCTAssertEqual(agreement.publicKey.count, 2)
            XCTAssertEqual(agreement.privateKey.count, 2)
            // The peer's key is the generator, so the secret is the public key.
            XCTAssertEqual(agreement.secretKey, agreement.publicKey)
        }
    }

    func testLongMultibyteCredentialsAreCappedWithoutCrashing() throws {
        // Arrange
        let agreement = try XCTUnwrap(VNCProtocol.ARDAuthentication.DiffieHellmanKeyAgreement(
            prime: Data([0x01, 0x01]), generator: Data([0, 3]), peerKey: Data([0, 3]), keyLength: 2
        ))
        let text = String(repeating: "日", count: 30)

        // Act
        let authentication = VNCProtocol.ARDAuthentication.Authentication(
            agreement: agreement, username: text, password: text
        )

        // Assert
        XCTAssertEqual(authentication?.cipherText.count, 128)
    }

    func testAColourMapMayStartAnywhere() {
        // Arrange
        let red = VNCProtocol.SetColourMapEntries.Colour(red: 0xFFFF, green: 0, blue: 0)
        let entries = VNCProtocol.SetColourMapEntries(messageType: 1, firstColour: 200, colors: [red])

        // Act
        let map = VNCFramebuffer.ColorMap(entries: entries)

        // Assert
        XCTAssertEqual(map.colorAt(200)?.red, 255)
        XCTAssertEqual(map.colorAt(199)?.red, 0)
        XCTAssertNil(map.colorAt(201))
    }

    func testTheInputQueueSurvivesTwoThreads() {
        // Arrange
        let queue = Queue<Int>()
        let count = 20_000
        var received: [Int] = []
        let isDone = expectation(description: "all received")

        // Act
        DispatchQueue.global().async {
            while received.count < count {
                if let number = queue.dequeue() { received.append(number) }
            }
            isDone.fulfill()
        }
        (0..<count).forEach(queue.enqueue)
        wait(for: [isDone], timeout: 30)

        // Assert
        XCTAssertEqual(received, Array(0..<count))
    }

    func testTheInputQueueIsBusyUntilTheLastElementIsDealtWith() {
        let queue = Queue<Int>()
        queue.enqueue(1)

        XCTAssertEqual(queue.dequeue(), 1)
        XCTAssertFalse(queue.isIdle)

        queue.finishElement()
        XCTAssertTrue(queue.isIdle)
    }

    func testFailuresAreNamedForTheUser() {
        XCTAssertNil(VNCSession.failure(VNCError.authentication(.noAuthenticationDataProvided)))
        XCTAssertEqual(
            VNCSession.failure(VNCError.authentication(.securityHandshakingFailed(reason: nil)))?.kind,
            .authentication
        )
        XCTAssertEqual(
            VNCSession.failure(VNCError.authentication(.clientCouldNotDecideOnSecurityType))?.kind,
            .unsupported
        )
        XCTAssertEqual(VNCSession.failure(VNCError.connection(.closed))?.kind, .closed)
    }
}
