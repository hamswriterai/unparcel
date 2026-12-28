import Combine
import Foundation

@main
@MainActor struct QueueTests {
    static func main() async throws {
        setlocale(LC_CTYPE, "UTF-8")
        let suite = "app.unparcel.tests." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: preferences)
        model.showInFinder = false
        precondition(!AppModel(defaults: preferences).showInFinder)
        let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let names = ["sample.zip", "invalid.zip", "legacy.rar", "modern.rar", "sample.7z"]
        let urls = names.map { input.appendingPathComponent($0) }
        model.enqueue(Array(urls.prefix(2)))
        model.enqueue(Array(urls.dropFirst(2)))
        precondition(model.current == urls[0])
        for await current in model.$current.values {
            if current == nil { break }
        }
        precondition(model.results.map(\.name) == names)
        precondition(model.outputs.count == 4 && model.results[1].message != nil)
        for output in model.outputs {
            let actual = try Data(contentsOf: output.appendingPathComponent("hello.txt"))
            precondition(actual == Data("Hello from Unparcel!\n".utf8))
        }
        let selection = ["Family.part2.rar", "Family.part1.rar", "Family.part3.rar",
                         "Classic.r01", "Classic.rar", "Classic.r00",
                         "Travel.7z.001", "Travel.7z.002", "Travel.7z.003"]
        model.enqueue(selection.map { input.appendingPathComponent($0) })
        precondition(model.pending.count == 2)
        for await current in model.$current.values {
            if current == nil { break }
        }
        precondition(model.outputs.map(\.lastPathComponent) == ["Family", "Classic", "Travel"])
        model.enqueue(urls)
        model.cancel()
        for await current in model.$current.values {
            if current == nil { break }
        }
        precondition(model.results.count == 1 && model.outputs.isEmpty && model.pending.isEmpty)
        print("Queue, mixed results, preference and cancellation checks passed.")
    }
}
