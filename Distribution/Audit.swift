// Audit the mounted, read-only release image before promoting it to Release/.
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let files = FileManager.default
let contents = "Hanasou!.app/Contents/"
let resources = contents + "Resources/"

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("Distribution audit failed: \(message)\n".utf8))
  exit(1)
}

var originals = [
  ".VolumeIcon.icns": "Resources/AppIcon.icns",
  "Installation Guide.pdf": "Distribution/Hanasou-Installation.pdf",
  contents + "Info.plist": "Info.plist",
  resources + "Hanasou-LICENSE.txt": "LICENSE",
  resources + "WhisperKit-LICENSE.txt": "Vendor/WhisperKit/LICENSE",
  resources + "WhisperKit-NOTICES.txt": "Vendor/WhisperKit/NOTICES",
]
for name in ["AppIcon.icns", "speech-models.json"] {
  originals[resources + name] = "Resources/" + name
}
for language in ["en", "id"] {
  for name in ["InfoPlist", "Localizable"] {
    let path = "\(language).lproj/\(name).strings"
    originals[resources + path] = "Resources/" + path
  }
}

var expected = Set(originals.keys).union([
  ".DS_Store", ".background/installer.tiff", contents + "MacOS/Hanasou",
  contents + "_CodeSignature/CodeResources", "Applications",
])
let markers = ["/Users/", "Users:", "/private/var/folders/", NSHomeDirectory(),
               files.currentDirectoryPath, NSUserName(), NSFullUserName()]
  .filter { $0.count > 3 }
  .flatMap { text in
    [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].compactMap { text.data(using: $0) }
  }
guard let entries = files.enumerator(atPath: root.path) else { fail("Cannot list volume") }
for case let path as String in entries {
  let url = root.appendingPathComponent(path)
  let type = try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
  if type == .typeDirectory { continue }
  guard expected.remove(path) != nil else { fail("Unexpected file or link") }
  if path == "Applications" {
    guard type == .typeSymbolicLink, try files.destinationOfSymbolicLink(atPath: url.path) == "/Applications"
    else { fail("Invalid Applications shortcut") }
    continue
  }
  guard type == .typeRegular else { fail("Unexpected file type") }
  let data = try Data(contentsOf: url)
  if let source = originals[path], try Data(contentsOf: URL(fileURLWithPath: source)) != data {
    fail("Source mismatch in \(path)")
  }
  if markers.contains(where: { data.range(of: $0) != nil }) {
    fail("Local account or path marker in \(path)")
  }
}
guard expected.isEmpty else { fail("Missing expected files") }
print("Passed volume inventory, resource and license comparison, and local path checks")
