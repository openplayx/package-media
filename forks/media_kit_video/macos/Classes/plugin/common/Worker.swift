// https://stackoverflow.com/questions/49043257/how-to-ensure-to-run-some-code-on-same-background-thread/49075382#49075382
//
// @unchecked Sendable: all mutable state (`queue`, `canceled`) is guarded by
// `lock`, and the dedicated thread is woken through `semaphore`, so the worker
// can be shared with the thread it starts and with any caller of `enqueue`.
final class Worker: @unchecked Sendable {
  public typealias Job = () -> Void

  private let semaphore = DispatchSemaphore(value: 0)
  private let lock = NSRecursiveLock()
  private var thread: Thread?
  private var queue = [Job]()
  private var canceled: Bool = false

  init() {
    let thread = Thread { [self] in self.loop() }
    // Frame rendering has UI deadlines even when a background task opens
    // the player. Do not inherit the launcher's scheduling priority.
    thread.name = "media_kit.video.renderer"
    thread.qualityOfService = .userInteractive
    self.thread = thread
    thread.start()
  }

  public func cancel() {
    signalCancel()
    thread?.cancel()
  }

  public func enqueue(_ job: @escaping Job) {
    locked {
      queue.append(job)
    }

    semaphore.signal()
  }

  private func loop() {
    while true {
      semaphore.wait()

      if isCanceled() {
        return
      }

      let job = getFirstJob()
      job()
    }
  }

  private func signalCancel() {
    locked {
      canceled = true
    }

    semaphore.signal()
  }

  private func isCanceled() -> Bool {
    let c = locked {
      canceled
    }

    return c
  }

  private func getFirstJob() -> Job {
    let job = locked {
      queue.removeFirst()
    }

    return job
  }

  private func locked<T>(do block: () -> T) -> T {
    lock.lock()
    defer {
      lock.unlock()
    }

    return block()
  }
}
