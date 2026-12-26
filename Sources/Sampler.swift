@preconcurrency import Darwin
import Foundation
import IOKit
import SystemConfiguration

// MARK: - Types

struct ProcInfo: Sendable, Identifiable {
    var pid: Int32
    var ppid: Int32
    var uid: UInt32
    var user: String
    var name: String
    var path: String
    var start: Int            // microseconds; together with the pid it identifies the process unambiguously
    var responsible: Int32
    var translated: Bool
    var stopped: Bool
    var cpu = 0.0             // % of total capacity
    var cpuTime = 0.0         // seconds
    var cpuDelta = 0.0
    var mem: UInt64 = 0
    var threads: Int?
    var handles: Int?
    var disk = 0.0            // bytes/s
    var net = 0.0             // bytes/s
    var netIn = 0.0           // bytes since the last sample
    var netOut = 0.0
    var gpu = 0.0
    var efficiency = false
    var id: Int32 { pid }
    var isSystem: Bool {
        path.isEmpty || path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/")
            || path.hasPrefix("/usr/sbin/") || path.hasPrefix("/usr/bin/")
            || path.hasPrefix("/sbin/") || path.hasPrefix("/bin/")
    }
}

struct DiskInfo: Sendable, Identifiable {
    var id: String            // disk0
    var model: String
    var volume: String
    var size: UInt64
    var ssd: Bool
    var isSystem: Bool
    var active = 0.0
    var read = 0.0
    var write = 0.0
    var latency = 0.0         // ms per operation
}

struct NetInfo: Sendable, Identifiable {
    var id: String            // en0
    var name: String
    var wifi: Bool
    var ipv4: String
    var ipv6: String
    var linkSpeed: UInt64
    var rx = 0.0
    var tx = 0.0
}

struct GPUInfo: Sendable {
    var name = "GPU"
    var cores = 0
    var device = 0.0
    // Intel and AMD drivers do not report these.
    var renderer: Double?
    var tiler: Double?
    var memory: UInt64?
    var perProcess = false    // only Apple GPUs report the time used by each process
    var builtIn: Bool { name.hasPrefix("Apple") || name.hasPrefix("Intel") }
}

struct MemInfo: Sendable {
    var total: UInt64 = 0
    var used: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var available: UInt64 { total > used ? total - used : 0 }
}

struct Snapshot: Sendable {
    var elapsed = 1.0
    var cpu = 0.0
    var cores: [Double] = []
    var ghz: Double?
    var mem = MemInfo()
    var disks: [DiskInfo] = []
    var nets: [NetInfo] = []
    var gpu: GPUInfo?
    var procs: [ProcInfo] = []
    var threads = 0
    var handles = 0
}

/// True on Apple silicon, also when the Intel half of the app is running under Rosetta.
let appleSilicon = sysInt("hw.optional.arm64") == 1

struct HostInfo: Sendable {
    let cpuName = sysString("machdep.cpu.brand_string")
    let logical = sysInt("hw.logicalcpu")
    let physical = sysInt("hw.physicalcpu")
    let sockets = max(1, sysInt("hw.packages"))
    let pCores = sysInt("hw.perflevel0.physicalcpu")
    let eCores = sysInt("hw.perflevel1.physicalcpu")
    let virtualization = sysInt("kern.hv_support") == 1
    let l1: Int = {
        let p = sysInt("hw.perflevel0.physicalcpu"), e = sysInt("hw.perflevel1.physicalcpu")
        if p > 0 {
            return p * (sysInt("hw.perflevel0.l1icachesize") + sysInt("hw.perflevel0.l1dcachesize"))
                + e * (sysInt("hw.perflevel1.l1icachesize") + sysInt("hw.perflevel1.l1dcachesize"))
        }
        return sysInt("hw.physicalcpu") * (sysInt("hw.l1icachesize") + sysInt("hw.l1dcachesize"))
    }()
    let l2: Int = {
        func level(_ n: Int) -> Int {
            let per = sysInt("hw.perflevel\(n).cpusperl2"), c = sysInt("hw.perflevel\(n).logicalcpu")      // cpusperl2 counts logical CPUs
            return per > 0 ? Int((Double(c) / Double(per)).rounded(.up)) * sysInt("hw.perflevel\(n).l2cachesize") : 0
        }
        let sum = level(0) + level(1)
        return sum > 0 ? sum : sysInt("hw.l2cachesize") * sysInt("hw.physicalcpu")
    }()
    let l3 = sysInt("hw.l3cachesize")
    let maxGHz: Double? = {
        let hz = sysInt("hw.cpufrequency_max")            // Rosetta makes this one up
        if hz > 0 && !appleSilicon { return Double(hz) / 1e9 }
        return SpeedMeter.table("voltage-states5-sram").max()
    }()
    let boot: Date = {
        var tv = timeval(); var n = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &tv, &n, nil, 0)
        return Date(timeIntervalSince1970: Double(tv.tv_sec))
    }()
}

