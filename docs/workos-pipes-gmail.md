# DaMail Gmail through WorkOS Pipes

DaMail signs into StackHub with a public WorkOS Connect device client. That
does not connect a mailbox. **Settings > Mail accounts > Add account > OAuth2
> Google** opens Google consent directly, with no additional hosted StackHub
login. WorkOS stores and refreshes Google's
tokens; DaMail gets a short-lived Gmail access token and uses IMAP and SMTP
directly. StackHub's existing backend serves the callback and the renewal
endpoint. DaMail needs no Google client secret or WorkOS API key and does
not call `auth.stackhub.cloud` for Pipes-backed mailboxes.

## Configure staging once

1. Reuse the existing **user-owned Gmail** [Pipes integration](https://workos.com/docs/reference/pipes/data-integration)
   (slug `gmail`) in WorkOS Staging. Keep its Google Web OAuth client and
   the registered Google redirect URI. There is no second provider or
   Google credential to configure in DaMail.
2. Add `https://mail.google.com/` to the existing integration and the
   associated Google project's Data Access settings. Google requires it
   for [IMAP and SMTP](https://developers.google.com/workspace/gmail/imap/xoauth2-protocol#oauth_20_scopes).
   Keep `openid`, `https://www.googleapis.com/auth/userinfo.email`,
   `https://www.googleapis.com/auth/userinfo.profile`, and Inbox's
   `https://www.googleapis.com/auth/gmail.modify` and
   `https://www.googleapis.com/auth/gmail.settings.basic`. New or repeated
   consent for either app can request the combined scopes. Existing Inbox
   connections can continue with their original scopes. If the Google app
   is in Testing, use a mailbox on its test-user list.
3. In the WorkOS application Redirects allowlist, register
   `https://stackhub-oauth.onrender.com/api/gmail/callback` exactly. Both
   Inbox and DaMail use this one callback. No app-local callback is used for
   Pipes. Leave StackHub's separate sign-in callback unchanged. See
   [WorkOS's secured callback requirements](https://workos.com/docs/pipes/securing-authorizations).
4. Add these to the existing StackHub OAuth staging backend and deploy the
   backend update. Use the existing database and WorkOS API key. Its public
   `APP_ORIGIN` must be the URL registered in step 3.

   ```dotenv
   DAMAIL_GMAIL_PIPES_ENABLED=true
   DAMAIL_WORKOS_ISSUER=https://panoramic-conch-67-staging.authkit.app
   DAMAIL_WORKOS_CLIENT_ID=client_01MAKE01PPJ50F528CWS0FXXSA
   ```

   Set `DAMAIL_WORKOS_PIPES_AUDIENCE` only if the Connect access token uses a
   different audience than the backend's `WORKOS_CLIENT_ID`.
   `/api/damail/gmail/health` must report `browser_handoff: true` for the
   direct consent flow. The shared callback is unchanged.
5. Push the `workos-pipes` preview branch to build and pin a Pipes-enabled
   image. This branch defaults to `https://stackhub-oauth.onrender.com` and
   checks its health endpoint before writing the pin. For a different backend,
   set the DaMail repository Actions variable `DAMAIL_WORKOS_PIPES_ORIGIN`.
   For a local stack set the same public environment variable in the root
   `.block`. Without that root block variable, upgrading the image alone
   leaves direct Google setup available.

## Test on a Mac

Redeploy the pinned DaMail candidate without removing volumes. Open it at
`http://damail.microstacks.local` for StackHub device sign-in. Use **Sign in with StackHub**
or link StackHub from the existing owner's account settings. Start **Connect
Gmail** soon after sign-in; the short-lived proof is bound to that local
session and is cleared on restart. Select the Gmail mailbox on Google's
consent page. The popup returns to DaMail to finish the connection. The
hosted StackHub session is not used for this flow.

Existing Gmail accounts keep their current credentials until reauthorized.
Reauthorize a test mailbox to move it to Pipes, then verify it gets new mail
after the initial Gmail token expires without signing in again. Outlook and
existing local password access do not change.

You choose the access method by choosing the app: Inbox uses the Gmail API,
and DaMail uses IMAP and SMTP. They share the provider configuration, not
the local mailbox grants or the WorkOS Connect sign-in client.
