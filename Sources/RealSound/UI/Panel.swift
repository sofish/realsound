import SwiftUI
import ServiceManagement

private struct PanelSurface: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    let surface = RoundedRectangle(cornerRadius: 18, style: .continuous)
    surface.fill(dark ? Color(red: 0.115, green: 0.12, blue: 0.135)
                      : Color(red: 0.982, green: 0.985, blue: 0.992))
      .overlay {
        surface.fill(LinearGradient(colors: [Color.accentColor.opacity(dark ? 0.10 : 0.065), .clear],
                                    startPoint: .topLeading, endPoint: UnitPoint(x: 0.2, y: 0.46)))
      }
  }
}

struct Panel: View {
  @ObservedObject var mixer: Mixer

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let group = mixer.removing {
        removal(group)
      } else if let editor = mixer.editor {
        Editor(mixer: mixer, session: editor)
      } else {
        header
        if mixer.loading {
          ProgressView().frame(maxWidth: .infinity, minHeight: 100)
        } else {
          Dashboard(mixer: mixer)
        }
        switch mixer.keyStatus {
        case .needsPermission:
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text("Volume keys need Input Monitoring.")
              Spacer()
              Button("Open Settings…") { mixer.openInputMonitoring() }
            }
            Text("Already on? Remove RealSound from the list and add it again.")
              .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          .font(.callout)
        case .failed(let reason):
          HStack {
            Text(reason).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Retry") { mixer.enableKeys(true) }
          }
          .font(.callout)
        case .off, .listening: EmptyView()
        }
      }
      if let message = mixer.message {
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          Button("Dismiss", systemImage: "xmark.circle.fill") { mixer.message = nil }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        }
      }
      Divider()
      HStack {
        Button("Audio MIDI Setup", systemImage: "arrow.up.forward.app") { mixer.openSetup() }
          .buttonStyle(.plain)
        Spacer()
        if mixer.keyStatus == .off, mixer.state.supportsVolumeKeys {
          Button("Enable volume keys…", systemImage: "keyboard") { mixer.enableKeys(true) }
            .buttonStyle(.plain).foregroundStyle(.tint)
            .help("Use volume up, volume down and mute with multi-output devices. Requires Input Monitoring.")
        }
        if mixer.busy { ProgressView().controlSize(.small) }
        Button("Refresh", systemImage: "arrow.clockwise") { mixer.refresh() }
          .labelStyle(.iconOnly).buttonStyle(.plain).help("Refresh devices")
      }
      .font(.callout).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .frame(width: 376)
    .fixedSize(horizontal: false, vertical: true)
    .background { PanelSurface() }
    .disabled(mixer.busy)
    .onAppear { mixer.refresh() }
    .task {
      // Some third-party drivers don't publish every change. Reconcile only while visible.
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
        if !mixer.busy { mixer.refresh() }
      }
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      HStack(spacing: 7) {
        Image(nsImage: BrandMark.image).renderingMode(.template)
          .foregroundStyle(.tint).accessibilityHidden(true)
        Text("RealSound")
      }
      .font(.system(size: 14, weight: .semibold, design: .rounded))
      Spacer()
      if !mixer.state.groups.isEmpty {
        Button("New output", systemImage: "plus") {
          mixer.edit()
        }
        .font(.callout.weight(.medium))
        .buttonStyle(.plain).foregroundStyle(.tint)
      }
      Menu {
        Button("Bluetooth Settings…") { mixer.openBluetooth() }
        Divider()
        Toggle("Volume keys for multi-output", isOn: Binding(
          get: { mixer.keysEnabled }, set: { mixer.enableKeys($0) }))
        if mixer.login == .requiresApproval {
          Button("Approve in Login Items…") { mixer.toggleLogin() }
        } else {
          Toggle("Open at Login", isOn: Binding(
            get: { mixer.login == .enabled }, set: { _ in mixer.toggleLogin() }))
        }
        Divider()
        Button("Quit RealSound") { NSApp.terminate(nil) }.keyboardShortcut("q")
      } label: {
        Image(systemName: "ellipsis.circle").font(.system(size: 16))
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .accessibilityLabel("RealSound settings")
    }
  }

  private func removal(_ group: MultiOutput) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Remove \(group.device.name)?").font(.headline)
      Text("This removes the multi-output device from Audio MIDI Setup. Your individual devices stay connected.")
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Cancel") { mixer.removing = nil }.keyboardShortcut(.cancelAction)
        Button("Remove", role: .destructive) { mixer.run(.remove(group)) }
          .disabled(!mixer.state.canRemove(group))
      }
    }
  }
}

