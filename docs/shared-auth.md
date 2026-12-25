# Shared Auth and Google preview

DaMail uses the same Auth and Google Authorization components as Inbox. The
HTTPS Caddy gateway exposes `/login`, `/logout`, and `/google`. The token
endpoint is reachable only by DaMail over its private loopback link.
StackHub keeps using WorkOS AuthKit and WorkOS Pipes. Mail still flows directly
between DaMail and Gmail over IMAP and SMTP.

## Staging prerequisites

1. Deploy the StackHub backend update. Keep `STACK_SIGN_IN_HANDOFF_ENABLED`,
   `DAMAIL_GMAIL_PIPES_ENABLED`, and the existing Gmail integration and callback.
   Browser sign-in uses the same public Connect client as Inbox, already
   configured on StackHub via `INBOX_WORKOS_CLIENT_ID` and `INBOX_WORKOS_ISSUER`.
   There is no DaMail client or callback to register in WorkOS for this flow.
   The old device client is only for the standalone deployment.
2. Publish the Google Authorization component source, then push DaMail's
   `shared-auth` branch. DaMail CI publishes AMD64 and ARM64 images and pins
   DaMail, Auth, and Google Authorization by digest. The pin job checks
   that the updated backend is live first.

## Local smoke test

Once the CI summary shows the exact pinned commit, deploy that revision:

```sh
stack deploy 'github.com/microstacks/damail?ref=PINNED_COMMIT' damail.microstacks.local
```

Open `https://damail.microstacks.local` using the same local Caddy certificate
setup as Inbox. Sign in through StackHub in the browser (no device code).
Use **Mail accounts → Add account → OAuth2 → Google** and verify a mailbox
syncs and reconnects after access-token expiry. Sign out to verify the old
DaMail session is rejected and the browser returns to hosted sign-in.

DaMail is single-owner. On a fresh database the first verified StackHub
identity becomes the owner. For an existing password-only database, link
the owner's StackHub identity in the existing device-sign-in deployment
before switching. The preview never links an existing owner by email alone.
It retains the DaMail data, Postgres, and credential volumes and adds a
separate Caddy TLS volume. Do not delete any volumes when switching.
