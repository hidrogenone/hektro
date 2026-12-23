import Foundation

/// One array element that may fail to decode (a record written by a newer Hektro). A decoded element
/// lands in `value`; an element that fails keeps its raw JSON in `raw`, so the next save writes it back
/// instead of erasing it from disk.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    let raw: JSONValue?

    init(from decoder: Decoder) throws {
        if let decoded = try? T(from: decoder) {
            value = decoded
            raw = nil
        } else {
            value = nil
            raw = try? JSONValue(from: decoder)
        }
    }
}

extension KeyedDecodingContainer where Key == DynamicKey {
    /// `[T]` under `key` (empty when absent). Elements that do not decode are skipped and their raw JSON
    /// is appended to `unreadable`, so the caller can write them back on save.
    func lossyArray<T: Decodable>(_ type: T.Type, forKey key: String, unreadable: inout [JSONValue]) throws -> [T] {
        guard let items = try decodeIfPresent([Lossy<T>].self, forKey: DynamicKey(key)) else { return [] }
        unreadable += items.compactMap(\.raw)
        return items.compactMap(\.value)
    }
}
