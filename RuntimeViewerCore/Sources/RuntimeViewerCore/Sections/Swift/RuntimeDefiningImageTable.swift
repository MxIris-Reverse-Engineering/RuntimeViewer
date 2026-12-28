/// Which image stands for a name that several images define, by the name.
///
/// The image that registers a name first stands for it; the ones registering
/// it later are kept in their order, and the next of them takes over once the
/// first image's entries are removed. An image loses its entries whenever its
/// index is dropped — preparing an image for search does that to a dependency
/// — while the others stay indexed and still define the name (codebase audit
/// CA.51).
///
/// Nearly every name has one definition, so the later ones live in a table of
/// their own rather than in an array for each name, and an entry says itself
/// which image it is of rather than have the path stored beside it.
struct RuntimeDefiningImageTable<Entry> {
    private let imagePath: @Sendable (Entry) -> String

    private var entryByName: [String: Entry] = [:]

    private var laterEntriesByName: [String: [Entry]] = [:]

    /// - Parameter imagePath: The path of the image an entry is of.
    init(imagePath: @escaping @Sendable (Entry) -> String) {
        self.imagePath = imagePath
    }

    /// What the image standing for `name` registered; `nil` when no indexed
    /// image defines it.
    subscript(name: String) -> Entry? {
        entryByName[name]
    }

    /// Adds an image's definition of `name`. An image has one: registering
    /// another for it changes nothing.
    mutating func register(_ entry: Entry, for name: String) {
        guard let standingEntry = entryByName[name] else {
            entryByName[name] = entry
            return
        }
        let entryImagePath = imagePath(entry)
        guard imagePath(standingEntry) != entryImagePath,
              laterEntriesByName[name]?.contains(where: { imagePath($0) == entryImagePath }) != true
        else { return }
        laterEntriesByName[name, default: []].append(entry)
    }

    /// Forgets every entry of the image at `removedImagePath`, with what the
    /// entries keep alive.
    mutating func removeEntries(ofImageAt removedImagePath: String) {
        laterEntriesByName = laterEntriesByName.compactMapValues { entries in
            let remainingEntries = entries.filter { imagePath($0) != removedImagePath }
            return remainingEntries.isEmpty ? nil : remainingEntries
        }
        let vacatedNames = entryByName.compactMap { name, entry in
            imagePath(entry) == removedImagePath ? name : nil
        }
        for name in vacatedNames {
            guard var successors = laterEntriesByName.removeValue(forKey: name) else {
                entryByName[name] = nil
                continue
            }
            entryByName[name] = successors.removeFirst()
            if !successors.isEmpty {
                laterEntriesByName[name] = successors
            }
        }
    }

    mutating func removeAll() {
        entryByName.removeAll()
        laterEntriesByName.removeAll()
    }
}
