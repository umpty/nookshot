/// Tasks that have to be done before the application may end.
@MainActor
final class PendingWork {
  private var tasks: [Int: Task<Void, Never>] = [:]
  private var last = 0

  /// Starts `work`, which others may wait for with `settle`.
  @discardableResult
  func start(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    last += 1
    let number = last
    let task = Task {
      await work()
      tasks[number] = nil
    }
    tasks[number] = task
    return task
  }

  /// Returns when nothing is left, also of what was started in the meantime.
  func settle() async {
    while let task = tasks.values.first { await task.value }
  }
}