// MARK: - Helpers

func sysInt(_ name: String) -> Int {
    var v: Int64 = 0; var n = MemoryLayout<Int64>.size
    // Some values are 32-bit; both architectures are little-endian, so the low half is enough.
    return sysctlbyname(name, &v, &n, nil, 0) == 0 ? Int(v) : 0
}

func sysString(_ name: String) -> String {
    var n = 0
    guard sysctlbyname(name, nil, &n, nil, 0) == 0, n > 0 else { return "" }
    var b = [CChar](repeating: 0, count: n)
    sysctlbyname(name, &b, &n, nil, 0)
    return cString(b)
}

func cString(_ b: [CChar]) -> String {
    String(decoding: b.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

/// Runs a system tool (without a shell) and returns its output.
@discardableResult
func run(_ tool: String, _ args: [String]) -> (status: Int32, out: String) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "") }
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: d, as: UTF8.self))
}

func ioProps(_ e: io_registry_entry_t) -> [String: Any] {
    var p: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(e, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
    return (p?.takeRetainedValue() as? [String: Any]) ?? [:]
}

func ioEach(_ cls: String, _ body: (io_registry_entry_t) -> Void) {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &it) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(it) }
    while case let e = IOIteratorNext(it), e != 0 { body(e); IOObjectRelease(e) }
}

func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

private let responsiblePid: (@convention(c) (pid_t) -> pid_t)? = {
    guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(s, to: (@convention(c) (pid_t) -> pid_t).self)
}()

// MARK: - CPU frequency (IOReport)

@_silgen_name("IOReportCopyChannelsInGroup")
private func IOReportCopyChannelsInGroup(_ g: CFString?, _ s: CFString?, _ a: UInt64, _ b: UInt64, _ c: UInt64) -> Unmanaged<CFMutableDictionary>?
@_silgen_name("IOReportCreateSubscription")
private func IOReportCreateSubscription(_ a: UnsafeRawPointer?, _ ch: CFMutableDictionary, _ out: UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, _ d: UInt64, _ e: UnsafeRawPointer?) -> OpaquePointer?
@_silgen_name("IOReportCreateSamples")
private func IOReportCreateSamples(_ s: OpaquePointer, _ ch: CFMutableDictionary, _ a: UnsafeRawPointer?) -> Unmanaged<CFDictionary>?
@_silgen_name("IOReportCreateSamplesDelta")
private func IOReportCreateSamplesDelta(_ a: CFDictionary, _ b: CFDictionary, _ c: UnsafeRawPointer?) -> Unmanaged<CFDictionary>?
@_silgen_name("IOReportChannelGetChannelName")
private func IOReportChannelGetChannelName(_ c: CFDictionary) -> Unmanaged<CFString>?
@_silgen_name("IOReportStateGetCount")
private func IOReportStateGetCount(_ c: CFDictionary) -> Int32
@_silgen_name("IOReportStateGetNameForIndex")
private func IOReportStateGetNameForIndex(_ c: CFDictionary, _ i: Int32) -> Unmanaged<CFString>?
@_silgen_name("IOReportStateGetResidency")
private func IOReportStateGetResidency(_ c: CFDictionary, _ i: Int32) -> Int64

final class SpeedMeter {
    private let channels: CFMutableDictionary
    private let sub: OpaquePointer
    private var last: CFDictionary?
    private let eTable = SpeedMeter.table("voltage-states1-sram")
    private let pTable = SpeedMeter.table("voltage-states5-sram")