struct Dashboard: View {
  @ObservedObject var mixer: Mixer
  @Environment(\.colorScheme) private var scheme
  private var state: AudioState { mixer.state }
  private var others: [MultiOutput] { state.groups.filter { $0.id != state.defaultUID } }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          Image(systemName: state.current?.symbol ?? "speaker.slash")
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .frame(width: 42, height: 42)
            .background(.tint.opacity(0.12), in: Circle())
          VStack(alignment: .leading, spacing: 3) {
            routeMenu
            HStack(spacing: 5) {
              if let group = state.currentGroup {
                Circle().fill(state.ready(group) ? Color.green : .orange).frame(width: 6, height: 6)
                Text(status(group))
              } else {
                Text(state.current?.aggregate == true ? "Aggregate device" : "System output")
              }
              if let current = state.current, current.sampleRate > 0 {
                Text("·  \(current.channels) ch  ·  \(current.rateText)")
              }
            }
            .font(.callout).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
        }
        if let volume = state.volume {
          HStack(spacing: 10) {
            Button {
              mixer.level(.toggleMute)
            } label: {
              Image(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .frame(width: 21)
            }
            .accessibilityLabel(volume == 0 ? "Restore volume" : "Mute adjustable speakers")
            .buttonStyle(.plain)
            LevelSlider(label: "Output volume", value: volume) { mixer.level(.set($0)) }
          }
          if let group = state.currentGroup, state.volumeTargets.count < state.connected(group).count {
            Text("Fixed and virtual outputs keep their own volume.")
              .font(.caption).foregroundStyle(.secondary)
          }
        } else if state.current != nil {
          Text(state.current?.aggregate == true && state.currentGroup == nil
               ? "Manage this aggregate in Audio MIDI Setup." : "Adjust volume on your devices.")
            .font(.callout).foregroundStyle(.secondary)
        }
      }
      .padding(13)
      .background(.white.opacity(scheme == .dark ? 0.065 : 0.9),
                  in: RoundedRectangle(cornerRadius: 13, style: .continuous))
      .id(state.defaultUID)

      if let group = state.currentGroup {
        HStack(spacing: 12) {
          Text("Devices").font(.headline)
          Spacer()
          Button("Test all", systemImage: "play.fill") { mixer.run(.audition(group.id)) }
            .disabled(!state.ready(group)).help("Play a soft chime through the multi-output device")
          Button("Edit") { mixer.edit(group) }
        }
        .buttonStyle(.borderless).font(.callout)
        if !state.ready(group) {
          Text("Check the primary device and reconnect missing outputs, or edit this setup.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ScrollView {
          VStack(spacing: 0) {
            ForEach(group.members) { member in
              let item = state.output(member.id)
              let active = group.active.contains(member.id) && item?.available == true
              MemberRow(mixer: mixer, member: member, item: item,
                        primary: group.primary == member.id, active: active)
                .frame(height: 57)
              if member.id != group.members.last?.id { Divider().padding(.leading, 33) }
            }
          }
        }
        .frame(height: CGFloat(min(others.isEmpty ? 5 : 3, group.members.count)) * 58)
        .scrollBounceBehavior(.basedOnSize)
      } else if let current = state.current, !current.aggregate {
        Button("Test \(current.name)", systemImage: "play.fill") { mixer.run(.audition(current.id)) }
          .buttonStyle(.borderless).lineLimit(1)
      }
      if !others.isEmpty {
        Divider()
        Text("Multi-output devices").font(.headline)
        ScrollView {
          VStack(spacing: 0) {
            ForEach(others) { group in
              HStack(spacing: 10) {
                Image(systemName: "hifispeaker.2").frame(width: 23).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                  Text(group.device.name).fontWeight(.medium).lineLimit(1)
                  Text(status(group)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Edit") { mixer.edit(group) }.buttonStyle(.borderless)
                Button("Use") { mixer.run(.select(group.id)) }
                  .disabled(!state.ready(group))
              }
              .frame(height: 42)
            }
          }
        }
        .frame(height: CGFloat(min(2, others.count)) * 42)
        .scrollBounceBehavior(.basedOnSize)
      } else if state.currentGroup == nil {
        Button("Create multi-output device…", systemImage: "hifispeaker.2") {
          mixer.edit()
        }
        .frame(maxWidth: .infinity).controlSize(.large).buttonStyle(.borderedProminent)
      }
    }
  }

  private var routeMenu: some View {
    Menu {
      if !state.groups.isEmpty {
        Section("Multi-output") {
          ForEach(state.groups) { group in
            routeButton(group.device).disabled(!state.ready(group))
          }
        }
      }
      Section("Single output") {
        ForEach(state.speakers) { item in routeButton(item) }
      }
    } label: {
      HStack(spacing: 5) {
        Text(state.current?.name ?? "Choose output").font(.system(size: 17, weight: .semibold))
          .lineLimit(1).truncationMode(.middle)
        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden)
    .help("Change system output · \(state.current?.name ?? "None")")
  }

  private func routeButton(_ item: Output) -> some View {
    Button {
      mixer.run(.select(item.id))
    } label: {
      Label(item.name, systemImage: item.id == state.defaultUID ? "checkmark" : item.symbol)
    }
  }

  private func status(_ group: MultiOutput) -> String {
    "\(state.connected(group).count) of \(group.members.count) online"
  }
}
