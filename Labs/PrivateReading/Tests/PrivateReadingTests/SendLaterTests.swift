import Foundation
import Testing

@testable import PrivateReading

struct SendLaterTests {
    private let draft = ScheduledDraft(
        sender: "reader@example.org", recipients: ["ari@example.net"], subject: "Friday plan", text: "See you at noon.")
    private let requested = Date(timeIntervalSince1970: 1_798_126_437)

    @Test func timekeeperHoldsOnlyATimeAndSealedBytes() throws {
        let courier = Courier()
        let (send, _) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        let stored = try JSONEncoder().encode(send)
        for secret in ["Friday", "ari@", "noon", "reader@"] {
            #expect(stored.range(of: Data(secret.utf8)) == nil)
            #expect(send.ciphertext.range(of: Data(secret.utf8)) == nil)
        }
        let longer = ScheduledDraft(
            sender: "", recipients: [], subject: "", text: String(repeating: "long ", count: 900))
        let other = try SendLater.seal(longer, for: requested, courier: courier.publicKey).send
        #expect(other.ciphertext.count == send.ciphertext.count)
        #expect(send.release.timeIntervalSince(requested) < SendLater.slot)
        #expect(send.release.timeIntervalSince1970.truncatingRemainder(dividingBy: SendLater.slot) == 0)
    }

    @Test func releasesOnceAtTheChosenSlot() async throws {
        let courier = Courier()
        let timekeeper = Timekeeper()
        let (send, _) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        await timekeeper.hold(send)
        #expect(await timekeeper.release(at: send.release.addingTimeInterval(-1)).isEmpty)
        await #expect(throws: SendLaterError.early) { try await courier.deliver(send, at: requested) }
        let due = await timekeeper.release(at: send.release)
        #expect(due == [send])
        try await courier.deliver(send, at: send.release)
        await #expect(throws: SendLaterError.repeated) { try await courier.deliver(send, at: send.release) }
        #expect(await courier.simulatedDeliveries == [draft])
        #expect(await timekeeper.held.isEmpty)
    }

    @Test func rejectsAnAlteredTimeALateReleaseAndTheWrongCourier() async throws {
        let courier = Courier()
        let (send, _) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        let moved = SealedSend(
            id: send.id, release: requested, cancellation: send.cancellation, encapsulatedKey: send.encapsulatedKey,
            ciphertext: send.ciphertext)
        await #expect(throws: SendLaterError.altered) { try await courier.deliver(moved, at: requested) }
        for change in [0.5, -0.25, SendLater.slot, -SendLater.slot] {
            let release = send.release.addingTimeInterval(change)
            let altered = SealedSend(
                id: send.id, release: release, cancellation: send.cancellation, encapsulatedKey: send.encapsulatedKey,
                ciphertext: send.ciphertext)
            await #expect(throws: SendLaterError.altered) {
                try await courier.deliver(altered, at: release.addingTimeInterval(1))
            }
        }
        let stranger = SealedSend(
            id: send.id, release: send.release, cancellation: Data(count: 32), encapsulatedKey: send.encapsulatedKey,
            ciphertext: send.ciphertext)
        await #expect(throws: SendLaterError.altered) { try await courier.deliver(stranger, at: send.release) }
        let late = send.release.addingTimeInterval(SendLater.grace + 1)
        await #expect(throws: SendLaterError.expired) { try await courier.deliver(send, at: late) }
        await #expect(throws: SendLaterError.altered) { try await Courier().deliver(send, at: send.release) }
        #expect(await courier.simulatedDeliveries.isEmpty)
    }

    @Test func onlyTheHolderOfTheSecretCanCancel() async throws {
        let courier = Courier()
        let timekeeper = Timekeeper()
        let (send, secret) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        let stranger = try SendLater.seal(draft, for: requested, courier: courier.publicKey).cancel
        await timekeeper.hold(send)
        #expect(await timekeeper.cancel(send.id, secret: stranger) == false)
        #expect(await timekeeper.cancel(send.id, secret: secret))
        #expect(await timekeeper.release(at: .distantFuture).isEmpty)
    }

    @Test func refusesEarlyLateAndRepeatedSendsBeforeOpeningThem() async throws {
        let courier = Courier()
        let (send, _) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        let unreadable = SealedSend(
            id: send.id, release: send.release, cancellation: send.cancellation, encapsulatedKey: send.encapsulatedKey,
            ciphertext: Data(count: send.ciphertext.count))
        let early = send.release.addingTimeInterval(-1)
        let late = send.release.addingTimeInterval(SendLater.grace + 1)
        await #expect(throws: SendLaterError.early) { try await courier.deliver(unreadable, at: early) }
        await #expect(throws: SendLaterError.expired) { try await courier.deliver(unreadable, at: late) }
        await #expect(throws: SendLaterError.altered) { try await courier.deliver(unreadable, at: send.release) }
        try await courier.deliver(send, at: send.release)
        await #expect(throws: SendLaterError.repeated) { try await courier.deliver(unreadable, at: send.release) }
        #expect(await courier.simulatedDeliveries == [draft])
    }

    @Test func cancellingCoversEveryCopyHeldBeforeOrAfter() async throws {
        let timekeeper = Timekeeper()
        let (send, secret) = try SendLater.seal(draft, for: requested, courier: Courier().publicKey)
        await timekeeper.hold(send)
        await timekeeper.hold(send)
        #expect(await timekeeper.held == [send])
        #expect(await timekeeper.cancel(send.id, secret: secret))
        await timekeeper.hold(send)
        #expect(await timekeeper.release(at: .distantFuture).isEmpty)
    }
}
