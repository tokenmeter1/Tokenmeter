#if !canImport(Combine)
import Foundation

// The shared code marks its stores `ObservableObject` with `@Published` properties so SwiftUI redraws on the
// Mac. Linux has no Combine and no SwiftUI: the service reads the stores when it is asked. These stand-ins let
// the same source compile, and carry the little of Combine the stores use among themselves: Gizmo listening
// to the usage store with `$days.dropFirst().receive(on:).sink` and `counted.receive(on:).sink`.

protocol ObservableObject: AnyObject {}

/// Keeps a `sink` alive; letting go of it stops the listening.
final class AnyCancellable: Hashable {
    private let cancelAction: () -> Void
    init(_ cancel: @escaping () -> Void) { cancelAction = cancel }
    deinit { cancelAction() }
    func cancel() { cancelAction() }
    func store(in set: inout Set<AnyCancellable>) { set.insert(self) }
    static func == (a: AnyCancellable, b: AnyCancellable) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// The listeners of one published property or subject. Used from the main actor only, like the stores.
final class Listeners<Output> {
    private var handlers: [Int: (Output) -> Void] = [:]
    private var next = 0

    func add(_ handler: @escaping (Output) -> Void) -> AnyCancellable {
        let id = next
        next += 1
        handlers[id] = handler
        return AnyCancellable { [weak self] in self?.handlers[id] = nil }
    }

    func send(_ value: Output) {
        for id in handlers.keys.sorted() { handlers[id]?(value) }
    }
}

/// What `$property` and a subject hand out: something to `sink` on. Values are always delivered on the main
/// queue a moment later, in the order they were sent, which is what `receive(on: RunLoop.main)` asks for.
struct Listening<Output> {
    fileprivate let listeners: Listeners<Output>
    /// A published property gives a new listener its current value first, as Combine does.
    fileprivate var current: (() -> Output)?
    fileprivate var skip = 0

    func dropFirst(_ count: Int = 1) -> Listening<Output> {
        var copy = self
        copy.skip += count
        return copy
    }

    func receive<Scheduler>(on scheduler: Scheduler) -> Listening<Output> { self }

    func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
        var skip = self.skip
        let deliver: (Output) -> Void = { value in
            if skip > 0 {
                skip -= 1
                return
            }
            DispatchQueue.main.async { receiveValue(value) }
        }
        if let current { deliver(current()) }
        return listeners.add(deliver)
    }
}

@propertyWrapper
struct Published<Value> {
    private final class Box {
        var value: Value
        let listeners = Listeners<Value>()
        init(_ value: Value) { self.value = value }
    }

    private let box: Box

    init(wrappedValue: Value) { box = Box(wrappedValue) }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set {
            box.value = newValue
            box.listeners.send(newValue)
        }
        // Changes in place (`rows.append(…)`) without copying the value first.
        nonmutating _modify {
            yield &box.value
            box.listeners.send(box.value)
        }
    }

    var projectedValue: Listening<Value> {
        let box = self.box
        return Listening(listeners: box.listeners, current: { box.value })
    }
}

final class PassthroughSubject<Output, Failure: Error> {
    private let listeners = Listeners<Output>()
    init() {}
    func send(_ value: Output) { listeners.send(value) }
    func receive<Scheduler>(on scheduler: Scheduler) -> Listening<Output> { Listening(listeners: listeners, current: nil) }
    func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
        Listening(listeners: listeners, current: nil).sink(receiveValue: receiveValue)
    }
}
#endif