    init?() {
        guard !pTable.isEmpty,
              let ch = IOReportCopyChannelsInGroup("CPU Stats" as CFString, "CPU Core Performance States" as CFString, 0, 0, 0)?.takeRetainedValue()
        else { return nil }
        var out: Unmanaged<CFMutableDictionary>?
        guard let s = IOReportCreateSubscription(nil, ch, &out, 0, nil), let o = out?.takeRetainedValue() else { return nil }
        channels = o; sub = s
    }

    /// Frequency table in GHz.
    static func table(_ key: String) -> [Double] {
        var r: [Double] = []
        ioEach("AppleARMIODevice") { e in
            var n = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(e, &n)
            guard cString(n) == "pmgr",
                  let d = IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return }
            let b = [UInt8](d)
            r = stride(from: 0, to: b.count - 7, by: 8).map { i in
                let v = Double(UInt32(b[i]) | UInt32(b[i+1]) << 8 | UInt32(b[i+2]) << 16 | UInt32(b[i+3]) << 24)
                return v > 1e8 ? v / 1e9 : v / 1e6      // Hz up to M3, kHz from M4 on
            }.filter { $0 > 0 }
        }
        return r
    }

    /// Average frequency weighted by the time the cores were active.
    func ghz() -> Double? {
        guard let now = IOReportCreateSamples(sub, channels, nil)?.takeRetainedValue() else { return nil }
        defer { last = now }
        guard let l = last, let delta = IOReportCreateSamplesDelta(l, now, nil)?.takeRetainedValue(),
              let items = (delta as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }
        var active = 0.0, weighted = 0.0
        for item in items {
            let c = item as CFDictionary
            guard let name = IOReportChannelGetChannelName(c)?.takeUnretainedValue() as String? else { continue }
            let t = name.hasPrefix("E") ? eTable : pTable
            var k = 0
            for i in 0..<IOReportStateGetCount(c) {
                let s = (IOReportStateGetNameForIndex(c, i)?.takeUnretainedValue() as String?) ?? ""
                if s == "IDLE" || s == "DOWN" || s == "OFF" { continue }
                let r = Double(IOReportStateGetResidency(c, i))
                if k < t.count { active += r; weighted += r * t[k] }
                k += 1
            }
        }
        return active > 0 ? weighted / active : nil
    }
}

// MARK: - Sampling

