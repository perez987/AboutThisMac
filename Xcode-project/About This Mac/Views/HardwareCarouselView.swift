//
//  HardwareCarouselView.swift
//  About This Mac
//
//  Shared carousel for the Displays and Storage tabs: chevrons, page indicator,
//  mouse drag / two-finger trackpad swipe and wrap-around (infinite) paging.
//  Based on HardwareCarouselView from iTGower/AboutThisMac (commits e6ae2ed, b6b6ae8).
//

import AppKit
import SwiftUI

struct HardwareCarouselView<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @Binding var currentIndex: Int

    // Layout and style (defaults match the Storage tab)
    var cardWidth: CGFloat? = 295
    var horizontalSpacing: CGFloat = 16
    var horizontalPadding: CGFloat = 8
    var chevronSize: CGFloat = 16
    var chevronWeight: Font.Weight = .bold
    var chevronFrame: CGFloat = 28
    var alwaysShowChevrons: Bool = true
    var dotSize: CGFloat = 5
    var dotSpacing: CGFloat = 6
    var activeDotColor: Color = Color.primary.opacity(0.7)
    var inactiveDotColor: Color = Color.primary.opacity(0.2)
    var indicatorTopPadding: CGFloat = 16
    var indicatorBottomPadding: CGFloat = 8
    var dragMinimumDistance: CGFloat = 20
    var dragThreshold: CGFloat = 30
    var animationDuration: Double = 0.25
    /// Going past the last item shows the first one, and vice versa
    var wrapAround: Bool = true
    var transition: AnyTransition = .asymmetric(
        insertion: .move(edge: .trailing).combined(with: .opacity),
        removal: .move(edge: .leading).combined(with: .opacity)
    )

    @ViewBuilder let content: (Item) -> Content

    private var canPage: Bool { items.count > 1 }
    private var canGoBack: Bool { wrapAround ? canPage : currentIndex > 0 }
    private var canGoForward: Bool { wrapAround ? canPage : currentIndex < items.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: horizontalSpacing) {
                if alwaysShowChevrons || canPage {
                    chevronButton("chevron.left", enabled: canGoBack, action: previousItem)
                }

                ZStack {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index == currentIndex {
                            content(item)
                                .transition(transition)
                        }
                    }
                }
                .frame(width: cardWidth)
                .pagingSwipe(
                    dragMinimumDistance: dragMinimumDistance,
                    dragThreshold: dragThreshold,
                    onPrevious: previousItem,
                    onNext: nextItem
                )

                if alwaysShowChevrons || canPage {
                    chevronButton("chevron.right", enabled: canGoForward, action: nextItem)
                }
            }
            .padding(.horizontal, horizontalPadding)

            if canPage {
                HStack(spacing: dotSpacing) {
                    ForEach(0..<items.count, id: \.self) { index in
                        Circle()
                            .fill(index == currentIndex ? activeDotColor : inactiveDotColor)
                            .frame(width: dotSize, height: dotSize)
                            .contentShape(Rectangle())
                            .onTapGesture { select(index) }
                    }
                }
                .padding(.top, indicatorTopPadding)
                .padding(.bottom, indicatorBottomPadding)
            }
        }
        // Keep the same item selected when the list changes (a volume mounts, a display
        // is connected...); if it is gone, stay within bounds.
        .onChange(of: items.map(\.id)) { oldIDs, newIDs in
            if oldIDs.indices.contains(currentIndex),
               let newIndex = newIDs.firstIndex(of: oldIDs[currentIndex]) {
                currentIndex = newIndex
            } else if currentIndex >= newIDs.count {
                currentIndex = max(0, newIDs.count - 1)
            }
        }
    }

    // MARK: - Navigation

    private func chevronButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: chevronSize, weight: chevronWeight))
                .foregroundColor(enabled ? Color.primary : Color.secondary.opacity(0.2))
                .frame(width: chevronFrame, height: chevronFrame)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func select(_ index: Int) {
        guard items.indices.contains(index), index != currentIndex else { return }
        withAnimation(.easeInOut(duration: animationDuration)) {
            currentIndex = index
        }
    }

    private func previousItem() {
        guard canPage else { return }
        if currentIndex > 0 {
            select(currentIndex - 1)
        } else if wrapAround {
            select(items.count - 1)
        }
    }

    private func nextItem() {
        guard canPage else { return }
        if currentIndex < items.count - 1 {
            select(currentIndex + 1)
        } else if wrapAround {
            select(0)
        }
    }
}

// MARK: - Paging Gestures

/// Pages a carousel with a horizontal mouse drag or a two-finger trackpad swipe.
/// `onPrevious` / `onNext` are expected to do their own bounds checks.
private struct PagingSwipeModifier: ViewModifier {
    let dragMinimumDistance: CGFloat
    let dragThreshold: CGFloat
    let onPrevious: () -> Void
    let onNext: () -> Void

    private static let scrollDeltaThreshold: CGFloat = 15
    private static let swipeDebounce: TimeInterval = 0.35

    /// The scroll monitor outlives this struct's copies: it reads the latest handlers from here,
    /// so it never pages with an item list captured when the tab first appeared.
    private final class Handlers {
        var onPrevious: () -> Void = {}
        var onNext: () -> Void = {}
    }

    @State private var handlers = Handlers()
    @State private var scrollMonitor: Any?
    @State private var lastSwipeTime: Date = .distantPast

    func body(content: Content) -> some View {
        handlers.onPrevious = onPrevious
        handlers.onNext = onNext
        return content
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
        let handlers = handlers
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let deltaX = event.scrollingDeltaX
            if abs(deltaX) > abs(event.scrollingDeltaY) && abs(deltaX) > Self.scrollDeltaThreshold {
                let now = Date()
                if now.timeIntervalSince(lastSwipeTime) > Self.swipeDebounce {
                    lastSwipeTime = now
                    if deltaX < 0 { handlers.onNext() } else { handlers.onPrevious() }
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

private extension View {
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
