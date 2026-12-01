# Notifications

Status: implemented in 1.0.0, verified working on 2026-10-30.

## Behaviour

- Every notification Google Chat creates is shown in the macOS Notification Center, with the sender's
  avatar as attachment and the default sound (unless the page asks for a silent notification).
- Notifications with the same `tag` replace each other.
- Notifications are grouped per conversation (one stack per direct message or space) when the user's
  "Group notifications" setting for the app is "Automatic".
- Notifications are also shown while the app is in the foreground (Chat itself decides whether to notify).
- Clicking a notification brings the app to the front, shows the window if it was hidden, and opens the
  conversation the notification belongs to.
- Notifications are removed from the Notification Center once they are read:
  - when Chat closes them itself;
  - when their conversation is open while the window is in front;
  - when nothing is unread anymore (for example after reading on another device).

## Acceptance criteria

- With the window hidden (Cmd+W), an incoming message produces a macOS notification.
- Clicking it shows the window with that conversation open, both for direct messages and for spaces.
- Chat's own "enable notifications" prompt does not appear: the page sees permission `granted`.
- Opening a conversation in the app removes its notifications; reading everything elsewhere removes
  all notifications once the Dock badge is empty.

## Implementation

`NotificationShim` (JavaScript, all frames, document start) replaces:

- `window.Notification` with `NativeNotification` (`permission` is always `granted`,
  `requestPermission()` resolves `granted`);
- `navigator.permissions.query({ name: 'notifications' })` to report `granted`;
- `ServiceWorkerRegistration.prototype.showNotification` / `getNotifications`.

Each notification is posted to the `gchatNotification` handler with `id`, `title`, `body`, `tag`,
`icon` (absolute URL), `silent`, `source` (`page` or `serviceWorker`), `thread` (`<kind>/<id>` of the
conversation, empty when not found), `kind`, `group` and `target` (the conversation URL) and `data`
(JSON, max 2000 chars, for logging). `NotificationBridge` shows it with `UNUserNotificationCenter`:

- request identifier `tag:<tag>` when a tag exists, otherwise the shim's id;
- `threadIdentifier` is `thread`, falling back to the tag. The tag alone does not group anything, because
  Chat makes it unique per message (see below);
- `kind`, `group` and `target` are stored in the notification's `userInfo`, so a click still knows which
  conversation to open after the page was reloaded or the app was restarted;
- the avatar is downloaded (3 s timeout) and converted to PNG on a background executor, because
  Notification Center does not accept WebP. The converted image is cached by URL (max 32). The PNG is
  written to a private folder in the temp directory; files in that folder older than an hour are removed
  when the next avatar is prepared. The file cannot be deleted right away: Notification Center moves it
  into its own store when the request is validated, and only failed attempts stay behind;
- the frame that created the notification is remembered (last 200) for the click.

### Removing read notifications

- `getNotifications({ tag })` returns the open service worker notifications (optionally filtered by
  tag), so Chat can call `close()` on them. `close()` posts `close`, which removes the notification
  with the same request identifier (log line `Notification <id> closed by the page`).
- `ChatWindowController` watches `webView.url` and `windowDidBecomeKey`. When the window is visible and
  key and the URL is `.../app/chat/<id>`, every delivered notification whose `threadIdentifier` ends in
  `/<id>` is removed.
- `UnreadTracker.onAllRead` fires when the badge changes from set to empty (not on the empty state right
  after a page load); then all delivered notifications are removed.
- Each removal logs `Removing <n> notification(s): <reason>`.

### Click handling

1. `NotificationBridge` evaluates `window.__gchatNotificationClicked(id)` in the originating frame (falls
   back to the main frame). The shim fires the notification's `click` event and returns
   `{ found, source, hasHandler, kind, group, target }`.
2. If the page has no click handler, or the notification came from the service worker path, the app
   opens the conversation itself: first `window.__gchatOpenGroup(kind, id)`, which clicks the sidebar
   element `[data-group-id="<kind>/<id>"]`; if that element is not found, it loads `target`
   (`<origin><prefix>/app/chat/<id>`).
3. When the shim no longer knows the notification (`found` is false after a reload, or evaluating the
   script fails because the app was just launched), the values stored in `userInfo` replace the shim
   result, so step 2 still opens the right conversation.

## Observed Chat behaviour (2026-10-30)

- Chat uses the **service worker path** (`source = serviceWorker`), so nobody listens to the click event.
- `notification.data` is a **JSON string**, not an object, and contains no URL. Structure for a direct message (real ids replaced by placeholders):
  ```json
  ["<messageId>/<userId>",[[null,null,null,[null,"<messageId>",[null,null,["<dmId>"]]]],"<messageId>"]]
  ```
  The conversation is identified by a GroupId: `[null, null, ["<dmId>"]]` for a direct message,
  `[["<spaceId>"]]` for a space (space shape inferred from the protobuf layout, not yet observed).
- The `tag` has the form `<messageId>/<userId>`, so it is unique per message and useless for grouping.
- Grouping per conversation relies on the same GroupId. For spaces the shape is still unverified; if it
  differs, space notifications log `thread=` (empty) and are not grouped.
- Which of the two click paths (sidebar or URL) actually opened the conversation was not logged. If
  clicks stop working, check the `Opening conversation ... through the sidebar` log line first.

- Not yet verified: whether Chat calls `getNotifications()`/`close()` when a message is read, and whether
  the URL of an open direct message also has the form `/app/chat/<id>`. Check the log lines above.

## Diagnosing missing notifications

At launch the app logs `Notification settings: granted=... status=... alert=... style=...` (raw values of
`UNNotificationSettings`: `2` means authorized or enabled; for `style`, `0` is none, `1` banners and `2`
alerts). Then follow one message through the log:

| Situation | Cause |
| --- | --- |
| No `Notification <id>` line | Chat did not create a notification, or the shim no longer catches it |
| `Showing notification failed` | macOS refused the request (for example permission revoked) |
| `Notification <id>` line, no error, only visible in Notification Center | A Focus (Do Not Disturb, "Reduce Interruptions") suppresses banners and sound; not an app problem |

Observed on 2026-12-01: notifications "stopped working" while settings were all `2` and the notifications
were listed in Notification Center. Do Not Disturb had been switched on.

## Known limitations

- Reading one conversation on another device does not remove its notifications while other
  conversations are still unread, unless Chat closes them itself.

- Notification actions (reply from the notification) are not supported (`maxActions` is 0).
- If Chat changes the data format, clicks only bring the app to the front. The `Notification` log line
  contains the raw data for diagnosis.
