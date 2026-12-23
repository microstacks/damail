# DaMail

A loopback-only email assistant: DaMail, PostgreSQL with pgvector, and Ollama
with preloaded Qwen 3.5 2B. Gmail and Outlook connect directly to their providers.
No broker, shared OAuth credentials, or cloud inference service is required.

```text
DaMail
├── PostgreSQL + pgvector
│   └── Credentials → DaMail/Credentials
├── Credentials
└── Ollama + qwen3.5:2b
```

## Deploy

Use Microstacks v0.6.1-alpha or newer on a single-node Linux runtime or on
an Apple Silicon Mac with Sandbox. Leave local port 8787 free. The images
support Linux AMD64 and ARM64.

```sh
stack deploy github.com/microstacks/damail 127.0.0.1
```

From a local checkout, run `stack deploy --stack "$PWD" damail 127.0.0.1`.

Open <http://127.0.0.1:8787> on the machine running the stack and create the
local administrator. Use that exact origin for sign-in, not `localhost`, a
`.local` alias, or a public bind: the callback uses the same DaMail session
cookie. Keep ports 5432, 7373 and 11434 private. PostgreSQL state, the database
credential, and DaMail's files and encryption key use three separate volumes;
back them up together.

To verify the local route:

```sh
curl -fsS http://127.0.0.1:8787/healthz
```

The first deployment downloads the preloaded model image (about 2.4 GiB on
ARM64). Ollama does not need to pull a model at runtime. Local Ollama is
preselected for the assistant; automatic mail analysis starts disabled. The
first AI request may take longer on CPU.

## Connect Gmail

1. In [Google Auth Platform](https://console.cloud.google.com/auth/overview),
   configure **Branding** and **Audience**. If using external **Testing**, add
   your mailbox under **Test users**.
2. Under **Data access**, add `https://mail.google.com/`, the scope DaMail
   needs for [Gmail IMAP and SMTP](https://developers.google.com/workspace/gmail/imap/xoauth2-protocol#oauth_20_scopes).
3. In **Clients**, create an OAuth client of type **Desktop app**. DaMail
   sends the loopback callback
   `http://127.0.0.1:8787/api/oauth/google/callback`; desktop clients do not
   have a web redirect allowlist field.
4. In DaMail, open **Settings → OAuth apps → Google** and save the client ID.
   Leave the secret blank for a client that accepts secretless exchange. If
   Google requires the desktop credential for token exchange, enter it in
   DaMail only. Do not put it in this repo or an image.

Google's consent, test-user restrictions and applicable verification still
apply. See [Google's desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app).

## Connect Outlook

1. In [Microsoft Entra](https://entra.microsoft.com/), open **App registrations
   → New registration**. For DaMail's default `common` sign-in endpoint, choose
   **Accounts in any organizational directory and personal Microsoft accounts**.
2. Register the redirect as a **public client**, not a Web or SPA redirect.
   For the IP-literal HTTP callback, use the application's **Manifest** editor.
   Add the URI to `publicClient.redirectUris` without changing other entries:

   ```json
   "publicClient": {
     "redirectUris": ["http://127.0.0.1:8787/api/oauth/microsoft/callback"]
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

The image uses [DaMail](https://github.com/gopkg-dev/damail), MIT licensed,
at commit `cb7f52ccac44c764f9f204dae8f5799203f9e4c9`. The patch makes OAuth
secrets optional in the UI and seeds the local model for new databases. DaMail
already implements authorization code with S256 PKCE.

```sh
PATCH="$PWD/damail.patch"
git clone https://github.com/gopkg-dev/damail.git /tmp/damail-upstream
git -C /tmp/damail-upstream checkout --detach cb7f52ccac44c764f9f204dae8f5799203f9e4c9
git -C /tmp/damail-upstream apply "$PATCH"
docker buildx build --platform linux/amd64,linux/arm64 --push \
  -t microstacks/damail:cb7f52c-pkce-v1 /tmp/damail-upstream
```
