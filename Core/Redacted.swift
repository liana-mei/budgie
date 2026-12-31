/// Hides a value's contents when it is printed, logged or put in an error message.
/// Everything that holds an amount or a name uses this, so a stray `print` can't leak one.
public protocol Redacted: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

extension Redacted {
    public var description: String { "\(Self.self)(hidden)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}
