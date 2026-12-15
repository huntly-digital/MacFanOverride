import Foundation
import Testing
import CoolingContract

/// An installed helper from an older build must keep understanding the app: the JSON stays byte-identical.
/// Expected strings were captured from the encoder before the contract moved into this package.
@Test func wireFormatIsUnchanged() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    var reply = CoolingReply(state: "confirmed", message: "ok")
    reply.lease = "L1"
    reply.fans = [CoolingFan(index: 0, mode: 1, target: 2000, actual: 1990, minimum: 1200, maximum: 6000)]
    reply.verified = [0]
    reply.qualified = [0, 1]
    reply.manualUnavailable = [1]
    reply.helperBuild = "7"
    reply.waitingForSystemFans = [1]
    reply.pairedControl = true
    reply.failedTargets = [2000, nil]
    reply.failedActual = [nil, 1500]
    reply.systemControlConfirmed = false
    reply.issue = .thermalLimit
    let request = CoolingRequest(version: 2, targets: [2000, nil], lease: "L1")
    #expect(String(decoding: try encoder.encode(request), as: UTF8.self) == #"{"lease":"L1","targets":[2000,null],"version":2}"#)
    let expectedReply = #"{"failedActual":[null,1500],"failedTargets":[2000,null],"#
        + #""fans":[{"actual":1990,"index":0,"maximum":6000,"minimum":1200,"mode":1,"target":2000}],"#
        + #""helperBuild":"7","issue":"thermalLimit","lease":"L1","manualUnavailable":[1],"message":"ok","#
        + #""pairedControl":true,"qualified":[0,1],"state":"confirmed","systemControlConfirmed":false,"#
        + #""verified":[0],"waitingForSystemFans":[1]}"#
    #expect(String(decoding: try encoder.encode(reply), as: UTF8.self) == expectedReply)
}

/// An older app sends no `lowPower`: the helper reads it as "no change wanted".
@Test func requestWithoutLowPowerDecodes() throws {
    let old = try JSONDecoder().decode(CoolingRequest.self, from: Data(#"{"lease":"L1","targets":[2000,null],"version":1}"#.utf8))
    #expect(old.lowPower == nil && old.targets == [2000, nil])
    let wish = CoolingRequest(version: 1, targets: [2000, 2000], lease: nil, lowPower: true)
    let back = try JSONDecoder().decode(CoolingRequest.self, from: try JSONEncoder().encode(wish))
    #expect(back.lowPower == true)
}

/// The helper puts this text into CoolingReply.message; diagnostics and `--helper-status` show it as is.
@Test func failureTextForControlIssueIsAnEnglishSentence() {
    #expect(CoolingFailure.control(.leaseExpired).errorDescription == "The helper lost contact with the app.")
}
