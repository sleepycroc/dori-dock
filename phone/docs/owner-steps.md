# Owner steps

These need your accounts or your hardware. Start the [Mac daemon](../../README.md#phone) first. Use the [admin socket](../proto/README.md#admin-socket) to request a pairing link, then paste it on the phone.

1. **Apple team.** Open `phone/app/ios/Runner.xcworkspace` in Xcode and select your development team for the
   `Runner` and `NotificationService` targets.
2. **Real iPhone.** Connect it and run the `Runner` scheme from Xcode. The app declares the Push Notifications
   capability and the app group `group.io.github.sleepycroc.dori-dock`. Apple grants push only to members of the paid
   Apple Developer Program (you can join from 2027-10-25), and a free team's profiles have neither, so signing
   fails until you delete `aps-environment` and `com.apple.security.application-groups` from your local copy of
   `Runner/Runner.entitlements` and `NotificationService/NotificationService.entitlements`. Do not commit that
   change. The app then pairs, reads and sends, but gets no notifications, and its free profile expires after
   7 days, so install it again then.
3. **Real Android phone.** Enable USB debugging, then run the app from Android Studio (open `phone/app/`) or with
   `flutter run --release` in `phone/app/`.
4. **Firebase project.** Create a free project with an Android app `io.github.sleepycroc.doridock`, download a
   service-account key, and fill the `fcm` section of [`push.json`](#push-notifications).
5. **APNs key.** After joining the program, create an APNs authentication key (`.p8`) and fill the `apns`
   section.
6. **Check on the phones.** Pair each one and try the microphone, attachments and a completion notification.
7. **Store release.** Decide between TestFlight, the App Store and Google Play. Each needs its developer
   account. Set up your own Android release signing key first.

## Push notifications

Create `push.json` in the directory passed to `--home`. Keep it and the key files private (mode 0600).
Omit either provider if unused. Paths are relative to that directory. Use `production` for production APNs.

```json
{
  "apns": {
    "keyPath": "AuthKey.p8", "keyId": "KEY_ID", "teamId": "TEAM_ID",
    "topic": "io.github.sleepycroc.dori-dock.ios", "environment": "sandbox"
  },
  "fcm": {
    "serviceAccountPath": "service-account.json", "projectId": "PROJECT_ID",
    "android": {"apiKey": "API_KEY", "appId": "APP_ID", "senderId": "SENDER_ID"}
  }
}
```
