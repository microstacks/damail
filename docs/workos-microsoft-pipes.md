# Connect Outlook through StackHub

DaMail and Inbox use the same Microsoft Pipes profile and the same hosted
WorkOS callback for Gmail and Outlook:

```text
https://stackhub-oauth.onrender.com/api/gmail/callback
```

Keep the existing StackHub sign-in and Entra provider redirects unchanged.
No per-app Render setting, local redirect registration, or client secret in
DaMail is required.

Configure the generic Microsoft provider in the existing WorkOS environment.
The Entra app needs delegated Microsoft Graph `User.Read`, `Mail.ReadWrite`,
and `Mail.Send`. Include `offline_access` in WorkOS. To use the same provider
for Inbox, also grant `MailboxSettings.ReadWrite` in Entra and WorkOS.

Deploy the StackHub OAuth backend with its existing WorkOS key and
StackHub sign-in enabled. The shared readiness routes are
`/api/mail/microsoft/health` and `/api/mail/gmail-imap/health` on StackHub.
The optional `STACKHUB_MICROSOFT_APPS` setting is only for old consent flows
and can be removed after the stacks are upgraded. Previously linked mailboxes
keep their refresh grants.

Deploy the CI-pinned DaMail image and keep the existing named volumes.
Sign in, open **Mail accounts → Add account → OAuth2 → Outlook**, and complete
Microsoft consent. The return goes through `/microsoft/complete` on DaMail's
origin. To check refresh, re-open the mailbox after its first access token
expires. Gmail uses the analogous `/google/complete` route.
