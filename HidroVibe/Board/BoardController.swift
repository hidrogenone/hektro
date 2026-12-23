import AppKit
import HidroVibeKit

@MainActor
final class BoardController {
    let scrollView = BoardScrollView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
    private(set) var cards: [ConsoleCardView] = []
    private(set) weak var selectedCard: ConsoleCardView?
    /// Called when the user types into a card (used to dismiss its resume toast).
    var onUserTyped: ((ConsoleCardView) -> Void)?

    private static let spaceKey: UInt16 = 49
    private static let escapeKey: UInt16 = 53

    /// Where one wheel gesture goes. Decided when the fingers land (see `WheelGestureLatch`).
    private enum WheelRoute { case board, zoom, terminal(ConsoleCardView), elsewhere }
    private var wheelLatch = WheelGestureLatch<WheelRoute>()
    private var monitors: [Any] = []
    private var resignKeyObserver: NSObjectProtocol?
    /// Space is down while the board owns the keyboard: the next left drag pans.
    private var spaceHeld = false
    /// Link mode: returns true when it consumed a click on a card.
    var onCardClickIntercept: ((ConsoleCardView) -> Bool)?
    /// A left drag that started with space held; it pans until the mouse goes up.
    private var spacePanning = false
    /// Window point of the previous event of a Space-pan drag. The pan follows pointer locations,
    /// like the canvas drag: posted events (scripts, accessibility tools) carry zero deltaX/Y.
    private var spacePanLast: NSPoint?

    init() {
        scrollView.canvas.onEmptyClick = { [weak self] in self?.select(nil) }
        scrollView.onWindowWillChange = { [weak self] new in
            if new == nil { self?.focusedBeforeLeaving = self?.focusedCard() }
        }
        scrollView.onWindowChange = { [weak self] in self?.windowChanged() }
        installEventMonitors()
    }

    /// The card that had the keyboard when the board left its window (practice board swap).
    private weak var focusedBeforeLeaving: ConsoleCardView?

