// MIT License
// DDC/CI protocol and Apple Silicon transport adapted from m1ddc.
// Copyright (c) 2021 waydabber. See ThirdPartyNotices/m1ddc.txt and Modules/M1DDC.

import CoreGraphics
import Foundation
import IOKit

/// Synchronous, single-owner API. Always call from the display worker queue.
/// Each control must report a valid value before we allow writes to it.
final class ExternalMonitor {
    enum Control: UInt8 {
        case brightness = 0x10
        case volume = 0x62
    }

    private var displays: [CGDirectDisplayID: DDCDisplay] = [:]
    private(set) var retryAfter: TimeInterval?
    private(set) var brightnessRetryAfter: TimeInterval?

    func beginAudioRead() { retryAfter = nil }
    func beginBrightnessRead() { brightnessRetryAfter = nil }

    /// Identical monitors can share this value. Audio routing must check uniqueness.
    static func connection(for id: CGDirectDisplayID) -> (port: String, edidUUID: String?)? {
        guard let path = DisplayIO.shared?.path(for: id), let port = MonitorDDC.port(in: path) else { return nil }
        let entry = IORegistryEntryCopyFromPath(0, path as CFString)
        guard entry != 0 else { return (port, nil) }
        defer { IOObjectRelease(entry) }
        let edidUUID = IORegistryEntrySearchCFProperty(
            entry, kIOServicePlane, "EDID UUID" as CFString, kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively)
        ) as? String
        return (port, edidUUID)
    }

    func refresh() {
        let previous = displays
        displays.removeAll()
        guard let api = DisplayIO.shared else { return }

        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return }
        let ports = Dictionary(grouping: ids.prefix(Int(count)).compactMap { id in
            api.path(for: id).flatMap { path in
                MonitorDDC.port(in: path).map { (id: id, path: path, port: $0) }
            }
        }, by: \.port)
        guard !ports.isEmpty else { return }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(0, IOServiceNameMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS
        else { return }
        defer { IOObjectRelease(iterator) }
        var seen = Set<CGDirectDisplayID>()
        while true {
            let proxy = IOIteratorNext(iterator)
            guard proxy != 0 else { break }
            defer { IOObjectRelease(proxy) }
            guard let endpoint = DDCDisplay.endpoint(for: proxy),
                  let matches = ports[endpoint.port], matches.count == 1, let match = matches.first else { continue }
            // Multiple proxies for one port are ambiguous. Never fall back to
            // enumeration order or a monitor name, even for identical models.
            guard seen.insert(match.id).inserted else {
                displays[match.id] = nil
                continue
            }
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(proxy, &registryID) == KERN_SUCCESS else { continue }
            if let saved = previous[match.id], saved.registryID == registryID, saved.path == match.path {
                displays[match.id] = saved
            } else if let service = api.createService(kCFAllocatorDefault, proxy)?.takeRetainedValue() {
                displays[match.id] = DDCDisplay(api: api, id: match.id, path: match.path, registryID: registryID,
                                                service: service, chip: endpoint.chip)
            }
        }
        if IOIteratorIsValid(iterator) == 0 { displays.removeAll() }
    }

    func read(_ control: Control, on id: CGDirectDisplayID) -> Int? {
        guard let display = displays[id] else { return nil }
        if control == .brightness {
            return display.query(control.rawValue, retry: &brightnessRetryAfter)
        }
        return display.query(control.rawValue, retry: &retryAfter)
    }

    func write(_ percent: Int, to control: Control, on id: CGDirectDisplayID) -> Bool {
        guard (0 ... 100).contains(percent) else { return false }
        return displays[id]?.set(control.rawValue, value: percent) ?? false
    }

    func readMute(on id: CGDirectDisplayID) -> Bool? {
        displays[id]?.query(MonitorDDC.mute, retry: &retryAfter).map { $0 == 1 }
    }

    func writeMute(_ muted: Bool, on id: CGDirectDisplayID) -> Bool {
        displays[id]?.set(MonitorDDC.mute, value: muted ? 1 : 2) ?? false
    }
}

