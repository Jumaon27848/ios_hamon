import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Event buffer, flushed by count, by time and when the app goes to background.
/// The defaults are those of custom events; ad load attempts use a second instance with their own limits.
///
/// With a `persistenceFile` the queue survives a restart: queued events and those sent but not yet
/// confirmed (``confirm(events:)``) are written to the file and sent again at the next launch.
final class HEventQueue {
  
  private let queue: DispatchQueue
  private var events: [HAnalyticsEvent] = []
  /// Handed to ``onFlush`` and not yet confirmed or put back. Kept on disk too, so a kill mid-send loses nothing.
  private var inFlight: [HAnalyticsEvent] = []
  private let persistenceFile: URL?
  private var saveScheduled = false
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
    maxQueuedEvents: Int = .max,
    persistenceFile: URL? = nil
  ) {
    self.queue = DispatchQueue(label: label, qos: .utility)
    self.maxEventsBeforeFlush = maxEventsBeforeFlush
    self.maxTimeBeforeFlush = maxTimeBeforeFlush
    self.maxBatchSize = maxBatchSize
    self.maxQueuedEvents = maxQueuedEvents
    self.persistenceFile = persistenceFile
    if persistenceFile != nil {
      queue.async { [weak self] in self?.restore() }
    }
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
      guard self.events.count + self.inFlight.count < self.maxQueuedEvents else {
#if DEBUG
        debugPrint("[Hamon] ⚠️ \(self.queue.label): limit of \(self.maxQueuedEvents) events reached, event dropped")
#endif
        return
      }
      
      self.events.append(event)
      self.scheduleSave()
      
      if self.firstEventTimestamp == nil {
        self.firstEventTimestamp = Date()
      }
      
      if self.events.count >= self.maxEventsBeforeFlush {
        self.flushOnQueue()
      }
    }
  }
  
  func flush() {
    queue.async { [weak self] in
      self?.flushOnQueue()
    }
  }
  
  /// Takes the events of a successful send off the queue (and off the disk).
  func confirm(events sent: [HAnalyticsEvent]) {
    queue.async { [weak self] in
      guard let self = self, self.persistenceFile != nil else { return }
      let uuids = Set(sent.map(\.uuid))
      self.inFlight.removeAll { uuids.contains($0.uuid) }
      self.scheduleSave()
    }
  }
  
  func clear() {
    queue.async { [weak self] in
      self?.events.removeAll()
      self?.firstEventTimestamp = nil
      self?.scheduleSave()
    }
  }
  
  // MARK: - Private Methods
  
  private func flushOnQueue() {
    guard !events.isEmpty else { return }
    if let pausedUntil = pausedUntil, Date() < pausedUntil { return }
    pausedUntil = nil
    
    let eventsToSend = Array(events.prefix(maxBatchSize))
    events.removeFirst(eventsToSend.count)
    if persistenceFile != nil {
      inFlight.append(contentsOf: eventsToSend)
    }
    // The rest goes with the next timer check.
    if events.isEmpty {
      firstEventTimestamp = nil
    }
    
    DispatchQueue.main.async {
      self.onFlush?(eventsToSend)
    }
  }
  
  // MARK: - Persistence
  
  /// Writes are coalesced: at most one every `saveDelay`, and at once when the app goes to background.
  private static let saveDelay: TimeInterval = 2
  
  private func scheduleSave() {
    guard persistenceFile != nil, !saveScheduled else { return }
    saveScheduled = true
    queue.asyncAfter(deadline: .now() + Self.saveDelay) { [weak self] in
      self?.save()
    }
  }
  
  private func save() {
    saveScheduled = false
    guard let file = persistenceFile else { return }
    let snapshot = inFlight + events
    do {
      if snapshot.isEmpty {
        if FileManager.default.fileExists(atPath: file.path) {
          try FileManager.default.removeItem(at: file)
        }
        return
      }
      let directory = file.deletingLastPathComponent()
      if !FileManager.default.fileExists(atPath: directory.path) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
      }
      try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    } catch {
#if DEBUG
      debugPrint("[Hamon] ❌ \(queue.label): failed to save queue: \(error.localizedDescription)")
#endif
    }
  }
  
  /// Puts events left by the previous launch in front of the queue; they go with the first flush.
  private func restore() {
    guard let file = persistenceFile, let data = try? Data(contentsOf: file) else { return }
    guard let saved = try? JSONDecoder().decode([HAnalyticsEvent].self, from: data) else {
#if DEBUG
      debugPrint("[Hamon] ⚠️ \(queue.label): saved queue is unreadable, dropped")
#endif
      try? FileManager.default.removeItem(at: file)
      return
    }
    guard !saved.isEmpty else { return }
    events = Array((saved + events).prefix(maxQueuedEvents))
    if firstEventTimestamp == nil {
      firstEventTimestamp = Date()
    }
#if DEBUG
    debugPrint("[Hamon] ℹ️ \(queue.label): restored \(saved.count) events")
#endif
  }
  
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
    flushAndSave()
  }
  
  @objc private func appWillTerminate() {
    flushAndSave()
  }
  
  /// Synchronous with a persistence file: the app may be suspended or killed right after this returns.
  private func flushAndSave() {
    guard persistenceFile != nil else {
      flush()
      return
    }
    queue.sync {
      flushOnQueue()
      save()
    }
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
      scheduleSave()
    }
    return drainedEvents
  }
  
  /// Puts events that failed to send back in front of the queue and holds flushes for `retryAfter`.
  /// Above the limit the newest events are dropped, as in ``add(event:)``.
  func postpone(events failed: [HAnalyticsEvent], retryAfter: TimeInterval) {
    queue.async { [weak self] in
      guard let self = self else { return }
      let uuids = Set(failed.map(\.uuid))
      self.inFlight.removeAll { uuids.contains($0.uuid) }
      self.events = Array((failed + self.events).prefix(max(0, self.maxQueuedEvents - self.inFlight.count)))
      self.scheduleSave()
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
      self?.scheduleSave()
      if self?.firstEventTimestamp == nil {
        self?.firstEventTimestamp = Date()
      }
    }
  }
}
