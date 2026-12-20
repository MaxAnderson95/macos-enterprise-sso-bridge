import AppKit
import BridgeCore

/// The window state for a user launch: the Bridge was double-clicked, or opened from the
/// Dock or launchd, so there is no Sign-in request and nothing to approve. It says what
/// the app is for, holds the Pre-approved Applications list and the update settings, and
/// offers a way out. The Approval panel is a different window and lives in
/// `HandoffWindowController`.
///
/// This is the only place that creates an `Updater`, so Sparkle runs only while this
/// window is open and never in a Handoff.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private static let readme = URL(
    string: "https://github.com/MaxAnderson95/macos-enterprise-sso-bridge#readme"
  )!
  private static let width: CGFloat = 540

  private let editor = PreApprovedApplicationsEditor()
  private let updater = Updater()
  private var window: NSWindow?

  private lazy var checkButton = NSButton(
    title: "Check for Updates", target: self, action: #selector(checkForUpdates))
  private let reminder = NSTextField(labelWithString: "")
  private lazy var automaticChecks = NSButton(
    checkboxWithTitle: "Check for updates automatically", target: self,
    action: #selector(toggleAutomaticChecks))
  private lazy var automaticInstalls = NSButton(
    checkboxWithTitle: "Install updates automatically", target: self,
    action: #selector(toggleAutomaticInstalls))

  func applicationDidFinishLaunching(_ notification: Notification) {
    let content = userLaunchContentView()
    content.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
    let window = NSWindow(
      contentRect: NSRect(
        x: 0, y: 0, width: Self.width, height: content.fittingSize.height),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    window.title = "Enterprise SSO Bridge"
    window.contentView = content
    window.initialFirstResponder = editor.initialFirstResponder
    window.center()
    window.makeKeyAndOrderFront(nil)
    self.window = window
    NSApp.activate()
    showUpdaterState()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  @objc private func openReadme() {
    NSWorkspace.shared.open(Self.readme)
  }

  @objc private func quit() {
    NSApp.terminate(nil)
  }

  @objc private func checkForUpdates() {
    updater.checkForUpdates()
  }

  @objc private func toggleAutomaticChecks() {
    updater.checksAutomatically = automaticChecks.state == .on
  }

  @objc private func toggleAutomaticInstalls() {
    updater.installsAutomatically = automaticInstalls.state == .on
  }

  /// Mirrors the updater into the controls, and again each time a property it read
  /// changes, since AppKit controls have no binding to an `@Observable` model.
  private func showUpdaterState() {
    withObservationTracking {
      checkButton.isEnabled = updater.canCheckForUpdates
      automaticChecks.state = updater.checksAutomatically ? .on : .off
      automaticInstalls.state = updater.installsAutomatically ? .on : .off
      automaticInstalls.isEnabled = updater.checksAutomatically
      if let version = updater.pendingVersion {
        reminder.stringValue = "Version \(version) is available. Check for Updates installs it."
        reminder.isHidden = false
      } else {
        reminder.isHidden = true
      }
    } onChange: { [weak self] in
      Task { @MainActor in self?.showUpdaterState() }
    }
  }

  private func userLaunchContentView() -> NSView {
    let heading = NSTextField(labelWithString: "Enterprise SSO Bridge")
    heading.font = .preferredFont(forTextStyle: .title2)

    let body = NSTextField(
      wrappingLabelWithString:
        "The Bridge runs when a browser needs it, shows what it is about to sign you "
        + "into, and quits again."
    )
    body.textColor = .secondaryLabelColor
    let editorView = editor.makeView()
    let updatesView = updatesSectionView()

    let readme = NSButton(
      title: "Read the documentation", target: self, action: #selector(openReadme))
    readme.bezelStyle = .accessoryBarAction

    // No Return key equivalent: the editor's Add button has it, so Return in its field
    // adds an entry instead of quitting.
    let quit = NSButton(title: "Quit", target: self, action: #selector(quit))
    quit.bezelStyle = .push

    let buttons = NSStackView(views: [readme, NSView(), quit])
    buttons.orientation = .horizontal
    buttons.distribution = .fill

    let stack = NSStackView(views: [heading, body, editorView, updatesView, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.setCustomSpacing(20, after: body)
    stack.setCustomSpacing(20, after: editorView)
    stack.setCustomSpacing(20, after: updatesView)
    stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
    for view in [body, editorView, updatesView, buttons] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
    }
    return stack
  }

  private func updatesSectionView() -> NSView {
    let heading = NSTextField(labelWithString: "Updates")
    heading.font = .preferredFont(forTextStyle: .headline)

    let version = NSTextField(labelWithString: "Version \(BridgeVersion.current)")
    version.textColor = .secondaryLabelColor
    version.font = .preferredFont(forTextStyle: .subheadline)

    let versionRow = NSStackView(views: [version, NSView(), checkButton])
    versionRow.orientation = .horizontal
    versionRow.distribution = .fill

    reminder.textColor = .controlAccentColor
    reminder.isHidden = true

    // An update is a package that writes to /Applications and /Library, so the
    // install itself always needs an administrator, even when it was fetched unasked.
    let installsNote = NSTextField(
      wrappingLabelWithString:
        "Downloads updates in the background, then asks for an administrator password "
        + "to install them."
    )
    installsNote.textColor = .secondaryLabelColor
    installsNote.font = .preferredFont(forTextStyle: .subheadline)
    // Lines the note up with the checkbox's title rather than its box.
    let installsNoteRow = NSStackView(views: [installsNote])
    installsNoteRow.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)

    let stack = NSStackView(views: [
      heading, versionRow, reminder, automaticChecks, automaticInstalls, installsNoteRow,
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.setCustomSpacing(2, after: automaticInstalls)
    for view in [versionRow, installsNoteRow] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
  }
}