actor Sampler {
    private struct Static { var comm: String; var name: String; var path: String; var resp: Int32 }
    private struct Key: Hashable { var pid: Int32; var start: Int }
    private struct Prev { var cpu: Double; var disk: Double; var gpu: Double; var rx: Double; var tx: Double }

    private var statics: [Key: Static] = [:]
    private var prev: [Key: Prev] = [:]
    private var users: [UInt32: String] = [:]
    private var lastTime: UInt64 = 0
    private var lastTicks: [[UInt32]] = []
    private var lastDisk: [String: (r: Double, w: Double, t: Double, n: Double)] = [:]
    private var lastNet: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var netNames: [String: (name: String, wifi: Bool)] = [:]
    private var speed: SpeedMeter?
    private var started = false
    private struct TopRow { var mem: UInt64; var threads: Int; var cpu: Double }
    private var top: [Int32: TopRow] = [:]
    private var topAt: UInt64 = 0
    private var kernelRate = 0.0
    private let host = mach_host_self()
    private let ncpu = Double(max(1, sysInt("hw.logicalcpu")))
    private let me = getuid()
    /// Seconds per unit of the CPU times given by the kernel: nanoseconds on Intel, 24 MHz ticks on Apple silicon.
    private let tick: Double = {
        // Rosetta reports the Intel timebase, but the kernel still counts in Apple silicon ticks.
        if sysInt("sysctl.proc_translated") == 1 { return 1 / 24e6 }
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom) / 1e9
    }()

    func sample(detailed: Bool) -> Snapshot {
        if !started { speed = SpeedMeter(); started = true }
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let first = lastTime == 0
        let dt = first ? 1 : max(0.05, Double(now - lastTime) / 1e9)
        lastTime = now
        var s = Snapshot()
        s.elapsed = dt
        (s.cpu, s.cores) = cpu()
        s.ghz = speed?.ghz()
        s.mem = memory()
        s.disks = disks(dt)
        s.nets = networks(dt)
        let (g, gpuTimes) = gpu()
        s.gpu = g
        s.procs = processes(dt, first, gpuTimes, detailed)
        s.handles = sysInt("kern.num_files")
        s.threads = threadCount()
        return s
    }

    private func cpu() -> (Double, [Double]) {
        var n: natural_t = 0, info: processor_info_array_t?, cnt: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &n, &info, &cnt) == KERN_SUCCESS, let info else { return (0, []) }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(cnt) * MemoryLayout<integer_t>.stride)) }
        let t = (0..<Int(n)).map { c in (0..<4).map { UInt32(bitPattern: info[c * 4 + $0]) } }
        defer { lastTicks = t }
        guard lastTicks.count == t.count else { return (0, t.map { _ in 0 }) }
        var busy = 0.0, all = 0.0
        let per = zip(t, lastTicks).map { a, b -> Double in
            let d = zip(a, b).map { Double($0 &- $1) }
            let sum = d.reduce(0, +), idle = d[Int(CPU_STATE_IDLE)]
            busy += sum - idle; all += sum
            return sum > 0 ? (sum - idle) / sum * 100 : 0
        }
        return (all > 0 ? busy / all * 100 : 0, per)
    }

    private func threadCount() -> Int {
        var set: processor_set_name_t = 0
        guard processor_set_default(host, &set) == KERN_SUCCESS else { return 0 }
        defer { mach_port_deallocate(mach_task_self_, set) }
        var i = processor_set_load_info()
        var c = mach_msg_type_number_t(MemoryLayout<processor_set_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &i) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) {
                processor_set_statistics(set, PROCESSOR_SET_LOAD_INFO, $0, &c)
            }
        }
        return r == KERN_SUCCESS ? Int(i.thread_count) : 0
    }

    private func memory() -> MemInfo {
        var v = vm_statistics64()
        var c = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &v) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { host_statistics64(host, HOST_VM_INFO64, $0, &c) }
        }
        let page = UInt64(vm_kernel_page_size)         // not getpagesize(), which is 4 KB under Rosetta
        var sw = xsw_usage(); var n = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &sw, &n, nil, 0)
        var m = MemInfo()
        m.total = UInt64(sysInt("hw.memsize"))
        m.wired = UInt64(v.wire_count) * page
        m.compressed = UInt64(v.compressor_page_count) * page
        let purge = UInt64(v.purgeable_count), inner = UInt64(v.internal_page_count)
        m.used = (inner > purge ? inner - purge : 0) * page + m.wired + m.compressed
        m.cached = (UInt64(v.external_page_count) + purge) * page
        m.free = m.total > m.used + m.cached ? m.total - m.used - m.cached : 0
        m.swapUsed = sw.xsu_used; m.swapTotal = sw.xsu_total
        return m
    }

    private func disks(_ dt: Double) -> [DiskInfo] {
        var out: [DiskInfo] = []
        ioEach("IOBlockStorageDriver") { drv in
            let st = ioProps(drv)["Statistics"] as? [String: Any] ?? [:]
            var media: io_registry_entry_t = 0, dev: io_registry_entry_t = 0
            guard IORegistryEntryGetChildEntry(drv, kIOServicePlane, &media) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(media) }
            let mp = ioProps(media)
            var dp: [String: Any] = [:]
            if IORegistryEntryGetParentEntry(drv, kIOServicePlane, &dev) == KERN_SUCCESS { dp = ioProps(dev); IOObjectRelease(dev) }
            let size = UInt64(num(mp["Size"]))
            let proto = dp["Protocol Characteristics"] as? [String: Any] ?? [:]
            guard let bsd = mp["BSD Name"] as? String, size > 1_000_000_000,
                  proto["Physical Interconnect"] as? String != "Virtual Interface" else { return }
            let ch = dp["Device Characteristics"] as? [String: Any] ?? [:]
            let sys = proto["Physical Interconnect Location"] as? String == "Internal"
            var d = DiskInfo(id: bsd, model: ((ch["Product Name"] as? String) ?? L("Disk")).trimmingCharacters(in: .whitespaces),
                             volume: sys ? Self.bootVolume : "", size: size,
                             ssd: ch["Medium Type"] as? String == "Solid State", isSystem: sys)
            let cur = (r: num(st["Bytes (Read)"]), w: num(st["Bytes (Write)"]),
                       t: num(st["Total Time (Read)"]) + num(st["Total Time (Write)"]),
                       n: num(st["Operations (Read)"]) + num(st["Operations (Write)"]))
            if let l = lastDisk[bsd] {
                d.read = max(0, cur.r - l.r) / dt
                d.write = max(0, cur.w - l.w) / dt
                d.active = min(100, max(0, cur.t - l.t) / 1e9 / dt * 100)
                let ops = cur.n - l.n
                d.latency = ops > 0 ? max(0, cur.t - l.t) / 1e6 / ops : 0
            }
            lastDisk[bsd] = cur
            out.append(d)
        }
        return out.sorted { $0.id < $1.id }
    }

    private static let bootVolume: String =
        (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "/"

    private func networks(_ dt: Double) -> [NetInfo] {
        var v4: [String: String] = [:], v6: [String: String] = [:]
        var ifs: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifs) == 0 {
            var p = ifs
            while let i = p?.pointee {
                p = i.ifa_next
                guard let a = i.ifa_addr else { continue }
                let fam = Int32(a.pointee.sa_family)
                guard fam == AF_INET || fam == AF_INET6 else { continue }
                var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST)
                let n = String(cString: i.ifa_name)
                if fam == AF_INET { v4[n] = cString(h) } else if v6[n] == nil { v6[n] = cString(h) }
            }
            freeifaddrs(ifs)
        }
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0 else { return [] }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return [] }
        var out: [NetInfo] = []
        buf.withUnsafeBytes { raw in
            var o = 0
            while o + MemoryLayout<if_msghdr>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: o, as: if_msghdr.self)
                if h.ifm_msglen == 0 { break }
                defer { o += Int(h.ifm_msglen) }
                guard Int32(h.ifm_type) == RTM_IFINFO2, o + MemoryLayout<if_msghdr2>.size <= len else { continue }
                let m = raw.loadUnaligned(fromByteOffset: o, as: if_msghdr2.self)
                var nb = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                if_indextoname(UInt32(m.ifm_index), &nb)
                let n = cString(nb)
                let rx = m.ifm_data.ifi_ibytes, tx = m.ifm_data.ifi_obytes
                let l = lastNet[n]
                lastNet[n] = (rx, tx)
                guard n.hasPrefix("en"), let ip = v4[n] else { continue }
                if netNames[n] == nil { loadNetNames() }
                let nm = netNames[n] ?? (n, false)
                netNames[n] = nm
                var i = NetInfo(id: n, name: nm.name, wifi: nm.wifi, ipv4: ip, ipv6: v6[n] ?? "—", linkSpeed: m.ifm_data.ifi_baudrate)
                if let l {
                    i.rx = rx >= l.rx ? Double(rx - l.rx) / dt : 0
                    i.tx = tx >= l.tx ? Double(tx - l.tx) / dt : 0
                }
                out.append(i)
            }
        }
        return out
    }

    private func loadNetNames() {
        for i in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
            guard let b = SCNetworkInterfaceGetBSDName(i) as String? else { continue }
            let wifi = SCNetworkInterfaceGetInterfaceType(i) == kSCNetworkInterfaceTypeIEEE80211
            netNames[b] = ((SCNetworkInterfaceGetLocalizedDisplayName(i) as String?) ?? b, wifi)
        }
    }

    private func gpu() -> (GPUInfo?, [Int32: Double]) {
        var g: GPUInfo?, times: [Int32: Double] = [:]
        ioEach("IOAccelerator") { e in
            let p = ioProps(e)
            guard g == nil, let st = p["PerformanceStatistics"] as? [String: Any],
                  let busy = st["Device Utilization %"] ?? st["GPU Activity(%)"] else { return }
            var i = GPUInfo()
            // Apple GPUs carry the model themselves; on Intel Macs it is in the PCI device above.
            let model = p["model"] ?? (IORegistryEntrySearchCFProperty(e, kIOServicePlane, "model" as CFString, kCFAllocatorDefault,
                                                                      IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as Any?)
            if let m = model as? String { i.name = m }
            else if let d = model as? Data { i.name = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self) }
            i.cores = Int(num(p["gpu-core-count"]))
            i.device = num(busy)
            i.renderer = st["Renderer Utilization %"].map(num)
            i.tiler = st["Tiler Utilization %"].map(num)
            i.memory = i.builtIn ? st["In use system memory"].map { UInt64(max(0, num($0))) } : nil
            i.perProcess = appleSilicon
            g = i
            var it: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(e, kIOServicePlane, &it) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(it) }
            while case let c = IOIteratorNext(it), c != 0 {
                defer { IOObjectRelease(c) }
                guard let who = IORegistryEntryCreateCFProperty(c, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                      let use = IORegistryEntryCreateCFProperty(c, "AppUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]],
                      let pid = Int32(who.dropFirst(4).prefix { $0.isNumber }) else { continue }
                times[pid, default: 0] += use.reduce(0) { $0 + num($1["accumulatedGPUTime"]) }
            }
        }
        return (g, times)
    }

    /// top gives the real memory and the threads of other users' processes and of the kernel; it is heavier, so it only runs every 10 s.
    private func refreshTop(_ now: UInt64) {
        guard topAt == 0 || now - topAt > 10_000_000_000 else { return }
        var next: [Int32: TopRow] = [:]
        for l in run("/usr/bin/top", ["-l", "1", "-stats", "pid,mem,th,time"]).out.split(separator: "\n") {
            let f = l.split(separator: " ")
            guard f.count == 4, let pid = Int32(f[0].prefix { $0.isNumber }), let unit = f[1].first(where: \.isLetter) else { continue }
            let scale: Double = switch unit { case "K": 1024; case "M": 1_048_576; case "G": 1_073_741_824; default: 1 }
            next[pid] = TopRow(mem: UInt64((Double(f[1].prefix { $0.isNumber || $0 == "." }) ?? 0) * scale),
                               threads: Int(f[2].prefix { $0.isNumber }) ?? 0, cpu: Self.seconds(f[3]))
        }
        guard !next.isEmpty else { return }
        if let a = top[0], let b = next[0], topAt > 0 { kernelRate = max(0, b.cpu - a.cpu) / (Double(now - topAt) / 1e9) }
        top = next; topAt = now
    }

    /// "[[dd-]hh:]mm:ss.cc"
    private static func seconds(_ s: Substring) -> Double {
        let d = s.split(separator: "-")
        let days = d.count == 2 ? Double(d[0]) ?? 0 : 0
        return (d.last ?? "0").split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } + days * 86400
    }

    private func processes(_ dt: Double, _ first: Bool, _ gpuTimes: [Int32: Double], _ detailed: Bool) -> [ProcInfo] {
        // ps is setuid: it also gives memory and CPU time for other users' processes.
        var ps: [Int32: (mem: UInt64, cpu: Double)] = [:]
        for l in run("/bin/ps", ["-axo", "pid=,rss=,time="]).out.split(separator: "\n") {
            let f = l.split(separator: " ")
            guard f.count >= 3, let p = Int32(f[0]) else { continue }
            ps[p] = ((UInt64(f[1]) ?? 0) * 1024, Self.seconds(f[2]))
        }
        refreshTop(lastTime)
        var nets: [Int32: (rx: Double, tx: Double)] = [:]
        for l in run("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]).out.split(separator: "\n") {
            let f = l.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 4, let dot = l.dropLast(f.suffix(3).reduce(3) { $0 + $1.count }).lastIndex(of: ".") else { continue }
            let head = l.dropLast(f.suffix(3).reduce(3) { $0 + $1.count })
            guard let p = Int32(head[head.index(after: dot)...]) else { continue }
            nets[p] = (Double(f[f.count - 3]) ?? 0, Double(f[f.count - 2]) ?? 0)
        }

        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0], len = 0
        guard sysctl(&mib, 4, nil, &len, nil, 0) == 0 else { return [] }
        len += len / 8
        let stride = MemoryLayout<kinfo_proc>.stride
        var list = [kinfo_proc](repeating: kinfo_proc(), count: len / stride)
        len = list.count * stride
        guard sysctl(&mib, 4, &list, &len, nil, 0) == 0 else { return [] }

        var out: [ProcInfo] = [], nextPrev: [Key: Prev] = [:], nextStatics: [Key: Static] = [:]
        out.reserveCapacity(len / stride)
        for k in list.prefix(len / stride) {
            let pid = k.kp_proc.p_pid
            guard pid >= 0, Int32(k.kp_proc.p_stat) != SZOMB else { continue }
            let tv = k.kp_proc.p_un.__p_starttime
            let key = Key(pid: pid, start: tv.tv_sec * 1_000_000 + Int(tv.tv_usec))
            let comm = withUnsafeBytes(of: k.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let st: Static
            if let c = statics[key], c.comm == comm { st = c } else {
                var b = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
                proc_pidpath(pid, &b, UInt32(b.count))
                let path = cString(b)
                let name = pid == 0 ? "kernel_task" : path.isEmpty ? comm : (path as NSString).lastPathComponent
                st = Static(comm: comm, name: name, path: path, resp: responsiblePid?(pid) ?? pid)
            }
            nextStatics[key] = st
            let uid = k.kp_eproc.e_ucred.cr_uid
            var p = ProcInfo(pid: pid, ppid: k.kp_eproc.e_ppid, uid: uid, user: userName(uid), name: st.name, path: st.path,
                             start: key.start, responsible: st.resp > 0 ? st.resp : pid,
                             translated: k.kp_proc.p_flag & 0x20000 != 0, stopped: Int32(k.kp_proc.p_stat) == SSTOP)
            var diskBytes = 0.0
            p.mem = ps[pid]?.mem ?? 0
            p.cpuTime = ps[pid]?.cpu ?? 0
            if uid != me, let t = top[pid] {
                p.mem = t.mem; p.threads = t.threads
                if pid == 0 { p.cpuTime = t.cpu }
            }
            if uid == me {
                var r = rusage_info_v4()
                let ok = withUnsafeMutablePointer(to: &r) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
                }
                if ok == 0 {
                    p.mem = r.ri_phys_footprint
                    p.cpuTime = Double(r.ri_user_time + r.ri_system_time) * tick
                    diskBytes = Double(r.ri_diskio_bytesread + r.ri_diskio_byteswritten)
                }
                if detailed {
                    var t = proc_taskinfo()
                    if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &t, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 { p.threads = Int(t.pti_threadnum) }
                    let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
                    if need > 0 {
                        var b = [UInt8](repeating: 0, count: Int(need))
                        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &b, need)
                        if got > 0 { p.handles = Int(got) / MemoryLayout<proc_fdinfo>.stride }
                    }
                }
            }
            let g = gpuTimes[pid] ?? 0, n = nets[pid] ?? (0, 0)
            if let l = prev[key] {
                p.cpuDelta = max(0, p.cpuTime - l.cpu)
                p.cpu = min(100, p.cpuDelta / dt / ncpu * 100)
                p.disk = max(0, diskBytes - l.disk) / dt
                // Counters that go down = closed connections; there is no reliable delta in that case.
                p.netIn = max(0, n.rx - l.rx); p.netOut = max(0, n.tx - l.tx)
                p.net = (p.netIn + p.netOut) / dt
                p.gpu = l.gpu > 0 ? min(100, max(0, g - l.gpu) / 1e9 / dt * 100) : 0
            }
            if pid == 0 { p.cpuDelta = kernelRate * dt; p.cpu = min(100, kernelRate / ncpu * 100) }
            nextPrev[key] = Prev(cpu: p.cpuTime, disk: diskBytes, gpu: g, rx: n.rx, tx: n.tx)
            out.append(p)
        }
        prev = nextPrev; statics = nextStatics
        return out
    }

    private func userName(_ uid: UInt32) -> String {
        if let u = users[uid] { return u }
        let n = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "\(uid)"
        users[uid] = n
        return n
    }
}
