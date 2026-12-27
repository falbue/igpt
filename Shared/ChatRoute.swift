import Foundation

enum ChatRoute: String, CaseIterable {
    case new, scan, temporary, programmer, translator, teacher

    var url: URL { URL(string: "igpt://" + rawValue)! }

    static func parse(_ url: URL) -> Self? {
        guard url.scheme == "igpt", let host = url.host, url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil, url.path.isEmpty else { return nil }
        return Self(rawValue: host)
    }
}
