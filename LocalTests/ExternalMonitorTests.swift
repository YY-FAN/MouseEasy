import Foundation

/// Protocol fixtures and fake transports only. Does not open any hardware.
@main
struct ExternalMonitorTests {
    static func main() {
        let brightness = ExternalMonitor.Control.brightness.rawValue
        let volume = ExternalMonitor.Control.volume.rawValue
        let mute = MonitorDDC.mute
        precondition(MonitorDDC.port(in: ".../dispext0@123/IOMobileFramebufferShim") == "dispext0")
        precondition(MonitorDDC.port(in: ".../dispext1@456/IOMobileFramebufferShim") == "dispext1")
        precondition(MonitorDDC.port(in: ".../AirPlay/VirtualFramebuffer") == nil)
        precondition(MonitorDDC.port(in: ".../IOMobileFramebufferShim") == nil)

        precondition(MonitorDDC.packet([0x82, 1, brightness]) == [0x82, 1, 0x10, 0xAC])
        precondition(MonitorDDC.packet([0x84, 3, brightness, 0, 0xA8]).last == 0)
        // A value above 255 checks that both big-endian bytes are decoded.
        var reply: [UInt8] = [0x6E, 0x88, 2, 0, brightness, 0, 3, 0xE8, 1, 0xF4]
        reply.append(reply.reduce(0x50, ^))
        let expected = MonitorDDC.Reply.value(current: 500, maximum: 1000)
        precondition(MonitorDDC.decode(reply, for: brightness) == expected)
        precondition(MonitorDDC.decode(reply, for: volume) == .invalid)
        precondition(MonitorDDC.decode(Array(reply.dropLast()), for: brightness) == .invalid)
        precondition(MonitorDDC.decode([0x6E, 0x80, 0xBE] + Array(repeating: 0, count: 9), for: mute) == .invalid)
        reply[0] = 0x51
        precondition(MonitorDDC.decode(reply, for: brightness) == expected)
        reply[0] = 0x6E
        reply[1] = 0x51
        precondition(MonitorDDC.decode(reply, for: brightness) == expected)
        reply[3] = 1
        precondition(MonitorDDC.decode(reply, for: brightness) == .invalid)
        reply[10] ^= 1
        precondition(MonitorDDC.decode(reply, for: brightness) == .unsupported)

        var cache = DDCCache()
        var retry: TimeInterval?
        precondition(!cache.set(brightness, value: 50, at: 0) { _ in fatalError("Unverified write") })
        precondition(cache.read(brightness, at: 0, retry: &retry) { expected } == 50)
        precondition(cache.read(volume, at: 0.1, retry: &retry) { fatalError("Port is busy") } == nil)
        precondition(retry != nil)
        retry = nil
        precondition(cache.set(brightness, value: 37, at: 0.2) { $0 == 370 })
        precondition(!cache.set(brightness, value: 72, at: 0.25) { _ in false })
        precondition(cache.read(brightness, at: 0.3, retry: &retry) { fatalError("Cached write") } == 37)
        precondition(cache.read(volume, at: 1, retry: &retry) { .invalid } == nil)
        precondition(retry != nil)
        retry = nil
        precondition(cache.read(volume, at: 2, retry: &retry) { .value(current: 0, maximum: 0) } == nil)
        precondition(cache.read(volume, at: 3, retry: &retry) { .value(current: 120, maximum: 100) } == nil)
        precondition(cache.read(mute, at: 4, retry: &retry) { .value(current: 0, maximum: 2) } == nil)
        precondition(cache.read(mute, at: 5, retry: &retry) { .value(current: 1, maximum: 2) } == 1)
        precondition(cache.set(mute, value: 2, at: 5.1) { $0 == 2 })
        precondition(cache.read(brightness, at: 6, retry: &retry) { .invalid } == 37)
        precondition(cache.read(brightness, at: 7, retry: &retry) { .unsupported } == nil)
        precondition(!cache.set(brightness, value: 50, at: 8) { _ in fatalError("Unsupported write") })
        precondition(retry == nil)
        precondition(cache.read(mute, at: 40, retry: &retry) { .invalid } == nil)
        precondition(retry != nil)
        precondition(!cache.set(mute, value: 1, at: 41) { _ in fatalError("Expired value used for write") })
        print("External monitor protocol, port matching and read throttling passed")
    }
}
