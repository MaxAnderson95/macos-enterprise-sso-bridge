import Foundation

/// The Application origins the user listed in the Bridge's preferences, whose Handoffs
/// proceed without an Approval. See
/// docs/adr/0004-pre-approved-applications-skip-the-approval.md.
///
/// Matched only against the plan's `boundDestination`, the one the adapter can say the
/// Callback will actually reach, never against a display hint or anything the Extension
/// sends: the Extension is the distrusted party, and a hint is not where the credential
/// goes.
public struct PreApprovedApplications: Equatable, Sendable {
  /// The `.app`'s bundle identifier, named explicitly rather than read through
  /// `UserDefaults.standard`, so the bare SwiftPM executable used in development reads
  /// the same list as the installed app.
  public static let preferencesDomain = "tech.maxanderson.enterprise-sso-bridge"
  public static let preferenceKey = "PreApprovedApplications"

  private struct Origin: Equatable, Sendable {
    let host: HostPattern
    let port: Int
  }

  /// See docs/adr/0005-explicit-subdomain-wildcards.md.
  private enum HostPattern: Equatable, Sendable {
    case exact(String)
    case subdomains(of: String)

    /// A star is only ever the whole first label, over a domain of at least two labels,
    /// so `*` and `*.com` are not entries.
    init?(_ host: String) {
      guard host.contains("*") else {
        self = .exact(host)
        return
      }
      guard host.hasPrefix("*.") else { return nil }
      let domain = String(host.dropFirst(2))
      guard domain.contains("."), Self.isPlainName(domain) else { return nil }
      self = .subdomains(of: domain)
    }

    func matches(_ host: String) -> Bool {
      switch self {
      case .exact(let listed):
        return host == listed
      case .subdomains(let domain):
        let suffix = ".\(domain)"
        return host.hasSuffix(suffix) && Self.isPlainName(host.dropLast(suffix.count))
      }
    }

    /// Dot-separated labels of ASCII letters, digits, hyphens, and underscores. A suffix
    /// match would otherwise accept `attacker.test%2F.example.com`, which another URL
    /// parser could read as a different host.
    private static func isPlainName(_ name: some StringProtocol) -> Bool {
      name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
        !label.isEmpty
          && label.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
          }
      }
    }
  }

  private let origins: [Origin]

  /// Whatever the preferences hold under the key. Nil, a value that is not an array, and
  /// an empty array all pre-approve nothing. Each element that is not an HTTPS origin is
  /// logged by index, never by value, and ignored.
  public init(preferenceValue: Any?) {
    guard let preferenceValue else {
      origins = []
      return
    }
    guard let entries = preferenceValue as? [Any] else {
      BridgeLog.handoff.error("ignored \(Self.preferenceKey, privacy: .public): not an array")
      origins = []
      return
    }
    origins = entries.enumerated().compactMap { index, entry in
      guard let origin = (entry as? String).flatMap(Self.origin(from:)) else {
        BridgeLog.handoff.error(
          "ignored \(Self.preferenceKey, privacy: .public) entry \(index, privacy: .public): not an HTTPS origin"
        )
        return nil
      }
      return origin
    }
  }

  public static func fromPreferences() -> PreApprovedApplications {
    PreApprovedApplications(
      preferenceValue: CFPreferencesCopyAppValue(
        preferenceKey as CFString, preferencesDomain as CFString))
  }

  /// Scheme, host, and effective port, compared exactly, except that a `*.` entry matches
  /// any subdomain of its domain and not the domain itself. A nil destination is one the
  /// adapter could not bind the Callback to, and is never pre-approved.
  public func contains(_ destination: URL?) -> Bool {
    guard let destination, destination.scheme?.lowercased() == "https",
      let host = destination.host()?.lowercased(), let port = destination.effectivePort
    else {
      return false
    }
    return origins.contains { $0.port == port && $0.host.matches(host) }
  }

  /// What the user typed into the editor, as the entry it would store: `https://host`,
  /// or `https://host:port` for a port other than 443. A bare host is taken as HTTPS, and
  /// a pasted URL is cut down to its origin, because the origin is all an entry can
  /// match. Nil for anything that is not HTTPS, that carries credentials, or that has a
  /// star anywhere but a leading `*.`, so the editor can never store an entry that
  /// `init(preferenceValue:)` would ignore.
  public static func entry(from input: String) -> String? {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
    guard let url = URL(string: text), url.scheme?.lowercased() == "https",
      url.user == nil, url.password == nil,
      let host = url.host()?.lowercased(), !host.isEmpty, let port = url.effectivePort
    else {
      return nil
    }
    // `host()` strips an IPv6 literal's brackets, which the authority needs back.
    let authority = host.contains(":") ? "[\(host)]" : host
    let entry = port == 443 ? "https://\(authority)" : "https://\(authority):\(port)"
    return origin(from: entry) == nil ? nil : entry
  }

  /// Whether a stored string is one `init(preferenceValue:)` reads, so the editor can
  /// mark the ones it ignores.
  public static func isReadable(_ entry: String) -> Bool {
    origin(from: entry) != nil
  }

  /// The strings stored under the key, in order, for the editor to show. Includes any an
  /// earlier `defaults write` stored that `init(preferenceValue:)` ignores, so the user
  /// can see and remove them.
  public static func storedEntries() -> [String] {
    let value = CFPreferencesCopyAppValue(preferenceKey as CFString, preferencesDomain as CFString)
    return (value as? [Any])?.compactMap { $0 as? String } ?? []
  }

  /// Replaces the stored list. An empty list removes the key, which is the state a fresh
  /// install starts in.
  public static func store(_ entries: [String]) {
    CFPreferencesSetAppValue(
      preferenceKey as CFString,
      entries.isEmpty ? nil : entries as CFArray,
      preferencesDomain as CFString
    )
    if !CFPreferencesAppSynchronize(preferencesDomain as CFString) {
      BridgeLog.handoff.error("could not save \(preferenceKey, privacy: .public)")
    }
  }

  /// An origin and nothing else: a path, query, fragment, or credentials would suggest
  /// matching the entry does more than name a host and port, and it does not.
  private static func origin(from entry: String) -> Origin? {
    guard let url = URL(string: entry), url.scheme?.lowercased() == "https",
      let host = url.host()?.lowercased(), !host.isEmpty, let port = url.effectivePort,
      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
      ["", "/"].contains(url.path()), let pattern = HostPattern(host)
    else {
      return nil
    }
    return Origin(host: pattern, port: port)
  }
}
