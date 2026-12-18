import Foundation
import RewarpCore

// rewarp-cli convert <in> <new name> <out folder>   one conversion, the input stays as it is
let a = CommandLine.arguments
guard a.count == 5, a[1] == "convert", let name = ParsedName(a[3]), let to = name.format else { print("usage: rewarp-cli convert <in> <new name> <out folder>"); exit(2) }
let input = URL(fileURLWithPath: a[2]), output = URL(fileURLWithPath: a[4]).appendingPathComponent(name.cleanName)
guard let from = Sniffer.format(of: input) ?? Format(ext: input.pathExtension) else { print("unknown format"); exit(1) }
func size(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
let t = Date()
do {
    _ = try await Converter.convert(input, from: from, to: to, mods: name.modifiers, output: output) { _ in }
    print(String(format: "%@ -> %@  %d -> %d bytes  %.2f s", from.rawValue, to.rawValue, size(input), size(output), Date().timeIntervalSince(t)))
} catch { print("error: \(error)"); exit(1) }
