import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// In-memory event buffer, flushed by count, by time and when the app goes to background.
/// The defaults are those of custom events; ad load attempts use a second instance with their own limits.
final class HEventQueue {
  
  private let queue: DispatchQueue
  private var events: [HAnalyticsEvent] = []
  private var firstEventTimestamp: Date?
  private var flushTimer: Timer?
  /// Set by ``postpone(events:retryAfter:)``: no flush before it, so a failing send is not repeated at once.
  private var pausedUntil: Date?
  
  private let maxEventsBeforeFlush: Int
  private let maxTimeBeforeFlush: TimeInterval
  /// Most events in one flush; the rest wait for the next one.
  private let maxBatchSize: Int
  /// Most events kept; new ones are dropped above it.
  private let maxQueuedEvents: Int
  
  var onFlush: (([HAnalyticsEvent]) -> Void)?
  
  init(
    label: String = "com.hamon.eventqueue",
    maxEventsBeforeFlush: Int = 10,
    maxTimeBeforeFlush: TimeInterval = 10.0,
    maxBatchSize: Int = .max,
    maxQueuedEvents: Int = .max
  ) {
    self.queue = DispatchQueue(label: label, qos: .utility)
    self.maxEventsBeforeFlush = maxEventsBeforeFlush
    self.maxTimeBeforeFlush = maxTimeBeforeFlush
    self.maxBatchSize = maxBatchSize
    self.maxQueuedEvents = maxQueuedEvents
    setupTimer()
    setupBackgroundObservers()
  }
  
  deinit {
    flushTimer?.invalidate()
    NotificationCenter.default.removeObserver(self)
  }
  
  // MARK: - Public Methods
  
  func add(event: HAnalyticsEvent) {
    queue.async { [weak self] in
      guard let self = self else { return }
      guard self.events.count < self.maxQueuedEvents else {
#if DEBUG
        debugPrint("[Hamon] ⚠️ \(self.queue.label): limit of \(self.maxQueuedEvents) events reached, event dropped")
#endif
        return
      }
      
      self.events.append(event)
      
      if self.firstEventTimestamp == nil {
        self.firstEventTimestamp = Date()
      }
      
      if self.events.count >= self.maxEventsBeforeFlush {
        self.flush()
      }
    }
  }
  
  func flush() {
    queue.async { [weak self] in
      guard let self = self else { return }
      
      guard !self.events.isEmpty else { return }
      if let pausedUntil = self.pausedUntil, Date() < pausedUntil { return }
      self.pausedUntil = nil
      
      let eventsToSend = Array(self.events.prefix(self.maxBatchSize))
      self.events.removeFirst(eventsToSend.count)
      // The rest goes with the next timer check.
      if self.events.isEmpty {
        self.firstEventTimestamp = nil
      }
      
      DispatchQueue.main.async {
        self.onFlush?(eventsToSend)
      }
    }
  }
  
  func clear() {
    queue.async { [weak self] in
      self?.events.removeAll()
      self?.firstEventTimestamp = nil
    }
  }
  
  // MARK: - Private Methods
  
  private func setupTimer() {
    DispatchQueue.main.async { [weak self] in
      self?.flushTimer = Timer.scheduledTimer(
        withTimeInterval: 1.0,
        repeats: true
      ) { [weak self] _ in
        self?.checkTimeBasedFlush()
      }
    }
  }
  
  private func checkTimeBasedFlush() {
    queue.async { [weak self] in
      guard let self = self,
            let firstTimestamp = self.firstEventTimestamp else {
        return
      }
      
      let elapsed = Date().timeIntervalSince(firstTimestamp)
      if elapsed >= self.maxTimeBeforeFlush {
        self.flush()
      }
    }
  }
  
  private func setupBackgroundObservers() {
#if canImport(UIKit)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appDidEnterBackground),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appWillTerminate),
      name: UIApplication.willTerminateNotification,
      object: nil
    )
#endif
  }
  
  @objc private func appDidEnterBackground() {
    flush()
  }
  
  @objc private func appWillTerminate() {
    flush()
  }
}

extension HEventQueue {
  /// Drains events and flushes queue
  func drain() -> [HAnalyticsEvent] {
    var drainedEvents: [HAnalyticsEvent] = []
    queue.sync {
      drainedEvents = events
      events.removeAll()
      firstEventTimestamp = nil
    }
    return drainedEvents
  }
  
  /// Puts events that failed to send back in front of the queue and holds flushes for `retryAfter`.
  /// Above the limit the newest events are dropped, as in ``add(event:)``.
  func postpone(events failed: [HAnalyticsEvent], retryAfter: TimeInterval) {
    queue.async { [weak self] in
      guard let self = self else { return }
      self.events = Array((failed + self.events).prefix(self.maxQueuedEvents))
      if self.firstEventTimestamp == nil {
        self.firstEventTimestamp = Date()
      }
      self.pausedUntil = Date().addingTimeInterval(retryAfter)
    }
  }
  
  /// Adds few events back to queue
  func add(events newEvents: [HAnalyticsEvent]) {
    queue.async { [weak self] in
      self?.events.append(contentsOf: newEvents)
      if self?.firstEventTimestamp == nil {
        self?.firstEventTimestamp = Date()
      }
    }
  }
}
