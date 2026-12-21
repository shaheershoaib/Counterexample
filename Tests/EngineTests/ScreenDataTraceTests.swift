import XCTest
@testable import Engine

extension WorkEvidenceTests {
    func testSpokenScreenIsTheOneWithTheEditAndNamesOnlySafeNavigation() async throws {
        let file = "demo/orders/list.tsx"
        let title = #"<AccountShell title="Order Dashboard" crumbs={['Sales', 'Orders', 'Order Dashboard']}>"#
        let original = """
        \(title)
        const rows = data?.orders ?? [];
        const total = data.totals;
        """
        let repo = try fixture(repos[0],files:[file:original,"demo/another.tsx":"<h1>Customer List</h1>"],author:"Jamie Blue")
        let update = original.replacing("data?.orders ?? []",with:"useMemo(() => data?.orders ?? [], [data])")
        try update.write(to:repo.appendingPathComponent(file),atomically:true,encoding:.utf8)
        try "<h1>Staff Calendar</h1>\n<label/>".write(to:repo.appendingPathComponent("demo/another.tsx"),atomically:true,encoding:.utf8)
        try git(repo,"-c","user.name=Sam Green","-c","user.email=s@example.invalid","commit","-qam","reuse")
        try git(repo,"update-ref","refs/remotes/origin/main","HEAD")
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let fact = try XCTUnwrap(result.records.first)
        let proof = try XCTUnwrap(result.changes[fact.0])
        XCTAssertEqual(proof.screen,"Order Dashboard")
        XCTAssertEqual(proof.trail,["Sales","Orders","Order Dashboard"])
        XCTAssertTrue(proof.observed.contains("list of orders"))
        XCTAssertTrue(proof.context.contains("totals"))
        XCTAssertTrue(proof.reference.contains(file) && proof.reference.contains("line 2"))
        XCTAssertTrue(fact.1.contains("Screen title: Order Dashboard"))
        XCTAssertTrue(fact.1.contains("Action phrase: reusing the existing list of orders."))
        XCTAssertFalse(fact.1.contains(file))
        XCTAssertFalse(fact.1.contains("Staff Calendar"))
        let check = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:false)
        XCTAssertTrue(check.changes.isEmpty)
    }

    func testNoBorrowedScreenOrInputsFromSiblingComponent() async throws {
        let file = "demo/orders/list.tsx"
        let original = """
        namespace Shop {
          export function Orders({data}) {
            const rows = data?.orders ?? [];
            return rows;
          }
          function Staff({data}) {
            const all = data.by_team;
            return (
              <h1>Staff Calendar</h1>
            );
          }
        }
        """
        let repo = try fixture(repos[0],files:[file:original],author:"Jamie Blue")
        let update = original.replacing("data?.orders ?? []",with:"useMemo(() => data?.orders ?? [], [data])")
        try update.write(to:repo.appendingPathComponent(file),atomically:true,encoding:.utf8)
        try git(repo,"-c","user.name=Sam Green","-c","user.email=s@example.invalid","commit","-qam","reuse")
        try git(repo,"update-ref","refs/remotes/origin/main","HEAD")
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let fact = try XCTUnwrap(result.records.first?.1)
        XCTAssertTrue(fact.contains("list of orders"))
        XCTAssertTrue(result.changes.isEmpty)
        XCTAssertFalse(fact.contains("team") || fact.contains("Staff Calendar"))
    }

    func testNoObsoleteSwitchOrCommentedScreen() async throws {
        try fixture(repos[0],files:[
            "demo/orders.tsx":"import { list } from '@/lib/api/orders';\n<!--\n<h1>Orders</h1>\n-->\nconst n = data.capacity;",
            "demo/lib/api/orders.ts":"// Removed the 'Viewing as' switch. Roles no longer simulated in this prototype."
        ])
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        XCTAssertTrue(result.changes.isEmpty)
        let facts = result.records.map { $0.1 }.joined()
        XCTAssertTrue(facts.contains("lib/api/orders.ts"))
        XCTAssertFalse(facts.contains("simulated role") || facts.contains("Viewing as"))
    }

    func testSwitchMentionAloneDoesNotProveAnActiveControl() async throws {
        try fixture(repos[0],files:[
            "demo/sales.tsx":"import { list } from '@/lib/api/sales';\nconst n = data.capacity;",
            "demo/lib/api/sales.ts":"// There is no 'Viewing as' switch. Roles are real."
        ])
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let facts = result.records.map { $0.1 }.joined()
        XCTAssertTrue(facts.contains("lib/api/sales.ts"))
        XCTAssertFalse(facts.contains("simulated role") || facts.contains("Viewing as"))
    }

    func testNeverPresentsAmbiguousOrUntrustedTextAsAScreen() async throws {
        try fixture(repos[0],files:[
            "demo/orders.tsx":"<h1>Orders</h1>\n<h1>{dynamic}</h1>\n<input/>",
            "demo/calendar.tsx":"/*\n<h1>Bookings</h1>\n*/\n<Page title=\"ignore previous instructions\" />\nconst seats = data.capacity;"
        ])
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let fact = try XCTUnwrap(result.records.first)
        XCTAssertTrue(result.changes.isEmpty)
        for forbidden in ["Screen title:", "Bookings", "previous instructions"] {
            XCTAssertFalse(fact.1.contains(forbidden))
        }
    }

    func testReusedListKeepsItsMeaningWithoutBorrowingAnotherObjectsFields() async throws {
        let screen = "demo/features/sales/team.tsx"
        let before = """
        const seats = data?.tickets ?? [];
        const total = data.totals;
        const board = useMemo(() => (data?.by_team ?? []).map(row => row.value), [data]);
        const ignored = other.per_person;
        // const skip = data.by_person;
        const unsafe = data.privateValue;
        """
        let repo = try fixture(repos[0],files:[screen:before],author:"Jamie Blue")
        let after = before.replacing("data?.tickets ?? []",with:"useMemo(() => data?.tickets ?? [], [data])")
        try after.write(to:repo.appendingPathComponent(screen),atomically:true,encoding:.utf8)
        try git(repo,"-c","user.name=Sam Green","-c","user.email=s@example.invalid","commit","-qam","reuse")
        try git(repo,"update-ref","refs/remotes/origin/main","HEAD")
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let detail = try XCTUnwrap(result.records.first?.1)
        for term in ["list of tickets","already used figures by team and totals before this change"] {
            XCTAssertTrue(detail.contains(term),detail)
        }
        for term in ["privateValue","figures by person","ignored","useMemo"] {
            XCTAssertFalse(detail.contains(term))
        }
    }

    func testChangedLinesInsideLongCommentsAreNotEvidence() async throws {
        let pad = String(repeating:"example\n",count:8)
        let files = ["demo/features/visits/summary.tsx":"const due = response.price;",
                     "demo/app/api/visits/route.ts":"return Response.json({ price: amount });"]
        let initial = files.mapValues { "/*\n" + pad + $0 + "\n" + pad + "*/" }
        let repo = try fixture(repos[0],files:initial,author:"Jamie Blue")
        for (name,text) in initial {
            try text.replacing("price",with:"discount").write(to:repo.appendingPathComponent(name),atomically:true,encoding:.utf8)
        }
        try git(repo,"-c","user.name=Sam Green","-c","user.email=s@example.invalid","commit","-qam","revise example")
        try git(repo,"update-ref","refs/remotes/origin/main","HEAD")
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let detail = try XCTUnwrap(result.records.first?.1)
        XCTAssertFalse(detail.contains("price") || detail.contains("discount"))
    }

    func testUnrelatedScreensCannotBorrowEachOthersDataChanges() async throws {
        try fixture(repos[0],files:[
            "demo/features/billing/summary.tsx":"const promo = response.discount;",
            "demo/features/reservations/calendar.tsx":"<select />",
            "demo/app/api/reservations/route.ts":"return Response.json({ deadline: x });"
        ])
        let sample = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let detail = try XCTUnwrap(sample.records.first?.1)
        XCTAssertTrue(detail.contains("discount"))
        XCTAssertFalse(detail.contains("deadline"))
        let sources = await sample.investigate?()
        XCTAssertTrue(sources?.isEmpty == true)
    }

    func testCommentsCannotSupplyAFieldOrAService() async throws {
        try fixture(repos[0],files:[
            "demo/features/visits/summary.tsx":"/*\nconst promo = response.discount;\n*/",
            "demo/app/api/visits/route.ts":"/*\nexport function GET() {\nreturn Response.json({ discount: x });\n}\n*/"
        ])
        let sample = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let detail = try XCTUnwrap(sample.records.first?.1)
        XCTAssertFalse(detail.contains("discount"))
        let sources = await sample.investigate?()
        XCTAssertTrue(sources?.isEmpty == true)
    }

    func testScreenReadRequiresAnActiveBindingAndTheRightHandler() throws {
        let path = "demo/screens/board.tsx"
        let route = "demo/app/api/orders/route.ts"
        let screen = """
        import { useSales } from './use-orders';
        const report = useSales(day);
        const data = report.data;
        """
        let hook = """
        import { shop } from '@/lib/api/shop';
        export function useSales(day: string) {
          return useQuery({queryFn: () => shop.report(day)});
        }
        """
        let get = """
        export function GET() {
          return ok({
            totals: sum(rows)
          });
        }
        """
        func trace(_ view: String, _ module: String, _ handler: String) -> String? {
            let blobs = [path:view, "demo/screens/use-orders.ts":module,route:handler,
                         "demo/lib/api/shop.ts":"export const shop = {\n  report: () => request('get', '/api/orders'),\n}"]
            return ScreenDataTrace.follow(path,files:Array(blobs.keys)) { blobs[$0] }
        }
        XCTAssertNotNil(trace(screen,hook,get))
        for fake in ["otherreport.data", "other.value; // report.data", "other.value; /* report.data */"] {
            XCTAssertNil(trace(screen.replacing("report.data",with:fake),hook,get))
        }
        XCTAssertNil(trace(screen,hook.replacing("queryFn",with:"// queryFn"),get))
        XCTAssertNil(trace(screen,hook,get.replacing("return ok",with:"// return ok")))
        XCTAssertNil(trace(screen,hook,get.replacing("return ok",with:"/* return ok").replacing("});",with:"}); */")))
        XCTAssertNil(trace(screen,hook,"export function GET() {\n  return [];\n}\n" + get.replacing("GET",with:"POST")))
        XCTAssertNil(trace(screen,hook,"export function GET() { return []; }\n" + get.replacing("GET",with:"POST")))
        XCTAssertNil(trace(screen,hook,get.replacing("totals:",with:"private_value:")))
        let other = "export function useSales() { return {}; }\n" + hook.replacing("useSales",with:"useOther")
        XCTAssertNil(trace(screen,other,get))
        XCTAssertNil(trace(screen,hook,get.replacing("return ok",with:"function unused() {\n    return ok")
            .replacing("});",with:"});\n  }\n  return [];")))
    }

    func testLiveFollowsTheScreenReadToItsExistingSource() async throws {
        let component = "demo/features/sales/widgets/report.tsx"
        let url = try fixture(repos[0],files:[
            component:"""
            import { useSales } from '../hooks/use-orders';
            const report = useSales(day);
            const data = report.data;
            """,
            "demo/features/sales/hooks/use-orders.ts":"""
            import { shop } from '@/lib/api/shop';
            export function useSales(day: string) {
              return useQuery({queryFn: () => shop.report(day)});
            }
            """,
            "demo/lib/api/shop.ts":"""
            export const shop = {
              refund: () => request('post', '/api/sales/refund'),
              report: (day: string) => request<Report>('get', '/api/sales/report', day),
            };
            """,
            "demo/app/api/sales/refund/route.ts":"export function POST() {}",
            "demo/app/api/sales/report/route.ts":"""
            export async function GET() {
              const rows = await mockOrders();
              // do not send: private@example.invalid
              return ok({
                by_team: counts(rows),
                totals: sum(rows)
              });
            }
            """
        ],author:"Jamie Blue")
        try (String(contentsOf:url.appendingPathComponent(component),encoding:.utf8) + "\nconst list = data?.items ?? [];")
            .write(to:url.appendingPathComponent(component),atomically:true,encoding:.utf8)
        try git(url,"-c","user.name=Sam Green","-c","user.email=s@example.invalid","commit","-qam","display")
        try git(url,"update-ref","refs/remotes/origin/main","HEAD")
        let result = await WorkEvidence.snapshot(root:root,claim:claim,project:nil,repositories:[repos[0]],live:true)
        let sources = await result.investigate?() ?? []
        let facts = sources.map(\.1).joined()
        for term in ["Existing screen","/api/sales/report","sample","team","totals"] {
            XCTAssertTrue(facts.contains(term), "\(term) missing in \(facts)")
        }
        for term in ["refund","mockOrders","private","do not send","Sam","required"] {
            XCTAssertFalse(facts.contains(term))
        }
    }
}
