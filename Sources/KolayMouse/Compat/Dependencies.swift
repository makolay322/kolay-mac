// Minimal stand-ins for the third-party packages LinearMouse depends on
// (Defaults, LRUCache, PublishedObject), limited to what the ported code uses.

import Combine
import Foundation
import SwiftUI

// MARK: - Defaults

private final class DefaultsStorage {
    static let shared = DefaultsStorage()

    private let lock = NSLock()
    private var cache = [String: Any]()
    private var observers = [UUID: (keys: Set<String>, handler: () -> Void)]()

    /// Cached because the event tap reads some keys for every event.
    func value<Value: Codable>(for key: Defaults.Key<Value>) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[key.name] as? Value { return cached }
        let value = Self.decode(Value.self, from: UserDefaults.standard.object(forKey: key.name)) ?? key.defaultValue
        cache[key.name] = value
        return value
    }

    func set<Value: Codable>(_ value: Value, for key: Defaults.Key<Value>) {
        lock.lock()
        cache[key.name] = value
        UserDefaults.standard.set(Self.encode(value), forKey: key.name)
        let handlers = observers.values.filter { $0.keys.contains(key.name) }.map(\.handler)
        lock.unlock()
        handlers.forEach { $0() }
    }

    func reload() {
        lock.lock()
        cache.removeAll()
        let handlers = observers.values.map(\.handler)
        lock.unlock()
        handlers.forEach { $0() }
    }

    func observe(_ keys: Set<String>, _ handler: @escaping () -> Void) -> UUID {
        lock.lock()
        defer { lock.unlock() }
        let id = UUID()
        observers[id] = (keys, handler)
        return id
    }

    func removeObserver(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        observers[id] = nil
    }

    // Same representation as the Defaults package: booleans natively, the rest as JSON text.
    private static func encode<Value: Codable>(_ value: Value) -> Any? {
        if let value = value as? Bool { return value }
        guard let data = try? JSONEncoder().encode([value]), let text = String(data: data, encoding: .utf8) else { return nil }
        let json = String(text.dropFirst().dropLast())
        return json == "null" ? nil : json
    }

    private static func decode<Value: Codable>(_: Value.Type, from object: Any?) -> Value? {
        if let value = object as? Value { return value }
        guard let text = object as? String, let data = "[\(text)]".data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([Value].self, from: data).first
    }
}

enum Defaults {
    class Keys {
        typealias Key<Value: Codable> = Defaults.Key<Value>
        fileprivate init() {}
    }

    final class Key<Value: Codable>: Keys {
        let name: String
        let defaultValue: Value

        init(_ name: String, default defaultValue: Value) {
            self.name = name
            self.defaultValue = defaultValue
            super.init()
        }
    }

    final class Observation {
        private let id: UUID
        fileprivate init(id: UUID) { self.id = id }

        /// All observers in this app live as long as the process or guard with `weak self`.
        func tieToLifetime(of _: AnyObject) {}
        func invalidate() { DefaultsStorage.shared.removeObserver(id) }
    }

    struct Change<Value> {
        let newValue: Value
    }

    static subscript<Value: Codable>(key: Key<Value>) -> Value {
        get { DefaultsStorage.shared.value(for: key) }
        set { DefaultsStorage.shared.set(newValue, for: key) }
    }

    /// Like the Defaults package, reports the current value immediately.
    @discardableResult
    static func observe<Value: Codable>(_ key: Key<Value>, handler: @escaping (Change<Value>) -> Void) -> Observation {
        let id = DefaultsStorage.shared.observe([key.name]) { handler(.init(newValue: Defaults[key])) }
        handler(.init(newValue: Defaults[key]))
        return Observation(id: id)
    }

    /// Copies the preferences this app also has. `autoSwitchToActiveDevice` and the
    /// like keep their names, and values use the same representation.
    static func importPreferences(fromSuite suite: String) {
        guard let source = UserDefaults(suiteName: suite) else { return }
        for name in [
            "autoSwitchToActiveDevice", "selectedDevice", "bypassEventsFromOtherApplications",
            "showPointerLocation", "pointerLocationTriggerModifier", "showInDock",
            "menuBarVisibilityMode", "menuBarBatteryDisplayMode"
        ] {
            guard let value = source.object(forKey: name) else { continue }
            UserDefaults.standard.set(value, forKey: name)
        }
        DefaultsStorage.shared.reload()
    }

