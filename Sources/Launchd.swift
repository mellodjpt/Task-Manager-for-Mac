import Foundation
import Security

struct StartupItem: Sendable, Identifiable {
    var id: String
    var name: String
    var publisher: String
    var enabled: Bool
    var runsAtLoad: Bool
    var program: String
    var plist: String
}

struct ServiceItem: Sendable, Identifiable {
    var id: String { (system ? "system/" : "user/") + name }
    var name: String
    var pid: Int32?
    var summary: String
    var system: Bool
    var group: String { system ? L("System") : L("User") }
}

actor Launchd {
    private let domain = "gui/\(getuid())"
    private var publishers: [String: String] = [:]

    func publisher(_ path: String) -> String {
        if let p = publishers[path] { return p }
        var code: SecStaticCode?, info: CFDictionary?, r = ""
        if SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
           SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let certs = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate], let c = certs.first {
            r = (SecCertificateCopySubjectSummary(c) as String?) ?? ""
            if r == "Software Signing" || r.hasPrefix("Apple Mac OS") { r = "Apple Inc." }
            if let colon = r.range(of: ": ") { r = String(r[colon.upperBound...]) }
            if let paren = r.range(of: " (", options: .backwards) { r = String(r[..<paren.lowerBound]) }
        }
        publishers[path] = r
        return r
    }

    func startup() -> [StartupItem] {
        var off: Set<String> = []
        for l in run("/bin/launchctl", ["print-disabled", domain]).out.split(separator: "\n") where l.contains("=> disabled") || l.contains("=> true") {
            let f = l.split(separator: "\"")
            if f.count >= 2 { off.insert(String(f[1])) }
        }
        var out: [StartupItem] = []
        for dir in [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents"] {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".plist") {
                let path = dir + "/" + f
                guard let d = NSDictionary(contentsOfFile: path), let label = d["Label"] as? String else { continue }
                let prog = d["Program"] as? String ?? (d["ProgramArguments"] as? [String])?.first ?? ""
                let app = prog.range(of: ".app/").map { String(prog[..<$0.lowerBound]) }
                let base = ((app ?? prog) as NSString).lastPathComponent
                let keep = d["KeepAlive"] as? Bool ?? (d["KeepAlive"] != nil)
                out.append(StartupItem(id: path, name: base.isEmpty || ["sh", "bash", "open", "zsh"].contains(base) ? label : base,
                                       publisher: prog.isEmpty ? "" : publisher(prog),
                                       enabled: !off.contains(label) && !(d["Disabled"] as? Bool ?? false),
                                       runsAtLoad: (d["RunAtLoad"] as? Bool ?? false) || keep, program: prog, plist: path))
            }
        }
        return out
    }

    func setStartup(_ item: StartupItem, enabled: Bool) -> Bool {
        guard let label = NSDictionary(contentsOfFile: item.plist)?["Label"] as? String else { return false }
        return run("/bin/launchctl", [enabled ? "enable" : "disable", domain + "/" + label]).status == 0
    }

    func services() -> [ServiceItem] {
        var out: [ServiceItem] = []
        for l in run("/bin/launchctl", ["list"]).out.split(separator: "\n").dropFirst() {
            let f = l.split(separator: "\t")
            guard f.count == 3 else { continue }
            out.append(ServiceItem(name: String(f[2]), pid: Int32(f[0]), summary: Self.describe(String(f[2])), system: false))
        }
        var inside = false
        for l in run("/bin/launchctl", ["print", "system"]).out.split(separator: "\n") {
            if l == "\tservices = {" { inside = true; continue }
            if inside && l == "\t}" { break }
            guard inside, let label = l.split(separator: "\t").last.map({ $0.trimmingCharacters(in: .whitespaces) }) else { continue }
            let pid = l.split(whereSeparator: \.isWhitespace).first.flatMap { Int32($0) } ?? 0
            out.append(ServiceItem(name: label, pid: pid > 0 ? pid : nil, summary: Self.describe(label), system: true))
        }
        var seen: Set<String> = []
        return out.filter { seen.insert($0.id).inserted }
    }

    enum Action { case start, stop, restart }

    func perform(_ a: Action, _ s: ServiceItem) -> Bool {
        guard !s.system else { return false }
        let target = domain + "/" + s.name
        let args = switch a {
        case .start: ["kickstart", target]
        case .stop: ["kill", "SIGTERM", target]
        case .restart: ["kickstart", "-k", target]
        }
        return run("/bin/launchctl", args).status == 0
    }

    private static func describe(_ label: String) -> String {
        let parts = label.split(separator: ".")
        if label.hasPrefix("application."), parts.count > 3 { return L("App %@", parts.dropFirst().prefix { Int($0) == nil }.joined(separator: ".")) }
        if label.hasPrefix("com.apple.") { return "Apple " + parts.dropFirst(2).joined(separator: " ") }
        return parts.count > 2 ? parts.dropFirst().joined(separator: " ") : label
    }
}
