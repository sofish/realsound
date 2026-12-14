import Foundation

enum Command {
  case refresh
  case save(GroupDraft, activate: Bool)
  case remove(MultiOutput)
  case select(String)
  case level(route: String, member: String?, action: LevelAction)
  case audition(String)
}

/// All mutable fields are confined to queue. Both callbacks are delivered to the main actor.
final class AudioEngine: @unchecked Sendable {
  typealias Completion = @MainActor @Sendable (Error?) -> Void
  typealias Change = @MainActor @Sendable (AudioState?, Error?) -> Void
  private let queue = DispatchQueue(label: "com.realsound.audio", qos: .userInitiated)
  private let onChange: Change
  private let routing = Routing()
  private var mix = Mix()
  private var observer: AudioObserver?
  private var refreshScheduled = false

  init(onChange: @escaping Change) {
    self.onChange = onChange
  }

  func start() {
    queue.async { [weak self] in
      guard let self else { return }
      observer = AudioObserver(queue: queue) { [weak self] in self?.scheduleRefresh() }
      observer?.observe(AudioState())
      publish()
    }
  }

  private func scheduleRefresh() {
    dispatchPrecondition(condition: .onQueue(queue))
    guard !refreshScheduled else { return }
    refreshScheduled = true
    queue.asyncAfter(deadline: .now() + .milliseconds(80)) { [weak self] in
      self?.refreshScheduled = false
      self?.publish()
    }
  }

  private func publish(error: Error? = nil, completion: Completion? = nil) {
    dispatchPrecondition(condition: .onQueue(queue))
    var state: AudioState?
    var failure = error
    do {
      let snapshot = try HAL.snapshot()
      observer?.observe(snapshot)
      state = snapshot
    } catch {
      failure = failure ?? error
    }
    DispatchQueue.main.async { [state, failure, onChange] in
      onChange(state, failure)
      completion?(failure)
    }
  }

  func perform(_ command: Command, completion: Completion? = nil) {
    queue.async { [weak self] in
      guard let self else { return }
      do {
        switch command {
        case .refresh: break
        case .select(let uid): try routing.select(uid)
        case .remove(let group): try routing.remove(group)
        case .save(let draft, let activate): try routing.save(draft, activate: activate)
        case .audition(let uid):
          let state = try HAL.snapshot()
          guard let item = state.output(uid), item.available,
                !item.aggregate || state.group(uid).map(state.ready) == true else {
            throw AudioFailure("This output isn’t ready to play.")
          }
          try TestSound.play(on: item)
        case .level(let route, let member, let action):
          try changeLevel(route, member, action)
        }
        publish(completion: completion)
      } catch {
        publish(error: error, completion: completion)
      }
    }
  }

  private func changeLevel(_ route: String, _ member: String?, _ action: LevelAction) throws {
    let state = try HAL.snapshot()
    guard state.defaultUID == route else { throw AudioFailure("System output changed.") }
    let targets: [Output]
    if let member, let group = state.currentGroup {
      targets = state.connected(group).filter { $0.id == member && $0.level != nil }
    } else if member == nil {
      targets = state.volumeTargets
    } else {
      targets = []
    }
    guard !targets.isEmpty else { throw AudioFailure("No adjustable output is connected.") }
    let levels = mix.levels(action, route: member ?? route, targets: targets)
    var failures: [String] = []
    for item in targets {
      guard let target = levels[item.id] else { continue }
      do { try VolumeControls(item).set(target, on: item) }
      catch { failures.append(error.localizedDescription) }
    }
    if !failures.isEmpty { throw AudioFailure(failures.joined(separator: "\n")) }
  }
}
