import Foundation

@main enum UpdateCheck {
  static func reject(_ operation: () throws -> Void) {
    do {
      try operation()
      fatalError("Invalid update accepted")
    } catch {}
  }

  static func main() async {
    do { try await check() }
    catch { print("Update check failed:", error); exit(1) }
  }

  static func check() async throws {
    let files = CommandLine.arguments
    let directory = URL(fileURLWithPath: files[1], isDirectory: true)
    let feed = try Data(contentsOf: directory.appendingPathComponent("latest.json"))
    let r = try AstraCueRelease.read(feed)
    let zip = try Data(contentsOf: directory.appendingPathComponent(r.archive.lastPathComponent))
    try r.verify(zip)
    if files.contains("--live") || files.contains("--local") {
      func endpoint(_ url: URL) -> URL {
        guard files.contains("--local"), let port = UInt16(files.last!) else { return url }
        return URL(string: "http://127.0.0.1:\(port)")!.appendingPathComponent(url.path)
      }
      let remote = try await AppUpdate.fetch(
        endpoint(AstraCueRelease.origin.appendingPathComponent("latest.json")), limit: 131072)
      guard remote == feed else { throw UpdateFailure("Published feed mismatch") }
      let live = try AstraCueRelease.read(remote)
      try live.verify(try await AppUpdate.fetch(endpoint(live.archive), limit: live.size))
      let image = try await AppUpdate.fetch(endpoint(live.dmg), limit: AstraCueRelease.limit)
      guard
        try Data(contentsOf: directory.appendingPathComponent(live.dmg.lastPathComponent)) == image
      else { throw UpdateFailure("Published disk image mismatch") }
      print("PASS downloaded feed, ZIP and DMG")
      return
    }
    var object = try JSONSerialization.jsonObject(with: feed) as! [String: String]
    object["signature"] = Data(repeating: 0, count: 64).base64EncodedString()
    reject { _ = try AstraCueRelease.read(JSONSerialization.data(withJSONObject: object)) }
    var altered = zip
    altered[0] ^= 1
    reject { try r.verify(altered) }
    let target = URL(fileURLWithPath: files[2], isDirectory: true)
    let current = Int(try r.info(target)["CFBundleVersion"] as! String)!
    precondition(current < r.build)
    reject { try r.install(zip, over: target, current: r.build, restart: false) }
    reject { try r.install(altered, over: target, current: current, restart: false) }
    try r.install(zip, over: target, current: current, restart: false)
    let installed = try r.info(target)
    precondition(installed["CFBundleVersion"] as? String == String(r.build))
    reject { try r.install(zip, over: target, current: current, restart: false) }
    print("PASS signature, corruption, version guards and atomic swap to", r.version)
  }
}
