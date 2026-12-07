// Swift parity harness: imports AccDB JSON fixtures with the first Swift app's importer and
// prints each report's validation issue ids. Built and run by run.sh.

import Foundation
import SwiftData

@main struct Parity {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let lookupsURL = URL(fileURLWithPath: args[1])
        let lookups = try LookupCatalog.decode(from: Data(contentsOf: lookupsURL))
        var out: [String: Any] = [:]
        for path in args.dropFirst(2) {
            let schema = Schema([Member.self, ReportingSenior.self, ReportFolder.self, SummaryProfile.self, TraitScore.self, Evaluation.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
            let context = ModelContext(container)
            let result = try AccDBImporter.importJSON(from: URL(fileURLWithPath: path), into: context)
            let evals = try context.fetch(FetchDescriptor<Evaluation>())
            var reports: [[String: Any]] = []
            for e in evals {
                let v = FitrepValidator.validate(e, lookups: lookups)
                reports.append([
                    "reportID": e.reportID ?? -1,
                    "lastName": e.member?.lastName ?? "",
                    "issues": v.issues.map { "\($0.severity.rawValue):\($0.id)" }.sorted(),
                ])
            }
            reports.sort { ($0["reportID"] as! Int, $0["lastName"] as! String) < ($1["reportID"] as! Int, $1["lastName"] as! String) }
            out[(path as NSString).lastPathComponent] = ["reports": reports, "imported": result.reportsImported, "skipped": result.skippedReports]
        }
        let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
        print(String(data: data, encoding: .utf8)!)
    }
}
