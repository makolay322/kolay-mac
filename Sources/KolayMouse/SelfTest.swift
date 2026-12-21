import AppKit
import Foundation

/// `--self-test`: exercises the processing code on synthesised events. Nothing is posted,
/// no device is opened, and only a temporary folder is written.
enum SelfTest {
    private static var failures = 0

    private static func check(_ condition: Bool, _ name: String) {
        print("\(condition ? "ok  " : "FAIL") \(name)")
        if !condition { failures += 1 }
    }

    static func run() -> Int32 {
        let tests: [(String, () throws -> Void)] = [
            ("configuration import", testImport), ("scheme matching", testMatching),
            ("scroll transforms", testScrollTransforms), ("smoothed scrolling", testSmoothing),
            ("button mappings", testButtonMappings), ("side keys", testSideKeys)
        ]
        for (name, test) in tests {
            print("— \(name)")
            do { try test() } catch { check(false, "\(name) threw \(error)") }
        }
        print(failures == 0 ? "self-test passed" : "self-test failed: \(failures)")
        return failures == 0 ? 0 : 1
    }

    // MARK: Configuration

    private static func testImport() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kolay-mouse-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("settings.json")

        let sources = ConfigurationState.linearMouseConfigurationPaths
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let source = sources.first else { return print("skip LinearMouse configuration not found") }
        let before = try Data(contentsOf: source)

        check(ConfigurationState.importConfiguration(from: sources, to: target) == source, "imports \(source.path)")
        check(try Data(contentsOf: source) == before, "source file unchanged")
        let imported = try Configuration.load(from: target)
        check(try json(Data(contentsOf: target)).isEqual(json(before)), "all settings survive the round trip")
        check(ConfigurationState.importConfiguration(from: sources, to: target) == nil, "existing settings are kept")

