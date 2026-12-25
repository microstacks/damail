# DaMail HTTPS stack

DaMail uses the same Auth and Google Authorization components as Inbox. The
HTTPS Caddy gateway exposes `/login`, `/logout`, and `/google`. HTTP on port
80 redirects to HTTPS on port 443, preserving the path and query.
Caddy serves DaMail's own `/login` page before sign-in. Its StackHub button
opens `/_stack/auth/start`; StackHub still returns its callback to `/login`.
The app reaches Auth and Google Authorization over private loopback links.
Caddy protects app routes and does not expose the Google token endpoint.
StackHub keeps using WorkOS AuthKit and WorkOS Pipes. Mail still flows directly
between DaMail and Gmail over IMAP and SMTP.

## Staging prerequisites

1. Deploy the StackHub backend update. Keep `STACK_SIGN_IN_HANDOFF_ENABLED`,
   `DAMAIL_GMAIL_PIPES_ENABLED`, and the existing Gmail integration and callback.
   Browser sign-in uses the same public Connect client as Inbox, already
   configured on StackHub via `INBOX_WORKOS_CLIENT_ID` and `INBOX_WORKOS_ISSUER`.
   There is no DaMail client or callback to register in WorkOS for this flow.
   The old device client is only for the standalone deployment.
2. Push the pinned Auth and Google Authorization source revisions before
   pushing DaMail's `main` or `shared-auth` branch. DaMail CI builds all three images
   for AMD64 and ARM64 and pins their digests after checking the live backend.

## Local smoke test

Once the CI summary shows the exact pinned commit, deploy that revision:

```sh
stack deploy 'github.com/microstacks/damail?ref=PINNED_COMMIT' damail.microstacks.local
```

Use a macOS Sandbox provisioned with local HTTPS by the Microstacks installer.
The router reads `local/wildcard.crt` and `local/wildcard.key` from the
installer's `microstacks-local-tls` volume, mounted read-only. Open
`https://damail.microstacks.local` and sign in through StackHub in the browser
(no device code). There is no separate DaMail CA to trust.
Use **Mail accounts → Add account → OAuth2 → Google** and verify a mailbox
syncs and reconnects after access-token expiry. Sign out to verify the old
DaMail session is rejected and the browser returns to DaMail's login page.

DaMail is single-owner. On a fresh database the first verified StackHub
identity becomes the owner. For an existing password-only database, link
the owner's StackHub identity in the existing device-sign-in deployment
before switching. The default stack never links an existing owner by email alone.
It retains the DaMail data, Postgres, credential, and Caddy data volumes.
Do not delete any volumes when switching.
