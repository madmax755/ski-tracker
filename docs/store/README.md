# Publishing checklist

What is ready in the repository, and what only the account holder can do. Text marked
`[LIKE THIS]` needs filling in. Lines marked `OWNER:` in the two forms files are facts or decisions
only you have.

## Ready in the repository

- **Play app bundle.** The Android build job produces `ski-tracker-<version>.aab` (artifact
  `ski-tracker-play-bundle`) when the upload key secrets are present. Upload that to Play Console.
- **Location disclosure.** Before the system is first asked for location (and before "Allow all the
  time"), the app shows what is collected, that it continues with the app closed, and who sees it.
  This is the "prominent disclosure" Google asks for; show it in the declaration video. With an
  account the recorded track is also stored on the server; check that the disclosure and "What
  leaves this phone" say so before recording the video.
- **Optional account and backup.** Sign-in by email address and a one-time code, no password. A
  signed-in phone uploads each finished ski day to the server; "Delete account" in the app removes
  the account and every stored day. It only appears when the server has accounts switched on. The
  privacy policy, the listing and the forms describe it.
- **Privacy policy text:** [`../privacy-policy.md`](../privacy-policy.md). It must be reachable at a
  public URL (see below).
- **Store listing text:** [`listing.md`](listing.md).
- **Form answers:** [`google-play-forms.md`](google-play-forms.md) and
  [`apple-app-store-forms.md`](apple-app-store-forms.md).
- In the app, Settings → "What leaves this phone" lists every server and what it is told.

- **Reviewer demo group.** Join code `4XXD-1VFT` (invite: https://ski-tracker.maxkendall.com/j/4XXD-1VFT),
  group name "Review demo", members Max, Alex, Sam and Jules around Les Menuires. Positions go stale
  after 2 hours and the group itself after 14 days without activity; re-seed if a review is later.
- **Store assets** (icon, feature graphic, screenshots): [`assets/`](assets/) and
  `/workspace/ski-tracker-dist/store/` on the build machine.


## Only you can do

1. **Privacy policy.** Hosted at https://ski-tracker.maxkendall.com/privacy (contact:
   kendallmdk2005@gmail.com). The Markdown source is [`../privacy-policy.md`](../privacy-policy.md);
   the public page is [`../privacy/index.html`](../privacy/index.html), published with
   `tool/publish-privacy.sh`.
2. **Google Play:** create the developer account, create the app with package
   `com.maxkendall.skitracker`, enrol in Play App Signing with the existing upload key, fill the
   forms from `google-play-forms.md`, record the background-location video, and run the closed test
   (new personal accounts: 12 testers for 14 days) before applying for production.
3. **Apple:** join the Developer Program, register the bundle id with the HealthKit capability,
   create a distribution certificate and profile, and add signing to the iOS build job (it builds an
   unsigned IPA today). Test on a real iPhone through TestFlight before submitting: background
   recording, Apple Health and notifications have not been run on a device.
4. **Screenshots and icon** in the sizes each store asks for.
5. **Permissions you rely on from others** (kept as they are at your decision): the OpenStreetMap
   tile servers do not allow bulk downloading or heavy app traffic, and live lift status is read from
   the Three Valleys website. Either can be cut off or objected to once the app is public.
6. **The friend server** must stay up and reachable for reviewers; give them a group code in the
   review notes.
7. **Accounts.** Choose the email provider that sends the sign-in codes and switch accounts on on
   the server; without that the app shows no account feature. Republish the privacy page
   (`tool/publish-privacy.sh`): the public copy still says there are no accounts until you do. Then
   settle the `OWNER:` lines in the forms files: the web link for account deletion that Google asks
   for, how reviewers sign in when the code goes by email, the health and fitness answers now that
   heart rate is part of a backed-up day, and what the device label holds. The server must be
   sending codes while the app is in review.