/// Load privately exported entry points on demand. Missing symbols disable
/// this backend without making the main executable depend on a private framework.
private struct DisplayIO {
    typealias Info = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    let info: Info
    let createService: Create
    let read: Transfer
    let write: Transfer

    static let shared: DisplayIO? = {
        #if arch(arm64)
            // One pair of process-lifetime handles keeps these function pointers valid.
            guard let display = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY),
                  let io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
                  let info = dlsym(display, "CoreDisplay_DisplayCreateInfoDictionary"),
                  let create = dlsym(io, "IOAVServiceCreateWithService"),
                  let read = dlsym(io, "IOAVServiceReadI2C"),
                  let write = dlsym(io, "IOAVServiceWriteI2C") else { return nil }
            return DisplayIO(info: unsafeBitCast(info, to: Info.self),
                             createService: unsafeBitCast(create, to: Create.self),
                             read: unsafeBitCast(read, to: Transfer.self),
                             write: unsafeBitCast(write, to: Transfer.self))
        #else
            return nil
        #endif
    }()

    func path(for id: CGDirectDisplayID) -> String? {
        guard CGDisplayIsOnline(id) != 0, CGDisplayIsBuiltin(id) == 0,
              let dictionary = info(id)?.takeRetainedValue() as NSDictionary? else { return nil }
        return dictionary["IODisplayLocation"] as? String
    }
}

private final class DDCDisplay {
    private let api: DisplayIO
    private let id: CGDirectDisplayID
    let path: String
    let registryID: UInt64
    private let service: CFTypeRef
    private let chip: UInt32
    private var cache = DDCCache()

    init(api: DisplayIO, id: CGDirectDisplayID, path: String, registryID: UInt64, service: CFTypeRef, chip: UInt32) {
        self.api = api
        self.id = id
        self.path = path
        self.registryID = registryID
        self.service = service
        self.chip = chip
    }

    static func endpoint(for proxy: io_service_t) -> (port: String, chip: UInt32)? {
        func property(_ entry: io_service_t, _ key: String) -> String? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
        }
        var parent: io_registry_entry_t = 0
        guard property(proxy, "Location") == "External",
              IORegistryEntryGetParentEntry(proxy, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        var name = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(parent, &name) == KERN_SUCCESS,
              let port = String(cString: name).split(separator: ":").first else { return nil }
        let bridge = property(parent, "EPICProviderClass") == "AppleDCPMCDP29XX"
        return (String(port), bridge ? 0xB7 : 0x37)
    }

    func query(_ code: UInt8, retry: inout TimeInterval?) -> Int? {
        cache.read(code, at: ProcessInfo.processInfo.systemUptime, retry: &retry) {
            guard send([0x82, 0x01, code]) else { return .invalid }
            usleep(50_000)
            var response = [UInt8](repeating: 0, count: 12)
            let result = response.withUnsafeMutableBytes { bytes in
                api.read(service, chip, 0x51, bytes.baseAddress!, UInt32(bytes.count))
            }
            guard result == kIOReturnSuccess else { return .invalid }
            return MonitorDDC.decode(response, for: code)
        }
    }

    func set(_ code: UInt8, value: Int) -> Bool {
        cache.set(code, value: value, at: ProcessInfo.processInfo.systemUptime) { raw in
            send([0x84, 0x03, code, UInt8(raw >> 8), UInt8(raw & 0xFF)])
        }
    }

    private func send(_ payload: [UInt8]) -> Bool {
        guard api.path(for: id) == path, CGDisplayIsAsleep(id) == 0 else { return false }
        var packet = MonitorDDC.packet(payload)
        // Use the full packet length, including a checksum byte equal to zero.
        for _ in 0 ..< 2 {
            usleep(10_000)
            let result = packet.withUnsafeMutableBytes { bytes in
                api.write(service, chip, 0x51, bytes.baseAddress!, UInt32(bytes.count))
            }
            guard result == kIOReturnSuccess else { return false }
        }
        return true
    }
}