    @discardableResult
    static func observe<A: Codable, B: Codable>(
        keys first: Key<A>, _ second: Key<B>, handler: @escaping () -> Void
    ) -> Observation {
        let id = DefaultsStorage.shared.observe([first.name, second.name], handler)
        handler()
        return Observation(id: id)
    }

    static func updates<Value: Codable>(_ key: Key<Value>, initial: Bool) -> AsyncStream<Value> {
        AsyncStream { continuation in
            let id = DefaultsStorage.shared.observe([key.name]) { continuation.yield(Defaults[key]) }
            continuation.onTermination = { _ in DefaultsStorage.shared.removeObserver(id) }
            if initial { continuation.yield(Defaults[key]) }
        }
    }
}

@propertyWrapper
struct Default<Value: Codable>: DynamicProperty {
    private final class Model: ObservableObject {
        let key: Defaults.Key<Value>
        private var observer: UUID?

        init(_ key: Defaults.Key<Value>) {
            self.key = key
            observer = DefaultsStorage.shared.observe([key.name]) { [weak self] in
                if Thread.isMainThread {
                    self?.objectWillChange.send()
                } else {
                    DispatchQueue.main.async { self?.objectWillChange.send() }
                }
            }
        }

        deinit { observer.map(DefaultsStorage.shared.removeObserver) }
    }

    private let key: Defaults.Key<Value>
    @StateObject private var model: Model

    init(_ key: Defaults.Key<Value>) {
        self.key = key
        _model = StateObject(wrappedValue: Model(key))
    }

    var wrappedValue: Value {
        get { Defaults[key] }
        nonmutating set { Defaults[key] = newValue }
    }

    var projectedValue: Binding<Value> {
        let key = model.key
        return Binding(get: { Defaults[key] }, set: { Defaults[key] = $0 })
    }
}

// MARK: - LRUCache

final class LRUCache<Key: Hashable, Value> {
    private let lock = NSLock()
    private let countLimit: Int
    private var values = [Key: Value]()
    /// Least recently used first; the limits in use are tiny.
    private var order = [Key]()

    init(countLimit: Int) { self.countLimit = countLimit }

    func value(forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    func setValue(_ value: Value?, forKey key: Key) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = value
        order.removeAll { $0 == key }
        guard value != nil else { return }
        order.append(key)
        if order.count > countLimit { values[order.removeFirst()] = nil }
    }

    @discardableResult
    func removeValue(forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        order.removeAll { $0 == key }
        return values.removeValue(forKey: key)
    }

    func removeAll() { removeAllValues() }

    func removeAllValues() {
        lock.lock()
        defer { lock.unlock() }
        values.removeAll()
        order.removeAll()
    }

    var allValues: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return order.compactMap { values[$0] }
    }

    private func touch(_ key: Key) {
        guard order.last != key, let index = order.firstIndex(of: key) else { return }
        order.append(order.remove(at: index))
    }
}

// MARK: - PublishedObject

/// Forwards `objectWillChange` of a nested observable object to its owner.
@propertyWrapper
struct PublishedObject<Value: ObservableObject> where Value.ObjectWillChangePublisher == ObservableObjectPublisher {
    private var value: Value
    private var cancellable: AnyCancellable?

    init(wrappedValue: Value) { value = wrappedValue }

    @available(*, unavailable, message: "only usable in an ObservableObject class")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    static subscript<Owner: ObservableObject>(
        _enclosingInstance owner: Owner,
        wrapped _: ReferenceWritableKeyPath<Owner, Value>,
        storage storageKeyPath: ReferenceWritableKeyPath<Owner, Self>
    ) -> Value where Owner.ObjectWillChangePublisher == ObservableObjectPublisher {
        get {
            if owner[keyPath: storageKeyPath].cancellable == nil {
                owner[keyPath: storageKeyPath].cancellable = owner[keyPath: storageKeyPath].value.objectWillChange
                    .sink { [weak owner] _ in owner?.objectWillChange.send() }
            }
            return owner[keyPath: storageKeyPath].value
        }
        set {
            owner.objectWillChange.send()
            owner[keyPath: storageKeyPath].cancellable = nil
            owner[keyPath: storageKeyPath].value = newValue
        }
    }
}
