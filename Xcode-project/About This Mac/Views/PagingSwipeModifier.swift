//
//  PagingSwipeModifier.swift
//  About This Mac
//
//  Shared paging gestures for the Displays and Storage carousels.
//

import AppKit
import SwiftUI

/// Pages a carousel with a horizontal mouse drag or a two-finger trackpad swipe.
/// `onPrevious` / `onNext` are expected to do their own bounds checks.
private struct PagingSwipeModifier: ViewModifier {
    let dragMinimumDistance: CGFloat
    let dragThreshold: CGFloat
    let onPrevious: () -> Void
    let onNext: () -> Void

    private static let scrollDeltaThreshold: CGFloat = 15
    private static let swipeDebounce: TimeInterval = 0.35

    @State private var scrollMonitor: Any?
    @State private var lastSwipeTime: Date = .distantPast

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            // Dragging with a mouse or with one finger while pressing down
            .gesture(
                DragGesture(minimumDistance: dragMinimumDistance)
                    .onEnded { value in
                        if value.translation.width < -dragThreshold {
                            onNext()
                        } else if value.translation.width > dragThreshold {
                            onPrevious()
                        }
                    }
            )
            .onAppear(perform: installScrollMonitor)
            .onDisappear(perform: removeScrollMonitor)
    }

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let deltaX = event.scrollingDeltaX
            if abs(deltaX) > abs(event.scrollingDeltaY) && abs(deltaX) > Self.scrollDeltaThreshold {
                let now = Date()
                if now.timeIntervalSince(lastSwipeTime) > Self.swipeDebounce {
                    lastSwipeTime = now
                    if deltaX < 0 { onNext() } else { onPrevious() }
                }
            }
            return event
        }
    }

    private func removeScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }
}

extension View {
    func pagingSwipe(
        dragMinimumDistance: CGFloat,
        dragThreshold: CGFloat,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void
    ) -> some View {
        modifier(PagingSwipeModifier(
            dragMinimumDistance: dragMinimumDistance,
            dragThreshold: dragThreshold,
            onPrevious: onPrevious,
            onNext: onNext
        ))
    }
}
