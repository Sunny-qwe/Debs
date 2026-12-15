import Foundation

@main
struct DebTest {
    static func main() throws {
    // Args: input.deb output.deb — unpack, verify control, repack.
    let args = CommandLine.arguments
    guard args.count == 3 else { fatalError("usage: deb_test in.deb out.deb") }
    let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let unpacked = try DebArchive.unpack(data)
    let control = unpacked.control.first { $0.path.hasSuffix("control") }
    precondition(control != nil, "control missing")
    let text = String(decoding: control!.data, as: UTF8.self)
    precondition(text.contains("Package: com.example.test"), "control content wrong: \(text)")
    precondition(unpacked.data.contains { $0.path.contains("Tweak.dylib") }, "data file missing")
    let repacked = try DebArchive.repack(control: unpacked.control, data: unpacked.data)
    try repacked.write(to: URL(fileURLWithPath: args[2]))
    // Re-unpack our own output to prove round-trip.
    let again = try DebArchive.unpack(repacked)
    precondition(again.data.count == unpacked.data.count)
    print("deb round-trip OK: control=\(unpacked.control.count) data=\(unpacked.data.count) repacked=\(repacked.count)B")
    }
}
