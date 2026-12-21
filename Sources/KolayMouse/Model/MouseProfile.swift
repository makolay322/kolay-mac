// One profile per mouse, on top of LinearMouse's list of schemes.
//
// A mouse's profile is what the schemes give it outside any app or display condition.
// Edits only ever go to a scheme whose condition matches that mouse and no other known
// mouse, so the file stays a plain LinearMouse configuration and nothing leaks.

import Foundation

/// How a mouse is matched, most specific first. See `DeviceMatcher.candidates(of:)`.
struct MouseIdentity: Codable, Equatable {
    var candidates: [DeviceMatcher]

    init(_ candidates: [DeviceMatcher]) { self.candidates = candidates }

    var primary: DeviceMatcher { candidates[0] }

    var context: Scheme.MatchContext {
        var context = Scheme.MatchContext()
        context.devices = candidates
        return context
    }

    func satisfies(_ condition: DeviceMatcher) -> Bool {
        candidates.contains { condition.isSatisfied(by: $0) }
    }
}

extension Configuration {
    /// The settings a mouse gets in every app and on every display.
    func profile(of mouse: MouseIdentity) -> Scheme { matchScheme(in: mouse.context) }

    /// Changes the profile of one mouse. `change` receives the mouse's own scheme and the
    /// settings it would have without it.
    mutating func editProfile(
        of mouse: MouseIdentity,
        others: [MouseIdentity],
        _ change: (_ own: inout Scheme, _ inherited: Scheme) -> Void
    ) {
        // Later schemes win. If a shared scheme comes last, the change goes after it.
        let last = schemes.lastIndex { $0.isActive(in: mouse.context) }
        let ownIndex = last.flatMap { isOwn(schemes[$0], of: mouse, others: others) ? $0 : nil }

        var own = ownIndex.map { schemes[$0] } ?? Scheme(if: [.init(device: mouse.primary.condition)])
        var rest = self
        if let ownIndex { rest.schemes.remove(at: ownIndex) }
        change(&own, rest.profile(of: mouse))
        own.removeEmptyParts()

        if let ownIndex {
            if own.hasSettings { schemes[ownIndex] = own } else { schemes.remove(at: ownIndex) }
        } else if own.hasSettings {
            schemes.insert(own, at: insertionIndex(for: mouse))
        }
    }

    /// Removes the profile. App and display specific schemes stay.
    mutating func resetProfile(of mouse: MouseIdentity, others: [MouseIdentity]) {
        let configuration = self
        schemes.removeAll { configuration.isOwn($0, of: mouse, others: others) }
    }

    /// Gives `mouse` the same profile as `source`; both can be changed independently afterwards.
    mutating func copyProfile(from source: MouseIdentity, to mouse: MouseIdentity, others: [MouseIdentity]) {
        var copy = Scheme(if: [.init(device: mouse.primary.condition)])
        for scheme in schemes where scheme.isActive(in: source.context) {
            // What both share is inherited anyway.
            let shared = scheme.isActive(in: mouse.context) && !isOwn(scheme, of: mouse, others: others)
            if !shared { scheme.merge(into: &copy) }
        }
        // Hardware settings only make sense on the model they were made for.
        if source.primary.vendorID != mouse.primary.vendorID || source.primary.productID != mouse.primary.productID {
            copy.$logitech = nil
            copy.pointer.hardwareDPI = nil
        }
        copy.removeEmptyParts()
        resetProfile(of: mouse, others: others)
        if copy.hasSettings { schemes.insert(copy, at: insertionIndex(for: mouse)) }
    }

    func hasOwnProfile(_ mouse: MouseIdentity, others: [MouseIdentity]) -> Bool {
        schemes.contains { isOwn($0, of: mouse, others: others) }
    }

    /// Whether some app or display changes the mouse's settings further.
    func hasConditionalSchemes(for mouse: MouseIdentity) -> Bool {
        schemes.contains { isConditional($0, for: mouse) && $0.if?.contains { $0.device != nil } == true }
    }

    private func isOwn(_ scheme: Scheme, of mouse: MouseIdentity, others: [MouseIdentity]) -> Bool {
        guard scheme.isDeviceSpecific, scheme.isActive(in: mouse.context),
              let condition = scheme.if?.first?.device, condition.isSatisfied(by: mouse.primary) else { return false }
        // Indistinguishable mice necessarily share the exact condition.
        return condition == mouse.primary.condition || !others.contains { $0.satisfies(condition) }
    }

