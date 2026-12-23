import Foundation

struct SchedStatus: Decodable {
    var enabled: Bool?
    var pendingAction: String?
    var pendingAt: Int64?
    var pendingWhy: String?
    var nextStart: Int64?
    var nextEnd: Int64?
}

/// Subset of the PC agent's /api/status.
struct AgentStatus: Decodable {
    var name: String
    var version: String
    var os: String?
    var serverTime: Int64?
    var bootTime: Int64?
    var sessionStart: Int64?
    var uptimeSec: Int64?
    var ip: String?
    var mac: String?
    var schedule: SchedStatus?
    var publicIp: String?
    var ddnsOk: Bool?
}

struct PairResult: Decodable {
    var token: String
    var name: String
    var mac: String?
    var ip: String?
    var port: Int?
    var version: String?
    var certSha256: String?
    var ntfyTopic: String?
}

struct AgentError: LocalizedError {
    var code: Int
    var message: String
    var errorDescription: String? { message }
}
