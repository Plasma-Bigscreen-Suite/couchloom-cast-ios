import CouchloomClient
import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

/// Pairing as the sheet does it, against a receiver over TLS.
@MainActor @Suite struct PairingFlowTests {
    private func with(_ body: (FakeReceiver, Phone) async throws -> Void) async throws {
        let tv = try await newTV()
        defer { tv.stop() }
        let phone = Phone()
        await phone.app.start()
        try await body(tv, phone)
    }

    // MARK: The ways to pair

    @Test func byTheTypedCode() async throws {
        try await with { tv, phone in
            #expect(phone.app.phase == .welcome)
            phone.network.announce(tv.discovered)
            let sheet = phone.connect()
            try await eventually { !sheet.nearby.tvs.isEmpty }
            sheet.pick(sheet.nearby.tvs[0])
            #expect(sheet.path == [.pairing])
            #expect(sheet.step == .contacting(name: tv.name))
            try await sheet.reachVerify()
            #expect(
                sheet.step
                    == .verify(
                        name: tv.name, identity: tv.pin.prefix, address: "127.0.0.1:\(tv.port)", matchesDiscovery: true)
            )
            sheet.confirmIdentity()
            try await sheet.reach("code") { $0 == .enterCode(name: tv.name, problem: nil) }
            sheet.submit(code: tv.pairingCode)
            try await sheet.reachWaiting()
            guard case .waiting(tv.name, let code, let end) = sheet.step else { return }
            #expect(code != tv.pairingCode)
            #expect(end > Date())
            tv.approve()
            try await phone.reach(.connected)
            #expect(sheet.step == .approved)
            #expect(phone.app.phase == .ready)
            #expect(phone.app.navigator.sheet == nil)
            #expect(await phone.storage.tvs == [tv.pairedTV])
            #expect(await phone.storage.tokens == [tv.tvID: FakeReceiver.token])
        }
    }

    @Test func byTheQRCode() async throws {
        try await with { tv, phone in
            phone.network.announce(tv.discovered)
            let sheet = phone.connect(.scan)
            #expect(sheet.path == [.scan])
            try await eventually { !sheet.nearby.tvs.isEmpty }
            sheet.scanned("https://example.org/menu")
            #expect(sheet.isWrongCode)
            sheet.scanned(tv.pairingQR)
            #expect(!sheet.isWrongCode)
            #expect(sheet.path == [.scan, .pairing])
            // The camera still sees it.
            sheet.scanned(tv.pairingQR)
            try await sheet.reachWaiting()
            #expect(tv.count(of: "POST /pair/start") == 1)
            tv.approve()
            try await phone.reach(.connected)
        }
    }

    @Test func byAnAddress() async throws {
        try await with { tv, phone in
            let sheet = phone.connect()
            sheet.open(.address)
            sheet.submit(address: "not an address")
            #expect(sheet.addressIssue == .malformed)
            sheet.submit(address: "https://127.0.0.1:\(tv.port)/")
            #expect(sheet.addressIssue == nil)
            #expect(sheet.step == .contacting(name: nil))
            try await sheet.pairByCode(tv)
            try await phone.reach(.connected)
            #expect(phone.app.context?.tv.tv.endpoint == tv.endpoint)
        }
    }

    /// The code names a host that leads nowhere, and the person types the address: the TV still has to have
    /// the key of the code.
    @Test func aQRCodeAndAnAddress() async throws {
        try await with { tv, phone in
            let sheet = phone.connect(.scan)
            sheet.scanned(tv.pairingQR.replacingOccurrences(of: "couchloom-cast.local", with: "gone.local"))
            try await eventually { sheet.path == [.address] }
            #expect(sheet.addressIssue == .notWhereTheCodeSays)
            sheet.submit(address: "127.0.0.1:\(tv.port)")
            try await sheet.reachWaiting()
            tv.approve()
            try await phone.reach(.connected)
        }
    }

    /// Discovery finds the TV of the code only while its host is being tried.
    @Test func aQRCodeWhoseTVIsFoundMeanwhile() async throws {
        try await with { tv, phone in
            let sheet = phone.connect(.scan)
            sheet.scanned(tv.pairingQR.replacingOccurrences(of: "couchloom-cast.local", with: "slowly-gone.local"))
            phone.network.announce(tv.discovered)
            try await sheet.reachWaiting()
        }
    }

    // MARK: Which TV a code is for

    @Test func aCodeWithoutATVNearbyNeedsTheAddress() async throws {
        try await with { _, phone in
            let sheet = phone.connect()
            sheet.enterCode()
            #expect(sheet.path == [.address])
        }
    }

    @Test func aCodeWithOneTVNearbyIsForThatOne() async throws {
        try await with { tv, phone in
            phone.network.announce(tv.discovered)
            let sheet = phone.connect()
            try await eventually { !sheet.nearby.tvs.isEmpty }
            sheet.enterCode()
            try await sheet.reachVerify()
        }
    }

    @Test func aCodeWithSeveralTVsNearbyNeedsAChoice() async throws {
        try await with { tv, phone in
            var other = tv.discovered
            other.id = "another"
            phone.network.announce(tv.discovered, other)
            let sheet = phone.connect()
            try await eventually { sheet.nearby.tvs.count == 2 }
            sheet.enterCode()
            #expect(sheet.mustChooseTV)
            #expect(sheet.path == [])
            sheet.pick(tv.discovered)
            #expect(!sheet.mustChooseTV)
        }
    }

    // MARK: It does not work

    @Test func aWrongCodeMayBeTypedAgain() async throws {
        try await with { tv, phone in
            let sheet = phone.connect()
            sheet.pick(tv.discovered)
            try await sheet.reachCode()
            sheet.submit(code: "123")
            try await sheet.reach("malformed") { $0 == .enterCode(name: tv.name, problem: .malformed) }
            sheet.submit(code: "2222-2222")
            try await sheet.reach("wrong") { $0 == .enterCode(name: tv.name, problem: .wrong) }
            tv.cut("POST /pair/start")
            sheet.submit(code: tv.pairingCode)
            try await sheet.reach("unreachable") { $0 == .enterCode(name: tv.name, problem: .unreachable) }
            sheet.submit(code: tv.pairingCode)
            try await sheet.reachWaiting()
        }
    }

    @Test func anExpiredCodeSaysSo() async throws {
        try await with { tv, phone in
            let sheet = phone.connect()
            sheet.pick(tv.discovered)
            try await sheet.reachCode()
            tv.showPairing(false)
            sheet.submit(code: "7KQ4-MXD2")
            try await sheet.reach("expired") { $0 == .enterCode(name: tv.name, problem: .expired) }
        }
    }

    @Test(arguments: [PairingProblem.declined, .expired])
    func theAnswerAtTheTV(_ problem: PairingProblem) async throws {
        try await with { tv, phone in
            let sheet = phone.connect()
            sheet.pick(tv.discovered)
            try await sheet.reachCode()
            sheet.submit(code: tv.pairingCode)
            try await sheet.reachWaiting()
            if problem == .declined { tv.decline() } else { tv.expirePairing() }
            try await sheet.reachProblem(problem)
            #expect(await phone.storage.tvs.isEmpty)
            #expect(await phone.storage.tokens.isEmpty)
            #expect(phone.app.phase == .welcome)
        }
    }

    @Test func aTVThatShowsNoCodeSaysSoAndMayBeTriedAgain() async throws {
        try await with { tv, phone in
            tv.showPairing(false)
            let sheet = phone.connect()
            sheet.tryAgain()
            #expect(sheet.path == [], "there is nothing to try yet")
            sheet.pick(tv.discovered)
            try await sheet.reachProblem(.closed)
            tv.showPairing(true)
            sheet.tryAgain()
            try await sheet.pairByCode(tv)
            try await phone.reach(.connected)
        }
    }

    @Test func aTVOfAnotherVersion() async throws {
        try await with { tv, phone in
            tv.changeInfo(["protocol": 99])
            let sheet = phone.connect()
            sheet.pick(tv.discovered)
            try await sheet.reachProblem(.unsupportedVersion)
        }
    }

    @Test func aTVThatDoesNotAnswer() async throws {
        try await with { tv, phone in
            var away = tv.discovered
            away.endpoint.host = "gone.local"
            let sheet = phone.connect()
            sheet.pick(away)
            try await sheet.reachProblem(.unreachable)
            sheet.close()
            #expect(sheet.path == [])
        }
    }

    /// Without the permission nothing else is worth saying.
    @Test func withoutTheLocalNetwork() async throws {
        try await with { _, phone in
            phone.network.say(.denied)
            let sheet = phone.connect()
            try await eventually { sheet.nearby.state == .denied }
            sheet.open(.address)
            sheet.submit(address: "gone.local")
            try await sheet.reachProblem(.localNetworkDenied)
        }
    }

    @Test func anotherTVAtTheAddressOfTheCode() async throws {
        try await with { tv, phone in
            let other = try await newTV(.tvB)
            defer { other.stop() }
            var liar = other.discovered
            liar.id = tv.tvID
            phone.network.announce(liar)
            let sheet = phone.connect(.scan)
            try await eventually { !sheet.nearby.tvs.isEmpty }
            sheet.scanned(tv.pairingQR)
            try await sheet.reachProblem(.identityMismatch(host: "127.0.0.1"))
            #expect(other.requests.isEmpty)
            sheet.scanAgain()
            #expect(sheet.path == [.scan])
        }
    }

    @Test(arguments: [true, false]) func aGrantThatCannotBeKept(_ isToken: Bool) async throws {
        try await with { tv, phone in
            await phone.storage.fail(saving: !isToken, tokens: isToken)
            let sheet = phone.connect()
            sheet.pick(tv.discovered)
            try await sheet.pairByCode(tv)
            try await sheet.reachProblem(.notSaved)
            #expect(await phone.storage.tokens.isEmpty)
            #expect(phone.app.phase == .welcome)
        }
    }

    @Test(arguments: [true, false]) func givingUpTakesTheQuestionBack(_ byClosing: Bool) async throws {
        try await with { tv, phone in
            phone.network.announce(tv.discovered)
            let sheet = phone.connect(.scan)
            try await eventually { !sheet.nearby.tvs.isEmpty }
            sheet.scanned(tv.pairingQR)
            try await sheet.reachWaiting()
            if byClosing {
                sheet.disappear()
            } else {
                sheet.close()
                #expect(sheet.path == [.scan], "back where it began")
            }
            try await eventually { tv.pairingStates == ["canceled"] }
        }
    }

    @Test func leavingTheScanner() async throws {
        try await with { _, phone in
            let sheet = phone.connect(.scan)
            sheet.leaveScanner()
            #expect(sheet.path == [])
        }
    }

    // MARK: Something shared waits

    @Test func aShareWaitsForThePairingAndIsOpenedOnce() async throws {
        try await with { tv, phone in
            phone.app.receive(.sendLink)
            #expect(phone.app.navigator.sheet == .connect(.find))
            let sheet = phone.connect()
            #expect(sheet.hasWaitingShare)
            sheet.pick(tv.discovered)
            try await sheet.pairByCode(tv)
            try await phone.reach(.connected)
            try await eventually { phone.app.navigator.paths[.home] == [.sendLink] }
            #expect(!phone.connect().hasWaitingShare)
            phone.app.receive(.history)
            #expect(phone.app.navigator.paths[.home] == [.sendLink, .history])
        }
    }
}
