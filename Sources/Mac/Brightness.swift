import AppKit
import Core

/// DisplayServices is optional and private to macOS. Never approximate a target
/// percentage by sending a fixed number of brightness key presses.
enum Brightness {
    private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let read = library.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: Read.self) }
    private static let write = library.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: Write.self) }

    static func level(_ display: CGDirectDisplayID) -> Float? {
        var value: Float = 0
        guard CGDisplayIsBuiltin(display) != 0, read?(display, &value) == 0,
              (0...1).contains(value) else { return nil }
        return value
    }

    static func set(_ percent: Int, on display: CGDirectDisplayID) throws {
        guard (0...100).contains(percent), level(display) != nil,
              write?(display, Float(percent) / 100) == 0 else { throw Problem.unavailable }
    }
}
