# Sign in with StackHub

DaMail uses WorkOS Connect device authorization for local administrator
sign-in. It does not use an OAuth callback on DaMail and does not grant
mailbox or model access. Keep the DaMail deployment on `http://127.0.0.1`.
Don't expose this single-owner app directly to a public or shared network.

## Configure WorkOS once

1. In the [WorkOS dashboard](https://dashboard.workos.com/), select the
   AuthKit environment used by StackHub. Use Staging for the first test.
2. Under **Applications**, create a **Connect OAuth** application named
   **DaMail** (separate from Inbox Zero). Choose **Public** and
   **First-party**. Keep email verification enabled.
3. Copy the new app's public `client_…` ID and the environment's AuthKit
   HTTPS origin. Device authorization requests only `openid profile email`;
   do not add Gmail scopes. No DaMail callback, CORS origin, WorkOS API
   key, or client secret is used by this integration.

See [WorkOS Connect device authorization](https://workos.com/docs/authkit/cli-auth#connect).

## Enable it in the DaMail stack

To publish in GitHub Actions, set the variable `DOCKERHUB_USERNAME` and
the secret `DOCKERHUB_TOKEN` under **Settings > Secrets and variables >
Actions**. The token needs write access to `microstacks/damail`. On the
repo's **Actions** tab, open **Publish DaMail image** and select **Run
workflow**. It builds both architectures, verifies the combined digest,
and updates the selected branch's image pin. Uncheck **Commit the
verified image pin to this branch** to publish without updating the
stack. The run summary includes the Mac deploy command after pinning.
If branch protection rejects the bot's commit, use the published digest
to update the pin through the normal review process.

### Manual build

Build DaMail with both [publisher patches](../README.md#build). Pin the
new image digest and add these two **public** values to the root block's
`env` array before publishing:

```json
{"key": "DAMAIL_WORKOS_ISSUER", "value": "https://panoramic-conch-67-staging.authkit.app"},
{"key": "DAMAIL_WORKOS_CLIENT_ID", "value": "client_01MAKE01PPJ50F528CWS0FXXSA"}
```

These public values are for StackHub Staging. For production, use the
production AuthKit origin and the DaMail Connect client registered there.

Users keep the same deploy command:

```sh
stack deploy github.com/microstacks/damail 127.0.0.1
```

- **Fresh install:** Click **Sign in with StackHub**, then enter the code
  on the WorkOS page. The approved account becomes the only DaMail owner.
  This path doesn't set a password users can use; choose local password
  setup first if you also want a password fallback.
- **Existing install:** Sign in with the current local password. Open
  **Account settings**, enter the current password and click
  **Link StackHub sign-in**. Approve the code. This adds a sign-in method
  to the existing owner without changing their password, mailbox, or
  model connections. A matching email alone cannot take over the account.

Pending approvals expire on restart. Established DaMail sessions and the
linked owner persist. Do not change the issuer for an already-linked account
without planning how the owner will recover access.
