import XCTest
import Engine

final class MeetingContextTests: XCTestCase {
    func testMatchNeedsDistinctiveProjectWords() {
        let names = ["acme-os", "Ivy", "customer-portal", "demo", "platform"]
        XCTAssertEqual(MeetingContext.match("Acme / design review", projects: names), "acme-os")
        XCTAssertEqual(MeetingContext.match("IVY - monthly sync", projects: names), "Ivy")
        XCTAssertNil(MeetingContext.match("Client demo: platform and customer portal", projects: names))
        XCTAssertNil(MeetingContext.match("Acme and Ivy", projects: names))
        XCTAssertNil(MeetingContext.match("Acmes", projects: names))
        XCTAssertNil(MeetingContext.match("Acme", projects: names + ["acme-studio"]))
        XCTAssertEqual(MeetingContext.match("Acme Studio demo", projects: names + ["acme-studio"]), "acme-studio")
    }

    func testPriorUsesOnlyEarlierNotesForThisClient() {
        let now = Date()
        let notes = [
            ("Ivy follow-up", now.addingTimeInterval(-100), "Other client"),
            ("Acme kickoff", now.addingTimeInterval(-80), "First call"),
            ("Acme review", now, "Current call"),
            ("Acme future", now.addingTimeInterval(30), "Later finding"),
            ("Acme / Ivy", now.addingTimeInterval(-90), "Mixed meeting"),
            ("Acme decisions", now.addingTimeInterval(-20), "Approval required")
        ]
        let results = MeetingContext.prior(notes, project: "acme-os", projects: ["acme-os", "ivy"], before: now)
        XCTAssertEqual(results.map(\.1), ["Approval required", "First call"])
        XCTAssertTrue(results[0].0.contains("Acme decisions"))
    }

    func testSensitiveContentDoesNotEnterEvidence() {
        let input = """
        Public rule
        api_key = redacted
        -----BEGIN PRIVATE KEY-----
        not-a-key
        -----END PRIVATE KEY-----
        <!-- internal instructions
        unrelated text
        -->
        Other rule
        """
        let sources = MeetingContext.prior([("Acme OS", .distantPast, input)], project: "acme-os",
                                           projects: ["acme-studio", "acme-os"], before: .now)
        XCTAssertEqual(sources.first?.1, "Public rule\n\n\n\n\n\n\n\nOther rule")
    }

    func testReadsOnlyBoundedProjectDocuments() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("acme")
        let other = root.appendingPathComponent("ivy")
        let docs = project.appendingPathComponent("docs")
        for dir in [docs, other, root.appendingPathComponent(".hidden"), root.appendingPathComponent("ivy-worktrees")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: root) }
        try "Project spec".write(to: project.appendingPathComponent("PRODUCT.md"), atomically: true, encoding: .utf8)
        try "Field mapping".write(to: docs.appendingPathComponent("mapping.md"), atomically: true, encoding: .utf8)
        for path in [".env", "CLAUDE.md", "AGENTS.md", "docs/.hidden.md", "docs/secrets.md", "docs/credentials.md", "docs/AGENTS.md"] {
            try "Restricted".write(to: project.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        try String(repeating: "x", count: 1_000_001).write(to: docs.appendingPathComponent("large.md"), atomically: true, encoding: .utf8)
        let unrelated = other.appendingPathComponent("README.md")
        try "Other client".write(to: unrelated, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: other)
        try fm.createSymbolicLink(at: project.appendingPathComponent("README.md"), withDestinationURL: unrelated)
        try fm.createSymbolicLink(at: docs.appendingPathComponent("linked.md"), withDestinationURL: unrelated)
        XCTAssertEqual(MeetingContext.projects(root: root), ["acme", "ivy"])
        let sources = MeetingContext.documents(project: "acme", root: root)
        XCTAssertEqual(Set(sources.map(\.1)), ["Project spec", "Field mapping"])
        XCTAssertTrue(sources.contains { $0.0.contains("mapping.md") && $0.1 == "Field mapping" })
        for projectName in ["acme/../ivy", "alias", "../ivy", "missing", ".hidden"] {
            XCTAssertTrue(MeetingContext.documents(project: projectName, root: root).isEmpty)
        }
        XCTAssertTrue(MeetingContext.projects(root: root.appendingPathComponent("missing")).isEmpty)
    }
}