        // Every device scheme must select exactly what the file says for that device.
        for scheme in imported.schemes {
            guard let device = scheme.if?.first?.device, scheme.if?.first?.app == nil else { continue }
            let merged = imported.matchScheme(withDeviceMatcher: device)
            check(
                merged.scrolling.reverse.vertical == scheme.scrolling.reverse.vertical
                    && merged.scrolling.smoothed.vertical == scheme.scrolling.smoothed.vertical,
                "scheme for \(device.productName ?? "device") applies"
            )
        }
    }

    private static func json(_ data: Data) throws -> NSDictionary {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return object.filter { $0.key != "$schema" } as NSDictionary
    }

    private static func testMatching() throws {
        let configuration = try Configuration.load(from: """
        { "schemes": [
            { "scrolling": { "reverse": true, "distance": 3 } }, // comments and trailing commas are fine
            { "if": { "device": { "vendorID": "0x68e", "productID": "0xb5" } },
              "scrolling": { "reverse": { "vertical": false }, "smoothed": { "vertical": { "preset": "cubic" } } } },
            { "if": [{ "app": "com.apple.Safari" }, { "processName": "tool" }], "scrolling": { "distance": "36px" } },
            { "if": { "device": { "category": "trackpad" } }, "pointer": { "speed": 0.5 } },
            { "if": { "device": { "vendorID": "0x68e" }, "display": "LG" }, "pointer": { "acceleration": 2 } },
        ] }
        """)
        let naga = DeviceMatcher(vendorID: 0x68E, productID: 0xB5, productName: "Naga", serialNumber: nil, category: [.mouse])
        let other = DeviceMatcher(vendorID: 0x46D, productID: 0xC52F, productName: nil, serialNumber: nil, category: [.mouse])

        var scheme = configuration.matchScheme(withDeviceMatcher: naga)
        check(scheme.scrolling.reverse.vertical == false && scheme.scrolling.reverse.horizontal == true, "later scheme overrides one axis")
        check(scheme.scrolling.smoothed.vertical?.isEnabled == true && scheme.scrolling.distance.vertical == .line(3), "other fields are inherited")
        check(scheme.pointer.acceleration == nil && scheme.pointer.speed == nil, "display and category conditions exclude")

        scheme = configuration.matchScheme(withDeviceMatcher: other)
        check(scheme.scrolling.reverse.vertical == true && scheme.scrolling.smoothed.vertical == nil, "other device is unaffected")
        scheme = configuration.matchScheme(withDeviceMatcher: other, withApp: "com.apple.Safari")
        check(scheme.scrolling.distance.vertical == .pixel(36), "app condition")
        scheme = configuration.matchScheme(withDeviceMatcher: other, withProcessName: "tool")
        check(scheme.scrolling.distance.vertical == .pixel(36), "alternative conditions")
        scheme = configuration.matchScheme(withDeviceMatcher: naga, withDisplay: "LG")
        check(scheme.pointer.acceleration == .value(2), "display condition")
        check(Device.category(vendorID: 0x4C, productID: 0x0323, isTouchPad: true) == .mouse, "Magic Mouse is a mouse")
    }

    // MARK: Scrolling

    private static let context = EventTransformerContext(device: nil)

    private static func scroll(_ vertical: Int32, _ horizontal: Int32 = 0, units: CGScrollEventUnit = .line) -> CGEvent {
        CGEvent(
            scrollWheelEvent2Source: nil, units: units, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0
        )!
    }

    private static func testScrollTransforms() {
        func view(_ transformer: EventTransformer, _ event: CGEvent) -> ScrollWheelEventView? {
            transformer.transform(event, in: context).map(ScrollWheelEventView.init)
        }
        var result = view(ReverseScrollingTransformer(vertically: true), scroll(1, 2))
        check(result?.deltaY == -1 && result?.deltaX == 2, "reverse vertical only")
        result = view(LinearScrollingVerticalTransformer(distance: .line(3)), scroll(-7))
        check(result?.deltaY == -3 && result?.continuous == false, "distance in lines")
        result = view(LinearScrollingVerticalTransformer(distance: .pixel(36)), scroll(7))
        check(result?.deltaYPt == 36 && result?.continuous == true, "distance in pixels")

        let faster = ScrollingAccelerationSpeedAdjustmentTransformer(
            acceleration: .init(vertical: 2), speed: .init(vertical: 0)
        )
        check(view(faster, scroll(4))?.deltaY == 8, "acceleration multiplies")

        let swap = ModifierActionsTransformer(modifiers: .init(vertical: .init(shift: .alterOrientation)))
        let event = scroll(2)
        event.flags = .maskShift
        result = view(swap, event)
        check(result?.deltaX == 2 && result?.deltaY == 0, "modifier alters orientation")
        check(view(swap, scroll(2))?.deltaY == 2, "no modifier, no change")
        let click = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
        check(faster.transform(click, in: context) === click, "other events pass through")
    }

    private static func testSmoothing() {
        func distance(_ configuration: Scheme.Scrolling.Smoothed, delta: Double) -> (total: Double, duration: Double, ends: Bool) {
            let engine = SmoothedScrollingEngine(smoothed: .init(vertical: configuration))
            var total = 0.0, last = 0.0, ends = false
            for step in 0 ..< 1200 {
                let time = Double(step) / 120
                if step < 6 { engine.feed(deltaX: 0, deltaY: delta, timestamp: time) }
                guard let emission = engine.advance(to: time + 1 / 120) else { continue }
                total += emission.deltaY
                last = time
                ends = emission.phase == .momentumEnded || emission.phase == .touchEnded
            }
            return (total, last, ends)
        }
        for preset in Scheme.Scrolling.Smoothed.Preset.allCases {
            let down = distance(preset.defaultConfiguration, delta: 36)
            let up = distance(preset.defaultConfiguration, delta: -36)
            check(
                down.total > 36 && abs(down.total + up.total) < 0.001 && down.duration < 9 && down.ends,
                "\(preset.rawValue): symmetric, \(Int(down.total)) pt in \(String(format: "%.2f", down.duration)) s, ends"
            )
        }
        var short = Scheme.Scrolling.Smoothed.Preset.cubic.defaultConfiguration
        var long = short
        short.inertia = 0.2
        long.inertia = 2
        check(distance(short, delta: 36).total < distance(long, delta: 36).total, "more inertia travels further")
    }

    // MARK: Buttons

    private static func testButtonMappings() throws {
        typealias Mapping = Scheme.Buttons.Mapping
        let buttons = try JSONDecoder().decode(Scheme.Buttons.self, from: Data("""
        { "mappings": [
            { "button": 3, "command": true, "action": "missionControl" },
            { "trigger": { "input": { "button": 4 } },
              "outcomes": { "shortPress": "showDesktop", "longPress": "launchpad", "swipe": { "left": "missionControl.spaceLeft" } } },
            { "trigger": { "input": { "wheel": "up" }, "whileHeld": [2] }, "action": "media.volumeUp" },
            { "button": 5, "action": { "run": "true" } }
        ] }
        """.utf8))
        let mappings = buttons.mappings ?? []
        check(mappings.count == 4 && mappings.allSatisfy(\.valid), "legacy and structured mappings decode")

        func ms(_ value: UInt64) -> UInt64 { value * 1_000_000 }
        func actions(_ run: (inout ButtonMappingEngine) -> [ButtonMappingEngine.Output]) -> [Mapping.Action] {
            var engine = ButtonMappingEngine(mappings: mappings)
            return run(&engine).flatMap { $0.actions + $0.lifecycleEvents.compactMap { event in
                if case let .began(press, _) = event { press.action } else { nil }
            } }
        }
        func press(_ button: Int, _ flags: CGEventFlags = [], hold: UInt64 = 50) -> [Mapping.Action] {
            actions { engine in [
                engine.buttonDown(.mouse(button), modifierFlags: flags, at: 0),
                engine.advance(to: ms(hold)),
                engine.buttonUp(.mouse(button), modifierFlags: flags, at: ms(hold))
            ] }
        }
        check(press(3, .maskCommand) == [.arg0(.missionControl)], "button with modifier")
        check(press(3).isEmpty, "same button without modifier is left alone")
        check(press(4) == [.arg0(.showDesktop)], "short press")
        check(press(4, hold: 600) == [.arg0(.launchpad)], "long press")
        check(actions { [
            $0.buttonDown(.mouse(4), modifierFlags: [], at: 0),
            $0.pointerMoved(deltaX: -60, deltaY: 0, at: ms(20))
        ] } == [.arg0(.missionControlSpaceLeft)], "swipe")
        check(actions { [
            $0.buttonDown(.mouse(2), modifierFlags: [], at: 0),
            $0.wheel(.up, modifierFlags: [], at: ms(200))
        ] } == [.arg0(.mediaVolumeUp)], "wheel while held")
        check(press(5) == [.arg1(.run("true"))], "run command")
        check(press(6).isEmpty, "unmapped button")
    }

    private static func testSideKeys() throws {
        // Key "1" of a mouse's side grid.
        let number = SideKey.buttonNumber(keyCode: 0x12)!
        let configuration = try Configuration.load(from: """
        { "schemes": [{ "buttons": { "mappings": [
            { "trigger": { "input": { "button": \(number) } }, "outcomes": { "shortPress": "showDesktop" } } ] } }] }
        """)
        check(SideKey.keyCodes(in: configuration) == [0x12], "mapped keys are found")
        check(SideKey.keyCodes(in: .init()).isEmpty, "no mapping, no key handling")

        let key = CGEvent(keyboardEventSource: nil, virtualKey: 0x12, keyDown: true)!
        let mouse = SideKey.mouseEvent(for: key)!
        check(mouse.type == .otherMouseDown && MouseEventView(mouse).mouseButton?.rawValue == UInt32(number), "key becomes a button")
        let restored = SideKey.restoringKey(mouse)
        check(restored.type == .keyDown && restored.getIntegerValueField(.keyboardEventKeycode) == 0x12, "unmatched press is restored")

        // The whole path: router, recogniser, and what happens to unmatched presses.
        var delivered = [CGEvent]()
        let transformer = ButtonMappingTransformer(
            mappings: configuration.schemes[0].buttons.mappings ?? [],
            scheduleTimer: { _, _ in .init {} },
            keySimulator: nil,
            eventSink: { delivered.append(SideKey.restoringKey($0)) },
            syntheticClickScheduler: { $0() },
            syntheticClickReleaseScheduler: { _, run in run() },
            syntheticClickEventSink: { delivered.append(SideKey.restoringKey($0)) }
        )
        let router = SideKeyRouter()
        func send(down: Bool, flags: CGEventFlags = []) -> String {
            let key = CGEvent(keyboardEventSource: nil, virtualKey: 0x12, keyDown: down)!
            key.flags = flags
            switch router.route(key, transform: { transformer.transform($0, in: context) }) {
            case .passKey: return "pass"
            case .swallow: return "swallow"
            case .replace: return "replace"
            }
        }
        check(send(down: true, flags: .maskControl) == "pass" && send(down: false, flags: .maskControl) == "pass", "other modifiers: key is typed")
        check(send(down: false) == "pass", "release without press is delivered")
        check(send(down: true) == "swallow", "mapped key is claimed")
        // Do not release here: that would perform the action. Cancel instead.
        transformer.deactivate()
        let release = send(down: false)
        check(
            release == "pass" && delivered.map(\.type) == [.keyDown],
            "an interrupted press is typed after all, press and release balanced"
        )

        check(SideKeyRouter.isMouse(primaryUsagePage: 1, primaryUsage: 2, name: "Mouse"), "mouse keys are eligible")
        check(!SideKeyRouter.isMouse(primaryUsagePage: 1, primaryUsage: 6, name: "Gaming Keyboard"), "keyboard with a pointer is not")
        check(SideKey.name(buttonNumber: number)?.contains("1") == true, "has a readable name")
    }
}
