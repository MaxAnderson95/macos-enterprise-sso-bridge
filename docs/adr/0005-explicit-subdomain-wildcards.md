# Explicit subdomain wildcards in the Pre-approved Applications list

An organization that hosts many Applications under one domain had to list each origin separately. An entry may therefore start with `*.`, as in `https://*.example.com`, and pre-approves an Application on any subdomain of that domain, at any depth. This partly supersedes [ADR 0004](0004-pre-approved-applications-skip-the-approval.md), which rejected wildcards because they pre-approve hosts the user never named. That is still true of a wildcard, and it is why one exists only where the user typed the star: `https://example.com` matches `example.com` and nothing below it.

The rest of ADR 0004 is unchanged. A wildcard is matched only against the plan's bound destination, over HTTPS, on the entry's own port.

## Rules

- `*.example.com` does not match `example.com`. A user who wants both lists both.
- The star is the whole first label. `app*.example.com`, `app.*.example.com`, and `*.*.example.com` are ignored like any other invalid entry.
- The domain after the star has at least two labels, so `*` and `*.com` are ignored.
- The part of the destination the star stands for must be plain DNS labels: ASCII letters, digits, hyphens, and underscores. A percent-escape there could make another URL parser see a different host, so such a destination gets the Approval.

## Considered options

- An entry for a domain covering its subdomains without a star: existing entries would silently widen.
- `*.example.com` matching one level only, as TLS certificates do: an Application at `app.dev.example.com` would need its own entry, which is the friction this removes.
- Checking the domain against the Public Suffix List, to refuse `*.co.uk` or `*.azurewebsites.net`: a list to ship and keep current, for a mistake the user has to type out.

## Consequences

A wildcard pre-approves every Application under the domain that Entra will sign the user in to, including ones added later. Listing a domain where strangers can register subdomains, such as `*.azurewebsites.net`, leaves Entra's client registration and consent checks as the only limit on which of them qualifies.
