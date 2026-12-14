import CoreAudio
import Foundation

/// Retain the exact block and queue used to subscribe, including across hot-plug changes.
final class AudioObserver {
  private var watching = Set<Property>()
  private let queue: DispatchQueue
  private let callback: AudioObjectPropertyListenerBlock

  init(queue: DispatchQueue, onChange: @escaping () -> Void) {
    self.queue = queue
    callback = { _, _ in onChange() }
  }

  func observe(_ state: AudioState) {
    var desired: Set<Property> = [HAL.devices, HAL.defaultOutput, HAL.defaultEffects, HAL.defaultInput]
    for item in state.outputs {
      let selectors = [kAudioObjectPropertyName, kAudioDevicePropertyDeviceIsAlive,
                       kAudioDevicePropertyNominalSampleRate]
      desired.formUnion(selectors.map { Property(item.object, $0) })
      desired.insert(Property(item.object, kAudioDevicePropertyStreamConfiguration, output: true))
      if item.aggregate {
        let props = [kAudioAggregateDevicePropertyFullSubDeviceList,
                     kAudioAggregateDevicePropertyActiveSubDeviceList,
                     kAudioAggregateDevicePropertyMainSubDevice,
                     kAudioAggregateDevicePropertyComposition]
        desired.formUnion(props.map { Property(item.object, $0) })
      } else {
        desired.formUnion(VolumeControls(item).watched)
      }
    }
    for property in watching.subtracting(desired) { unsubscribe(property) }
    for property in desired.subtracting(watching) where property.exists {
      var key = property.address
      if AudioObjectAddPropertyListenerBlock(property.object, &key, queue, callback) == noErr {
        watching.insert(property)
      }
    }
  }

  private func unsubscribe(_ property: Property) {
    var key = property.address
    AudioObjectRemovePropertyListenerBlock(property.object, &key, queue, callback)
    watching.remove(property)
  }

  deinit {
    for property in watching { unsubscribe(property) }
  }
}
