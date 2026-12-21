import CryptoKit
import Foundation

// One plan across tasks, filters and providers. An edit can bridge two formerly separate groups.
struct DatasetSplit {
  var assignments = [UUID: DatasetUse]()
  var blocked = Set<UUID>()
  var changes = [Example]()

  init(_ catalog: DatasetCatalog) {
    let rows = catalog.examples
    var keys = [Set<Data>]()
    var owner = [Data: Int]()
    var parent = Array(rows.indices)
    func root(_ index: Int) -> Int {
      var i = index
      while parent[i] != i {
        parent[i] = parent[parent[i]]
        i = parent[i]
      }
      return i
    }
    func digest(_ value: String) -> Data { Data(SHA256.hash(data: Data(value.utf8))) }
    for (i, row) in rows.enumerated() {
      var group = row.splitKeys ?? []
      if row.use != .excluded || row.frozenSplit != nil {
        for source in row.sourceKeys { group.insert(digest("text:" + source)) }
        if let speaker = row.speaker?.datasetKey, !speaker.isEmpty {
          group.insert(digest("speaker:" + speaker))
        }
        if let clip = catalog.clips[row.id], !clip.checksum.isEmpty {
          group.insert(digest("audio:" + clip.checksum.base64EncodedString()))
        }
      }
      keys.append(group)
      for key in group {
        if let other = owner[key] {
          let a = root(i)
          let b = root(other)
          parent[max(a, b)] = min(a, b)
        } else {
          owner[key] = i
        }
      }
    }

    let groups = Dictionary(grouping: rows.indices, by: root)
    var automatic = [[Int]]()
    var total = 0
    var held = 0
    func assign(_ group: [Int], _ use: DatasetUse) {
      total += 1
      if use == .evaluation { held += 1 }
      for i in group {
        var row = rows[i]
        guard row.use != .excluded else { continue }
        if let explicit = row.allocation, explicit != use {
          blocked.insert(row.id)
          continue
        }
        assignments[row.id] = use
        if row.frozenSplit != use || row.splitKeys != keys[i] {
          row.frozenSplit = use
          row.splitKeys = keys[i]
          changes.append(row)
        }
      }
    }
    for group in groups.values {
      let locks = Set(group.compactMap { rows[$0].frozenSplit })
      let manual = Set(group.compactMap { rows[$0].allocation })
      guard group.contains(where: { rows[$0].use != .excluded }) else { continue }
      if locks.count > 1 || (locks.contains(.training) && manual.contains(.evaluation)) {
        blocked.formUnion(group.map { rows[$0].id })
      } else if locks.contains(.evaluation) || manual.contains(.evaluation) {
        assign(group, .evaluation)
      } else if locks.contains(.training) || manual.contains(.training) {
        assign(group, .training)
      } else {
        automatic.append(group)
      }
    }
    // A reproducible order independent of the SQLite query and of the requested export.
    let ordered = automatic.map { group in
      (group.map { rows[$0].id.uuidString }.min()!, group)
    }.sorted { $0.0 < $1.0 }
    for (_, group) in ordered {
      assign(group, held < (total + 3) / 5 ? .evaluation : .training)
    }
  }
}