    private func isConditional(_ scheme: Scheme, for mouse: MouseIdentity) -> Bool {
        !scheme.isActive(in: mouse.context)
            && scheme.if?.contains { $0.device.map(mouse.satisfies) ?? true } == true
    }

    /// After every scheme the profile must override, before the more specific app and display schemes.
    private func insertionIndex(for mouse: MouseIdentity) -> Int {
        let first = (schemes.lastIndex { $0.isActive(in: mouse.context) } ?? -1) + 1
        return schemes.indices.first { $0 >= first && isConditional(schemes[$0], for: mouse) } ?? schemes.endIndex
    }
}

private extension Scheme {
    /// Emptied parts would be written as `{}` or `null`.
    mutating func removeEmptyParts() {
        func isEmpty<T>(_ value: Scrolling.Bidirectional<T>) -> Bool { value.vertical == nil && value.horizontal == nil }
        if isEmpty(scrolling.reverse) { scrolling.$reverse = nil }
        if isEmpty(scrolling.distance) { scrolling.$distance = nil }
        if isEmpty(scrolling.acceleration) { scrolling.$acceleration = nil }
        if isEmpty(scrolling.speed) { scrolling.$speed = nil }
        if isEmpty(scrolling.smoothed) { scrolling.$smoothed = nil }
        if isEmpty(scrolling.modifiers) { scrolling.$modifiers = nil }
        if scrolling == Scrolling() { $scrolling = nil }
        if pointer == Pointer() { $pointer = nil }
        if buttons.mappings?.isEmpty == true { buttons.mappings = nil }
        if buttons.swipe == Buttons.Swipe() { buttons.$swipe = nil }
        if buttons == Buttons() { $buttons = nil }
        if logitech == Logitech() { $logitech = nil }
    }

    var hasSettings: Bool { self != Scheme(if: `if`) }
}

// MARK: - The settings shown on a profile page

/// A few recognisable choices instead of LinearMouse's thirteen curves.
enum ScrollFeel: CaseIterable, Identifiable {
    case system, light, fluid, long

    var id: Self { self }

    fileprivate var preset: Scheme.Scrolling.Smoothed.Preset? {
        switch self {
        case .system: nil
        case .light: .easeOutCubic
        case .fluid: .cubic
        case .long: .smooth
        }
    }
}

enum ProfileScale {
    static let scrollSpeeds: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 2.5, 3, 4]
    /// The steps of the tracking speed slider in System Settings.
    static let pointerSpeeds: [Double] = [0, 0.125, 0.5, 0.6875, 0.875, 1, 1.5, 2, 2.5, 3]

    static func nearestIndex(of value: Double, in steps: [Double]) -> Int {
        steps.indices.min { abs(steps[$0] - value) < abs(steps[$1] - value) } ?? 0
    }

    /// Exact decimal text, so that the file does not fill up with binary rounding.
    fileprivate static func decimal(_ value: Double) -> Decimal {
        Decimal(string: String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value)) ?? Decimal(value)
    }
}

extension Scheme {
    // MARK: Scrolling

    var isSmoothing: Bool { scrolling.smoothed.vertical?.isEnabled == true }

    /// Nil for settings that match none of the choices.
    var scrollFeel: ScrollFeel? {
        guard isSmoothing, let smoothed = scrolling.smoothed.vertical else { return .system }
        return ScrollFeel.allCases.first { feel in
            guard let preset = feel.preset, smoothed.resolvedPreset == preset else { return false }
            let defaults = preset.defaultConfiguration
            return (smoothed.response ?? defaults.response) == defaults.response
                && (smoothed.acceleration ?? defaults.acceleration) == defaults.acceleration
                && (smoothed.inertia ?? defaults.inertia) == defaults.inertia
        }
    }

    /// 1 is the normal speed, with and without smoothing.
    var scrollSpeed: Double {
        guard isSmoothing, let smoothed = scrolling.smoothed.vertical else {
            return scrolling.acceleration.vertical?.asTruncatedDouble ?? 1
        }
        let normal = smoothed.resolvedPreset.defaultConfiguration.speed?.asTruncatedDouble ?? 1
        return (smoothed.speed?.asTruncatedDouble ?? normal) / normal
    }