    /// Back in a window after a swap: SwiftUI removing the board dropped first responder, so give the
    /// keyboard back to the card that had it (or to the canvas), and refresh the focus icons. A card
    /// focused in the meantime (a spawn) keeps its focus.
    private func windowChanged() {
        resetInputState()
        guard scrollView.window != nil else { return }
        let card = focusedBeforeLeaving
        focusedBeforeLeaving = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, scrollView.window != nil else { return }
            if let card, card.superview === scrollView.canvas { focus(card) }
            else if !cards.contains(where: \.terminalIsFocused) { unfocusAll() }
        }
    }

    /// Drops gesture and space-pan state whose ending events can no longer reach the board.
    private func resetInputState() {
        wheelLatch.reset()
        spaceHeld = false
        spacePanning = false
        spacePanLast = nil
    }

    isolated deinit {
        removeMonitors()
    }

    /// Removes the local event monitors (they would otherwise outlive the board).
    func removeMonitors() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
        resignKeyObserver = nil
    }

    func add(_ card: ConsoleCardView) {
        cards.append(card)
        scrollView.canvas.addSubview(card)
    }

    func remove(_ card: ConsoleCardView) {
        cards.removeAll { $0 === card }
        if selectedCard === card { selectedCard = nil }
        if case .terminal(let routed)? = wheelLatch.held, routed === card { wheelLatch.reset() }
        card.removeFromSuperview()
    }

    /// Shows only `visible` cards (workspace switch); hidden cards stay alive off the canvas.
    func show(only visible: [ConsoleCardView]) {
        // A gesture latched on a card that is about to be hidden must not outlive the switch.
        wheelLatch.reset()
        for card in cards where !visible.contains(where: { $0 === card }) { card.removeFromSuperview() }
        for card in visible where card.superview == nil { scrollView.canvas.addSubview(card) }
    }

    func select(_ card: ConsoleCardView?) {
        selectedCard?.isSelected = false
        selectedCard = card
        card?.isSelected = true
        // Bring to front by reordering (views present in both arrays are not removed, so the
        // terminal keeps first responder and its render loop).
        if let card, let parent = card.superview, parent.subviews.last !== card {
            parent.subviews = parent.subviews.filter { $0 !== card } + [card]
        }
    }

    func focus(_ card: ConsoleCardView) {
        select(card)
        scrollView.window?.makeFirstResponder(card.host.view)
        updateFocusIcons()
    }

    func unfocusAll() {
        scrollView.window?.makeFirstResponder(scrollView.canvas)
        updateFocusIcons()
    }

    func updateFocusIcons() {
        for card in cards { card.setFocused(card.terminalIsFocused) }
    }

    /// Front-most card under a window point. `select` reorders the canvas, so the canvas's
    /// subview order is the z-order; `cards` is only the order they were added in.
    private func card(at windowPoint: NSPoint) -> ConsoleCardView? {
        let canvas = scrollView.canvas
        let point = canvas.convert(windowPoint, from: nil)
        return canvas.subviews.last { !($0 is TeamFrameView) && $0.frame.contains(point) } as? ConsoleCardView
    }

    /// The card whose terminal is first responder (not its rename field, not an alert).
    private func focusedCard() -> ConsoleCardView? {
        cards.first { $0.terminalIsFocused }
    }

    // MARK: Event routing

    /// The board's window, if the event belongs to it (two nil windows do not match).
    private func boardWindow(for event: NSEvent) -> NSWindow? {
        guard let window = scrollView.window, event.window === window else { return nil }
        return window
    }

    /// True when the top-most view under the event is the board or something on it, so chrome
    /// laid over the board (top bar, rail, toasts) keeps its own scroll, pinch and clicks.
    private func boardIsUnder(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = content.hitTest(point) else { return false }
        return hit.isDescendant(of: scrollView)
    }

    /// Space pans only when the board itself has the keyboard: nothing, the window or the
    /// canvas. Not a terminal, not a text field (rename), not a control on a card (a focused
    /// Restart button under Full Keyboard Access) and not other chrome.
    private func boardHasKeyboard(_ window: NSWindow) -> Bool {
        let responder = window.firstResponder
        return responder == nil || responder === window || responder === scrollView.canvas
    }

    private func installEventMonitors() {
        // SwiftTerm's scrollWheel is public (not open) and swallows every wheel event, so wheel
        // routing happens here.
        let wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return self.routeWheel(event)
        }
        let pinch = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            guard let self, let window = self.boardWindow(for: event), self.boardIsUnder(event, in: window) else { return event }
            self.scrollView.magnify(with: event)
            if event.magnification != 0 { self.scrollView.onUserGesture?(.zoom) }
            return nil
        }
        let down = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.routeMouseDown(event)
        }
        let dragged = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            guard let self, self.spacePanning, self.boardWindow(for: event) != nil else { return event }
            let point = event.locationInWindow
            if let last = self.spacePanLast {
                self.scrollView.pan(byWindowDelta: CGVector(dx: point.x - last.x, dy: point.y - last.y))
            }
            self.spacePanLast = point
            return nil
        }
        let up = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self, self.spacePanning else { return event }
            // There is one mouse: any button-up ends the pan, but only the board's own is consumed.
            self.spacePanning = false
            self.spacePanLast = nil
            (self.spaceHeld ? NSCursor.openHand : NSCursor.arrow).set()
            return self.boardWindow(for: event) == nil ? event : nil
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.routeKey(event)
        }
        for token in [wheel, pinch, down, dragged, up, keys] {
            if let token { monitors.append(token) }
        }
        // A space key-up that lands in another app would leave the pan armed.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let resigned = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let window = self.scrollView.window, resigned == ObjectIdentifier(window) else { return }
                self.spaceHeld = false
                self.spacePanning = false
                self.spacePanLast = nil
            }
        }
    }

    /// Control held → zoom about the pointer, anywhere on the board (over a terminal too); wheel
    /// over the focused card → its terminal; anywhere else on the board → pan. Decided once per
    /// trackpad gesture: a flick that starts over an unfocused card keeps panning even when the
    /// pan brings the focused card under the pointer.
    private func routeWheel(_ event: NSEvent) -> NSEvent? { routeWheel(event, in: boardWindow(for: event)) }

    /// `routeWheel` with the board's window already looked up (nil: the event is not the board's).
    /// Internal for the app checks: an NSEvent made from a CGEvent carries no window.
    func routeWheel(_ event: NSEvent, in boardWindow: NSWindow?) -> NSEvent? {
        let phased = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        guard let window = boardWindow else {
            // A trackpad gesture is under way in another window, so ours is over even if its
            // `ended`/`cancelled` never reached us.
            if phased { wheelLatch.reset() }
            return event
        }
        let decide: () -> WheelRoute = {
            guard self.boardIsUnder(event, in: window) else { return .elsewhere }
            if event.modifierFlags.contains(.control) { return .zoom }
            if let card = self.card(at: event.locationInWindow), card.terminalIsFocused { return .terminal(card) }
            return .board
        }
        var route = wheelLatch.target(phase: event.phase, momentumPhase: event.momentumPhase, decide: decide)
        if case .terminal(let card) = route, card.superview !== scrollView.canvas {
            // The latched terminal left the canvas (closed, workspace switch): decide afresh.
            wheelLatch.reset()
            route = wheelLatch.target(phase: event.phase, momentumPhase: event.momentumPhase, decide: decide)
        }
        switch route {
        case .elsewhere:
            return event
        case .board:
            scrollView.scrollWheel(with: event)
            // Two-finger scroll that really moved the board; resting fingers (mayBegin, cancelled) are not a pan.
            if event.phase != .mayBegin, event.phase != .cancelled,
               event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
                scrollView.onUserGesture?(.pan)
            }
            return nil
        case .zoom:
            // Momentum after the fingers lift would keep zooming on its own; only the fingers zoom.
            guard event.momentumPhase.isEmpty else { return nil }
            let factor = BoardCamera.wheelZoomFactor(deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                                     invertedFromDevice: event.isDirectionInvertedFromDevice)
            if factor != 1 { scrollView.userZoom(by: factor, at: event.locationInWindow) }
            return nil
        case .terminal(let card):
            card.host.view.scrollWheel(with: event)
            return nil
        }
    }

    private func routeMouseDown(_ event: NSEvent) -> NSEvent? {
        guard let window = boardWindow(for: event), boardIsUnder(event, in: window) else { return event }
        if spaceHeld {
            spacePanning = true
            spacePanLast = event.locationInWindow
            NSCursor.closedHand.set()
            return nil
        }
        if let card = card(at: event.locationInWindow), let intercept = onCardClickIntercept, intercept(card) {
            return nil // link mode took the click
        }
        // Clicking a card body selects it (the terminal then takes focus from the click itself).
        if let card = card(at: event.locationInWindow),
           card.convert(event.locationInWindow, from: nil).y > ConsoleCardView.titleBarHeight {
            select(card)
            card.hideNotice() // a click on the card dismisses its tip
        }
        DispatchQueue.main.async { [weak self] in self?.updateFocusIcons() }
        return event
    }

    /// ⌘⇧Esc unfocuses; Shift+Enter → LF and the typed callback only for a focused terminal;
    /// space arms a drag-pan when the board has the keyboard.
    private func routeKey(_ event: NSEvent) -> NSEvent? {
        guard let window = boardWindow(for: event) else { return event }
        // Caps Lock and fn are states, not chords.
        let chord = event.modifierFlags.intersection([.shift, .control, .option, .command])
        if event.type == .keyUp, event.keyCode == Self.spaceKey, spaceHeld {
            spaceHeld = false
            if !spacePanning { NSCursor.arrow.set() }
            return nil
        }
        if event.type == .keyDown, event.keyCode == Self.escapeKey, chord == [.command, .shift] {
            unfocusAll()
            return nil
        }
        // ⌘+ zooms in like the menu's ⌘= (board/F3). A key-monitor case rather than a second menu
        // item, so the Board menu shows Zoom In once. Before the focused-terminal branch: SwiftTerm
        // would otherwise drop the chord.
        if event.type == .keyDown,
           BoardShortcut.isZoomIn(charactersIgnoringModifiers: event.charactersIgnoringModifiers, command: chord.contains(.command),
                                  control: chord.contains(.control), option: chord.contains(.option)) {
            scrollView.userZoom(by: 1.25)
            return nil
        }
        if let focused = focusedCard() {
            if event.type == .keyDown {
                if TypingFilter.isTyping(characters: event.characters, command: chord.contains(.command),
                                         control: chord.contains(.control)) {
                    onUserTyped?(focused)
                }
                if focused.host.translateKeyDown(event) { return nil }
            }
            return event
        }
        if event.type == .keyDown, event.keyCode == Self.spaceKey, chord.isEmpty, boardHasKeyboard(window) {
            spaceHeld = true
            if !spacePanning { NSCursor.openHand.set() }
            return nil
        }
        return event
    }
}
