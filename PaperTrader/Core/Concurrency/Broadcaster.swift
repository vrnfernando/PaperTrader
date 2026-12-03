import Foundation
import os

/// Fans values out to any number of `AsyncStream` subscribers, grouped by key.
///
/// Subscribing is synchronous, so a subscriber never misses a value yielded after `subscribe`
/// returns. With `replaysLatest`, each new subscriber first receives the latest value for its key.
/// Slow subscribers keep only the newest `bufferSize` values.
final class KeyedBroadcaster<Key: Hashable & Sendable, Element: Sendable>: Sendable {
    private struct State: Sendable {
        var subscribers: [Key: [UUID: AsyncStream<Element>.Continuation]] = [:]
        var latest: [Key: Element] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let bufferSize: Int
    private let replaysLatest: Bool

    init(bufferSize: Int, replaysLatest: Bool = true) {
        self.bufferSize = max(1, bufferSize)
        self.replaysLatest = replaysLatest
    }

    /// `onTermination` runs after the subscriber is removed, e.g. when its task is cancelled.
    func subscribe(_ key: Key, onTermination: (@Sendable () -> Void)? = nil) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self, bufferingPolicy: .bufferingNewest(bufferSize))
        let id = UUID()
        state.withLock { state in
            state.subscribers[key, default: [:]][id] = continuation
            // Replay inside the lock so a concurrent `yield` cannot overtake the replayed value.
            if let latest = state.latest[key] { continuation.yield(latest) }
        }
        continuation.onTermination = { [weak self] _ in
            self?.remove(id, key: key)
            onTermination?()
        }
        return stream
    }

    func yield(_ element: Element, to key: Key) {
        state.withLock { state in
            if replaysLatest { state.latest[key] = element }
            state.subscribers[key]?.values.forEach { $0.yield(element) }
        }
    }

    /// Keys that currently have at least one subscriber.
    var activeKeys: Set<Key> {
        state.withLock { state in Set(state.subscribers.filter { !$0.value.isEmpty }.keys) }
    }

    private func remove(_ id: UUID, key: Key) {
        state.withLock { state in
            state.subscribers[key]?[id] = nil
            if state.subscribers[key]?.isEmpty == true { state.subscribers[key] = nil }
        }
    }
}

/// A single-channel `KeyedBroadcaster`.
final class Broadcaster<Element: Sendable>: Sendable {
    private let keyed: KeyedBroadcaster<Int, Element>

    init(bufferSize: Int, initial: Element? = nil, replaysLatest: Bool = true) {
        keyed = KeyedBroadcaster(bufferSize: bufferSize, replaysLatest: replaysLatest)
        if let initial { keyed.yield(initial, to: 0) }
    }

    func subscribe() -> AsyncStream<Element> {
        keyed.subscribe(0)
    }

    func yield(_ element: Element) {
        keyed.yield(element, to: 0)
    }
}
