import Foundation
import Darwin

private let executable = "/Applications/TelevyBackup.app/Contents/Library/LoginItems/TelevyBackup Snapshot Access.app/Contents/MacOS/televybackup-snapshot-access"
private let service = "gui/501/com.ivan.televybackup.snapshot-access"
private let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
private var lockURL: URL { fixtureRoot.appendingPathComponent("registration.lock") }
private func job(_ pid: Int32?, program: String = executable) -> SnapshotAccessLaunchAgent.CommandResult {
    .init(status: 0, output: "program = \(program)\n" + (pid.map { "pid = \($0)\n" } ?? ""))
}

private func check(
    initial: SnapshotAccessLaunchAgent.CommandResult,
    current: Bool = false,
    second: SnapshotAccessLaunchAgent.CommandResult? = nil,
    prepare: () throws -> Void = {},
    bootstrapSucceeds: Bool = true,
    expectedKickstart: [String]? = nil,
    expectedFailure: Bool = false
) {
    var commands: [[String]] = []
    var probes = 0
    var prepared = false
    var failed = false
    do {
        try SnapshotAccessLaunchAgent.register(
            service: service, domain: "gui/501", plistPath: "/fixture/agent.plist", executablePath: executable,
            lockURL: lockURL,
            run: { args in
                commands.append(args)
                if args.first == "print" {
                    probes += 1
                    return probes == 1 ? initial : (second ?? initial)
                }
                if args.first == "bootstrap" && !bootstrapSucceeds {
                    return .init(status: 5, output: "Bootstrap failed: 5: Input/output error")
                }
                return .init(status: 0, output: "")
            },
            isCurrent: { _ in current },
            prepareRestart: { prepared = true; try prepare() }
        )
    } catch { failed = true }
    precondition(failed == expectedFailure, "unexpected registration verdict")
    precondition(commands.first(where: { $0.first == "kickstart" }) == expectedKickstart, "unexpected service restart")
    if current || initial.output.contains("/foreign/") { precondition(!prepared) }
}

@main enum SnapshotAccessLaunchAgentTestsMain {
    static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--contend" {
            do {
                try SnapshotAccessLaunchAgent.register(
                    service: service, domain: "gui/501", plistPath: "/fixture/agent.plist", executablePath: executable,
                    lockURL: URL(fileURLWithPath: CommandLine.arguments[2]),
                    run: { _ in preconditionFailure("contending process inspected the service") },
                    isCurrent: { _ in false }, prepareRestart: {}
                )
                preconditionFailure("contending process acquired the registration lock")
            } catch {
                precondition(error.localizedDescription.contains("already in progress"))
            }
            return
        }
        try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        // Ad-hoc jobs have no parent bundle metadata. Actual runtime identity decides.
        check(initial: job(42), expectedKickstart: ["kickstart", "-k", service])
        check(initial: job(42), current: true)
        check(initial: job(nil), expectedKickstart: ["kickstart", service])
        check(initial: .init(status: 113, output: "Could not find service"))
        // A duplicate bootstrap error 5 is recoverable only after inspecting the job.
        check(initial: .init(status: 113, output: "missing"), second: job(42),
              bootstrapSucceeds: false, expectedKickstart: ["kickstart", "-k", service])
        check(initial: .init(status: 113, output: "missing"), bootstrapSucceeds: false, expectedFailure: true)
        check(initial: job(42, program: "/foreign/access"), expectedFailure: true)
        check(initial: job(42), second: job(43), expectedFailure: true)
        // A second application process cannot inspect/restart while the first owns
        // the entire inspect/prepare/recheck/kickstart sequence.
        check(initial: job(42), prepare: {
            let contender = Process()
            contender.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            contender.arguments = ["--contend", lockURL.path]
            try contender.run()
            contender.waitUntilExit()
            precondition(contender.terminationStatus == 0)
        }, expectedKickstart: ["kickstart", "-k", service])
        check(initial: job(43), current: true) // The lock is released after success.
        for status in [
            SnapshotAccessRestartStatus(serviceReachable: true, activeLeases: 1, pendingCleanup: 0),
            SnapshotAccessRestartStatus(serviceReachable: true, activeLeases: 0, pendingCleanup: 1),
            SnapshotAccessRestartStatus(serviceReachable: false, activeLeases: 0, pendingCleanup: 0),
            SnapshotAccessRestartStatus(serviceReachable: true, activeLeases: nil, pendingCleanup: 0),
        ] {
            check(initial: job(42), prepare: { try status.requireIdle() }, expectedFailure: true)
        }
        check(initial: job(43), current: true) // The lock is released after failure.
        try FileManager.default.removeItem(at: lockURL)
        let target = fixtureRoot.appendingPathComponent("foreign-lock")
        try Data().write(to: target)
        try FileManager.default.createSymbolicLink(at: lockURL, withDestinationURL: target)
        check(initial: job(42), expectedFailure: true)
        try SnapshotAccessRestartStatus(serviceReachable: true, activeLeases: 0, pendingCleanup: 0).requireIdle()
        // launchd refuses a quarantined plist with EIO; staging must produce a clean file.
        let quarantinedSource = fixtureRoot.appendingPathComponent("quarantined-agent.plist")
        let stagedPlist = fixtureRoot.appendingPathComponent("staged/snapshot-access-agent.plist")
        let plistBytes = Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>".utf8)
        try plistBytes.write(to: quarantinedSource)
        let quarantine = "0181;00000000;;00000000-0000-0000-0000-000000000000"
        precondition(setxattr(
            quarantinedSource.path, "com.apple.quarantine",
            quarantine, strlen(quarantine), 0, 0
        ) == 0, "test fixture quarantine attribute could not be set")
        try SnapshotAccessLaunchAgent.stagePlist(source: quarantinedSource, destination: stagedPlist)
        let stagedBytes = try Data(contentsOf: stagedPlist)
        precondition(stagedBytes == plistBytes, "staged plist changed the agent definition")
        precondition(
            getxattr(stagedPlist.path, "com.apple.quarantine", nil, 0, 0, 0) == -1 && errno == ENOATTR,
            "staged plist inherited quarantine and launchd would reject it"
        )
        // Re-registration must replace a previously quarantined staged file.
        precondition(setxattr(
            stagedPlist.path, "com.apple.quarantine",
            quarantine, strlen(quarantine), 0, 0
        ) == 0)
        try SnapshotAccessLaunchAgent.stagePlist(source: quarantinedSource, destination: stagedPlist)
        precondition(
            getxattr(stagedPlist.path, "com.apple.quarantine", nil, 0, 0, 0) == -1 && errno == ENOATTR,
            "staged plist replacement retained quarantine and launchd would reject it"
        )
        let stagedAttributes = try FileManager.default.attributesOfItem(atPath: stagedPlist.path)
        precondition(
            (stagedAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o644,
            "staged plist is not readable by launchd"
        )
        print("OK: SnapshotAccessLaunchAgentTests")
    }
}
