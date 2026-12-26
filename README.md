# DaMail

A loopback-only email assistant: DaMail and PostgreSQL with pgvector. Mail
traffic goes directly to the mailbox provider. For inference, connect a
ChatGPT plan from DaMail, or add an existing OpenAI-compatible endpoint.

```text
DaMail
├── PostgreSQL + pgvector
│   └── Credentials → DaMail/Credentials
└── Credentials
```

## Deploy

Use Microstacks v0.6.1-alpha or newer on a single-node Linux runtime or on
an Apple Silicon Mac with Sandbox. The images support Linux AMD64 and ARM64.
The default HTTPS stack requires the local TLS certificate and
`microstacks-local-tls` volume provisioned by the Microstacks installer.

```sh
stack deploy github.com/microstacks/damail damail.microstacks.local
```

From a local checkout, run `stack deploy --stack "$PWD" damail`.

Open <https://damail.microstacks.local> on the machine running the stack
and select **Sign in with StackHub** on the DaMail login page. HTTP is
redirected to HTTPS. Do not use a public bind. Keep ports 5432 and 7373
private. PostgreSQL state, credentials, and DaMail's files use three separate
volumes. Keep them when redeploying and back them up together.

To verify the local route:

```sh
curl -fsS https://damail.microstacks.local/healthz
```

## Sign in with StackHub

