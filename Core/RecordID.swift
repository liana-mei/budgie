import Foundation

/// A globally unique ID. The type stops an account's ID being used where a category's is needed.
public struct RecordID<Record>: Hashable, Sendable {
    public let uuid: UUID

    public init(_ uuid: UUID = UUID()) { self.uuid = uuid }
}
