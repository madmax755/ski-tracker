# Fall Line: Ski Tracker privacy policy

_Last updated: 9 December 2026_

Fall Line: Ski Tracker records your ski days on your phone. You do not need an account. If you choose
to make one, your recorded days are also backed up to the app's server. There is no advertising and no
analytics. This page says what the app collects, where it is kept, and what leaves the phone.

**Contact:** [kendallmdk2005@gmail.com](mailto:kendallmdk2005@gmail.com)

## What stays on your phone

- **Your recorded days.** Position, altitude, speed and time for each recording, and what the app
  works out from them (runs, lifts, distances, top speeds). Stored in the app's own storage on the
  phone. They are uploaded in two cases only, both of which you choose: a day you send to Strava
  yourself, and the backup of your days if you sign in to an account (both below).
- **Health data.** If you switch on Health Connect (Android) or Apple Health (iPhone), the app reads
  your heart rate to show it on your days and runs, and writes each ski day as a workout (start, end,
  distance). Health data is not shared with friends, and is not used for advertising or any purpose
  other than showing it to you. It leaves the phone in two cases only: a day you upload to Strava
  yourself takes its heart rate with it, and if you sign in to an account, the heart rate recorded
  during a ski day is backed up with that day (below).
- **Piste ratings, settings, saved places (such as Home), recent destinations and downloaded maps.**
- **Directions.** Worked out on the phone. Where you are and where you are going are not sent
  anywhere.

## Location, including in the background

The app collects precise location to record your ski day. While a recording is running this goes on
with the app closed or the screen off, which is the point of the app. It stops when you stop the
recording. When nothing is recording, location is read only while the map or directions are on
screen. The recorded positions stay on the phone unless you share your position with a friend group
or back your days up with an account (both below).

## What leaves your phone

| What for | Sent to | What is sent | How to stop it |
|---|---|---|---|
| Map background | OpenStreetMap tile servers | The map squares being looked at or downloaded | Use downloaded maps offline |
| Piste and lift lines | The friend server set in the app | Which squares of about 50 km the map is looking at, and those of an area you save. Nothing else: no name, group or position | Switch off "Piste maps as you go" (saving an area still asks for its squares) |
| Piste and lift lines, where the friend server has none | An OpenStreetMap Overpass server | The area a piste map is fetched for | Do not download piste maps; switch off "Piste maps as you go" |
| Terrain relief and heights | A terrain tile server (Mapzen terrain tiles on AWS) | The map squares being looked at | — |
| Mountain weather | Open-Meteo | The ski area's position rounded to about 1 km and its base and top heights | Switch off "Mountain weather" |
| Open lifts and pistes | A lift status service and les3vallees.com | Which resort to report on. No position | Switch off "Open lifts and pistes" |
| Friends | The friend server set in the app | See below | Do not join a group, switch off "Share my position", or leave the group |
| Account and backup, if you sign in | The same server as for friends; and, for the sign-in email, an email delivery provider | Your email address, to sign in. While you are signed in, the full track of each finished ski day. See below | Do not make an account, or delete it |
| Strava, if you connect it | Strava; and, while connecting, the friend server | Only a day you tap Upload on: its track, times, heights and heart rate, as one activity in your Strava account. Connecting goes through Strava's own page; the friend server passes the sign-in on to the app and renews it, and keeps none of it | Do not connect Strava, or disconnect it in Settings |

Each of these services receives your IP address, as any internet request does. The app's Settings
page "What leaves this phone" lists the same, with the actual server names.

## Friend groups

Joining a group is optional. Once you are in one, the friend server receives the name you chose and,
while you record with sharing on: your position, speed, whether you are skiing or on a lift, battery
level and the day's totals, plus meet-up points and status messages you set. Other members of your
group see these.

The server keeps only the latest position and a short trail. It forgets positions after 2 hours, the day's totals after 36 hours,
members after 3 days without activity and groups after 14 days without activity. Leaving a group in
the app removes you from it on the server. A group never receives your recorded tracks, with or
without an account.

While you are in a group, the app also sends how fast the lifts you rode ran: for each ride the lift (its
map id) and a speed. No time and no position goes with it, and the server keeps the speeds per lift, not
per person or group, so that everyone's directions give truer lift times.

## Accounts and backup

An account is optional. Nothing else in the app needs one: recording, history, maps and friend groups
work the same without it. An account does one thing: it keeps a copy of your recorded days on the
app's server, so that a new or reinstalled phone gets them back when you sign in. The server is the
one set in the app, the same as for friends. Whoever runs a server has to switch accounts on; with a
server that does not have them, the app shows no account feature and none of this section applies.

**Signing in.** You give an email address, the server sends a six-digit code to it, and you type the
code into the app. There is no password. The email address is used only to send these codes. It is not
used for marketing and is not given or sold to anyone else. The codes are sent through an email
delivery provider chosen by whoever runs the server; that provider receives your address and the
message in order to deliver it. A code is held in the server's memory for 10 minutes and is never
written to disk.

**What is backed up.** While you are signed in, the app uploads each finished ski day: the full GPS
track of the day (positions, times, altitude, speed and accuracy, and barometer and heart-rate readings
where they were recorded), compressed, as one file per calendar day.

**What the server keeps for an account.**

- Your email address.
- When the account was made and when it was last used.
- For each phone that is signed in: a sign-in token, stored only as a hash, and a label for the
  device if the app gives one.
- Your backed-up days.

Backed-up days are not shown to friends and are not used for advertising or analytics. They are kept
until you delete them or delete the account. A sign-in that has not been used for 400 days expires,
and that phone has to sign in again; the account and its days are kept.

**Deleting.** A day you delete in the app is deleted from the server the next time the app syncs.
"Delete account" in the app removes the account, with its email address and every backed-up day, from
the server at once. The days on your phone stay.

## Sharing you start yourself

Exporting your data or a diagnostics report, or saving a day's file for Strava, creates a file and
opens your phone's share sheet or file picker. It goes only where you send it. A day uploaded to
Strava is then held by Strava under its own privacy policy and your Strava privacy settings.

## Deleting your data

- A recorded day, or a single recording within it: delete it in the app (History). It is kept on
  the phone under Recently deleted for 30 days so it can be restored, then removed; delete it there
  to remove it at once.
- Everything on the phone: uninstall the app. Uninstalling does not delete an account or its
  backed-up days; delete the account first if you want those gone too.
- A backed-up day: delete the day in the app. It is deleted from the server the next time the app
  syncs.
- Your account: use "Delete account" in the app. The account, its email address and every backed-up
  day are removed from the server at once; the days on your phone stay. If you cannot use the app,
  write to the contact address from the account's email address.
- Friend server: leave the group in the app; anything left expires as described above. To have it
  removed sooner, write to the contact address.

## Children

The app is not directed at children under 13.

## Changes

Changes to this policy are published on this page with a new date.
