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
            ("mouse profiles", testProfiles),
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

    /// One profile per mouse: edits, copies and resets must stay on the mouse they are made for.
    private static func testProfiles() throws {
        func mouse(_ vendor: Int, _ product: Int, _ name: String, serial: String? = nil) -> MouseIdentity {
            .init([.init(vendorID: vendor, productID: product, productName: name, serialNumber: serial, category: [.mouse])])
        }
        func reloaded(_ configuration: Configuration) throws -> Configuration { try .load(from: configuration.dump()) }

        let naga = mouse(0x68E, 0xB5, "Naga V2 HS", serial: "A1")
        let magic = mouse(0x4C, 0x323, "Magic Mouse")
        // The structure of the user's imported file.
        let original = try Configuration.load(from: """
        { "schemes": [
            { "if": { "device": { "category": "mouse", "vendorID": "0x68e", "productID": "0xb5", "productName": "Naga V2 HS" } },
              "scrolling": { "reverse": { "vertical": true }, "acceleration": { "vertical": 1 }, "speed": { "vertical": 0 },
                "distance": { "vertical": "auto" }, "smoothed": { "vertical": { "enabled": true, "preset": "cubic",
                "response": 0.54, "speed": 1.08, "acceleration": 1.24, "inertia": 0.76, "bouncing": false } } } },
            { "if": { "device": { "category": "mouse", "vendorID": "0x46d", "productID": "0xc52f", "productName": "USB Receiver" } },
              "scrolling": { "reverse": { "vertical": true } } }
        ] }
        """)
        var profile = original.profile(of: naga)
        check(profile.scrollFeel == .fluid && profile.scrollSpeed == 1, "imported settings are recognised")

        // Every kind of edit on the Naga.
        let key = SideKey.buttonNumber(keyCode: 0x12)!
        var edited = original
        func edit(_ change: (inout Scheme, Scheme) -> Void) { edited.editProfile(of: naga, others: [magic], change) }
        func editEffective(_ change: (inout Scheme, Scheme) -> Void) {
            let effective = edited.profile(of: naga)
            edit { own, _ in change(&own, effective) }
        }
        edit { own, _ in own.scrolling.reverse.vertical = false }
        editEffective { $0.setScrollSpeed(1.5, effective: $1) }
        edit { $0.setPointerTrackingSpeed(2, inherited: $1) }
        edit { own, _ in own.pointer.disableAcceleration = true }
        edit { $0.setAction(.arg0(.mouseButtonBack), ofButton: key, inherited: $1) }
        profile = edited.profile(of: naga)
        check(
            profile.scrolling.reverse.vertical == false && abs(profile.scrollSpeed - 1.5) < 0.001 && profile.scrollFeel == .fluid
                && profile.pointerTrackingSpeed == 2 && profile.pointer.disableAcceleration == true
                && profile.action(ofButton: key) == .arg0(.mouseButtonBack),
            "edits apply to the mouse"
        )
        check(edited.schemes.count == 2 && edited.schemes[1] == original.schemes[1], "existing scheme is edited in place, others untouched")
        check(edited.profile(of: magic) == original.profile(of: magic), "no leak to a mouse without a profile")
        check(try reloaded(edited) == edited, "round trip through the file")
        check(SideKey.keyCodes(in: edited) == [0x12], "side key assignment is active")

        editEffective { $0.setScrollFeel(.system, effective: $1) }
        profile = edited.profile(of: naga)
        check(profile.scrollFeel == .system && profile.scrollSpeed == 1.5, "speed survives turning smoothness off")
        for feel in ScrollFeel.allCases {
            editEffective { $0.setScrollFeel(feel, effective: $1) }
            profile = edited.profile(of: naga)
            check(profile.scrollFeel == feel && abs(profile.scrollSpeed - 1.5) < 0.001, "smoothness \(feel)")
        }
        check(profile.scrolling.smoothed.vertical?.bouncing == false, "hidden settings are kept")

        // A mouse without a profile gets its own scheme.
        edited = original
        edited.editProfile(of: magic, others: [naga]) { own, _ in own.scrolling.reverse.vertical = false }
        check(edited.schemes.count == 3 && Array(edited.schemes.prefix(2)) == original.schemes, "new profile leaves the others alone")
        check(edited.profile(of: magic).scrolling.reverse.vertical == false && edited.profile(of: naga) == original.profile(of: naga), "new profile applies to its mouse only")
        var undone = edited
        undone.editProfile(of: magic, others: [naga]) { own, _ in own.scrolling.reverse.vertical = nil }
        check(undone == original, "an emptied profile disappears")
        undone = edited
        undone.resetProfile(of: magic, others: [naga])
        check(undone == original, "reset removes only that profile")

        // Copies are independent.
        var copied = original
        copied.copyProfile(from: naga, to: magic, others: [naga])
        check(copied.profile(of: magic).scrolling == original.profile(of: naga).scrolling, "copy has the same settings")
        copied.editProfile(of: magic, others: [naga]) { own, _ in own.scrolling.reverse.vertical = false }
        check(copied.profile(of: naga) == original.profile(of: naga) && copied.schemes[0] == original.schemes[0], "editing the copy leaves the source alone")
        check(try reloaded(copied) == copied, "copy round trip")

        // Two mice of the same model share the serial-less scheme until one is edited.
        let twin = mouse(0x68E, 0xB5, "Naga V2 HS", serial: "B2")
        var twins = original
        for value in [false, true, false] {
            twins.editProfile(of: twin, others: [naga, magic]) { own, _ in own.scrolling.reverse.vertical = value }
        }
        check(twins.schemes.count == 3 && twins.profile(of: twin).scrolling.reverse.vertical == false
            && twins.profile(of: naga) == original.profile(of: naga), "same model, separate profiles")

        // Shared schemes before and after, and app overrides.
        let shared = try Configuration.load(from: """
        { "schemes": [
            { "if": { "device": { "vendorID": "0x68e", "productID": "0xb5" } }, "pointer": { "acceleration": 2 } },
            { "if": { "device": { "vendorID": "0x68e", "productID": "0xb5" }, "app": "com.apple.Safari" }, "scrolling": { "distance": 5 } },
            { "scrolling": { "reverse": true }, "pointer": { "acceleration": 1 }, "buttons": { "mappings": [ { "button": 3, "action": "missionControl" } ] } }
        ] }
        """)
        var layered = shared
        for _ in 0 ..< 2 {
            layered.editProfile(of: naga, others: [magic]) { own, inherited in
                own.scrolling.reverse.vertical = false
                own.setPointerTrackingSpeed(nil, inherited: inherited)
                own.setAction(nil, ofButton: 3, inherited: inherited)
            }
        }
        profile = layered.profile(of: naga)
        check(profile.scrolling.reverse.vertical == false && profile.pointerTrackingSpeed == nil && profile.action(ofButton: 3) == nil, "profile overrides settings for all mice")
        func pressActions(_ scheme: Scheme) -> Int {
            var engine = ButtonMappingEngine(mappings: scheme.buttons.mappings ?? [])
            return [
                engine.buttonDown(.mouse(3), modifierFlags: [], at: 0),
                engine.buttonUp(.mouse(3), modifierFlags: [], at: 50_000_000)
            ].flatMap { $0.actions.map { _ in 1 } + $0.lifecycleEvents.map { _ in 1 } }.count
        }
        check(pressActions(shared.profile(of: naga)) == 1 && pressActions(profile) == 0, "inherited button action is really off")
        check(layered.schemes.count == 4 && Array(layered.schemes.prefix(3)) == shared.schemes, "settings for all mice are not modified")
        check(layered.profile(of: magic) == shared.profile(of: magic), "other mice keep the shared settings")
        check(try reloaded(layered) == layered, "layered round trip")

        // A long press set in the advanced settings survives a change of the short press.
        let gesture = try Configuration.load(from: """
        { "schemes": [{ "if": { "device": { "vendorID": "0x68e", "productID": "0xb5" } }, "buttons": { "mappings": [
            { "trigger": { "input": { "button": 4 } }, "outcomes": { "shortPress": "showDesktop", "longPress": "launchpad" } } ] } }] }
        """)
        var changed = gesture
        changed.editProfile(of: naga, others: []) { $0.setAction(.arg0(.appExpose), ofButton: 4, inherited: $1) }
        profile = changed.profile(of: naga)
        check(profile.action(ofButton: 4) == .arg0(.appExpose) && profile.hasGestures(onButton: 4)
            && profile.buttons.mappings?.allSatisfy(\.valid) == true, "long press is kept")

        let store = MouseStore(connected: [Mouse(identity: magic, name: "Magic Mouse", isConnected: true)])
        check(store.mice.map(\.name) == ["Magic Mouse"], "connected mouse is listed")
        store.rename(store.mice[0], to: "Desk")
        check(store.mice.map(\.name) == ["Desk"] && Defaults[.knownMice].isEmpty, "rename (not stored in tests)")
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
