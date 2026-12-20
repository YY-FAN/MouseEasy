// SPDX-License-Identifier: MIT

import CoreGraphics
import Darwin

/// Resolve optional system functions at runtime. A missing or changed framework
/// must not prevent the main application (including mouse input) from launching.
final class NativeBrightness {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let canChange: CanChange
    private let get: Read
    private let set: Write
    private let library: UnsafeMutableRawPointer

    init?() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let canChange = dlsym(handle, "DisplayServicesCanChangeBrightness"),
              let get = dlsym(handle, "DisplayServicesGetBrightness"),
              let set = dlsym(handle, "DisplayServicesSetBrightness") else {
            dlclose(handle)
            return nil
        }
        library = handle
        self.canChange = unsafeBitCast(canChange, to: CanChange.self)
        self.get = unsafeBitCast(get, to: Read.self)
        self.set = unsafeBitCast(set, to: Write.self)
    }

    deinit { dlclose(library) }

    func read(_ id: CGDirectDisplayID) -> Int? {
        var value: Float = 0
        guard canChange(id), get(id, &value) == 0, (0...1).contains(value) else { return nil }
        return Int((value * 100).rounded())
    }

    func write(_ percent: Int, on id: CGDirectDisplayID) -> Bool {
        (0...100).contains(percent) && canChange(id) && set(id, Float(percent) / 100) == 0
    }
}
