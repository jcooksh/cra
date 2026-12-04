import FoundationNetworking

// Raw values match Darwin's HTTPCookie API. The same property dictionary
// carries the policy when Cra transfers a cookie between its rendering engines.
enum HTTPCookieStringPolicy: String {
    case sameSiteStrict = "strict"
    case sameSiteLax = "lax"
}

extension HTTPCookiePropertyKey {
    static let sameSitePolicy = HTTPCookiePropertyKey("SameSite")
}
