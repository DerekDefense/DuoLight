import CEngine
import Foundation
import XCTest
@testable import DuoCore

/// What may be closed, and who is believed to be which PC.
final class PCTests: XCTestCase {
    func testTheWakeSignalStandsInOnePieceInABonjourEntry() throws {
        let card: [UInt8] = [0x02, 0x00, 0x5E, 0x12, 0x34, 0x56]
        let signal = try XCTUnwrap(WakeSignal(PC(id: "", name: "", address: "", mac: "02:00:5E:12:34:56")))
        XCTAssertEqual(signal.bytes, [255, 255, 255, 255, 255, 255] + [[UInt8]](repeating: card, count: 16).flatMap { $0 })
        XCTAssertEqual(Int(signal.entry[0]), signal.entry.count - 1, "its length stands in front")
        XCTAssertEqual(Array(signal.entry.suffix(102)), signal.bytes)
        for wrong in [nil, "", "02:00:5E", "02:00:5E:12:34:XX"] { XCTAssertNil(WakeSignal(PC(id: "", name: "", address: "", mac: wrong))) }
    }

    // MARK: Closing games

    func testAnotherGameIsClosedOnlyWithAYesForExactlyThatOne() {
        func way(_ running: Int?, _ closing: Int?) -> GameStream.Way { GameStream.way(to: 1, running: running, closing: closing) }
        XCTAssertEqual(way(nil, nil), .launch)
        XCTAssertEqual(way(1, nil), .resume)
        XCTAssertEqual(way(2, nil), .ask(2), "nobody was asked")
        XCTAssertEqual(way(2, 2), .close(2))
        XCTAssertEqual(way(3, 2), .ask(3), "a yes for 2 is none for 3, which has started since")
        XCTAssertEqual(way(nil, 2), .launch, "2 has ended by itself")
        XCTAssertEqual(way(1, 1), .resume, "the wanted game itself is never closed")
    }

    func testWhatIsSaidAboutClosingIsTrue() {
        let games = [Game(id: 1, name: "Gaming Mode"), Game(id: 2, name: "Night Harbour"), Game(id: 3, name: "Desktop")]
        var shine = PCInfo(); shine.duoShine = 1
        let ordinary = RunningGame(2, games: Array(games.dropFirst()), pc: PCInfo())
        XCTAssertEqual(ordinary.closing, .closes)
        XCTAssertEqual(ordinary.question(on: "PC", next: true).title, "Close Night Harbour?")
        XCTAssertTrue(ordinary.question(on: "PC", next: true).words.contains("lost"))
        let steam = RunningGame(2, games: games, pc: shine)
        XCTAssertEqual(steam.closing, .staysOpen)
        for next in [true, false] {
            let q = steam.question(on: "PC", next: next)
            XCTAssertTrue(q.words.contains("stays open")); XCTAssertFalse(q.title.contains("Close") || q.yes.contains("Close"))
        }
        XCTAssertEqual(RunningGame(2, games: Array(games.dropFirst()), pc: shine).closing, .closes, "DuoShine on Windows")
        XCTAssertEqual(RunningGame(3, games: games, pc: PCInfo()).closing, .nothingToLose)
        XCTAssertEqual(RunningGame(1, games: games, pc: shine).closing, .nothingToLose)
        XCTAssertEqual(RunningGame(1, games: games, pc: PCInfo()).closing, .closes, "a name anyone may have chosen")
        let unknown = RunningGame(9, games: games, pc: PCInfo())
        XCTAssertNil(unknown.name); XCTAssertEqual(unknown.closing, .closes)
        XCTAssertEqual(unknown.question(on: "PC", next: true).title, "Close the other game?")
    }

    // MARK: Which PC it is

    func testAKnownPCIsFoundByItsKeyAndNothingElse() {
        let pc = PC(id: "spki-a", name: "Tower", address: "10.0.0.2", paired: true)
        var known = KnownPCs([pc])
        // The same name at another address, with another key: a PC of its own.
        _ = known.found(PC(id: "spki-b", name: "Tower", address: "10.0.0.9"), since: known.mark)
        XCTAssertEqual(known.pcs, [pc, PC(id: "spki-b", name: "Tower", address: "10.0.0.9")])
        // Its own key somewhere else: it moved, stays paired, and keeps its name until it says another over the secure port.
        _ = known.found(PC(id: "spki-a", name: "Other", address: "10.0.0.3", port: 48989), since: known.mark)
        XCTAssertEqual(known.pcs[0], PC(id: "spki-a", name: "Tower", address: "10.0.0.3", port: 48989, paired: true))
        // Two finds of one new PC at once.
        let mark = known.mark
        _ = known.found(PC(id: "spki-c", name: "New", address: "10.0.0.4"), since: mark)
        _ = known.found(PC(id: "spki-c", name: "New", address: "10.0.0.5"), since: mark)
        XCTAssertEqual(known.pcs.map(\.id), ["spki-a", "spki-b", "spki-c"]); XCTAssertEqual(known.pcs[2].address, "10.0.0.5")
    }