    /// `effective` is the profile before the change.
    mutating func setScrollFeel(_ feel: ScrollFeel, effective: Scheme) {
        let speed = effective.scrollSpeed
        if let preset = feel.preset {
            var smoothed = preset.defaultConfiguration
            smoothed.bouncing = effective.scrolling.smoothed.vertical?.bouncing ?? smoothed.bouncing
            scrolling.smoothed.vertical = smoothed
        } else if effective.isSmoothing {
            var smoothed = scrolling.smoothed.vertical ?? .init()
            smoothed.enabled = false
            scrolling.smoothed.vertical = smoothed
        }
        var next = effective
        next.scrolling.smoothed.vertical = scrolling.smoothed.vertical
        if abs(next.scrollSpeed - speed) > 0.001 { setScrollSpeed(speed, effective: next) }
    }

    mutating func setScrollSpeed(_ speed: Double, effective: Scheme) {
        if effective.isSmoothing, let current = effective.scrolling.smoothed.vertical {
            let normal = current.resolvedPreset.defaultConfiguration.speed?.asTruncatedDouble ?? 1
            var smoothed = scrolling.smoothed.vertical ?? .init()
            smoothed.speed = ProfileScale.decimal(speed * normal)
            scrolling.smoothed.vertical = smoothed
        } else {
            scrolling.acceleration.vertical = ProfileScale.decimal(speed)
        }
    }

    // MARK: Pointer

    /// Nil follows System Settings.
    var pointerTrackingSpeed: Double? { pointer.acceleration?.unwrapped?.asTruncatedDouble }

    mutating func setPointerTrackingSpeed(_ speed: Double?, inherited: Scheme) {
        if let speed {
            pointer.acceleration = .value(ProfileScale.decimal(speed))
        } else {
            pointer.acceleration = inherited.pointer.acceleration?.unwrapped == nil ? nil : .unset
        }
    }

    // MARK: Buttons

    /// What a single press of the button does. Nil is the button's normal function.
    func action(ofButton number: Int) -> Buttons.Mapping.Action? {
        let actions = (buttons.mappings ?? []).filter { $0.isPlain(number) }
            .compactMap { $0.outcomes?.press?.action ?? $0.outcomes?.shortPress ?? $0.action }
        return actions.last == .arg0(.auto) ? nil : actions.last
    }

    /// The button also reacts to a long press or a swipe.
    func hasGestures(onButton number: Int) -> Bool {
        (buttons.mappings ?? []).contains {
            $0.isPlain(number) && ($0.outcomes?.longPress != nil || $0.outcomes?.swipe?.isEmpty == false)
        }
    }

    mutating func setAction(_ action: Buttons.Mapping.Action?, ofButton number: Int, inherited: Scheme) {
        var mappings = (buttons.mappings ?? []).compactMap { mapping -> Buttons.Mapping? in
            guard mapping.isPlain(number) else { return mapping }
            var mapping = mapping
            mapping.normalizeAsStructured()
            mapping.outcomes?.press = nil
            mapping.outcomes?.shortPress = nil
            return mapping.outcomes?.isEmpty == false ? mapping : nil
        }
        // An inherited assignment needs an explicit "default action" to go away.
        if let action = action ?? (inherited.action(ofButton: number) == nil ? nil : .arg0(.auto)) {
            if let index = mappings.lastIndex(where: { $0.isPlain(number) }) {
                mappings[index].outcomes?.shortPress = action
            } else {
                var mapping = Buttons.Mapping()
                mapping.button = .mouse(number)
                mapping.action = action
                mapping.normalizeAsStructured()
                mappings.append(mapping)
                mappings.sort()
            }
        }
        buttons.mappings = mappings
    }

    /// Buttons with a plain assignment or gesture.
    var assignedButtons: [Int] {
        let numbers = (buttons.mappings ?? []).compactMap { mapping -> Int? in
            guard case let .button(.mouse(number))? = mapping.effectiveTrigger?.input, mapping.isPlain(number),
                  action(ofButton: number) != nil || hasGestures(onButton: number) else { return nil }
            return number
        }
        return Set(numbers).sorted()
    }

    /// Assignments a profile page cannot show: combinations, wheel actions and modifier keys.
    var combinedMappingCount: Int {
        (buttons.mappings ?? []).filter { mapping in
            guard case let .button(.mouse(number))? = mapping.effectiveTrigger?.input else { return true }
            return !mapping.isPlain(number)
        }.count
    }
}

private extension Scheme.Buttons.Mapping {
    /// Just this button: no modifier key and no other button.
    func isPlain(_ number: Int) -> Bool {
        guard let trigger = effectiveTrigger, trigger.input == .button(.mouse(number)) else { return false }
        return trigger.statefulButtons.count == 1 && trigger.modifierFlags.isEmpty
    }
}
