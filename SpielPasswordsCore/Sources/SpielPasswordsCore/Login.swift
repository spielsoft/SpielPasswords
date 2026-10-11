/// One user name, password, and info triple on a record. The order of a record's logins is
/// the order the owner set. `info` is free text about the login, such as a former user name.
public struct Login: Codable, Hashable, Sendable {
    public var userName: String
    public var password: String
    public var info: String

    public init(userName: String, password: String, info: String = "") {
        self.userName = userName
        self.password = password
        self.info = info
    }
}

extension Login {
    /// Reads the three fields. A login stored without `info` reads with an empty `info`.
    /// Encoding is the synthesized one, which always writes all three.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userName = try container.decode(String.self, forKey: .userName)
        password = try container.decode(String.self, forKey: .password)
        info = try container.decodeIfPresent(String.self, forKey: .info) ?? ""
    }
}
