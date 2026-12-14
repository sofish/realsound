import SwiftUI

struct Editor: View {
  @ObservedObject var mixer: Mixer
  @Bindable var session: EditingSession
  private var draft: GroupDraft { session.draft }
  @FocusState private var focused: Bool
  private var state: AudioState { mixer.state }
  private var creating: Bool { draft.original == nil }
  private var problem: String? { draft.problem(in: state) }
  private var available: [Output] {
    state.speakers.sorted { lhs, rhs in !lhs.virtual && rhs.virtual }
  }
  private var missing: [String] {
    draft.members.filter { uid in !available.contains { $0.id == uid } }
  }

  private func name(_ uid: String) -> String {
    state.output(uid)?.name ?? draft.original?.members.first { $0.id == uid }?.name ?? uid
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(creating ? "New multi-output device" : "Edit multi-output device").font(.headline)
        Spacer()
        Button("Cancel") {
          mixer.editor = nil
          mixer.message = nil
        }.buttonStyle(.borderless).keyboardShortcut(.cancelAction)
      }
      TextField("Name in Audio MIDI Setup", text: $session.draft.name)
        .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
        .accessibilityLabel("Output name")
      HStack {
        Text("Devices").fontWeight(.medium)
        Spacer()
        Text("\(draft.members.count) selected").foregroundStyle(.secondary)
        Button("Bluetooth…") { mixer.openBluetooth() }.buttonStyle(.borderless)
      }
      .font(.callout)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(available) { item in choice(item.id, item: item) }
          ForEach(missing, id: \.self) { uid in choice(uid, item: nil) }
        }
      }
      .frame(height: CGFloat(min(7, available.count + missing.count)) * 38)
      .scrollBounceBehavior(.basedOnSize)
      Divider()
      Picker("Primary device", selection: $session.draft.primary) {
        if !draft.members.contains(draft.primary) {
          Text("Select a device").tag(draft.primary)
        }
        ForEach(draft.members, id: \.self) { uid in
          Text(name(uid)).tag(uid)
        }
      }
      .disabled(draft.members.isEmpty)
      if let problem {
        Text(problem).font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        let rate = state.output(draft.primary)?.rateText ?? ""
        let mixed = draft.members.contains { state.output($0)?.rateText != rate }
        Text(mixed ? "Mixed sample rates · Sync to \(rate) in Audio MIDI Setup." : "Primary clock · \(rate)")
          .font(.callout).foregroundStyle(.secondary)
      }
      HStack {
        if let group = draft.original, state.canRemove(group) {
          Button("Remove…", role: .destructive) { mixer.removing = group }
            .buttonStyle(.borderless)
        }
        Spacer()
        Button(creating ? "Create & Use" : "Save Changes") {
          mixer.run(.save(draft, activate: creating))
        }
        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
        .controlSize(.large).disabled(problem != nil)
      }
    }
    .onAppear { focused = creating }
  }

  private func choice(_ uid: String, item: Output?) -> some View {
    let selected = draft.members.contains(uid)
    return Button {
      session.draft.toggle(uid)
    } label: {
      HStack(spacing: 9) {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 16)).foregroundStyle(selected ? Color.accentColor : .secondary)
        Image(systemName: item?.symbol ?? "speaker.slash").frame(width: 20)
        Text(name(uid)).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
        if let item {
          Text(item.kind).foregroundStyle(.secondary).font(.caption)
            .help("\(item.rateText) · \(item.channels) ch")
        } else {
          Text("Offline").foregroundStyle(.orange).font(.caption)
        }
      }
      .frame(height: 38).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name(uid)).accessibilityValue(selected ? "Selected" : "Not selected")
    .help(name(uid))
  }
}