The HTTPS gateway protects DaMail with browser-based StackHub sign-in.
Signing in and connecting Outlook are separate consent flows. For an
existing volume tied to the previous sign-in provider, follow the
[StackHub setup and owner rebind guide](https://github.com/Stackhub-cloud/StackHub/blob/oauth/docs/direct-outlook.md).

## Connect ChatGPT

At `damail.microstacks.local`, open **Models → ChatGPT plan → Continue with
ChatGPT**. Open the ChatGPT device page, enter the code shown by DaMail, and
return to DaMail after approving access. If prompted, enable device-code
authorization under your [ChatGPT security settings](https://chatgpt.com/#settings/Security)
or ask your workspace administrator. The assistant lists the models available
to your account. Codex App Server manages the connection without an API key,
broker, or redirect back to DaMail.

DaMail sends assistant prompts and any relevant mail context to OpenAI only
when you use the ChatGPT plan channel. The local mailbox credentials are
separate, and the ChatGPT plan is not used for background mail analysis.
Use a test mailbox before connecting work email. To use a self-hosted vLLM
or Ollama endpoint instead, configure it under **Models → Add channel**.

## Connect Gmail

The default HTTPS stack uses StackHub to exchange and refresh Gmail tokens
directly with Google. Mail travels between DaMail and Gmail over IMAP and SMTP.
See the [StackHub Gmail setup guide](https://github.com/Stackhub-cloud/StackHub/blob/oauth/docs/direct-gmail.md).
The legacy [WorkOS Pipes deployment](docs/workos-pipes-gmail.md) and
standalone instructions below are separate.

Go to **Settings → Mail accounts → Add account → OAuth2**, choose Google,
and approve access in the browser. Google consent, test-user restrictions,
and verification still apply. No Google client secret is included.

### Use a different Google client on the standalone HTTP branch

1. In [Google Auth Platform](https://console.cloud.google.com/auth/overview),
   configure **Branding** and **Audience**. If using external **Testing**, add
   your mailbox under **Test users**.
2. Under **Data access**, add `https://mail.google.com/`, the scope DaMail
   needs for [Gmail IMAP and SMTP](https://developers.google.com/workspace/gmail/imap/xoauth2-protocol#oauth_20_scopes).
3. In **Clients**, create an OAuth client of type **Desktop app**. DaMail
   sends the loopback callback
   `http://127.0.0.1/api/oauth/google/callback`; desktop clients do not
   have a web redirect allowlist field.
4. In DaMail, open **Settings → OAuth apps → Google** and save the client ID.
   A saved client ID overrides the stack default. Google documents the secret
   as optional for desktop PKCE. If Google rejects the token exchange because
   the secret is missing, enter the secret for that client in DaMail only.
   Do not put it in this repo or an image.

Google's consent, test-user restrictions and applicable verification still
apply. See [Google's desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app).

### Use the standalone StackHub broker

On a broker-enabled DaMail build, set the root block environment variable
`DAMAIL_GOOGLE_BROKER_URL=https://auth.stackhub.cloud` (or your own HTTPS
broker origin). This is off by default. The broker must run a DaMail-capable
build configured with a separate Google Web OAuth client for DaMail's full
mail scope. See the [StackHub OAuth Broker](https://github.com/Stackhub-cloud/oauth-broker)
for the broker host configuration and test-user setup.

New Gmail connections use the broker for consent and token refresh. Mail still
travels directly between DaMail and Google over IMAP and SMTP. No shared Google
secret goes into the DaMail deployment. Existing direct connections retain
their credentials. If a broker is unavailable, the UI and cached mail remain
available; live mail for broker-linked accounts can pause when tokens expire.

## Connect Outlook

The default HTTPS deployment uses StackHub to exchange and refresh Outlook
tokens directly with Microsoft. Choose **Microsoft** under **Mail accounts →
Add account → OAuth2**. No client ID or secret needs to be entered in DaMail.
Reconnect an Outlook mailbox previously granted through WorkOS. The
standalone Outlook OAuth setup below is for deployments without the
Microsoft mount.

1. In [Microsoft Entra](https://entra.microsoft.com/), open **App registrations
   → New registration**. For DaMail's default `common` sign-in endpoint, choose
   **Accounts in any organizational directory and personal Microsoft accounts**.
2. Register the redirect as a **public client**, not a Web or SPA redirect.
   For the IP-literal HTTP callback, use the application's **Manifest** editor.
   Add the URI to `publicClient.redirectUris` without changing other entries:

   ```json
   "publicClient": {
     "redirectUris": ["http://127.0.0.1/api/oauth/microsoft/callback"]
   }
   ```

3. Under **API permissions**, add Microsoft Graph **delegated** permissions:
   `Mail.ReadWrite`, `Mail.Send`, `User.Read`, and `offline_access`. Work
   tenants may require an administrator to grant consent.
4. In DaMail, open **Settings → OAuth apps → Microsoft** and save the
   **Application (client) ID**. Leave the secret blank.

See Microsoft's [redirect URI restrictions](https://learn.microsoft.com/en-us/entra/identity-platform/reply-url)
and [public client manifest format](https://learn.microsoft.com/en-us/graph/api/resources/publicclientapplication).

For either provider, go to **Settings → Mail accounts → Add account → OAuth2**
and authorize in the same browser. Then try importing mail and running a local
assistant summary. Telegram notifications are optional; this stack does not
configure Telegram, Teams or WhatsApp.

## Build

The default build uses [shared Auth and Google Authorization](docs/shared-auth.md).
The HTTP and device sign-in deployments remain available on `workos-pipes`.
GitHub Actions publishes and pins the default images when changes land on
`main`.

The image uses [DaMail](https://github.com/gopkg-dev/damail), MIT licensed,
at commit `cb7f52ccac44c764f9f204dae8f5799203f9e4c9`. The patch adds direct and
brokered Gmail OAuth options and the ChatGPT plan provider for the assistant.

```sh
PATCH="$PWD/damail.patch"
WORKOS_PATCH="$PWD/workos-device.patch"
CODEX_PATCH="$PWD/codex-device.patch"
PIPES_PATCH="$PWD/workos-pipes.patch"
SHARED_AUTH_PATCH="$PWD/shared-auth.patch"
MICROSOFT_AUTH_PATCH="$PWD/microsoft-auth.patch"
git clone https://github.com/gopkg-dev/damail.git /tmp/damail-upstream
git -C /tmp/damail-upstream checkout --detach cb7f52ccac44c764f9f204dae8f5799203f9e4c9
git -C /tmp/damail-upstream apply "$PATCH"
git -C /tmp/damail-upstream apply "$WORKOS_PATCH"
git -C /tmp/damail-upstream apply "$CODEX_PATCH"
git -C /tmp/damail-upstream apply "$PIPES_PATCH"
git -C /tmp/damail-upstream apply "$SHARED_AUTH_PATCH"
git -C /tmp/damail-upstream apply "$MICROSOFT_AUTH_PATCH"
docker buildx build --platform linux/amd64,linux/arm64 --push \
  -t microstacks/damail:cb7f52c-codex-device-v1 /tmp/damail-upstream
```

The mocked provider test exercises the Gmail default and override, plus the
ChatGPT callback and an assistant tool round trip, without reaching either
provider or connecting to a mailbox:

```sh
bash tests/chatgpt-plan.smoke.sh microstacks/damail:cb7f52c-codex-device-v1
sh tests/codex-device.smoke.sh microstacks/damail:cb7f52c-codex-device-v1
```

To exercise broker mode, build the patched DaMail source as a test image and
pass the DaMail-enabled broker source checkout to the isolated test:

```sh
bash tests/google-broker.smoke.sh microstacks/damail:google-broker-test /path/to/oauth-broker/server.mjs
```
