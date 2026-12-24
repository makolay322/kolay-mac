import Foundation

/// Lets the equaliser and the software volume work on one output without a second tap:
/// while the equaliser runs on a device, it applies the volume itself. Main thread only,
/// except `gain`, which the audio thread reads.
public enum SharedAudio {
    public static let equaliserChanged = Notification.Name("io.github.makolay322.kolay.equaliserChanged")
    public static var equaliserDevice: String? {
        didSet { if equaliserDevice != oldValue { NotificationCenter.default.post(name: equaliserChanged, object: nil) } }
    }
    public static let gain: UnsafeMutablePointer<Float> = {
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: 1)
        pointer.initialize(to: 1)
        return pointer
    }()
}