    func testAForgottenPCStaysForgotten() {
        let pc = PC(id: "spki-a", name: "Tower", address: "10.0.0.2", paired: true)
        var known = KnownPCs([pc])
        let before = known.mark
        known.forget(pc.id)
        XCTAssertNil(known.found(pc, since: before)); XCTAssertTrue(known.pcs.isEmpty)
        XCTAssertFalse(known.stillKnows(pc))
        known.change(pc.id) { $0.name = "back" }
        XCTAssertTrue(known.pcs.isEmpty)
        XCTAssertNotNil(known.found(PC(id: "spki-b", name: "B", address: "10.0.0.3"), since: before), "another one found meanwhile is welcome")
        XCTAssertNotNil(known.found(PC(id: "spki-a", name: "Tower", address: "10.0.0.2"), since: known.mark), "looked for again, it may come back, unpaired")
        XCTAssertFalse(known.pcs[1].paired)
    }

    func testAnAnswerFromBeforeAMoveDoesntCount() {
        let pc = PC(id: "spki-a", name: "Tower", address: "10.0.0.2", paired: true)
        var known = KnownPCs([pc])
        XCTAssertTrue(known.stillKnows(pc))
        known.change(pc.id) { $0.name = "Renamed"; $0.mac = "aa:bb:cc:dd:ee:ff" }
        XCTAssertTrue(known.stillKnows(pc))
        _ = known.found(PC(id: "spki-a", name: "Tower", address: "10.0.0.3"), since: known.mark)
        XCTAssertFalse(known.stillKnows(pc))
    }

    /// Later versions have to go on reading this.
    func testSavedPCsAreReadAgain() throws {
        let saved = #"[{"id":"spki-a","name":"Tower","address":"10.0.0.2","port":47989,"paired":true,"added later":1}]"#
        XCTAssertEqual(try JSONDecoder().decode([PC].self, from: Data(saved.utf8)), [PC(id: "spki-a", name: "Tower", address: "10.0.0.2", paired: true)])
        var pc = PC(id: "spki-a", name: "Tower", address: "10.0.0.2", paired: true, mac: "aa:bb:cc:dd:ee:ff"); pc.lastPlayed = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(try JSONDecoder().decode([PC].self, from: JSONEncoder().encode([pc])), [pc])
    }

    func testTheKeyCountsAndNotTheCertificate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func openssl(_ words: String) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl"); p.currentDirectoryURL = folder
            p.arguments = words.split(separator: " ").map(String.init); p.standardError = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice
            p.environment = [:]      // the system's own OpenSSL, not one beside Swift
            try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0, words)
        }
        func text(_ name: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
        try openssl("req -x509 -newkey rsa:2048 -nodes -keyout a.key -out a.pem -subj /CN=Trial -days 1")
        try openssl("req -x509 -key a.key -out renewed.pem -subj /CN=Trial -days 400")
        try openssl("req -x509 -newkey rsa:2048 -nodes -keyout b.key -out b.pem -subj /CN=Trial -days 1")
        try openssl("req -new -key a.key -out a.csr -subj /CN=Trial")
        try openssl("x509 -req -in a.csr -CA b.pem -CAkey b.key -CAcreateserial -out signed.pem -days 1")

        var shown: PSERVER_IDENTITY?
        XCTAssertEqual(LiComputeServerIdentityFromCert(try text("a.pem"), nil, 0, &shown), LI_SID_OK)
        defer { LiFreeServerIdentity(shown) }
        let key = String(cString: try XCTUnwrap(shown?.pointee.serverId))
        XCTAssertNotEqual(try text("a.pem"), try text("renewed.pem"))
        XCTAssertTrue(duo_has_key(try text("a.pem"), key))
        XCTAssertTrue(duo_has_key(try text("renewed.pem"), key), "renewed with the same key")
        XCTAssertFalse(duo_has_key(try text("b.pem"), key), "the same name with another key")
        XCTAssertFalse(duo_has_key(try text("signed.pem"), key), "the same key, vouched for by somebody else")
        XCTAssertFalse(duo_has_key("", key)); XCTAssertFalse(duo_has_key(try text("a.pem"), ""))
    }

    func testWithoutAPINThereIsNoPairing() throws {
        XCTAssertThrowsError(try PCClient.newPIN { nil }) { XCTAssertEqual($0 as? PCError, .noPIN) }
        let pin = try PCClient.newPIN()
        XCTAssertTrue(pin.count == 4 && pin.allSatisfy(\.isNumber), pin)
    }
}
