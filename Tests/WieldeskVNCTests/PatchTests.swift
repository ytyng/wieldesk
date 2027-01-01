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
