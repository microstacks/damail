# Connect Outlook through StackHub

DaMail's HTTPS stack mounts `/microsoft` beside `/google`. Outlook uses
delegated Microsoft Graph access. Gmail still uses its existing integration,
and previously linked Outlook accounts keep their original credentials until
you explicitly reauthorize them.

## WorkOS and Microsoft Entra (one-time setup)

1. Open **Pipes → Connect provider → Add a custom provider → OAuth** in the
   same WorkOS environment used for DaMail's Gmail connection.
2. Enter **DaMail Outlook** as the name and `damail-outlook` as the slug.
   Set the authorization URL to
   `https://login.microsoftonline.com/common/oauth2/v2.0/authorize` and the
   token URL to `https://login.microsoftonline.com/common/oauth2/v2.0/token`.
   Leave the separate refresh URL blank. Use PKCE (S256), client
   authentication in the request body, and a form-encoded token body.
3. In **Microsoft Entra → App registrations**, create a **Web** app. For both
   personal and work accounts, choose **Accounts in any organizational
   directory and personal Microsoft accounts**. Paste the **provider redirect
   URI shown by WorkOS**, unchanged, into the Web redirect list.
4. Add Microsoft Graph **Delegated** permissions `User.Read`, `Mail.ReadWrite`,
   and `Mail.Send`. In WorkOS, set those scopes plus `offline_access`,
   `openid`, `profile`, and `email`, separated by spaces. Enable consent
   according to your Microsoft tenant's policy. Add the Entra client ID and
   secret to the WorkOS provider only.

StackHub passes `https://stackhub-oauth.onrender.com/api/microsoft/callback`
as the Pipes **return destination**. This is different from the WorkOS
provider redirect URI registered in Entra. Do not register
`damail.microstacks.local` in Entra or AuthKit for this flow. Do not use a
provider configuration that adds calendar or other permissions; the broker
checks the granted scopes.

Set this environment variable on the StackHub OAuth backend (as one line):

```text
STACKHUB_MICROSOFT_APPS={"damail":{"origin":"https://damail.microstacks.local","provider":"damail-outlook","returnPath":"/api/oauth/microsoft/complete","scopes":["Mail.ReadWrite","Mail.Send","User.Read"]}}
```

Deploy StackHub with the Microsoft migration on the OAuth branch. Keep
`STACK_SIGN_IN_HANDOFF_ENABLED=true`, the existing WorkOS API key, and all
Gmail variables unchanged. Then verify that the broker routes are enabled:

```sh
curl -fsS https://stackhub-oauth.onrender.com/api/microsoft/damail/health
```

This checks that the broker is configured, not that Microsoft consent has
been granted. The DaMail publish workflow verifies broker health before it
pins the app and Auth images.

## Test on a Mac

After the publish workflow pins the images, keep the existing volumes:

```sh
stack kill -r damail.microstacks.local
stack deploy github.com/microstacks/damail damail.microstacks.local
```

Use the installer's local TLS certificate. Open
<https://damail.microstacks.local/login>, sign out and back in if already
authenticated, then choose **Settings → Mail accounts → Add account → OAuth2
→ Microsoft**. Complete consent and verify Outlook messages sync.
Send a test message to yourself to verify `Mail.Send`. To test refresh
without reconnecting, leave the account connected until the access token
expires, then run a sync again. Existing Gmail accounts should continue
syncing without reauthorization.

References: [WorkOS custom providers](https://workos.com/docs/pipes/custom-providers),
[Microsoft authorization code flow](https://learn.microsoft.com/entra/identity-platform/v2-oauth2-auth-code-flow),
and [Graph delegated permissions](https://learn.microsoft.com/graph/permissions-reference).
