/// One user name and password pair on a record. The order of a record's logins is the
/// order the owner set.
public struct Login: Codable, Hashable, Sendable {
    public var userName: String
    public var password: String

    public init(userName: String, password: String) {
        self.userName = userName
        self.password = password
    }
}