/// Only one actual query per call. Some displays return DDC NULL messages
/// in bursts. Never spin on one port while another display is waiting.
struct DDCCache {
    private struct Sample {
        let value: Int
        let maximum: Int
        let time: TimeInterval
    }

    private var samples: [UInt8: Sample] = [:]
    private var availableAt: TimeInterval = 0

    mutating func read(_ code: UInt8, at now: TimeInterval, retry: inout TimeInterval?,
                       query: () -> MonitorDDC.Reply) -> Int? {
        let sample = samples[code]
        // Leave room for volume and mute to be queried on separate passes.
        let freshness: TimeInterval = code == ExternalMonitor.Control.brightness.rawValue ? 1 : 2
        if let sample, now - sample.time < freshness { return sample.value }
        if now >= availableAt {
            availableAt = now + 0.4
            switch query() {
            case let .value(current, maximum):
                let isMute = code == MonitorDDC.mute
                guard isMute ? (1 ... 2).contains(current) : maximum > 0 && current <= maximum else {
                    samples.removeValue(forKey: code)
                    return nil
                }
                let value = isMute ? current : (100 * current + maximum / 2) / maximum
                samples[code] = Sample(value: value, maximum: maximum, time: now)
                return value
            case .unsupported:
                samples.removeValue(forKey: code)
                return nil
            case .invalid: break
            }
        }
        // Retain the last validated display level through a transient empty reply.
        // Do not guess a starting value for an unverified device.
        if let sample, now - sample.time < 30 { return sample.value }
        samples.removeValue(forKey: code)
        retry = max(retry ?? 0, availableAt - now + 0.05)
        return nil
    }

    mutating func set(_ code: UInt8, value: Int, at now: TimeInterval, send: (Int) -> Bool) -> Bool {
        guard let sample = samples[code] else { return false }
        let raw = code == MonitorDDC.mute ? value : (value * sample.maximum + 50) / 100
        guard send(raw) else { return false }
        samples[code] = Sample(value: value, maximum: sample.maximum, time: now)
        availableAt = now + 0.4
        return true
    }
}

enum MonitorDDC {
    static let mute: UInt8 = 0x8D

    // CoreDisplay: .../dispext1@.../IOMobileFramebufferShim
    // IORegistry:  dispext1:dcpav-service-epic:0/DCPAVServiceProxy
    static func port(in path: String) -> String? {
        let components = path.split(separator: "/")
        guard let framebuffer = components.last, framebuffer.hasPrefix("IOMobileFramebuffer"),
              let parent = components.dropLast().last,
              let port = parent.split(separator: "@").first, port.hasPrefix("disp") else { return nil }
        return String(port)
    }

    enum Reply: Equatable {
        case invalid
        case unsupported
        case value(current: Int, maximum: Int)
    }

    static func packet(_ payload: [UInt8]) -> [UInt8] {
        payload + [payload.reduce(0x6E ^ 0x51, ^)]
    }

    static func decode(_ data: [UInt8], for code: UInt8) -> Reply {
        // Some IOAVService paths echo the I2C subaddress 0x51 instead of
        // the source byte (Philips) or length byte (LG). Require the checksum
        // for the full original header and the exact requested control.
        guard data.count >= 11,
              (data[0] == 0x6E && (data[1] == 0x88 || data[1] == 0x51)) || (data[0] == 0x51 && data[1] == 0x88),
              data[2] == 0x02, data[4] == code,
              data[2 ... 9].reduce(0x50 ^ 0x6E ^ 0x88, ^) == data[10] else { return .invalid }
        switch data[3] {
        case 0:
            return .value(current: Int(data[8]) << 8 | Int(data[9]), maximum: Int(data[6]) << 8 | Int(data[7]))
        case 1: return .unsupported
        default: return .invalid
        }
    }
}
