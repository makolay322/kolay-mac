// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit

final class ObservationToken {
    private let cancellationClosure: () -> Void
    private var cancelled = false

    init(cancellationClosure: @escaping () -> Void) {
        self.cancellationClosure = cancellationClosure
    }

    deinit {
        cancel()
    }

    private var lifetimeAssociation: LifetimeAssociation?

    @discardableResult
    func tieToLifetime(of weaklyHeldObject: AnyObject) -> Self {
        lifetimeAssociation = LifetimeAssociation(of: self, with: weaklyHeldObject) { [weak self] in
            self?.cancellationClosure()
        }

        return self
    }

    func removeLifetime() {
        lifetimeAssociation?.cancel()
    }

    func cancel() {
        guard !cancelled else {
            return
        }

        cancelled = true
        cancellationClosure()
    }
}
