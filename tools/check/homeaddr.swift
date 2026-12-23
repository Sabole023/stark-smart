import Foundation
// Checks HomeAddr against a message made by the PC program's Go code (made-up token and documentation address).
enum Shared { static let defaults = UserDefaults(suiteName: "homeaddr.check")! }
struct Config { var wakeHost = "", wgConf = "" }
@main struct Check {
    static func main() async {
        precondition(HomeAddr.open("tok-123", "ZtERT6UqSOprV3UlxevqI9+NKxElWTNqfhprxIEWDQ5w2J7h5UQpMMezp0Mw5eS8hLd78P8W") == "203.0.113.7")
        precondition(HomeAddr.open("other", "ZtERT6UqSOprV3UlxevqI9+NKxElWTNqfhprxIEWDQ5w2J7h5UQpMMezp0Mw5eS8hLd78P8W") == nil)
        precondition(HomeAddr.topic("tok-123") == "sl-ba789fbe2fdc74e48807286f2bbca09dce5b186b")
        let c = "[Peer]\nEndpoint = home.example.com:51820\nAllowedIPs = 0.0.0.0/0"
        precondition(HomeAddr.replaceEndpoint(c, with: "203.0.113.7").contains("Endpoint = 203.0.113.7:51820"))
        precondition(HomeAddr.replaceEndpoint(c, with: nil) == c)
        precondition(HomeAddr.name(of: Config(wgConf: c)) == "home.example.com:51820")
        let l = await HomeAddr.resolve("localhost:1")
        precondition(l.contains("127.0.0.1"))
        print("homeaddr ok")
    }
}
