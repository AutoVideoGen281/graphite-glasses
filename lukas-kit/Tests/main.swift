import Foundation

var checks = 0
func check(_ label: String, _ ok: @autoclosure () -> Bool) {
    precondition(ok(), label)
    checks += 1
    print("PASS \(label)")
}

var f = BenchTurnFence()
check("reject turns before link ready", f.begin(id: 1) == nil)
f.linkReady()
let a = f.begin(id: 21)!
check("reject duplicate commit", f.begin(id: 21) == nil)
let w1 = f.reserveWrite(for: a)!
check("only one ATT write outstanding", f.reserveWrite(for: a) == nil)
f.closeTurn()
check("canceled async result rejected", !f.accepts(a))
let b = f.begin(id: 22)!
check("new turn cannot reuse occupied ATT slot", f.reserveWrite(for: b) == nil)
check("canceled write ACK drains the slot", f.acknowledge(w1))
let w2 = f.reserveWrite(for: b)!
check("synthetic duplicate ticket doesn't clear newer write", !f.acknowledge(w1) && f.pending == w2)
f.linkEnded()
check("disconnect invalidates in-flight callbacks", !f.accepts(b) && !f.acknowledge(w2))
f.linkReady()
let c = f.begin(id: 22)!
let w3 = f.reserveWrite(for: c)!
check("reused wire ID after reconnect gets a new local token", c != b && f.accepts(c) && !f.accepts(b))
check("old connection ACK can't complete new write", !f.acknowledge(w2) && f.pending == w3)
check("current ACK can complete current write", f.acknowledge(w3))
f.closeTurn()
check("same-link previous frames cannot reopen a closed turn", f.begin(id: 21) == nil && f.begin(id: 22) == nil)
f.linkEnded(); f.linkReady()
_ = f.begin(id: UInt32.max); f.closeTurn()
check("accept firmware wrap to one, reject reserved zero", f.begin(id: 0) == nil && f.begin(id: 1) != nil)

var life = BenchLinkGate()
check("a notification cannot make an idle link ready", !life.advance(from: .subscribing, to: .ready))
check("ordered discovery opens the first link",
      life.advance(from: .idle, to: .opening) &&
      life.advance(from: .opening, to: .services) &&
      life.advance(from: .services, to: .characteristics))
check("duplicate service callback cannot restart discovery", !life.advance(from: .services, to: .characteristics))
check("characteristics advance to subscription", life.advance(from: .characteristics, to: .subscribing))
check("failed subscription retires before a late callback", life.retire() && !life.advance(from: .subscribing, to: .ready))
check("retiring link blocks repeat retire and fresh connect", !life.retire() && !life.advance(from: .idle, to: .opening))
life.terminal()
check("terminal disconnect allows fresh discovery and subscription",
      life.advance(from: .idle, to: .opening) &&
      life.advance(from: .opening, to: .services) &&
      life.advance(from: .services, to: .characteristics) &&
      life.advance(from: .characteristics, to: .subscribing) &&
      life.advance(from: .subscribing, to: .ready))
check("duplicate notification-success cannot reset live link", !life.advance(from: .subscribing, to: .ready))
check("ready link can retire without accepting new work", life.retire() && !life.advance(from: .idle, to: .opening))

var newInstance = BenchRecoveryGate(requireInitialBoot: true)
check("fresh adapter instance defaults to parked until bench boot confirmation", newInstance.beginSetup() == nil)
check("first attempt can proceed after separate cold-boot confirmation",
      newInstance.observedReset(UUID(), localCleanupComplete: true, radioReady: true) &&
      newInstance.beginSetup() != nil)
var ownership = BenchLinkGate()
check("idle cannot issue a connection without explicit setup", !ownership.mayIssueFreshConnect(localStateDown: true))
_ = ownership.advance(from: .idle, to: .opening)
check("opening rejects an inherited or transitioning link", !ownership.mayIssueFreshConnect(localStateDown: false))
check("opening may issue its own connect only from local down", ownership.mayIssueFreshConnect(localStateDown: true))
_ = ownership.advance(from: .opening, to: .services)
check("an already-started link cannot issue a duplicate connect", !ownership.mayIssueFreshConnect(localStateDown: true))
var recovery = BenchRecoveryGate()
let setup1 = recovery.beginSetup()!
check("only one Bluetooth setup attempt at a time", recovery.beginSetup() == nil)
check("current setup timer recognized", recovery.isCurrentSetup(setup1))
recovery.endSetup()
let setup2 = recovery.beginSetup()!
check("new setup attempt rejects old timer", setup2 != setup1 && !recovery.isCurrentSetup(setup1))
recovery.uncertainTermination()
check("uncertain termination cancels setup and parks connect",
      recovery.resetRequired && !recovery.isCurrentSetup(setup2) && recovery.beginSetup() == nil)
recovery.endSetup()
check("local teardown or radio toggles do not clear the park", recovery.resetRequired && recovery.beginSetup() == nil)
let boot1 = UUID(), boot2 = UUID()
check("operator cannot rearm before local disconnect", !recovery.observedReset(boot1, localCleanupComplete: false, radioReady: true))
check("operator cannot rearm without ready Bluetooth", !recovery.observedReset(boot1, localCleanupComplete: true, radioReady: false))
check("failed confirmation did not consume the fresh boot record", recovery.observedReset(boot1, localCleanupComplete: true, radioReady: true))
check("rearm alone does not reconnect", recovery.setupToken == nil && !recovery.resetRequired)
check("explicit connect works after rearm", recovery.beginSetup() != nil)
recovery.uncertainTermination()
check("a previous reset record cannot rearm a new fault", !recovery.observedReset(boot1, localCleanupComplete: true, radioReady: true))
check("a second independently observed boot permits manual recovery",
      recovery.observedReset(boot2, localCleanupComplete: true, radioReady: true))
check("idle confirmation outside a fault cannot change the transport", !recovery.observedReset(UUID(), localCleanupComplete: true, radioReady: true))
check("normal setup cleanup never parks the healthy connection", recovery.beginSetup() != nil)
recovery.endSetup()
check("normal clean connection can be tried again", recovery.beginSetup() != nil && !recovery.resetRequired)

let pcm = try Data(contentsOf: URL(fileURLWithPath: "Sources/ptt_test_reply_16k.pcm"))
let bytes = Array(pcm)
let samples = stride(from: 0, to: bytes.count, by: 2).map {
    Int16(bitPattern: UInt16(bytes[$0]) | (UInt16(bytes[$0+1]) << 8))
}
let frames = G4.encode(samples, id: 22)
check("real fixture fits existing codec frame count", frames.count == 166)
check("all frames match A8 wire size, CRC, turn and sequence", frames.enumerated().allSatisfy { x in
    guard let frame = G4.Frame(x.element) else { return false }
    return x.element.count == 97 && frame.kind == 3 && frame.id == 22 && frame.k == x.offset && frame.n == frames.count
})
var input = G4.Input(id: 22)
let end = G4.Frame(G4.packet(10, 22, 1))!
let blank = [UInt8](repeating: 0, count: 83)
check("missing input produces a 97-byte repair request", G4.Frame(input.ingest(end)!)?.kind == 11)
_ = input.ingest(G4.Frame(G4.packet(1,22,0,0,blank))!)
check("repaired input is accepted without wire changes", G4.Frame(input.ingest(end)!)?.kind == 13 && input.accepted)
print("\(checks) state and wire checks passed")
if CommandLine.arguments.count == 2 {
    try frames.reduce(into: Data(), { $0.append($1) }).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
